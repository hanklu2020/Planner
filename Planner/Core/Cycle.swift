import Foundation

extension PlannerTask {
    var isDayFocus: Bool {
        guard isOpen, let focusDate, let schedule, schedule.scale == .day else { return false }
        return PlannerDates.calendar.isDate(focusDate, inSameDayAs: schedule.date)
    }
}

struct CycleDay: Equatable {
    let period: Int
    let offset: Int
    var week: Int { offset / 7 }
    static let anchor = DateComponents(year: 2026, month: 11, day: 16)
    init(_ date: Date = Date()) {
        let c = Calendar(identifier: .gregorian)
        let n = c.dateComponents([.day], from: c.date(from: Self.anchor)!, to: c.startOfDay(for: date)).day!
        offset = (n % 42 + 42) % 42
        period = 60 + (n - offset) / 42
    }
    static func date(_ period: Int, _ offset: Int) -> Date {
        let c = Calendar(identifier: .gregorian)
        return c.date(byAdding: .day, value: (period - 60) * 42 + offset, to: c.date(from: anchor)!)!
    }
}

struct GoalCycle: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case frequency = "頻次", output = "成果", habit = "週習慣" }
    var period = CycleDay().period
    var kind: Kind = .output
    var week = CycleDay().week
    var quota = 1
    var unit = "項"
    var linked: UUID?
    var weekdays = Array(0..<7)
    var days: [Int] = []
    // Each unit stores its original calendar offset in insertion order.
    var units: [Int] = []
    var rank: Int?
    var total: Int { kind == .frequency ? quota * 6 : kind == .habit ? weekdays.count : quota }
    var marks: [Int] { kind == .output ? units : days }
    var count: Int { marks.count }
    var reached: Bool { count >= total }
    var label: String { kind == .output ? unit : "天" }
    func includes(_ day: Int) -> Bool {
        (0..<42).contains(day) && (kind != .habit || (week == day / 7 && weekdays.contains(day % 7)))
    }
    func accepts(_ day: Int, today: CycleDay) -> Bool {
        includes(day) && (period < today.period || (period == today.period && day <= today.offset))
    }
    func average(_ today: CycleDay) -> Double {
        if kind == .output { return Double(total) / 6 }
        let elapsed = period == today.period ? today.offset + 1 : 42
        return Double(count * 7) / Double(elapsed)
    }
    var valid: Bool {
        (-50000...50000).contains(period) && (0..<6).contains(week) && (1...1000000).contains(quota)
        && (kind != .frequency || quota <= 7) && !weekdays.isEmpty && weekdays.allSatisfy { (0..<7).contains($0) }
        && Set(days).count == days.count && days.allSatisfy(includes) && units.allSatisfy(includes)
        && (kind == .output || (units.isEmpty && linked == nil))
    }
}

extension Goal {
    var isCurrent: Bool {
        guard status == .active, let cycle else { return false }
        let today = CycleDay()
        return cycle.period == today.period && (cycle.kind != .habit || cycle.week == today.week)
    }
}

extension PlannerDocument {
    mutating func record(_ id: UUID, day: Int, change: Int, today: CycleDay = CycleDay()) {
        guard let i = goals.firstIndex(where: { $0.id == id && $0.status == .active }),
              var c = goals[i].cycle, c.accepts(day, today: today) else { return }
        if change == 0 {
            if let index = c.days.firstIndex(of: day) { c.days.remove(at: index) }
            else { c.days.append(day) }
        } else if c.kind == .output {
            if change > 0 {
                guard !c.reached else { return }
                c.units.append(day)
                if !c.days.contains(day) { c.days.append(day) }
                if let j = goals.firstIndex(where: { $0.id == c.linked && $0.cycle?.kind == .frequency && $0.cycle?.period == c.period && $0.status == .active }),
                   var frequency = goals[j].cycle, !frequency.days.contains(day) {
                    frequency.days.append(day)
                    goals[j].cycle = frequency
                }
            } else if let index = c.units.lastIndex(of: day) { c.units.remove(at: index) }
        }
        goals[i].cycle = c
    }
}
