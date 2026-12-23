import SwiftUI

@MainActor
final class CloudSync: ObservableObject {
    @Published var busy = false
    @Published var message = ""
    @Published private(set) var receipt: DriveReceipt?
    @Published var pending = false
    @Published var automatic = false
    private var job: Task<Void, Never>?
    private var binding: URL?
    private var generation = 0
    private var login: DriveLogin { .shared }

    func attach(_ store: PlannerStore) {
        generation += 1; job?.cancel()
        binding = store.directory?.appendingPathComponent(".planner/drive.json")
        receipt = nil; automatic = false; pending = false; message = ""
        if let binding, let bytes = try? Data(contentsOf: binding),
           let saved = try? JSONDecoder().decode(DriveReceipt.self, from: bytes) {
            receipt = saved
            automatic = UserDefaults.standard.bool(forKey: "auto." + saved.index)
            schedule(store)
        }
    }
    func schedule(_ store: PlannerStore) {
        guard let receipt, !busy else { return }
        pending = true
        job?.cancel()
        guard automatic else { return }
        job = Task { [weak store] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, let store, !busy else { return }
            await sync(store, client: receipt.client, action: .send)
        }
    }
    enum Action { case login, send, restore }
    func sync(_ store: PlannerStore, client: String, action: Action) async {
        guard !busy, let binding, !store.loading, !store.recoveryRequired else { return }
        let stamp = generation
        busy = true; message = ""
        defer { busy = false }
        do {
            if let receipt, receipt.client != client { throw Drive.problem("核對本機設定", "OAuth 用戶端與已發布紀錄不同") }
            let token = try await login.token(client, interactive: action == .login)
            guard generation == stamp else { return }
            let drive = Drive(token: token, client: client)
            switch action {
            case .login: message = "已登入，尚未傳送內容。"
            case .send:
                await store.flush()
                guard generation == stamp, !store.saveFailed else { throw Drive.problem("儲存本機資料", "工作區切換或尚未成功儲存") }
                let snapshot = store.data
                pending = true
                let result = try await drive.publish(snapshot, receipt: receipt)
                try JSONEncoder().encode(result).write(to: binding, options: [.atomic, .completeFileProtection])
                guard generation == stamp else { return }
                receipt = result
                pending = store.data != snapshot
                if pending { Task { self.schedule(store) } }
                message = pending ? "新修改仍待上傳。" : "已驗證原稿與 PDF。"
            case .restore:
                let restored = try await drive.restore()
                guard generation == stamp else { return }
                if await store.restoreArchive(PreparedBackup(createdAt: Date(), document: restored)) {
                    message = "已還原至新工作區。目標、計畫及大頭照請從完整備份取回。"
                }
            }
        } catch {
            if generation == stamp { message = error.localizedDescription }
        }
    }
    func setAutomatic(_ enabled: Bool, store: PlannerStore) {
        guard let receipt else { return }
        UserDefaults.standard.set(enabled, forKey: "auto." + receipt.index)
        automatic = enabled
        if enabled { schedule(store) } else { job?.cancel() }
    }
}

struct CloudPanel: View {
    @EnvironmentObject private var store: PlannerStore
    var body: some View { CloudControls(cloud: store.cloud) }
}
private struct CloudControls: View {
    @EnvironmentObject private var store: PlannerStore
    @ObservedObject var cloud: CloudSync
    @AppStorage("Planner.iOSClient") private var client = ""
    @State private var restore = false
    @State private var send = false
    var body: some View {
        Section {
            LabeledContent("版本", value: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") + " (" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") + ")")
            LabeledContent("App ID", value: Bundle.main.bundleIdentifier ?? "").textSelection(.enabled)
            TextField("iOS OAuth Client ID", text: $client)
                .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(cloud.receipt != nil)
            Button("登入 Google") { run(.login) }
            if let receipt = cloud.receipt {
                LabeledContent("最近出版", value: receipt.date.formatted())
                Toggle("自動更新原稿與 PDF", isOn: Binding(get: { cloud.automatic }, set: { cloud.setAutomatic($0, store: store) }))
                if cloud.pending { Text("待核對本機變更").font(.caption) }
            }
            Button("立即更新 Drive") { send = true }
            Button("從 Drive 還原到新工作區") { restore = true }
            Button("登出") {
                cloud.setAutomatic(false, store: store)
                DriveLogin.shared.forget(client)
                cloud.message = "已移除本機登入。"
            }
            if cloud.busy { ProgressView() }
            if !cloud.message.isEmpty { Text(cloud.message).font(.footnote) }
        } header: { Text("Google Drive · 測試") } footer: {
            Text("只傳圖文日記、人脈文字與兩類 PDF。舊版本保留。完整備份另存。自動釋放空間已關閉。")
        }
        .disabled(cloud.busy)
        .alert("上傳至 Google Drive 的 Planner？", isPresented: $send) {
            Button("上傳") { run(.send) }
            Button("取消", role: .cancel) {}
        } message: { Text("測試期間請使用專用帳號和範例資料。") }
        .alert("從雲端開啟新工作區？", isPresented: $restore) {
            Button("還原") { run(.restore) }
            Button("取消", role: .cancel) {}
        } message: { Text("保留現有資料並切換到雲端副本。雲端不包含目標、計畫與大頭照。") }
    }
    private func run(_ action: CloudSync.Action) {
        client = client.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { await cloud.sync(store, client: client, action: action) }
    }
}
