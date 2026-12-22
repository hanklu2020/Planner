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
              Set(items.values.map(\.id)).count == items.count else { throw Drive.failure }
        let months = items.keys.filter { $0.hasSuffix(".sqlite") && $0 != Edition.contacts }
        let expected = Set(months.map { String($0.prefix(12)) + ".pdf" })
        guard months.allSatisfy({ $0.range(of: #"^Journal-[0-9]{4}-(0[1-9]|1[012])\.sqlite$"#, options: .regularExpression) != nil }),
              Set(items.keys) == expected.union(months).union([Edition.contacts, "Contacts.pdf"]) else { throw Drive.failure }
    }
}

struct Drive {
    static let failure = PlannerError.invalidBackup("雲端版本、權限或資料不一致。已停止更新，保留本機修改。")
    private static let folderType = "application/vnd.google-apps.folder"
    private static let fields = "id,name,mimeType,parents,ownedByMe,shared,trashed,version,appProperties"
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
        let parents: [String]?
        let ownedByMe: Bool?
        let shared: Bool?
        let trashed: Bool?
        let appProperties: [String: String]?
        func check(_ name: String, parent: String, version: String? = nil) throws {
            guard self.name == name, parents == [parent], ownedByMe == true, shared == false, trashed == false,
                  appProperties?["planner"] == "life-1", version == nil || self.version == version else { throw Drive.failure }
        }
    }
    private struct Listing: Decodable { let files: [File]; let nextPageToken: String? }
    private struct Home: Decodable { let id: String }
    private struct Account: Decodable {
        struct User: Decodable { let permissionId: String }
        let user: User
    }
    private func request(_ path: String, _ query: [String: String] = [:], method: String = "GET",
                         type: String = "application/json", data: Data? = nil, match: String? = nil,
                         upload: Bool = false) async throws -> (Data, String?) {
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
        let (bytes, response) = try await transport(req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            if (response as? HTTPURLResponse)?.statusCode == 401 { throw PlannerError.invalidBackup("請重新登入 Google。") }
            throw Self.failure
        }
        return (bytes, http.value(forHTTPHeaderField: "ETag"))
    }
    private func read<T: Decodable>(_ t: T.Type, _ path: String, _ query: [String: String]) async throws -> T {
        let (bytes, _) = try await request(path, query)
        return try JSONDecoder().decode(t, from: bytes)
    }
    private func location() async throws -> (String, String, File?) {
        let home = try await read(Home.self, "files/root", ["fields": "id"])
        let owner = try await read(Account.self, "about", ["fields": "user(permissionId)"])
        let list = try await read(Listing.self, "files", ["q": "trashed=false and name='Planner' and appProperties has { key='planner' and value='life-1' }",
            "fields": "nextPageToken,files(\(Self.fields))", "spaces": "drive"])
        guard list.files.count <= 1, list.nextPageToken == nil else { throw Self.failure }
        if let root = list.files.first {
            try root.check("Planner", parent: home.id)
            guard root.mimeType == Self.folderType else { throw Self.failure }
        }
        return (home.id, owner.user.permissionId, list.files.first)
    }
    private func checked(_ id: String, _ name: String, _ parent: String, version: String? = nil) async throws -> (File, String?) {
        guard id.range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil else { throw Self.failure }
        let (bytes, tag) = try await request("files/" + id, ["fields": Self.fields])
        let file = try JSONDecoder().decode(File.self, from: bytes)
        try file.check(name, parent: parent, version: version)
        guard file.id == id else { throw Self.failure }
        return (file, tag)
    }
    private func create(_ name: String, parent: String, bytes: Data? = nil) async throws -> File {
        let type = bytes == nil ? Self.folderType : (name.hasSuffix(".pdf") ? "application/pdf" : "application/octet-stream")
        let meta = try JSONSerialization.data(withJSONObject: ["name": name, "parents": [parent],
            "mimeType": type, "appProperties": ["planner": "life-1"]] as [String: Any])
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
        let (raw, _) = try await request("files", query, method: "POST", type: content, data: body, upload: bytes != nil)
        let file = try JSONDecoder().decode(File.self, from: raw)
        try file.check(name, parent: parent)
        return file
    }
    private func fetch(_ id: String, name: String, parent: String, version: String) async throws -> Data {
        _ = try await checked(id, name, parent, version: version)
        let (bytes, _) = try await request("files/" + id, ["alt": "media"])
        _ = try await checked(id, name, parent, version: version)
        return bytes
    }
    private func readIndex(_ root: String, owner: String) async throws -> (DriveIndex, File) {
        let listing = try await read(Listing.self, "files", ["q": "'\(root)' in parents and trashed=false and name='Planner.json'",
            "fields": "nextPageToken,files(\(Self.fields))"])
        guard listing.files.count == 1, let file = listing.files.first, listing.nextPageToken == nil else { throw Self.failure }
        let data = try await fetch(file.id, name: file.name, parent: root, version: file.version)
        let index = try JSONDecoder().decode(DriveIndex.self, from: data)
        try index.validate()
        guard index.owner == owner, index.root == root else { throw Self.failure }
        _ = try await checked(index.journal, "Journal", root)
        _ = try await checked(index.people, "Contacts", root)
        return (index, file)
    }
    func restore() async throws -> PlannerDocument {
        let (home, owner, location) = try await location()
        guard let root = location else { throw Self.failure }
        let (index, file) = try await readIndex(root.id, owner: owner)
        var parts: [String: PlannerDocument] = [:]
        for (name, item) in index.items where name.hasSuffix(".sqlite") {
            let data = try await fetch(item.id, name: name, parent: index.folder(name), version: item.version)
            guard SQLiteVault.digest(data) == item.digest else { throw Self.failure }
            let part = try Edition.unpack(data)
            guard try Edition.hash(part) == item.source else { throw Self.failure }
            parts[name] = part
        }
        _ = try await checked(root.id, "Planner", home)
        _ = try await checked(file.id, "Planner.json", root.id, version: file.version)
        return try Edition.restore(parts)
    }
    func publish(_ doc: PlannerDocument, receipt: DriveReceipt?) async throws -> DriveReceipt {
        let (home, owner, existing) = try await location()
        var index: DriveIndex
        if let receipt {
            guard receipt.owner == owner, receipt.client == client, existing?.id == receipt.root else { throw Self.failure }
            let (loaded, current) = try await readIndex(receipt.root, owner: owner)
            guard current.id == receipt.index else { throw Self.failure }
            if current.version != receipt.version {
                // A lost acknowledgement can only be adopted if every source is identical.
                let local = Edition(doc).sources
                let stored = loaded.items.filter { $0.key.hasSuffix(".sqlite") }
                guard Set(local.keys) == Set(stored.keys) else { throw Self.failure }
                for (key, value) in local {
                    guard try Edition.hash(value) == stored[key]?.source else { throw Self.failure }
                }
                for (name, item) in loaded.items {
                    _ = try await checked(item.id, name, loaded.folder(name), version: item.version)
                }
                return DriveReceipt(root: loaded.root, owner: owner, index: current.id, version: current.version,
                                    date: loaded.timestamp, client: client)
            }
            index = loaded
        } else {
            guard existing == nil else { throw PlannerError.invalidBackup("已有雲端原稿，請先還原檢查。禁止用新工作區覆寫。") }
            let root = try await create("Planner", parent: home)
            let journal = try await create("Journal", parent: root.id)
            let people = try await create("Contacts", parent: root.id)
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
            if let prior = previous[name], prior.source == hash {
                _ = try await checked(prior.id, name, parent, version: prior.version)
                next[name] = prior; continue
            }
            let bytes: Data
            if name.hasSuffix(".sqlite") { bytes = try Edition.pack(document) }
            else {
                let book: Book = name == "Contacts.pdf" ? .contacts : .journal(String(name.dropFirst(8).prefix(4)))
                bytes = try book.render(document)
            }
            _ = try await checked(index.root, "Planner", home)
            _ = try await checked(parent, parent == index.people ? "Contacts" : "Journal", index.root)
            let uploaded = try await create(name, parent: parent, bytes: bytes)
            let verified = try await fetch(uploaded.id, name: name, parent: parent, version: uploaded.version)
            guard verified == bytes else { throw Self.failure }
            next[name] = DriveIndex.Item(id: uploaded.id, version: uploaded.version, source: hash, digest: SQLiteVault.digest(bytes))
        }
        if let receipt, next.count == previous.count, next.allSatisfy({ previous[$0.key]?.id == $0.value.id }) {
            return receipt
        }
        index.items = next; index.timestamp = Date()
        try index.validate()
        _ = try await checked(index.root, "Planner", home)
        for (name, item) in previous {
            _ = try await checked(item.id, name, index.folder(name), version: item.version)
        }
        let bytes = try JSONEncoder().encode(index)
        let file: File
        if let receipt {
            let (_, tag) = try await checked(receipt.index, "Planner.json", index.root, version: receipt.version)
            guard let tag, !tag.isEmpty else { throw Self.failure }
            let (response, _) = try await request("files/" + receipt.index, ["uploadType": "media", "fields": Self.fields],
                                                   method: "PATCH", data: bytes, match: tag, upload: true)
            file = try JSONDecoder().decode(File.self, from: response)
        } else { file = try await create("Planner.json", parent: index.root, bytes: bytes) }
        let confirmed = try await fetch(file.id, name: "Planner.json", parent: index.root, version: file.version)
        guard confirmed == bytes else { throw Self.failure }
        return DriveReceipt(root: index.root, owner: owner, index: file.id, version: file.version, date: index.timestamp, client: client)
    }
}
