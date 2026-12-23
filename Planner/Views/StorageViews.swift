import SwiftUI
import UniformTypeIdentifiers

enum FolderAction: String, Identifiable {
    case open, create, move, backup
    var id: String { rawValue }
}

struct FolderPicker: UIViewControllerRepresentable {
    var directory: URL?
    var selected: (URL) -> Void
    var cancelled: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(selected: selected, cancelled: cancelled) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.directoryURL = directory
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) { }
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let selected: (URL) -> Void
        let cancelled: () -> Void
        init(selected: @escaping (URL) -> Void, cancelled: @escaping () -> Void) { self.selected = selected; self.cancelled = cancelled }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { selected(url) } else { cancelled() }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cancelled() }
    }
}

struct StartupView: View {
    @EnvironmentObject private var store: PlannerStore
    @State private var action: FolderAction?
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: "folder.badge.questionmark").font(.system(size: 42)).foregroundStyle(Color.plannerAccent)
                Text("從資料繼續，\n或重新開始。").font(.title.bold())
                Text(store.startupReason).font(.subheadline).foregroundStyle(.secondary)
                Button { action = .open } label: { Label("選擇資料夾", systemImage: "folder").frame(maxWidth: .infinity).padding(.vertical, 8) }.buttonStyle(.borderedProminent).accessibilityIdentifier("chooseDataFolder")
                Menu {
                    Button("使用預設位置") { Task { await store.startNew() } }.accessibilityIdentifier("startNewDefault")
                    Button("選擇其他位置") { action = .create }
                } label: { Label("重新開始", systemImage: "plus").frame(maxWidth: .infinity).padding(.vertical, 8) }.buttonStyle(.bordered).accessibilityIdentifier("startNewMenu")
                Text("預設位置：我的 iPhone／Planner\n原有資料會保留；建立新資料不需要備份。").font(.caption).foregroundStyle(.secondary)
                BackupControls()
                Button("重試讀取") { Task { await store.openLastFolder() } }.font(.subheadline)
                Spacer(minLength: 0)
            }.padding(24).padding(.top, 24)
                .navigationTitle("Planner").navigationBarTitleDisplayMode(.inline)
                .disabled(store.loading)
                .overlay { if store.loading { ProgressView("正在處理資料…").padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)) } }
                .sheet(item: $action) { mode in
                    FolderPicker(directory: store.directory, selected: { url in
                        action = nil
                        Task { if mode == .open { await store.openFolder(url) } else { await store.startNew(in: url) } }
                    }, cancelled: { action = nil })
                }
        }
    }
}

struct CompletionRow: View {
    let record: CompletionRecord
    var showSymbol = true
    var usesJournalDate = false
    var body: some View {
        let date = usesJournalDate ? record.journalDate : record.date
        VStack(alignment: .leading, spacing: 5) {
            if showSymbol { Label(record.title, systemImage: "checkmark.circle.fill").foregroundStyle(Color.plannerAccent) }
            else { Text(record.title).foregroundStyle(.primary) }
            if let goal = record.goalTitle { Text(goal).font(.caption).foregroundStyle(.secondary) }
            if !record.text.isEmpty { Text(record.text).font(.subheadline).foregroundStyle(.secondary) }
            Text(PlannerDates.text(date, date == record.date ? "yyyy/M/d HH:mm" : "yyyy/M/d"))
                .font(.caption2).foregroundStyle(.secondary)
        }.padding(.vertical, 4)
    }
}

struct VaultBrowserView: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var bookPreview = BookPreview()
    @State private var size = ""
    var body: some View {
        NavigationStack {
            List {
                Section("本機工作區") {
                    LabeledContent("SQLite", value: size)
                    LabeledContent("日記", value: String(store.data.journal.count))
                    LabeledContent("插圖", value: String(store.data.journal.reduce(0) { $0 + ($1.images?.count ?? 0) }))
                    LabeledContent("本機大頭照", value: String(store.data.contacts.filter { $0.avatar != nil }.count))
                }
                Section("預覽與列印") {
                    BookButton(preview: bookPreview, journal: true)
                    BookButton(preview: bookPreview)
                }
                Section {
                    Text("完整工作區包含照片與任務。還原時請選取整個備份資料夾。Google Drive 副本僅含圖文日記及人脈文字。")
                }.font(.footnote)
            }.navigationTitle("資料檔案").navigationBarTitleDisplayMode(.inline)
                .sheet(item: $bookPreview.file, onDismiss: bookPreview.cleanup) { BookPreviewSheet(file: $0) }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
                .task {
                    await store.flush()
                    guard let root = store.directory else { return }
                    let scope = root.startAccessingSecurityScopedResource()
                    defer { if scope { root.stopAccessingSecurityScopedResource() } }
                    if let bytes = try? SQLiteVault(directory: root).file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                    } else { size = "無法讀取" }
                }
        }
    }
}
