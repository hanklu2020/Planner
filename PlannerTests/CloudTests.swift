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
    func respond(_ req: URLRequest) async throws -> (Data, URLResponse) {
        if offline { throw URLError(.notConnectedToInternet) }
        let url = try XCTUnwrap(req.url)
        let path = url.lastPathComponent
        func reply(_ object: Any, _ code: Int = 200) throws -> (Data, URLResponse) {
            let bytes = try (object as? Data) ?? JSONSerialization.data(withJSONObject: object)
            return (bytes, HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["ETag": "\"tag\""])!)
        }
        if denied { return try reply([:], 401) }
        if path == "root" { return try reply(["id": "home"]) }
        if path == "about" { return try reply(["user": ["permissionId": owner]]) }
        if req.httpMethod == "PATCH" {
            XCTAssertEqual(req.value(forHTTPHeaderField: "If-Match"), "\"tag\"")
            records[path]?["version"] = UUID().uuidString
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
            row["id"] = id; row["version"] = "1"; row["trashed"] = false; row["ownedByMe"] = true; row["shared"] = false
            records[id] = row
            return try reply(row)
        }
        if path == "files" {
            let name = url.absoluteString.contains("Planner.json") ? "Planner.json" : "Planner"
            return try reply(["files": records.values.filter { $0["name"] as? String == name }])
        }
        if url.query?.contains("alt=media") == true { return try reply(try XCTUnwrap(bodies[path])) }
        return try reply(try XCTUnwrap(records[path]))
    }
}

final class CloudTests: XCTestCase {
    private func refuses<T>(_ operation: () async throws -> T) async {
        do { _ = try await operation(); XCTFail("Unsafe update was accepted") } catch {}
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
