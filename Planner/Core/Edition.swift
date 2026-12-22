import Foundation

/// A cloud edition never carries the workspace or the task table.
struct Edition {
    let sources: [String: PlannerDocument]
    let books: [String: PlannerDocument]
    static let contacts = "Contacts.sqlite"
    static let maintenanceEnabled = false
    static func eligible(_ entry: JournalEntry, today: Date, restored: Bool, currentSource: Bool,
                         currentPDF: Bool, allPhotos: Bool, pending: Bool, editing: Bool) -> Bool {
        entry.age(on: today) > 31 && restored && currentSource && currentPDF && allPhotos && !pending && !editing
    }

    init(_ snapshot: PlannerDocument) {
        var people = PlannerDocument()
        people.tagCatalog = snapshot.tagCatalog
        people.contacts = snapshot.contacts.map { person in
            var p = person; p.avatar = nil; return p
        }
        people.interactions = snapshot.interactions
        people.completions = snapshot.completions.filter { $0.isVisible && !$0.contactIDs.isEmpty }.map { record in
            var r = record; r.text = ""; r.goalTitle = nil; r.domain = nil; r.journalExcerpt = nil
            r.hiddenFromJournal = true; return r
        }
        var parts = [Self.contacts: people], pdfs = ["Contacts.pdf": people]
        for entry in snapshot.journal {
            let day = entry.calendarDay
            parts["Journal-\(day.prefix(7)).sqlite", default: PlannerDocument()].journal.append(entry)
            pdfs["Journal-\(day.prefix(4)).pdf", default: PlannerDocument()].journal.append(entry)
        }
        sources = parts; books = pdfs
    }
    static func hash(_ document: PlannerDocument) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SQLiteVault.digest(try encoder.encode(document))
    }
    static func pack(_ document: PlannerDocument) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = SQLiteVault(directory: folder)
        try vault.save(document)
        let data = try Data(contentsOf: vault.file)
        guard try unpack(data) == document else { throw PlannerError.invalidBackup("快照讀回不一致。") }
        return data
    }
    static func unpack(_ data: Data) throws -> PlannerDocument {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = SQLiteVault(directory: folder)
        try FileManager.default.createDirectory(at: vault.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: vault.file, options: .completeFileProtection)
        guard let result = try vault.load() else { throw PlannerError.invalidBackup("原稿不存在。") }
        return result
    }
    static func restore(_ parts: [String: PlannerDocument]) throws -> PlannerDocument {
        guard var result = parts[contacts], result == Edition(result).sources[contacts] else {
            throw PlannerError.invalidBackup("人脈原稿缺失或格式錯誤。")
        }
        for name in parts.keys.sorted() where name != contacts {
            guard let part = parts[name], part == Edition(part).sources[name] else {
                throw PlannerError.invalidBackup("原稿不屬於指定月份。")
            }
            result.journal += part.journal
        }
        return try result.validated()
    }
}
