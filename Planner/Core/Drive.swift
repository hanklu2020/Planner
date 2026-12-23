import Foundation

struct DriveReceipt: Codable, Equatable {
    var root: String
    var owner: String
    var index: String
    var version: String
    var date: Date
    var client: String
}

struct DriveIndex: Codable {
    struct Item: Codable {
        let id: String
        let version: String
        let source: String
        let digest: String
        var layout: Int?
    }
    var format = 1
    var root: String
    var owner: String
    var journal: String
    var people: String
    var items: [String: Item] = [:]
    var timestamp = Date()
    func folder(_ name: String) -> String { name.hasPrefix("Journal-") ? journal : people }
    func validate() throws {
        guard format == 1, items[Edition.contacts] != nil, items["Contacts.pdf"] != nil,
              Set(items.values.map(\.id)).count == items.count else { throw Drive.problem("確認發布索引", "人脈原稿、PDF 或識別碼不完整") }
        let months = items.keys.filter { $0.hasSuffix(".sqlite") && $0 != Edition.contacts }
        let expected = Set(months.map { String($0.prefix(12)) + ".pdf" })
        guard months.allSatisfy({ $0.range(of: #"^Journal-[0-9]{4}-(0[1-9]|1[012])\.sqlite$"#, options: .regularExpression) != nil }),
              Set(items.keys) == expected.union(months).union([Edition.contacts, "Contacts.pdf"]) else { throw Drive.problem("確認發布索引", "日記月份或年度 PDF 清單不一致") }
    }
}

struct Drive {
    static let failure = PlannerError.invalidBackup("雲端版本、權限或資料不一致。已停止更新，保留本機修改。")
    static func problem(_ step: String, _ reason: String) -> PlannerError {
        .invalidBackup("\(step)：\(reason)。已停止更新，保留本機修改。")
    }
    private static let folderType = "application/vnd.google-apps.folder"
    private static let fields = "id,name,mimeType,parents,ownedByMe,shared,trashed,version,headRevisionId,appProperties"
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)
    private let transport: Transport
    let token: String
    let client: String
    init(token: String, client: String, transport: Transport? = nil) {
        let session = URLSession(configuration: .ephemeral)
        self.token = token; self.client = client
        self.transport = transport ?? { request in try await session.data(for: request) }
    }
    private struct File: Decodable {
        let id: String
        let name: String
        let version: String
        let mimeType: String
        let headRevisionId: String?
        let parents: [String]?
        let ownedByMe: Bool?
        let shared: Bool?
        let trashed: Bool?
        let appProperties: [String: String]?
        func check(_ name: String, parent: String?, version: String? = nil) throws {
            let step = "驗證 " + name
            guard self.name == name else { throw Drive.problem(step, "名稱不一致") }
            guard parent == nil || parents == parent.map({ [$0] }) else { throw Drive.problem(step, "父資料夾不一致或未回傳") }
            guard ownedByMe == true else { throw Drive.problem(step, "擁有者未確認") }
            guard shared == false else { throw Drive.problem(step, "已分享或分享狀態未回傳") }
            guard trashed == false else { throw Drive.problem(step, "已移至垃圾桶或狀態未回傳") }
            guard appProperties?["planner"] == "life-1" else { throw Drive.problem(step, "Planner 專屬標記不符") }
            guard version == nil || self.version == version else { throw Drive.problem(step, "雲端版本已變動") }
        }
    }
    private struct Listing: Decodable { let files: [File]; let nextPageToken: String? }
    private struct Account: Decodable {
        struct User: Decodable { let permissionId: String }
        let user: User
    }
    private func request(_ path: String, _ query: [String: String] = [:], method: String = "GET",
                         type: String = "application/json", data: Data? = nil, match: String? = nil,
                         upload: Bool = false, step: String = "Drive") async throws -> (Data, String?) {
        var url = URLComponents()
        url.scheme = "https"; url.host = "www.googleapis.com"
        url.path = (upload ? "/upload" : "") + "/drive/v3/" + path
        url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let endpoint = url.url else { throw Self.failure }
        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        req.httpMethod = method; req.httpBody = data
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.setValue(type, forHTTPHeaderField: "Content-Type")
        if let match { req.setValue(match, forHTTPHeaderField: "If-Match") }
        let bytes: Data
        let response: URLResponse
        do { (bytes, response) = try await transport(req) }
        catch { throw PlannerError.invalidBackup("\(step)：網路請求失敗。請重試。") }
        guard let http = response as? HTTPURLResponse else {
            throw PlannerError.invalidBackup("\(step)：未收到 HTTP 回應。")
        }
        guard (200...299).contains(http.statusCode) else {
            let hint = http.statusCode == 401 ? "請重新登入 Google。" : "已停止更新，保留本機修改。"
            throw PlannerError.invalidBackup("\(step)：HTTP \(http.statusCode)。\(hint)")
        }
        return (bytes, http.value(forHTTPHeaderField: "ETag"))
    }
    private func read<T: Decodable>(_ t: T.Type, _ path: String, _ query: [String: String], step: String) async throws -> T {
        let (bytes, _) = try await request(path, query, step: step)
        do { return try JSONDecoder().decode(t, from: bytes) }
        catch { throw Self.problem(step, "無法辨識 Google 回應格式") }
    }
    private func list(_ query: String, step: String) async throws -> [File] {
        let result = try await read(Listing.self, "files", ["q": query,
            "fields": "nextPageToken,files(\(Self.fields))", "spaces": "drive"], step: step)
        guard result.nextPageToken == nil else { throw Self.problem(step, "搜尋結果尚有下一頁") }
        return result.files
    }
    private static let plannerQuery = "trashed=false and name='Planner' and appProperties has { key='planner' and value='life-1' }"
    private func location() async throws -> (String, File?) {
        let owner = try await read(Account.self, "about", ["fields": "user(permissionId)"], step: "確認 Google 帳號")
        // drive.file may not grant access to the My Drive root resource itself.
        // Discover app-owned folders first; a moved folder must not look like an empty Drive.
        let folders = try await list(Self.plannerQuery, step: "尋找 Planner 資料夾")
        guard folders.count <= 1 else { throw Self.problem("尋找 Planner", "有多個同名專屬資料夾") }
        if let root = folders.first { try await checkRoot(root.id) }
        return (owner.user.permissionId, folders.first)
    }
    private func checkRoot(_ id: String) async throws {
        let (file, _) = try await checked(id, "Planner", nil)
        guard file.mimeType == Self.folderType else { throw Self.problem("確認 Planner", "項目不是資料夾") }
        // The root alias is used only as a list filter, not read as a file.
        let roots = try await list(Self.plannerQuery + " and 'root' in parents", step: "確認 Planner 位於我的雲端硬碟")
        guard roots.count == 1, roots.first?.id == id else { throw Self.problem("確認 Planner 位置", "未確認唯一的我的雲端硬碟資料夾") }
    }
    private func children(_ name: String, parent: String) async throws -> [File] {
        let files = try await list("'\(parent)' in parents and trashed=false and name='\(name)'", step: "尋找 \(name)")
        guard files.count <= 1 else { throw Self.problem("尋找 " + name, "有多個同名項目") }
        return files
    }
    private func ensureFolder(_ name: String, parent: String) async throws -> File {
        if let item = try await children(name, parent: parent).first {
            let (file, _) = try await checked(item.id, name, parent)
            guard file.mimeType == Self.folderType else { throw Self.problem("確認 " + name, "項目不是資料夾") }
            return file
        }
        return try await create(name, parent: parent)
    }
    private func checked(_ id: String, _ name: String, _ parent: String?, version: String? = nil) async throws -> (File, String?) {
        guard id.range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil else { throw Self.problem("檢查 " + name, "檔案識別碼格式不符") }
        let (bytes, tag) = try await request("files/" + id, ["fields": Self.fields], step: "檢查 \(name) 的位置與版本")
        let file: File
        do { file = try JSONDecoder().decode(File.self, from: bytes) }
        catch { throw Self.problem("檢查 " + name, "Google 檔案資訊格式不符") }
        try file.check(name, parent: parent, version: version)
        guard file.id == id else { throw Self.problem("檢查 " + name, "檔案識別碼不符") }
        return (file, tag)
    }
    private func create(_ name: String, parent: String? = nil, bytes: Data? = nil) async throws -> File {
        let type = bytes == nil ? Self.folderType : (name.hasSuffix(".pdf") ? "application/pdf" : "application/octet-stream")
        var metadata: [String: Any] = ["name": name, "mimeType": type, "appProperties": ["planner": "life-1"]]
        if let parent { metadata["parents"] = [parent] }
        let meta = try JSONSerialization.data(withJSONObject: metadata)
        var query = ["fields": Self.fields]
        var body = meta, content = "application/json"
        if let bytes {
            let boundary = UUID().uuidString
            query["uploadType"] = "multipart"
            content = "multipart/related; boundary=" + boundary
            body = Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
            body.append(meta)
            body.append(Data("\r\n--\(boundary)\r\nContent-Type: \(type)\r\n\r\n".utf8))
            body.append(bytes); body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        }
        let (raw, _) = try await request("files", query, method: "POST", type: content, data: body, upload: bytes != nil, step: "建立 \(name)")
        let file: File
        do { file = try JSONDecoder().decode(File.self, from: raw) }
        catch { throw Self.problem("建立 " + name, "Google 檔案資訊格式不符") }
        try file.check(name, parent: parent)
        return file
    }
    /// A create response is not a stable revision: Drive's version can advance
    /// for server-side changes. Confirm identity and permissions on both sides
    /// of a media read, and use the stable version with verified bytes.
    private func stableRead(_ id: String, name: String, parent: String) async throws -> (Data, File) {
        for attempt in 0..<3 {
            let (before, _) = try await checked(id, name, parent)
            let (bytes, _) = try await request("files/" + id, ["alt": "media"], step: "讀回 " + name)
            let (after, _) = try await checked(id, name, parent)
            // A binary content revision remains stable even if reading the file
            // itself changes ancillary Drive metadata.
            if before.version == after.version ||
                (before.headRevisionId != nil && before.headRevisionId == after.headRevisionId) {
                return (bytes, after)
            }
            if attempt < 2 { try await Task.sleep(for: .milliseconds(250 * (attempt + 1))) }
        }
        throw Self.problem("讀回 " + name, "雲端版本持續變動，請稍後重試")
    }
    private func verifiedUpload(_ file: File, name: String, parent: String, expected: Data) async throws -> File {
        let (bytes, confirmed) = try await stableRead(file.id, name: name, parent: parent)
        guard bytes == expected else { throw Self.problem("讀回 " + name, "上傳與下載的內容不一致") }
        return confirmed
    }
    private func verifiedItem(_ item: DriveIndex.Item, name: String, parent: String) async throws -> (Data, File) {
        let (bytes, confirmed) = try await stableRead(item.id, name: name, parent: parent)
        guard SQLiteVault.digest(bytes) == item.digest else {
            throw Self.problem("讀回 " + name, "內容摘要與已發布版本不符")
        }
        return (bytes, confirmed)
    }
    /// An interrupted first publication may already have uploaded identical
    /// source files. Reuse only verified app-owned bytes that decode to this
    /// exact local source. Never delete or overwrite an unpublished file.
    private func recoverSource(_ name: String, parent: String, document: PlannerDocument, hash: String) async throws -> DriveIndex.Item? {
        let candidates = try await list("'\(parent)' in parents and trashed=false and name='\(name)' and appProperties has { key='planner' and value='life-1' }",
                                        step: "尋找待發布 " + name)
        for candidate in candidates.prefix(5) {
            let (bytes, confirmed) = try await stableRead(candidate.id, name: name, parent: parent)
            guard let part = try? Edition.unpack(bytes), part == document,
                  try Edition.hash(part) == hash else { continue }
            return DriveIndex.Item(id: confirmed.id, version: confirmed.version, source: hash, digest: SQLiteVault.digest(bytes))
        }
        return nil
    }
    // Published indexes remain strictly version-checked when used as a write barrier.
    private func readIndex(_ root: String, owner: String) async throws -> (DriveIndex, File) {
        guard let entry = try await children("Planner.json", parent: root).first else { throw Self.problem("讀回 Planner.json", "尚無完整發布的索引") }
        let (data, file) = try await stableRead(entry.id, name: "Planner.json", parent: root)
        let index: DriveIndex
        do { index = try JSONDecoder().decode(DriveIndex.self, from: data) }
        catch { throw Self.problem("讀回 Planner.json", "索引內容格式不符") }
        try index.validate()
        guard index.owner == owner, index.root == root else { throw Self.problem("讀回 Planner.json", "帳號或資料夾不一致") }
        _ = try await checked(index.journal, "Journal", root)
        _ = try await checked(index.people, "Contacts", root)
        return (index, file)
    }
    func readMonth(_ month: String, receipt: DriveReceipt) async throws -> PlannerDocument {
        let (owner, root) = try await location()
        guard receipt.owner == owner, receipt.client == client, root?.id == receipt.root else { throw Self.failure }
        let (index,file) = try await readIndex(receipt.root,owner:owner)
        let name = "Journal-" + month + ".sqlite"
        guard file.id == receipt.index, file.version == receipt.version, let item = index.items[name] else { throw Self.failure }
        let (bytes,_) = try await verifiedItem(item,name:name,parent:index.journal)
        let doc = try Edition.unpack(bytes)
        try doc.requireComplete()
        guard try Edition.hash(doc) == item.source, Edition(doc).sources[name] == doc else { throw Self.failure }
        _ = try await checked(file.id,"Planner.json",receipt.root,version:receipt.version)
        return doc
    }
    func restore(verifying receipt: DriveReceipt? = nil) async throws -> PlannerDocument {
        let (owner, location) = try await location()
        guard let root = location else { throw Self.problem("還原", "找不到 Planner 資料夾") }
        let (index, file) = try await readIndex(root.id, owner: owner)
        if let receipt {
            guard receipt.owner == owner, receipt.client == client, receipt.root == root.id,
                  receipt.index == file.id, receipt.version == file.version else { throw Self.failure }
        }
        var parts: [String: PlannerDocument] = [:]
        for (name, item) in index.items where name.hasSuffix(".sqlite") {
            let (data, _) = try await verifiedItem(item, name: name, parent: index.folder(name))
            let part = try Edition.unpack(data)
            guard try Edition.hash(part) == item.source else { throw Self.problem("還原 " + name, "解包後原稿摘要不符") }
            parts[name] = part
        }
        let restored = try Edition.restore(parts)
        try restored.requireComplete()
        if receipt != nil {
            for (name,item) in index.items where name.hasSuffix(".pdf") {
                let (pdf,_) = try await verifiedItem(item,name:name,parent:index.folder(name))
                guard pdf.starts(with:Data("%PDF-".utf8)), let book = Edition(restored).books[name],
                      try Edition.hash(book) == item.source else { throw Self.failure }
            }
        }
        try await checkRoot(root.id)
        _ = try await checked(file.id, "Planner.json", root.id, version: file.version)
        return restored
    }
    func publish(_ doc: PlannerDocument, receipt: DriveReceipt?) async throws -> DriveReceipt {
        try doc.requireComplete()
        let (owner, existing) = try await location()
        var index: DriveIndex
        if let receipt {
            guard receipt.owner == owner, receipt.client == client, existing?.id == receipt.root else { throw Self.problem("核對本機同步紀錄", "帳號、授權用戶端或資料夾不一致") }
            let (loaded, current) = try await readIndex(receipt.root, owner: owner)
            guard current.id == receipt.index else { throw Self.problem("核對 Planner.json", "索引識別碼已變更") }
            if current.version != receipt.version {
                // A lost acknowledgement can only be adopted if every source is identical.
                let local = Edition(doc).sources
                let stored = loaded.items.filter { $0.key.hasSuffix(".sqlite") }
                guard Set(local.keys) == Set(stored.keys) else { throw Self.problem("核對既有雲端原稿", "來源清單不一致，請先還原檢查") }
                for (key, value) in local {
                    guard try Edition.hash(value) == stored[key]?.source else { throw Self.problem("核對 " + key, "雲端原稿與本機不一致") }
                }
                for (name, item) in loaded.items {
                    _ = try await verifiedItem(item, name: name, parent: loaded.folder(name))
                }
                return DriveReceipt(root: loaded.root, owner: owner, index: current.id, version: current.version,
                                    date: loaded.timestamp, client: client)
            }
            index = loaded
        } else {
            let root: File
            if let existing { root = existing } else { root = try await create("Planner") }
            try await checkRoot(root.id)
            if !(try await children("Planner.json", parent: root.id)).isEmpty {
                // A first publication may have succeeded before its receipt was saved.
                // Adopt only an exact, fully verified publication; never overwrite it.
                let (loaded, current) = try await readIndex(root.id, owner: owner)
                let local = Edition(doc).sources
                let stored = loaded.items.filter { $0.key.hasSuffix(".sqlite") }
                guard Set(local.keys) == Set(stored.keys) else { throw Self.problem("核對既有雲端原稿", "來源清單不一致，請先還原檢查") }
                for (name, part) in local {
                    guard try Edition.hash(part) == stored[name]?.source else { throw Self.problem("核對 " + name, "雲端原稿與本機不一致") }
                }
                for (name, item) in loaded.items {
                    _ = try await verifiedItem(item, name: name, parent: loaded.folder(name))
                }
                try await checkRoot(root.id)
                _ = try await checked(current.id, "Planner.json", root.id, version: current.version)
                return DriveReceipt(root: root.id, owner: owner, index: current.id, version: current.version,
                                    date: loaded.timestamp, client: client)
            }
            // Unpublished folders can be resumed without changing or deleting any previous files.
            let journal = try await ensureFolder("Journal", parent: root.id)
            let people = try await ensureFolder("Contacts", parent: root.id)
            index = DriveIndex(root: root.id, owner: owner, journal: journal.id, people: people.id)
        }
        let edition = Edition(doc)
        let previous = index.items
        var next: [String: DriveIndex.Item] = [:]
        let parts = edition.sources.keys.sorted() + edition.books.keys.sorted()
        for name in parts {
            guard let document = edition.sources[name] ?? edition.books[name] else { throw Self.failure }
            let hash = try Edition.hash(document)
            let parent = index.folder(name)
            let layout: Int? = name.hasPrefix("Journal-") && name.hasSuffix(".pdf") ? 2 : nil
            if let prior = previous[name], prior.source == hash, prior.layout == layout {
                let (current, _) = try await checked(prior.id, name, parent)
                if current.version != prior.version {
                    _ = try await verifiedItem(prior, name: name, parent: parent)
                }
                next[name] = prior; continue
            }
            try await checkRoot(index.root)
            _ = try await checked(parent, parent == index.people ? "Contacts" : "Journal", index.root)
            if name.hasSuffix(".sqlite"),
               let recovered = try await recoverSource(name, parent: parent, document: document, hash: hash) {
                next[name] = recovered; continue
            }
            let bytes: Data
            if name.hasSuffix(".sqlite") {
                do { bytes = try Edition.pack(document) }
                catch { throw Self.problem("產生 " + name, "SQLite 原稿無法完整讀回") }
            }
            else {
                let book: Book = name == "Contacts.pdf" ? .contacts : .journal(String(name.dropFirst(8).prefix(4)))
                do { bytes = try book.render(document) }
                catch { throw Self.problem("產生 " + name, "PDF 排版或內容檢查失敗") }
            }
            try await checkRoot(index.root)
            _ = try await checked(parent, parent == index.people ? "Contacts" : "Journal", index.root)
            let uploaded = try await create(name, parent: parent, bytes: bytes)
            let verified = try await verifiedUpload(uploaded, name: name, parent: parent, expected: bytes)
            next[name] = DriveIndex.Item(id: uploaded.id, version: verified.version, source: hash, digest: SQLiteVault.digest(bytes), layout: layout)
        }
        if let receipt, next.count == previous.count, next.allSatisfy({ previous[$0.key]?.id == $0.value.id }) {
            return receipt
        }
        index.items = next; index.timestamp = Date()
        try index.validate()
        try await checkRoot(index.root)
        for (name, item) in previous {
            let (current, _) = try await checked(item.id, name, index.folder(name))
            if current.version != item.version {
                _ = try await verifiedItem(item, name: name, parent: index.folder(name))
            }
        }
        let bytes = try JSONEncoder().encode(index)
        let file: File
        if let receipt {
            let (_, tag) = try await checked(receipt.index, "Planner.json", index.root, version: receipt.version)
            guard let tag, !tag.isEmpty else { throw Self.problem("更新 Planner.json", "Google 未回傳 ETag，無法安全覆寫索引") }
            let (response, _) = try await request("files/" + receipt.index, ["uploadType": "media", "fields": Self.fields],
                                                   method: "PATCH", data: bytes, match: tag, upload: true, step: "更新 Planner.json 版本")
            file = try JSONDecoder().decode(File.self, from: response)
        } else {
            guard try await children("Planner.json", parent: index.root).isEmpty else { throw Self.problem("發布 Planner.json", "同步期間已有其他索引，請重試") }
            file = try await create("Planner.json", parent: index.root, bytes: bytes)
        }
        let confirmed = try await verifiedUpload(file, name: "Planner.json", parent: index.root, expected: bytes)
        return DriveReceipt(root: index.root, owner: owner, index: file.id, version: confirmed.version, date: index.timestamp, client: client)
    }
}

