import XCTest
@testable import Planner

/// Entirely in memory. Never forwards a request to the network.
private final class DriveFixture {
    typealias Row = [String: Any]
    var records: [String: Row] = [:]
    var bodies: [String: Data] = [:]
    var owner = "test-account"
    var rejectPDF = false
    var offline = false
    var denied = false
    var lostResponse = false
    var loseFirstIndex = false
    var rootReads = 0
    var rootCreates = 0
    var advanceVersion = false
    var corruptMedia = false
    func respond(_ req: URLRequest) async throws -> (Data, URLResponse) {
        if offline { throw URLError(.notConnectedToInternet) }
        let url = try XCTUnwrap(req.url)
        let path = url.lastPathComponent
        func reply(_ object: Any, _ code: Int = 200) throws -> (Data, URLResponse) {
            let bytes = try (object as? Data) ?? JSONSerialization.data(withJSONObject: object)
            return (bytes, HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["ETag": "\"tag\""])!)
        }
        if denied { return try reply([:], 401) }
        if path == "root" { rootReads += 1; return try reply([:], 404) }
        if path == "about" { return try reply(["user": ["permissionId": owner]]) }
        if req.httpMethod == "PATCH" {
            XCTAssertEqual(req.value(forHTTPHeaderField: "If-Match"), "\"tag\"")
            records[path]?["version"] = UUID().uuidString
            records[path]?["headRevisionId"] = UUID().uuidString
            bodies[path] = req.httpBody
            if lostResponse { throw URLError(.networkConnectionLost) }
            return try reply(try XCTUnwrap(records[path]))
        }
        if req.httpMethod == "POST" {
            let id = UUID().uuidString
            var data = try XCTUnwrap(req.httpBody)
            if let type = req.value(forHTTPHeaderField: "Content-Type"), type.contains("boundary=") {
                let boundary = try XCTUnwrap(type.components(separatedBy: "boundary=").last)
                let gap = Data("\r\n\r\n".utf8)
                let start = try XCTUnwrap(data.range(of: gap)).upperBound
                let end = try XCTUnwrap(data.range(of: Data("\r\n--\(boundary)".utf8))).lowerBound
                let from = try XCTUnwrap(data.range(of: gap, in: end..<data.count)).upperBound
                bodies[id] = data.subdata(in: from..<(data.count-Data("\r\n--\(boundary)--\r\n".utf8).count))
                data = data.subdata(in: start..<end)
            }
            var row = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Row)
            if rejectPDF, row["mimeType"] as? String == "application/pdf" { return try reply([:], 503) }
            if row["name"] as? String == "Planner" {
                XCTAssertNil(row["parents"], "My Drive folder creation must omit parents")
                rootCreates += 1
                row["parents"] = ["home"]
            } else { XCTAssertNotNil(row["parents"]) }
            row["id"] = id; row["version"] = "1"; row["trashed"] = false; row["ownedByMe"] = true; row["shared"] = false
            if bodies[id] != nil { row["headRevisionId"] = UUID().uuidString }
            records[id] = row
            if advanceVersion, bodies[id] != nil { records[id]?["version"] = "2" }
            if loseFirstIndex, row["name"] as? String == "Planner.json" { throw URLError(.networkConnectionLost) }
            return try reply(row)
        }
        if path == "files" {
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value ?? ""
            let name = q.components(separatedBy: "name='").dropFirst().first?.components(separatedBy: "'").first
            let parent = q.components(separatedBy: "' in parents").first?.components(separatedBy: "'").last
            return try reply(["files": records.values.filter { row in
                guard row["name"] as? String == name else { return false }
                if q.contains(" in parents"), let parent {
                    return row["parents"] as? [String] == [parent == "root" ? "home" : parent]
                }
                return true
            }])
        }
        if url.query?.contains("alt=media") == true {
            if corruptMedia { return try reply(Data("damaged media".utf8)) }
            if advanceVersion, records[path]?["name"] as? String != "Planner.json" {
                records[path]?["version"] = UUID().uuidString
            }
            return try reply(try XCTUnwrap(bodies[path]))
        }
        return try reply(try XCTUnwrap(records[path]))
    }
}

final class CloudTests: XCTestCase {
    private func refuses<T>(_ operation: () async throws -> T) async {
        do { _ = try await operation(); XCTFail("Unsafe update was accepted") } catch {}
    }
    func testFirstSyncWithRoot404AndRetry() async throws {
        let server = DriveFixture()
        let drive = Drive(token: "fixture", client: "test", transport: server.respond)
        var d = PlannerDocument()
        d.journal = [JournalEntry(text: "Synthetic journal", day: "2026-12-01")]
        server.rejectPDF = true
        do {
            _ = try await drive.publish(d, receipt: nil)
            XCTFail("Expected HTTP 503")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("HTTP 503"))
            XCTAssertTrue(error.localizedDescription.contains(".pdf"))
        }
        server.rejectPDF = false
        server.loseFirstIndex = true
        await refuses { try await drive.publish(d, receipt: nil) }
        server.loseFirstIndex = false
        let receipt = try await drive.publish(d, receipt: nil)
        let restored = try await drive.restore()
        XCTAssertEqual(restored, d)
        XCTAssertEqual(server.rootReads, 0)
        XCTAssertEqual(server.rootCreates, 1)
        let unchanged = try await drive.publish(d, receipt: receipt)
        XCTAssertEqual(receipt, unchanged)
        d.journal[0].day = "2025-12-01"
        await refuses { try await drive.publish(d, receipt: nil) }
        XCTAssertEqual(server.rootCreates, 1)
    }
    func testServerVersionAdvanceAndUnpublishedSourceReuse() async throws {
        let server = DriveFixture()
        server.advanceVersion = true
        let drive = Drive(token: "fixture", client: "test", transport: server.respond)
        var doc = PlannerDocument()
        doc.journal = [JournalEntry(text: "Synthetic", day: "2026-12-01")]
        server.rejectPDF = true
        await refuses { try await drive.publish(doc, receipt: nil) }
        let sourceIDs = Set(server.records.filter { ($0.value["name"] as? String)?.hasSuffix(".sqlite") == true }.keys)
        XCTAssertEqual(sourceIDs.count, 2)
        server.rejectPDF = false
        let receipt = try await drive.publish(doc, receipt: nil)
        XCTAssertEqual(Set(server.records.filter { ($0.value["name"] as? String)?.hasSuffix(".sqlite") == true }.keys), sourceIDs)
        let restored = try await drive.restore()
        XCTAssertEqual(restored, doc)
        let unchanged = try await drive.publish(doc, receipt: receipt)
        XCTAssertEqual(unchanged, receipt)
    }
    func testCorruptReadbackStopsPublicationWithFileName() async throws {
        let server = DriveFixture()
        server.advanceVersion = true
        server.corruptMedia = true
        let drive = Drive(token: "fixture", client: "test", transport: server.respond)
        do {
            _ = try await drive.publish(PlannerDocument(), receipt: nil)
            XCTFail("Corrupt bytes accepted")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Contacts.sqlite"))
            XCTAssertTrue(error.localizedDescription.contains("內容不一致"))
        }
        XCTAssertFalse(server.records.values.contains { $0["name"] as? String == "Planner.json" })
        server.corruptMedia = false
        let receipt = try await drive.publish(PlannerDocument(), receipt: nil)
        let record = try XCTUnwrap(server.records.first { $0.value["name"] as? String == "Contacts.sqlite" })
        server.records[record.key]?["shared"] = true
        do {
            _ = try await drive.publish(PlannerDocument(), receipt: receipt)
            XCTFail("Shared file accepted")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Contacts.sqlite"))
            XCTAssertTrue(error.localizedDescription.contains("分享"))
        }
    }
    func testHTTPFailureIdentifiesStep() async throws {
        let server = DriveFixture()
        server.denied = true
        let drive = Drive(token: "fixture", client: "test", transport: server.respond)
        do {
            _ = try await drive.publish(PlannerDocument(), receipt: nil)
            XCTFail("Expected HTTP 401")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("HTTP 401"))
            XCTAssertTrue(error.localizedDescription.contains("確認 Google 帳號"))
        }
    }
    func testOfflineRevokeAccountAndMovedFolder() async throws {
        let server = DriveFixture(), d = PlannerDocument()
        let drive = Drive(token: "fixture", client: "test", transport: server.respond)
        let receipt = try await drive.publish(d, receipt: nil)
        server.offline = true
        await refuses { try await drive.restore() }
        server.offline = false; server.denied = true
        await refuses { try await drive.publish(d, receipt: receipt) }
        server.denied = false; server.owner = "other"
        await refuses { try await drive.publish(d, receipt: receipt) }
        server.owner = receipt.owner
        server.records[receipt.root]?["parents"] = ["foreign"]
        await refuses { try await drive.restore() }
    }
    func testPublicationBarrierCrossYearLostReplyAndRestore() async throws {
        let server = DriveFixture()
        let drive = Drive(token: "fixture", client: "test", transport: server.respond)
        var d = PlannerDocument()
        d.journal = [JournalEntry(text: "first", day: "2025-12-31"), JournalEntry(text: "second", day: "2026-03-01")]
        let receipt = try await drive.publish(d, receipt: nil)
        let first = try await drive.restore()
        XCTAssertEqual(first, d)
        d.journal[0].day = "2026-01-01"
        server.rejectPDF = true
        await refuses { try await drive.publish(d, receipt: receipt) }
        let previous = try await drive.restore()
        XCTAssertEqual(previous, first)
        server.rejectPDF = false
        let next = try await drive.publish(d, receipt: receipt)
        let moved = try await drive.restore()
        XCTAssertEqual(moved, d)
        await refuses { try await drive.publish(first, receipt: receipt) }
        server.lostResponse = true
        d.journal.removeLast()
        await refuses { try await drive.publish(d, receipt: next) }
        let recovered = try await drive.restore()
        XCTAssertEqual(recovered, d)
        let adopted = try await drive.publish(d, receipt: next)
        XCTAssertNotEqual(adopted.version, next.version)
        await refuses { try await drive.publish(first, receipt: next) }
    }
}


extension CloudTests {
    func testVerifiedReleaseAndRehydrate() async throws {
        let server = DriveFixture()
        let drive = Drive(token:"fixture",client:"test",transport:server.respond)
        let date = CycleDay.date(60,41)
        var d = PlannerDocument()
        for age in [30,31,32,33] {
            let day = PlannerDates.shifted(date,.day,by:-age)
            d.journal.append(JournalEntry(date:day,text:String(repeating:"Synthetic ",count:150),day:PlannerDates.text(day,"yyyy-MM-dd")))
        }
        let receipt = try await drive.publish(d,receipt:nil)
        let restored = try await drive.restore(verifying:receipt)
        let keep = try d.releasingVerified(restored,today:date,verifiedBooks:["2026"],pending:true,editing:false)
        XCTAssertEqual(keep,d)
        let local = try d.releasingVerified(restored,today:date,verifiedBooks:["2026"],pending:false,editing:false)
        XCTAssertEqual(local.journal.map { $0.archivedDigest != nil },[false,false,true,true])
        XCTAssertThrowsError(try BackupArchive.make(local))
        await refuses { try await drive.publish(local,receipt:receipt) }
        server.offline = true
        await refuses { try await drive.materialize(local,receipt:receipt) }
        server.offline = false
        let page = try await drive.materialize(local,receipt:receipt,id:d.journal[2].id)
        XCTAssertEqual(page.journal[2],d.journal[2])
        XCTAssertTrue(page.hasRemotePages)
        var full = try await drive.materialize(page,receipt:receipt)
        XCTAssertEqual(full,d)
        full.journal[2].day = "2025-12-31"
        full.journal[2].text = "Changed"
        full.journal.removeLast()
        let second = try await drive.publish(full,receipt:receipt)
        let check = try await drive.restore(verifying:second)
        XCTAssertEqual(check.journal.count,3)
        XCTAssertTrue(check.journal.contains(full.journal[2]))
        XCTAssertFalse(check.journal.contains(d.journal[3]))
    }
}
