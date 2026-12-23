import XCTest
import PDFKit
@testable import Planner

final class LifeTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func jpeg(_ color: UIColor) throws -> Data {
        let rect = CGRect(x: 0, y: 0, width: 90, height: 60)
        return UIGraphicsImageRenderer(bounds: rect).jpegData(withCompressionQuality: 0.9) { _ in
            color.setFill(); UIRectFill(rect)
        }
    }

    @MainActor func testDinnerToBooksAndFreshRestore() async throws {
        let store = PlannerStore(folderStorage: false, disk: PlannerDisk(directory: folder))
        let goal = Goal(title: "陪伴家人", domain: .family, criteria: "每週一次")
        let mother = Contact(name: "家人", details: "喜愛閱讀", avatar: try jpeg(.orange))
        let dinner = PlannerTask(title: "週末晚餐", notes: "NOT_FOR_PRINT", goalID: goal.id,
                                 schedule: Schedule(Date()), contactIDs: [mother.id])
        XCTAssertTrue(store.commit { d in d.goals = [goal]; d.contacts = [mother]; d.tasks = [dinner] })
        store.toggleDone(dinner.id)
        let record = try XCTUnwrap(store.data.completions.first)
        XCTAssertEqual(record.contactIDs, [mother.id])
        var draft = store.journalEntry(adding: record)
        XCTAssertEqual(draft.text, dinner.title)
        let editor = Notebook(draft)
        editor.insert(try jpeg(.blue), at: NSRange(location: 2, length: 0), replacing: nil)
        draft = editor.content(draft)
        XCTAssertEqual(draft.paragraphs, ["週末", "晚餐"])
        XCTAssertTrue(store.saveJournal(draft, source: record.id))
        XCTAssertFalse(store.saveJournal(draft, source: record.id))
        XCTAssertEqual(store.data.journal.count, 1)
        let first = try XCTUnwrap(store.data.journal.first)
        let second = Notebook(first)
        second.insert(try jpeg(.green), at: NSRange(location: 0, length: 0), replacing: first.images?.first?.id)
        XCTAssertTrue(store.saveJournal(second.content(first)))
        XCTAssertNotEqual(first.images, store.data.journal[0].images)
        let edition = Edition(store.data)
        var files: [String: PlannerDocument] = [:]
        for (name, part) in edition.sources {
            let bytes = try Edition.pack(part)
            XCTAssertNil(bytes.range(of: Data("NOT_FOR_PRINT".utf8)))
            files[name] = try Edition.unpack(bytes)
        }
        let restored = try Edition.restore(files)
        XCTAssertEqual(restored.journal, store.data.journal)
        XCTAssertEqual(restored.contacts.first?.name, mother.name)
        XCTAssertNil(restored.contacts.first?.avatar)
        XCTAssertEqual(restored.completions.first?.text, "")
        XCTAssertTrue(restored.tasks.isEmpty)
        for book in [Book.contacts, .journal(String(first.calendarDay.prefix(4)))] {
            let bytes = try book.render(restored)
            let target = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let name = book == .contacts ? "SyntheticContacts.pdf" : "SyntheticJournal.pdf"
            try bytes.write(to: target.appendingPathComponent(name), options: .atomic)
            let pdf = try XCTUnwrap(PDFDocument(data: bytes))
            XCTAssertGreaterThan(pdf.pageCount, 0)
            XCTAssertFalse((pdf.string ?? "").contains("NOT_FOR_PRINT"))
        }
        let archive = try BackupArchive.make(store.data)
        let url = folder.appendingPathComponent("archive.zip")
        try archive.write(to: url)
        XCTAssertEqual(try BackupArchive.read(url).document, store.data)
        store.toggleDone(dinner.id)
        XCTAssertEqual(store.data.journal, restored.journal)
        XCTAssertFalse(store.data.completions[0].isVisible)
    }

    func testTwoWritersAndLegacyVersions() throws {
        for version in [2, 3, 4, 5] {
            let bytes = Data("{\"version\":\(version),\"tasks\":[]}".utf8)
            XCTAssertEqual(try PlannerDisk.decode(bytes).version, PlannerDocument.currentVersion)
        }
        let first = SQLiteVault(directory: folder), other = SQLiteVault(directory: folder)
        var original = PlannerDocument()
        original.contacts = [Contact(name: "同名"), Contact(name: "同名")]
        try first.save(original)
        XCTAssertEqual(try other.load(), original)
        var revised = original; revised.contacts.reverse()
        try first.save(revised)
        XCTAssertThrowsError(try other.save(original))
        XCTAssertEqual(try SQLiteVault(directory: folder).load(), revised)
    }

    @MainActor func testFrozenTargetAfterReorderAndRestart() async throws {
        let disk = PlannerDisk(directory: folder)
        let store = PlannerStore(folderStorage: false, disk: disk)
        let items = (0..<5).map { PlannerTask(title: "同名", schedule: Schedule(Date(timeIntervalSince1970: Double($0)*86400))) }
        XCTAssertTrue(store.commit { $0.tasks = items })
        let target = items[2].id
        XCTAssertTrue(store.deletionLabel(target, title: "同名").contains(target.uuidString.prefix(6)))
        XCTAssertTrue(store.commit { $0.tasks.reverse() })
        XCTAssertTrue(store.deleteTask(target))
        XCTAssertTrue(store.deleteTask(target))
        XCTAssertTrue(store.deleteTask(items[0].id))
        XCTAssertTrue(store.deleteTask(items[4].id))
        XCTAssertEqual(try disk.load(defaults: .standard).tasks.map(\.id), [items[3].id, items[1].id])
    }

    func testDayBoundaryAndPartialPhotoFailClosed() throws {
        let start = try XCTUnwrap(PlannerDates.date(forDay: "2026-12-31"))
        var entry = JournalEntry(date: start, text: "故事")
        entry.pinDate()
        for n in 30...32 { XCTAssertEqual(entry.age(on: PlannerDates.shifted(start, .day, by: n)), n) }
        func eligible(_ days: Int, _ photos: Bool) -> Bool {
            Edition.eligible(entry, today: PlannerDates.shifted(start, .day, by: days), restored: true,
                             currentSource: true, currentPDF: true, allPhotos: photos, pending: false, editing: false)
        }
        XCTAssertFalse(eligible(30, true)); XCTAssertFalse(eligible(31, true))
        XCTAssertFalse(eligible(32, false)); XCTAssertTrue(eligible(32, true))
        XCTAssertFalse(Edition.maintenanceEnabled)
        var doc = PlannerDocument()
        entry.images = [JournalImage(jpeg: Data())]
        doc.journal = [entry]
        XCTAssertThrowsError(try Edition.pack(doc))
        XCTAssertThrowsError(try Edition.restore([:]))
    }

    func testAnnualMixedBookAndLargeParagraph() throws {
        let first = try XCTUnwrap(PlannerDates.date(forDay: "2026-01-01"))
        let photo = try jpeg(.systemIndigo)
        var d = PlannerDocument()
        for i in 0..<365 {
            let day = PlannerDates.shifted(first, .day, by: i)
            var entry = JournalEntry(date: day, text: "Morning / 朝 / 早上\n\u{fffc}\n傍晚的散步。", images: [JournalImage(jpeg: photo)])
            if i % 13 == 0 {
                entry.text += "\u{fffc}\nNotes"
                entry.images?.append(JournalImage(jpeg: photo))
            }
            entry.pinDate()
            d.journal.append(entry)
        }
        d.journal.append(JournalEntry(date: first, text: String(repeating: "春夏秋冬 · 一年四季\n", count: 150)))
        let data = try Book.journal("2026").render(d)
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(pdf.pageCount, 60)
        XCTAssertNotNil(pdf.page(at: pdf.pageCount-1))
        let parts = Edition(d).sources
        XCTAssertEqual(parts.count, 13)
        let restored = try Edition.restore(parts.mapValues { try Edition.unpack(Edition.pack($0)) })
        XCTAssertEqual(Set(restored.journal.map(\.id)), Set(d.journal.map(\.id)))
        print("Annual sample: \(pdf.pageCount) pages, \(data.count) bytes, \(restored.journal.count) entries")
    }
}
