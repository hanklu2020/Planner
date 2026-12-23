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

    func testPrintableExamples() throws {
        // Draw the visual fixture from scratch. No photo library or user storage.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        let art = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 640), format: format)
            .jpegData(withCompressionQuality: 0.94) { ctx in
                let c = ctx.cgContext
                func color(_ rgb: Int) -> CGColor {
                    UIColor(red: CGFloat(rgb >> 16)/255, green: CGFloat(rgb >> 8 & 255)/255,
                            blue: CGFloat(rgb & 255)/255, alpha: 1).cgColor
                }
                func band(_ rgb: Int, _ y: CGFloat, _ h: CGFloat) {
                    c.setFillColor(color(rgb)); c.fill(CGRect(x: 0, y: y, width: 1200, height: h))
                }
                let colors = [color(0x92BCBE), color(0xFFE2B0), color(0xF0A875)] as CFArray
                if let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) {
                    c.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 400), options: [])
                }
                c.setFillColor(color(0xFFF9D6)); c.fillEllipse(in: CGRect(x: 746,y: 161,width: 144,height: 144))
                func hill(_ tone: Int, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ end: CGFloat) {
                    c.beginPath(); c.move(to: CGPoint(x: 0, y: y))
                    c.addCurve(to: CGPoint(x: 1200, y: end), control1: CGPoint(x: 413, y: a), control2: CGPoint(x: 753, y: b))
                    c.addLine(to: CGPoint(x: 1200,y: 650)); c.addLine(to: CGPoint(x: 0,y: 650))
                    c.setFillColor(color(tone)); c.fillPath()
                }
                hill(0xAC9691, 319, 98, 432, 280)
                hill(0x547D80, 261, 446, 212, 355)
                band(0x89AFAB, 370, 270)
                for i in 0..<36 {
                    let dx = CGFloat(i * 37 % 87)
                    c.setFillColor(color(0xFFE4A8))
                    c.fill(CGRect(x: 772 + dx/2, y: 373 + CGFloat(i)*6, width: 114 - dx, height: 3))
                }
                hill(0x306063, 300, 290, 670, 521)
                hill(0x163F43, 407, 601, 660, 423)
                for i in 0..<18 {
                    let x = CGFloat(i * 23)
                    let y = CGFloat(135 + (i * 47 % 107) + i*14)
                    c.setFillColor(color(0x163F43)); c.fill(CGRect(x: x-3,y: y,width: 6,height: 330))
                    for layer in 0..<4 {
                        let top = y + CGFloat(layer*31)
                        let w = CGFloat(22 + layer*6)
                        c.move(to: CGPoint(x: x, y: top))
                        c.addLine(to: CGPoint(x: x-w, y: top+90))
                        c.addLine(to: CGPoint(x: x+w, y: top+90)); c.fillPath()
                    }
                }
            }
        let date = try XCTUnwrap(PlannerDates.date(forDay: "2026-12-19"))
        var doc = PlannerDocument()
        doc.journal = [JournalEntry(date: date, text: "週末晚餐  ·  家庭\n\n飯後陪媽媽散步。她走到湖邊停下來，說今天的天空很像外婆家門口的那條河。\u{fffc}回家的路上，她教我把那道菜的火候記下來。原來以前總是煮過頭，只因我太急著掀鍋蓋。\n\n下次換我做給她吃。", images: [JournalImage(jpeg: art)])]
        let tag = ContactTag(categoryID: "family", name: "家人")
        doc.tagCatalog = ContactTagCatalog(tags: [tag])
        doc.contacts = [Contact(name: "媽媽", details: "喜歡收集食譜，週末傍晚方便通話。", tagIDs: [tag.id], birthday: ContactBirthday(month: 5, day: 8)),
                        Contact(name: "林晨", details: "讀書會的朋友，下次交換短篇小說。", birthday: ContactBirthday(month: 3, day: 12)),
                        Contact(name: "林晨", details: "曾一起籌備交流會。", archived: true)]
        for (i, line) in ["一起散步，約好下次由我準備晚餐。","選定下一期的書單。","寄來上次活動的合照。"].enumerated() {
            doc.interactions.append(Interaction(contactID: doc.contacts[i].id, date: PlannerDates.shifted(date, .day, by: -i*29), text: line))
        }
        let target = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for book in [Book.contacts, .journal("2026")] {
            let data = try book.render(doc)
            let name = book == .contacts ? "SyntheticContacts.pdf" : "SyntheticJournal.pdf"
            try data.write(to: target.appendingPathComponent(name), options: .atomic)
            XCTAssertEqual(PDFDocument(data: data)?.pageCount, 1)
        }
    }
}
