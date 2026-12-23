import SwiftUI

struct CycleFields: View {
    @EnvironmentObject var store: PlannerStore
    @Binding var cycle: GoalCycle
    let id: UUID
    var locked: Bool { !cycle.days.isEmpty || !cycle.units.isEmpty || store.data.goals.contains { $0.cycle?.linked == id } }
    var body: some View {
        Section {
            Picker("類型", selection: $cycle.kind) {
                ForEach(GoalCycle.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(locked)
            Stepper("第 \(cycle.period) 期 · " + PlannerDates.text(CycleDay.date(cycle.period, 0), "yyyy/M/d"), value: $cycle.period, in: -50000...50000).disabled(locked)
            if cycle.kind == .habit {
                Stepper("第 \(cycle.week + 1) 週", value: $cycle.week, in: 0...5).disabled(locked)
                HStack {
                    ForEach(0..<7, id: \.self) { d in
                        Button(CycleBoard.labels[d]) {
                            if cycle.weekdays.contains(d) {
                                if cycle.weekdays.count > 1 { cycle.weekdays.removeAll { $0 == d } }
                            } else { cycle.weekdays.append(d) }
                        }.frame(maxWidth: .infinity).foregroundStyle(cycle.weekdays.contains(d) ? Color.accentColor : Color.secondary.opacity(0.4))
                    }
                }.buttonStyle(.borderless).disabled(locked)
            } else if cycle.kind == .frequency {
                Stepper("每週 \(cycle.quota) 天 · 全期 \(cycle.total) 天", value: $cycle.quota, in: 1...7)
            } else {
                HStack {
                    Text("全期")
                    TextField("數量", value: $cycle.quota, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    TextField("單位", text: $cycle.unit).frame(width: 60)
                }
                Picker("連動行為", selection: $cycle.linked) {
                    Text("無").tag(UUID?.none)
                    ForEach(store.data.goals.filter { $0.id != id && $0.cycle?.period == cycle.period && $0.cycle?.kind == .frequency }) { goal in
                        Text(goal.title).tag(Optional(goal.id))
                    }
                }
            }
        }.onChange(of: cycle.kind) { _, _ in cycle.linked = nil; cycle.quota = 1 }
        .onChange(of: cycle.period) { _, _ in cycle.linked = nil }
    }
}

struct CycleBoard: View {
    static let labels = ["一","二","三","四","五","六","日"]
    @EnvironmentObject var store: PlannerStore
    @Binding var period: Int
    @Binding var week: Int
    @State private var focus: UUID?
    @State private var edit: Cell?
    @State private var sorting = false
    @State private var copy = false
    @State private var copyWeek = false
    struct Cell: Identifiable { let id: UUID; let day: Int }
    var goals: [Goal] {
        store.data.goals.filter { $0.cycle?.period == period && $0.status == .active }.sorted {
            if $0.cycle?.reached != $1.cycle?.reached { return $1.cycle?.reached == true }
            return ($0.cycle?.rank ?? Int.max) < ($1.cycle?.rank ?? Int.max)
        }
    }
    var periods: [Goal] { goals.filter { $0.cycle?.kind != .habit } }
    var rows: [Goal] { goals.filter { $0.cycle?.kind != .habit || $0.cycle?.week == week } }
    func change(_ goal: Goal, _ day: Int, _ delta: Int) {
        store.commit { $0.record(goal.id, day: day, change: delta) }
    }
    func shift(_ upper: Bool, _ n: Int) {
        if upper {
            period = min(50000,max(-50000,period+n)); focus = nil
            week = period == CycleDay().period ? CycleDay().week : period < CycleDay().period ? 5 : 0
        } else { week = min(5,max(0,week+n)) }
    }
    func swipe(_ upper: Bool) -> some Gesture {
        DragGesture(minimumDistance: 28).onEnded { value in
            let x = value.translation.width
            if (upper || focus == nil) && abs(x) > max(40,abs(value.translation.height)*1.5) { shift(upper,x < 0 ? 1 : -1) }
        }
    }
    func heading(_ upper: Bool) -> some View {
        let start = upper ? 0 : week*7
        return HStack {
            Button { shift(upper,-1) } label: { Image(systemName:"chevron.left").frame(width:30,height:40) }.accessibilityLabel("上一" + (upper ? "期":"週"))
            Spacer()
            Text(upper ? "第 \(period) 期" : "第 \(week+1) 週").bold()
            Text(PlannerDates.text(CycleDay.date(period,start),"M/d") + " – " + PlannerDates.text(CycleDay.date(period,start + (upper ? 41:6)),"M/d")).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button { shift(upper,1) } label: { Image(systemName:"chevron.right").frame(width:30,height:40) }.accessibilityLabel("下一" + (upper ? "期":"週"))
        }
    }
    func meter(_ c: GoalCycle) -> some View {
        let marks = c.marks
        return Canvas { ctx, size in
            let n = max(c.total,marks.count,1)
            let step = size.width / CGFloat(n)
            let gap: CGFloat = step >= 4 ? 1.2 : 0
            let background = Path(CGRect(origin:.zero,size:size))
            ctx.fill(background, with:.color(.secondary.opacity(0.14)))
            var offset = 0
            for week in 0..<6 {
                let amount = marks.filter { $0 / 7 == week }.count
                let rect = CGRect(x:CGFloat(offset)*step,y:0,width:CGFloat(amount)*step,height:size.height)
                ctx.fill(Path(rect),with:.color(Color.accentColor.opacity(week.isMultiple(of:2) ? 1:0.55)))
                if amount > 0 && offset > 0 { ctx.fill(Path(CGRect(x:rect.minX,y:0,width:1,height:size.height)),with:.color(.white.opacity(0.8))) }
                offset += amount
            }
            if gap > 0 {
                for i in 1..<n { ctx.fill(Path(CGRect(x:CGFloat(i)*step,y:0,width:gap,height:size.height)),with:.color(Color(uiColor:.systemBackground))) }
            }
        }.frame(height:16).clipShape(RoundedRectangle(cornerRadius:3))
    }
    func summary(_ goal: Goal, _ c: GoalCycle) -> some View {
        let today = CycleDay()
        let output = c.kind == .output
        return HStack(spacing:4) {
            Button { focus = focus == goal.id ? nil : goal.id } label: {
                HStack(spacing:2) {
                    Text(goal.title).foregroundStyle(focus == goal.id ? Color.accentColor : .primary)
                    Text(c.label).font(.caption2).foregroundStyle(.secondary).fixedSize()
                }.frame(width:100,alignment:.leading)
            }.accessibilityIdentifier("detail_" + goal.title).accessibilityLabel(goal.title + "，六週紀錄")
            ZStack {
                meter(c)
                if output {
                    HStack(spacing:0) {
                        Button { if let d = c.units.last { change(goal,d,-1) } } label: {
                            Image(systemName:"minus").frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                        }.accessibilityIdentifier("removeUnit").accessibilityLabel("撤銷上一單位").disabled(c.units.isEmpty)
                        Button {
                            if period == today.period { change(goal,today.offset,1) }
                            else { focus = goal.id }
                        } label: {
                            Image(systemName:"plus").frame(maxWidth:.infinity,minHeight:44,alignment:.trailing).contentShape(Rectangle())
                        }.accessibilityIdentifier("addUnit").accessibilityLabel(period == today.period ? "今天增加一單位":"選取日期").disabled(period > today.period || c.reached)
                    }.font(.caption.bold()).foregroundStyle(Color.primary).shadow(color:Color(uiColor:.systemBackground),radius:1)
                } else {
                    Color.clear.contentShape(Rectangle()).onTapGesture { focus = focus == goal.id ? nil : goal.id }
                }
            }.frame(height:44)
            Text("\(c.count)/\(c.total)").monospacedDigit().frame(minWidth:43)
                .foregroundStyle(c.count > c.total ? Color.orange : Color.primary)
            Text(c.average(today),format:.number.precision(.fractionLength(1))).monospacedDigit().frame(width:37,alignment:.trailing)
                .foregroundStyle(!output && period <= today.period && c.average(today) < Double(c.quota) ? Color.orange : Color.secondary)
                .accessibilityLabel(output ? "建議週均 \(c.average(today))":"實際週均 \(c.average(today))，目標 \(c.quota)")
        }.lineLimit(1).minimumScaleFactor(0.75).contextMenu { NavigationLink("目標詳情") { GoalDetailView(goalID:goal.id) } }
    }
    func active(_ c: GoalCycle, _ d: Int) -> Bool {
        if let linked = store.goal(c.linked)?.cycle, linked.period == period { return linked.days.contains(d) }
        return c.days.contains(d)
    }
    func gridRow(_ goal: Goal, _ c: GoalCycle, _ w: Int, detail: Bool) -> some View {
        HStack(spacing:0) {
            if detail {
                Text(PlannerDates.text(CycleDay.date(period,w*7),"M/d")).frame(width:53,alignment:.leading)
            } else {
                NavigationLink { GoalDetailView(goalID:goal.id) } label: { Text(goal.title).lineLimit(1).frame(width:89,alignment:.leading) }
            }
            ForEach(0..<7,id:\.self) { index in
                let day = w*7 + index
                let allowed = c.accepts(day,today:CycleDay())
                let n = c.units.filter { $0 == day }.count
                let done = c.kind == .output ? n > 0 : c.days.contains(day)
                Button {
                    if c.kind == .output { edit = Cell(id:goal.id,day:day) }
                    else { change(goal,day,0) }
                } label: {
                    ZStack {
                        if !allowed { Text("–").foregroundStyle(.tertiary) }
                        else if c.kind != .output { Image(systemName:done ? "checkmark.circle.fill":"circle").font(.body).foregroundStyle(done ? Color.accentColor : Color.secondary) }
                        else if done { Text("\(n)").foregroundStyle(.white).frame(minWidth:23,minHeight:23).background(Color.accentColor,in:Capsule()) }
                        else if active(c,day) { Text("0").frame(width:23,height:23).overlay(Circle().stroke(Color.accentColor)) }
                        else { Text("·").foregroundStyle(.secondary) }
                    }.frame(maxWidth:.infinity,minHeight:40).contentShape(Rectangle())
                }.disabled(!allowed).accessibilityLabel(goal.title + PlannerDates.text(CycleDay.date(period,day),"M月d日") + (done ? (c.kind == .output ? "\(n)"+c.unit:"已完成") : active(c,day) ? "有執行，零成果":"未執行"))
            }
            if detail { Text("\(c.marks.filter { $0/7 == w }.count)").bold().frame(width:32) }
        }
    }
    func duplicate() {
        let source = copyWeek && week > 0 ? period : period - 1
        let previousWeek = (week + 5) % 6
        let originals = store.data.goals.filter { goal in
            guard let c = goal.cycle, c.period == source else { return false }
            return copyWeek ? c.kind == .habit && c.week == previousWeek : c.kind != .habit
        }
        guard !originals.isEmpty else { store.notice = "上一期或週沒有可複製的目標。"; return }
        let ids = Dictionary(uniqueKeysWithValues:originals.map { ($0.id, UUID()) })
        store.commit { doc in
            for var goal in originals {
                guard var c = goal.cycle, let newID = ids[goal.id] else { continue }
                c.period = period; c.week = week; c.units = []; c.days = []; c.linked = c.linked.flatMap { ids[$0] }
                goal.id = newID; goal.cycle = c; goal.createdAt = Date(); goal.status = .active
                goal.targetDate = nil; goal.achievedAt = nil
                doc.goals.append(goal)
            }
        }
    }
    var body: some View {
        ScrollView {
            VStack(spacing:12) {
                VStack(spacing:0) {
                    heading(true)
                    HStack { Text("期目標"); Spacer(); Text("進度　週均") }.font(.caption).foregroundStyle(.secondary)
                    ForEach(periods) { goal in
                        if let c = goal.cycle { summary(goal,c); Divider() }
                    }
                    if periods.isEmpty { Text("點右上角 ＋ 訂下本期目標").foregroundStyle(.secondary).padding() }
                }.padding(.horizontal,10).padding(.bottom,8).background(.background,in:RoundedRectangle(cornerRadius:16)).simultaneousGesture(swipe(true))
                VStack(spacing:0) {
                    let selected = periods.first { $0.id == focus }
                    if let selected, let c = selected.cycle {
                        Button { focus = nil } label: {
                            HStack {
                                Text(selected.title).lineLimit(1)
                                Spacer()
                                if c.kind == .frequency { Text("目標每週 \(c.quota) 天") }
                                else { Text("建議每週 " + String(format:"%.1f",Double(c.total)/6) + c.unit) }
                                Image(systemName:"chevron.up")
                            }.padding(.vertical,10)
                        }
                    }
                    else { heading(false) }
                    HStack(spacing:0) {
                        Color.clear.frame(width:selected == nil ? 89:53,height:1)
                        ForEach(0..<7,id:\.self) { i in
                            Text(Self.labels[i] + (selected == nil ? "\n"+PlannerDates.text(CycleDay.date(period,week*7+i),"d"):"")).multilineTextAlignment(.center).frame(maxWidth:.infinity)
                                .foregroundStyle(CycleDay() == CycleDay(CycleDay.date(period,week*7+i)) && selected == nil ? Color.accentColor : Color.secondary)
                        }
                        if selected != nil { Text("計").frame(width:32) }
                    }.font(.caption)
                    if let selected, let c = selected.cycle {
                        ForEach(0..<6,id:\.self) { w in gridRow(selected,c,w,detail:true); Divider() }
                    } else {
                        ForEach(rows) { goal in
                            if let c = goal.cycle { gridRow(goal,c,week,detail:false); Divider() }
                        }
                    }
                }.padding(.horizontal,10).padding(.bottom,8).background(.background,in:RoundedRectangle(cornerRadius:16)).simultaneousGesture(swipe(false))
                HStack {
                    Button("回到今天") { period = CycleDay().period; week = CycleDay().week; focus = nil }
                    Spacer()
                    Button("排序") { sorting = true }
                    Menu("沿用設定") {
                        Button("複製上期目標") { copyWeek = false; copy = true }
                        Button("複製上週習慣") { copyWeek = true; copy = true }
                    }
                }.foregroundStyle(Color.accentColor)
            }.font(.subheadline).buttonStyle(.plain).padding(.horizontal,10)
        }.onChange(of: period) { _,_ in focus = nil }
        .confirmationDialog("建立新目標並將進度歸零？",isPresented:$copy,titleVisibility:.visible) {
            Button("複製設定") { duplicate() }
        }.sheet(isPresented:$sorting) {
            NavigationStack {
                List {
                    ForEach([false,true],id:\.self) { reached in
                        let subset = rows.filter { $0.cycle?.reached == reached }
                        Section(reached ? "已達標" : "進行中") {
                            ForEach(subset) { Text($0.title) }
                                .onMove { offsets, target in
                                    var order = subset.map(\.id)
                                    order.move(fromOffsets:offsets,toOffset:target)
                                    store.commit { doc in
                                        for i in doc.goals.indices {
                                            if let n = order.firstIndex(of:doc.goals[i].id) { doc.goals[i].cycle?.rank = n }
                                        }
                                    }
                                }
                        }
                    }
                }.environment(\.editMode,.constant(.active)).navigationTitle("看板排序")
                .toolbar { Button("完成") { sorting = false } }
            }
        }.sheet(item:$edit) { cell in
            if let goal = store.goal(cell.id), let c = goal.cycle {
                let n = c.units.filter { $0 == cell.day }.count
                VStack(spacing:18) {
                    Text(goal.title + " · " + PlannerDates.text(CycleDay.date(c.period,cell.day),"M/d EEEE")).bold()
                    HStack(spacing:28) {
                        Button { change(goal,cell.day,-1) } label: { Image(systemName:"minus.circle") }.disabled(n == 0)
                        Text("\(n) "+c.unit).monospacedDigit()
                        Button { change(goal,cell.day,1) } label: { Image(systemName:"plus.circle") }.disabled(c.reached)
                    }.font(.title)
                    Button(active(c,cell.day) ? "取消當日行為":"標記當日有執行") {
                        change(store.goal(c.linked) ?? goal,cell.day,0)
                    }.disabled(n > 0)
                    Button("完成") { edit = nil }
                }.presentationDetents([.height(245)])
            }
        }
    }
}
