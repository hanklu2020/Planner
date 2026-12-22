import SwiftUI

private struct PlannerErrorBanner: View {
    @EnvironmentObject private var store: PlannerStore
    var body: some View {
        if let error = store.error {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                Text(error).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                Button { store.error = nil } label: { Image(systemName: "xmark").frame(width: 28, height: 28) }.accessibilityLabel("關閉錯誤提示")
            }.foregroundStyle(.red).padding(12).background(Color(uiColor: .secondarySystemBackground))
        }
    }
}

extension View {
    func plannerErrors() -> some View { safeAreaInset(edge: .top, spacing: 0) { PlannerErrorBanner() } }
}

extension Color {
    static let plannerAccent = Color(red: 0.18, green: 0.43, blue: 0.35)
}
extension Domain {
    var color: Color {
        switch self {
        case .spiritual: return .purple
        case .social: return .pink
        case .physical: return .orange
        case .intellectual: return .blue
        case .family: return .teal
        case .work: return .indigo
        }
    }
}

struct TaskPresentation: Identifiable {
    var id: UUID { task.id }
    var task: PlannerTask
}
struct TaskBatch: Identifiable {
    let id = UUID()
    let taskIDs: [UUID]
}
struct GoalPresentation: Identifiable {
    var id: UUID { goal.id }
    var goal: Goal
}

struct EmptyMessage: View {
    let title: String
    let symbol: String
    let detail: String
    var body: some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(detail))
            .frame(maxWidth: .infinity).listRowBackground(Color.clear)
    }
}

enum TaskScheduleDisplay: Equatable {
    case standard, compact, attention
}

private struct TaskDeletion {
    let id: UUID
    let title: String
}

private struct TaskDeletionAction: EnvironmentKey {
    static let defaultValue: ((TaskDeletion) -> Void)? = nil
}

private struct TaskDeletionConfirmation: ViewModifier {
    @EnvironmentObject private var store: PlannerStore
    @State private var pending: TaskDeletion?

    func body(content: Content) -> some View {
        content
            .environment(\.taskDeletion, { request in pending = request })
            .alert("刪除任務？", isPresented: Binding(
                get: { pending != nil },
                set: { if !$0 { pending = nil } }
            ), presenting: pending) { request in
                Button("刪除任務", role: .destructive) { store.deleteTask(request.id) }
                Button("取消", role: .cancel) { }
            } message: { request in
                Text(store.deletionLabel(request.id, title: request.title))
            }
    }
}

private extension EnvironmentValues {
    var taskDeletion: ((TaskDeletion) -> Void)? {
        get { self[TaskDeletionAction.self] }
        set { self[TaskDeletionAction.self] = newValue }
    }
}

extension View {
    func confirmsTaskDeletion() -> some View { modifier(TaskDeletionConfirmation()) }
}

struct TaskRow: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.taskDeletion) private var requestDeletion
    let task: PlannerTask
    var selecting = false
    var selected = false
    var onSelect: (() -> Void)?
    var drag: PlanDrag?
    var scheduleDisplay: TaskScheduleDisplay = .standard
    var completionDay: Date?
    @State private var editing: TaskPresentation?
    @State private var scheduling = false
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 11) {
                Button {
                    if selecting { onSelect?() } else { store.toggleDone(task.id, completedOn: completionDay) }
                } label: {
                    Image(systemName: selecting ? (selected ? "checkmark.circle.fill" : "circle") : (task.isDone ? "checkmark.circle.fill" : "circle"))
                        .font(.title3).foregroundStyle(task.cancelled ? Color.secondary : .plannerAccent)
                        .frame(width: drag == nil ? 32 : 44, height: drag == nil ? 40 : 44)
                }
                .buttonStyle(.borderless).disabled(task.cancelled && !selecting)
                .accessibilityLabel(selecting ? "選取：\(task.title)" : "完成：\(task.title)")
                taskLabel
                    .frame(minHeight: drag == nil ? nil : 44)
                    .contentShape(Rectangle())
                    .onTapGesture { if selecting { onSelect?() } else { editing = TaskPresentation(task: task) } }
                    .planDragMark(drag, .task(task.id, title: task.title, schedule: task.schedule))
                if !selecting {
                    if task.isOpen && scheduleDisplay != .compact { scheduleButton }
                    if !task.steps.isEmpty {
                        Button { expanded.toggle() } label: { Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption).frame(width: 28, height: 40) }
                            .buttonStyle(.borderless).accessibilityLabel("展開步驟：\(task.title)")
                    }
                }
            }
            if task.isDone && !selecting,
               let record = store.data.completions.last(where: { $0.taskID == task.id && $0.isVisible }) {
                StoryLink(record: record).padding(.leading, 43)
            }
            if expanded && !selecting {
                ForEach(task.steps) { step in
                    Button { store.toggleStep(task.id, stepID: step.id, completedOn: completionDay) } label: {
                        Label(step.title, systemImage: step.done ? "checkmark.square.fill" : "square")
                            .font(.subheadline).foregroundStyle(step.done ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                    }.buttonStyle(.borderless).disabled(task.cancelled)
                }.padding(.leading, 43)
            }
        }
        .contextMenu {
            if drag == nil && !selecting {
                if task.isOpen {
                    Button("安排日期", systemImage: "calendar") { scheduling = true }
                    focusAction
                }
                Button("編輯任務", systemImage: "pencil") { editing = TaskPresentation(task: task) }
                if let requestDeletion {
                    Button(role: .destructive) {
                        requestDeletion(TaskDeletion(id: task.id, title: task.title))
                    } label: {
                        Label("刪除任務", systemImage: "trash")
                    }
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if drag != nil {
                Button("安排日期", systemImage: "calendar") { scheduling = true }.tint(.plannerAccent)
                focusAction.tint(.orange)
            }
        }
        .swipeActions(allowsFullSwipe: false) {
            if !selecting, let requestDeletion {
                // A destructive swipe role can hide the row before the user confirms.
                Button("刪除") { requestDeletion(TaskDeletion(id: task.id, title: task.title)) }
                    .tint(.red)
            }
        }
        .sheet(item: $editing) { TaskEditor(initial: $0.task, completionDay: completionDay) }
        .sheet(isPresented: $scheduling) { SchedulePicker(taskIDs: [task.id]) }
    }

    private var taskLabel: some View {
        let goal = store.goal(task.goalID)
        let hasFocus = task.focusDate.map { PlannerDates.calendar.isDateInToday($0) } == true && task.isOpen
            && task.schedule?.appears(in: Date(), scale: .day) == true
        return VStack(alignment: .leading, spacing: 4) {
            Text(task.title).foregroundStyle(task.cancelled ? .secondary : .primary)
                .strikethrough(task.isDone || task.cancelled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if task.domain != nil || goal != nil || !task.steps.isEmpty || hasFocus {
                HStack(spacing: 6) {
                    if let domain = task.domain { Text(domain.title).foregroundStyle(domain.color) }
                    if let goal { Text(goal.title).lineLimit(1) }
                    if !task.steps.isEmpty { Text(task.stepProgress).monospacedDigit() }
                    if hasFocus { Image(systemName: "star.fill").foregroundStyle(.orange).accessibilityLabel("今日重點") }
                }.font(.caption).foregroundStyle(.secondary)
            }
            if scheduleDisplay == .attention, let schedule = task.schedule, schedule.needsAttention() {
                Text(schedule.scale == .day && PlannerDates.calendar.isDateInYesterday(schedule.date)
                     ? "原安排在昨天" : "原安排 \(schedule.label) 已過")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let deadline = task.deadline {
                let overdue = task.isOverdue()
                Text(scheduleDisplay == .attention && overdue ? overdueLabel(deadline) : "截止 \(PlannerDates.text(deadline))")
                    .font(.caption2).foregroundStyle(overdue ? Color.red : .secondary)
            }
        }
    }

    @ViewBuilder private var focusAction: some View {
        if let schedule = task.schedule, schedule.scale == .day {
            Button("切換當日重點", systemImage: "star") { store.toggleFocus(task.id, on: schedule.date) }
        }
    }

    private var scheduleButton: some View {
        Button { scheduling = true } label: {
            Text(scheduleDisplay == .attention ? (task.schedule == nil ? "安排" : "改期") : task.schedule?.label ?? "待安排")
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(Color.plannerAccent.opacity(0.08), in: Capsule())
                .frame(minHeight: 44).font(.caption).contentShape(Rectangle())
        }.buttonStyle(.borderless).accessibilityLabel("安排日期：\(task.title)")
    }

    private func overdueLabel(_ deadline: Date) -> String {
        let calendar = PlannerDates.calendar
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: deadline), to: calendar.startOfDay(for: Date())).day ?? 1
        return "已逾截止日 \(max(1, days)) 天"
    }
}

struct TaskEditor: View {
    @EnvironmentObject private var store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var value: PlannerTask
    @FocusState private var focusedStep: UUID?
    @State private var confirmDelete = false
    @State private var hasSchedule: Bool
    @State private var hasDeadline: Bool
    @State private var plannedDate: Date
    @State private var scale: TimeScale
    @State private var deadline: Date
    @State private var showHistory = false
    @State private var sortingSteps = false
    @FocusState private var titleFocused: Bool
    private let originalSteps: [Step]
    private let completionDay: Date?
    init(initial: PlannerTask, completionDay: Date? = nil) {
        originalSteps = initial.steps
        self.completionDay = completionDay
        _value = State(initialValue: initial)
        _hasSchedule = State(initialValue: initial.schedule != nil)
        _hasDeadline = State(initialValue: initial.deadline != nil)
        _plannedDate = State(initialValue: initial.schedule?.date ?? Date())
        _scale = State(initialValue: initial.schedule?.scale ?? .day)
        _deadline = State(initialValue: initial.deadline ?? Date())
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("任務名稱", text: $value.title).focused($titleFocused).accessibilityIdentifier("taskTitle")
                        .onAppear { if value.title.isEmpty { titleFocused = true } }
                    TextField("補充說明（選填）", text: $value.notes, axis: .vertical).lineLimit(2...6)
                }
                Section("歸屬") {
                    Picker("目標", selection: $value.goalID) {
                        Text("獨立任務").tag(nil as UUID?)
                        ForEach(store.data.goals.filter { $0.status == .active || $0.id == value.goalID }) { goal in
                            Text("\(goal.domainTitle) · \(goal.title)").tag(Optional(goal.id))
                        }
                    }
                    if let goal = store.goal(value.goalID) { LabeledContent("領域", value: goal.domainTitle) }
                    else {
                        Picker("領域", selection: $value.domain) {
                            Text("未分類").tag(nil as Domain?)
                            ForEach(Domain.allCases) { Text($0.title).tag(Optional($0)) }
                        }
                    }
                }
                Section("日期") {
                    Toggle("安排時間", isOn: $hasSchedule)
                    if hasSchedule {
                        Picker("安排到", selection: $scale) { ForEach(TimeScale.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                        DatePicker("安排日期", selection: $plannedDate, displayedComponents: .date)
                        if scale != .day { Text("先安排到這\(scale.title)，尚未指定某一天。").font(.caption).foregroundStyle(.secondary) }
                    }
                    Toggle("設定截止日期", isOn: $hasDeadline)
                    if hasDeadline { DatePicker("截止日期", selection: $deadline, displayedComponents: .date) }
                }
                Section {
                    ForEach($value.steps) { $step in
                        HStack {
                            Button { step.done.toggle() } label: { Image(systemName: step.done ? "checkmark.square.fill" : "square") }.buttonStyle(.borderless)
                            TextField("步驟內容", text: $step.title)
                                .focused($focusedStep, equals: step.id)
                                .onSubmit { focusedStep = nil }
                                .accessibilityIdentifier("stepTitle")
                        }
                    }.onDelete { value.steps.remove(atOffsets: $0) }.onMove { value.steps.move(fromOffsets: $0, toOffset: $1) }
                    Button("新增步驟", systemImage: "plus") {
                        let step = Step(title: "")
                        value.steps.append(step)
                        focusedStep = step.id
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } header: {
                    HStack { Text("步驟"); Spacer(); if value.steps.count > 1 { Button(sortingSteps ? "完成排序" : "排序") { sortingSteps.toggle() }.textCase(nil) } }
                }
                if !store.data.contacts.isEmpty {
                    Section("相關聯絡人") {
                        ForEach(store.data.contacts.filter { !$0.archived || value.contactIDs.contains($0.id) }) { contact in
                            Toggle(contact.name, isOn: Binding(get: { value.contactIDs.contains(contact.id) }, set: { selected in
                                if selected { value.contactIDs.append(contact.id) } else { value.contactIDs.removeAll { $0 == contact.id } }
                            }))
                        }
                    }
                }
                if let completed = value.completedAt {
                    Section {
                        LabeledContent("完成日期", value: value.completionDay ?? PlannerDates.text(completed, "yyyy-MM-dd"))
                    }
                }
                if !value.planningHistory.isEmpty {
                    Section {
                        DisclosureGroup("安排歷史（\(value.planningHistory.count)）", isExpanded: $showHistory) {
                            ForEach(Array(value.planningHistory.enumerated()), id: \.offset) { _, change in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(change.previous?.label ?? "待安排") → \(change.next?.label ?? "待安排")")
                                    Text(PlannerDates.text(change.at, "M/d HH:mm")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if store.task(value.id) != nil {
                    Section {
                        Button(value.isDone ? "重新開啟任務" : "標記完成") {
                            if save(completing: !value.isDone) { dismiss() }
                        }.disabled(value.cancelled)
                        Button(value.cancelled ? "恢復任務" : "取消任務", role: value.cancelled ? nil : .destructive) {
                            value.cancelled.toggle(); if save() { dismiss() }
                        }
                        Button("刪除任務", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .alert("刪除任務？", isPresented: $confirmDelete) {
                Button("刪除任務", role: .destructive) { if store.deleteTask(value.id) { dismiss() } }
                Button("取消", role: .cancel) { }
            } message: {
                Text(store.deletionLabel(value.id, title: value.title))
            }
            .environment(\.editMode, .constant(sortingSteps ? .active : .inactive))
            .plannerErrors()
            .navigationTitle(store.task(value.id) == nil ? "新增任務" : "編輯任務").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") { if save() { dismiss() } }.fontWeight(.semibold)
                        .disabled(value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("saveTask")
                }
            }
        }
    }
    private func save(completing: Bool? = nil) -> Bool {
        value.steps.removeAll { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        value.schedule = hasSchedule ? Schedule(plannedDate, scale: scale) : nil
        value.deadline = hasDeadline ? PlannerDates.calendar.startOfDay(for: deadline) : nil
        // Editing an unchecked step must reopen a previously completed task.
        if value.steps != originalSteps && !value.steps.isEmpty {
            value.completedAt = value.steps.allSatisfy(\.done) ? (value.completedAt ?? Date()) : nil
        }
        if let completing {
            value.completedAt = completing ? (value.completedAt ?? Date()) : nil
            if completing { for index in value.steps.indices { value.steps[index].done = true } }
        }
        return store.saveTask(value, completedOn: completionDay)
    }
}
