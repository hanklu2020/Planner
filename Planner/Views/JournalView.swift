import SwiftUI
import PhotosUI

struct JournalView: View {
    @EnvironmentObject private var store: PlannerStore
    @StateObject private var bookPreview = BookPreview()
    @State private var visibleDays = 30
    @State private var deleting: JournalEntry?
    @State private var editing: JournalDraft?
    @State private var correction: CompletionDateDraft?
    @State private var search = PlannerSearch()
    @State private var remoteMatches: Set<UUID> = []
    @State private var searchingDrive = false
    @State private var scrolledToLatest = false

    private var cutoff: Date { PlannerDates.shifted(PlannerDates.calendar.startOfDay(for: Date()), .day, by: -visibleDays) }

    var body: some View {
        let term = JournalSearchIndex.normalized(search.term)
        let calendar = PlannerDates.calendar
        let entries = Dictionary(grouping: store.journalIndex.entries.values.compactMap { entry, text in
            (term.isEmpty ? entry.localDate >= cutoff : text.contains(term) || remoteMatches.contains(entry.id)) ? entry : nil
        }, by: { calendar.startOfDay(for: $0.localDate) })
        let visibleRecords = store.journalIndex.completions.values.compactMap { entry, text -> (Date, CompletionRecord)? in
            let day = calendar.startOfDay(for: entry.journalDate)
            return (term.isEmpty ? day >= cutoff : text.contains(term)) ? (day, entry) : nil
        }
        let records = Dictionary(grouping: visibleRecords, by: { $0.0 }).mapValues { $0.map { $0.1 } }
        let days = Set(entries.keys).union(records.keys).sorted()
        return NavigationStack {
            VStack(spacing: 0) {
                if search.isVisible {
                    PlannerSearchBar(search: $search, title: "搜尋日記與完成任務", identifier: "journalSearch", cancel: closeSearch)
                }
                journalList(days: days, entries: entries, records: records, term: term)
            }
            .navigationTitle("日記").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("搜尋", systemImage: "magnifyingglass") { revealSearch(focus: true) }
                }
                ToolbarItem(placement: .topBarTrailing) { BookButton(preview: bookPreview, journal: true) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = JournalDraft(entry: store.journalEntry(on: Date())) } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("寫日記")
                }
            }
            .task(id: store.directory) {
                guard let file = store.draftFile, let bytes = try? Data(contentsOf: file),
                      let saved = try? JSONDecoder().decode(JournalDraft.self, from: bytes) else { return }
                if store.data.journal.contains(saved.entry) { try? FileManager.default.removeItem(at: file) }
                else { editing = saved }
            }
            .alert("刪除整篇日記？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
                Button("刪除整篇", role: .destructive) {
                    guard store.data.journal.contains(item) else { store.error = "內容已變動，請重新確認。"; return }
                    _ = store.commit { $0.journal.removeAll { $0.id == item.id } }
                }
                Button("取消", role: .cancel) {}
            } message: { item in
                Text("\(item.calendarDay) · \(item.paragraphs.joined().prefix(40))\n下次更新 Drive 原稿及年度 PDF 時也會移除此篇。")
            }
            .sheet(item: $bookPreview.file, onDismiss: bookPreview.cleanup) { BookPreviewSheet(file: $0) }
            .sheet(item: $editing) { JournalEditor(initial: $0.entry, completionID: $0.completionID, cursor: $0.cursor, offset: $0.offset) }
            .sheet(item: $correction) { CompletionDateEditor(draft: $0) }
        }
    }

    private func journalList(days: [Date], entries: [Date: [JournalEntry]], records: [Date: [CompletionRecord]], term: String) -> some View {
        ScrollViewReader { proxy in
            List {
                if !term.isEmpty && store.data.hasRemotePages {
                    Button(searchingDrive ? "正在搜尋雲端…" : "連線搜尋封存日記") {
                        searchingDrive = true
                        Task {
                            defer { searchingDrive = false }
                            do {
                                let doc = try await store.cloud.complete(store.data)
                                guard term == JournalSearchIndex.normalized(search.term) else { return }
                                remoteMatches = Set(doc.journal.filter { JournalSearchIndex.normalized($0.text).contains(term) }.map(\.id))
                            } catch { store.error = error.localizedDescription }
                        }
                    }.disabled(searchingDrive)
                }
                if term.isEmpty && hasEarlier {
                    Button("載入更早的紀錄") { visibleDays += 90 }
                        .onAppear { if scrolledToLatest { visibleDays += 90 } }
                }
                if days.isEmpty {
                    EmptyMessage(title: term.isEmpty ? "留下今天的一點記錄" : "沒有搜尋結果",
                                 symbol: "book.closed", detail: term.isEmpty ? "完成的任務也會出現在這裡。" : "試試其他關鍵字。")
                }
                ForEach(days, id: \.self) { day in
                    Section(PlannerDates.text(day, "yyyy年 M月d日 EEEE")) {
                        ForEach((entries[day] ?? []).sorted { $0.date < $1.date }) { entry in
                            Button {
                                Task {
                                    if let full = await store.cloud.open(entry,store:store) { editing = JournalDraft(entry:full) }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    if entry.archivedDigest != nil { Label("連線開啟日記",systemImage:"icloud.and.arrow.down") }
                                    ForEach(Array(entry.paragraphs.enumerated()), id: \.offset) { i, body in
                                        if !body.isEmpty { Text(body) }
                                        if let images = entry.images, i < images.count, let image = UIImage(data: images[i].jpeg) {
                                            Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                    }
                                }.foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                            }.buttonStyle(.plain)
                            .swipeActions(allowsFullSwipe: false) { Button("刪除") { deleting = entry }.tint(.red) }
                        }
                        let finished = (records[day] ?? []).sorted { $0.date < $1.date }
                        if !finished.isEmpty {
                            HStack {
                                Text("\(isRecent(day) ? "最近完成" : "完成紀錄") · \(finished.count) 項").foregroundStyle(.secondary)
                                Spacer()
                                Button("更正日期") { correction = CompletionDateDraft(day: day, records: finished) }
                                    .buttonStyle(.borderless)
                            }.font(.caption)
                            ForEach(finished) { record in completionRow(record) }
                        }
                    }.id(day)
                }
                Color.clear.frame(height: 1).listRowBackground(Color.clear).id("latest")
            }
            .listStyle(.insetGrouped)
            .onAppear {
                guard !scrolledToLatest else { return }
                proxy.scrollTo("latest", anchor: .bottom)
                DispatchQueue.main.async { scrolledToLatest = true }
            }
            .onChange(of: term) { _, value in
                remoteMatches = []
                if value.isEmpty { proxy.scrollTo("latest", anchor: .bottom) }
                else if let first = days.first { proxy.scrollTo(first, anchor: .top) }
            }
            .modifier(PlannerSearchPull(enabled: !search.isVisible) { revealSearch(focus: false) })
        }
    }

    private func revealSearch(focus: Bool) {
        withAnimation(.easeOut(duration: 0.2)) { search.reveal(focus: focus) }
    }

    private func closeSearch() {
        withAnimation(.easeOut(duration: 0.2)) { search = PlannerSearch() }
    }

    private var hasEarlier: Bool {
        store.journalIndex.entries.values.contains { $0.0.localDate < cutoff }
            || store.journalIndex.completions.values.contains { $0.0.journalDate < cutoff }
    }

    private func isRecent(_ date: Date) -> Bool {
        date >= PlannerDates.shifted(PlannerDates.calendar.startOfDay(for: Date()), .day, by: -1)
    }

    private func completionRow(_ record: CompletionRecord) -> some View {
        HStack(spacing: 10) {
            if store.canReopen(record) {
                Button { store.withdrawCompletion(record) } label: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).frame(minWidth: 34, minHeight: 44)
                }.buttonStyle(.borderless).accessibilityLabel("取消完成：\(record.title)")
            }
            CompletionRow(record: record, showSymbol: false, usesJournalDate: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task {
                    if let full = await store.draftEntry(for:record) { editing = JournalDraft(entry:full,completionID:record.id) }
                }
            } label: { Image(systemName: "book.closed.fill").overlay(alignment: .topTrailing) {
                Image(systemName: "plus.circle.fill").font(.caption2).background(.background, in: Circle()).offset(x: 5, y: -3)
            }.frame(minWidth: 36, minHeight: 44) }
                .buttonStyle(.borderless).accessibilityLabel("加入日記：\(record.title)")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("刪除", role: .destructive) { store.hideJournalCompletion(record) }
        }
    }
}

private struct CompletionDateDraft: Identifiable {
    var id: Date { day }
    let day: Date
    let records: [CompletionRecord]
}

private struct CompletionDateEditor: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var selected: Set<UUID> = []
    let draft: CompletionDateDraft

    init(draft: CompletionDateDraft) {
        self.draft = draft
        _date = State(initialValue: draft.day)
        if draft.records.count == 1 { _selected = State(initialValue: Set(draft.records.map(\.id))) }
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("完成日期", selection: $date, displayedComponents: .date)
                    .environment(\.calendar, PlannerDates.calendar)
                Section {
                    ForEach(draft.records) { record in
                        Button {
                            if !selected.insert(record.id).inserted { selected.remove(record.id) }
                        } label: {
                            HStack {
                                Text(record.title).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: selected.contains(record.id) ? "checkmark.circle.fill" : "circle")
                            }.contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(selected.contains(record.id) ? .isSelected : [])
                    }
                } header: {
                    HStack {
                        Text("已選 \(selected.count) 項")
                        Spacer()
                        if draft.records.count > 1 {
                            Button(selected.count == draft.records.count ? "取消全選" : "全選") {
                                selected = selected.count == draft.records.count ? [] : Set(draft.records.map(\.id))
                            }.textCase(nil)
                        }
                    }
                }
            }
            .plannerErrors()
            .navigationTitle("更正完成日期").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        if store.correctCompletionDate(selected, to: date) { dismiss() }
                    }.disabled(selected.isEmpty || PlannerDates.calendar.isDate(date, inSameDayAs: draft.day))
                }
            }
        }
    }
}

private extension PlannerStore {
    func draftEntry(for record: CompletionRecord) async -> JournalEntry? {
        let entry = journalEntry(adding:record)
        guard entry.archivedDigest != nil else { return entry }
        guard let stub = data.journal.first(where:{ $0.id == entry.id }), var full = await cloud.open(stub,store:self) else { return nil }
        if full.sources?.contains(record.id) != true { full.text += "\n\n" + record.title }
        return full
    }
    var draftFile: URL? { directory?.appendingPathComponent(".planner/draft.json") }
}

private struct JournalDraft: Identifiable, Codable {
    var id: UUID { entry.id }
    let entry: JournalEntry
    var completionID: UUID?
    var cursor: Int?
    var offset: CGFloat?
}

struct JournalEditor: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var book: Notebook
    @State private var value: JournalEntry
    @State private var picked: PhotosPickerItem?
    @State private var replacement: PhotosPickerItem?
    @State private var saving = false
    @State private var finished = false
    @State private var discarding = false
    private let completionID: UUID?
    private let cursor: Int?
    private let offset: CGFloat?
    init(initial: JournalEntry, completionID: UUID? = nil, cursor: Int? = nil, offset: CGFloat? = nil) {
        var display = initial
        if initial.day != nil, !PlannerDates.calendar.isDate(initial.localDate, inSameDayAs: initial.date) {
            display.date = initial.localDate
        }
        _value = State(initialValue: display)
        _book = StateObject(wrappedValue: Notebook(initial))
        self.completionID = completionID
        self.cursor = cursor; self.offset = offset
    }
    private func persist() {
        guard !finished, let file = store.draftFile else { return }
        let draft = JournalDraft(entry: book.content(value), completionID: completionID,
                                 cursor: book.view.selectedRange.location, offset: book.view.contentOffset.y)
        do { try JSONEncoder().encode(draft).write(to: file, options: [.atomic, .completeFileProtection]) }
        catch { store.error = "暫時無法保存草稿，請先儲存。" }
    }
    private func close() {
        finished = true
        if let file = store.draftFile { try? FileManager.default.removeItem(at: file) }
        dismiss()
    }
    private func add(_ item: PhotosPickerItem?, id: UUID? = nil) {
        guard let item else { return }
        let range = book.view.selectedRange
        saving = true
        Task {
            defer { saving = false; picked = nil; replacement = nil }
            do { book.insert(try await Photographs.load(item), at: range, replacing: id) }
            catch { store.error = error.localizedDescription }
        }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                HStack {
                    DatePicker("日期", selection: $value.date, displayedComponents: .date)
                        .labelsHidden().disabled(completionID != nil)
                        .onChange(of: value.date) { _, _ in value.pinDate() }
                    Spacer()
                    Picker("內容語言", selection: $value.language) { Text("中文").tag("zh"); Text("English").tag("en") }
                }
                Divider()
                WritingPage(book: book)
                HStack(spacing: 18) {
                    PhotosPicker(selection: $picked, matching: .images) { Label("插圖", systemImage: "photo") }
                    if book.moving != nil {
                        Button("移到游標") { book.moveHere() }
                        Button("取消移動") { book.moving = nil }
                    } else if let id = book.selected {
                        PhotosPicker(selection: $replacement, matching: .images) { Text("換圖") }
                        Button("移圖") { book.moving = id }
                    } else if book.view.textStorage.length > 0 {
                        Text("游標放在照片旁可換圖").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if saving { ProgressView() }
                }.frame(minHeight: 44)
            }.padding(.horizontal, 20).disabled(saving)
            .onAppear {
                DispatchQueue.main.async {
                    book.view.becomeFirstResponder()
                    if let cursor { book.view.selectedRange = NSRange(location: min(cursor, book.view.textStorage.length), length: 0) }
                    if let offset { book.view.setContentOffset(CGPoint(x: 0, y: offset), animated: false) }
                }
            }
            .onChange(of: phase) { _, state in if state != .active { persist() } }
            .onChange(of: value) { _, _ in persist() }
            .task(id: book.revision) {
                try? await Task.sleep(for: .milliseconds(450))
                if !Task.isCancelled { persist() }
            }
            .onChange(of: picked) { _, item in add(item) }
            .onChange(of: replacement) { _, item in add(item, id: book.selected) }
            .plannerErrors()
            .navigationTitle("寫日記").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") {
                    if book.revision > 0 || cursor != nil { discarding = true } else { close() }
                }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        saving = true
                        Task {
                            defer { saving = false }
                            guard store.saveJournal(book.content(value), source: completionID) else { return }
                            await store.flush()
                            if !store.saveFailed { close() }
                        }
                    }.disabled(saving || book.view.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("saveJournal")
                }
            }
            .confirmationDialog("放棄未儲存的草稿？", isPresented: $discarding, titleVisibility: .visible) {
                Button("放棄草稿", role: .destructive) { close() }
                Button("繼續編輯", role: .cancel) {}
            }
            .interactiveDismissDisabled()
        }
    }
}

/// Shared by the completed task and the person's timeline.
struct StoryLink: View {
    @EnvironmentObject private var store: PlannerStore
    let record: CompletionRecord
    @State private var draft: JournalDraft?
    private var existing: JournalEntry? {
        store.data.journal.first { $0.sources?.contains(record.id) == true }
    }
    var body: some View {
        let entry = existing
        if entry != nil || record.appearsInJournal {
            Button {
                if let file = store.draftFile, FileManager.default.fileExists(atPath: file.path) {
                    store.error = "請先到日記接續或取消未完成的草稿。"; return
                }
                if let entry { Task { if let full = await store.cloud.open(entry,store:store) { draft = JournalDraft(entry:full) } } }
                else { Task { if let full = await store.draftEntry(for:record) { draft = JournalDraft(entry:full,completionID:record.id) } } }
            } label: {
                Label(entry == nil ? "加入日記" : "讀這篇日記", systemImage: entry == nil ? "book.closed" : "book")
            }
            .buttonStyle(.borderless).font(.subheadline)
            .sheet(item: $draft) { JournalEditor(initial: $0.entry, completionID: $0.completionID) }
        }
    }
}

