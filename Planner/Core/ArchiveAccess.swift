import Foundation

extension JournalEntry {
    func fingerprint() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SQLiteVault.digest(try encoder.encode(self))
    }
}

extension PlannerDocument {
    var hasRemotePages: Bool { journal.contains { $0.archivedDigest != nil } }
    func requireComplete() throws {
        guard !hasRemotePages else { throw PlannerError.invalidBackup("含雲端日記，請連線取回原稿後再繼續。") }
    }
    func releasingVerified(_ restored: PlannerDocument, today: Date, verifiedBooks: Set<String>,
                           pending: Bool, editing: Bool) throws -> Self {
        try requireComplete()
        var local = self
        let remote = Dictionary(uniqueKeysWithValues:try restored.validated().journal.map { ($0.id,$0) })
        for (i,entry) in journal.enumerated() {
            guard remote[entry.id] == entry, Edition.eligible(entry,today:today,restored:true,currentSource:true,
                currentPDF:verifiedBooks.contains(String(entry.calendarDay.prefix(4))),allPhotos:true,pending:pending,editing:editing) else { continue }
            local.journal[i].archivedDigest = try entry.fingerprint()
            local.journal[i].text = ""
            local.journal[i].images = nil
        }
        return try local.validated()
    }
}

extension Drive {
    func materialize(_ doc: PlannerDocument, receipt: DriveReceipt?, year: String? = nil, id: UUID? = nil) async throws -> PlannerDocument {
        var result = doc
        let pages = doc.journal.indices.filter { i in
            let e = doc.journal[i]
            return e.archivedDigest != nil && (id == nil || id == e.id) && (year == nil || e.calendarDay.prefix(4) == year!)
        }
        guard !pages.isEmpty else { return doc }
        guard let receipt else { throw Self.problem("讀取舊日記","請使用原先的 Google 帳號連線") }
        let groups = Dictionary(grouping:pages) { String(doc.journal[$0].calendarDay.prefix(7)) }
        for (month,indices) in groups {
            let part = try await readMonth(month, receipt:receipt)
            for i in indices {
                let stub = doc.journal[i]
                guard let original = part.journal.first(where: { $0.id == stub.id }),
                      original.archivedDigest == nil, try original.fingerprint() == stub.archivedDigest else {
                    throw Self.problem("讀取舊日記","版本或相片內容不一致")
                }
                result.journal[i] = original
            }
        }
        return try result.validated()
    }
}
