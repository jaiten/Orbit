import Foundation

enum PlannerLogic {
    /// Today's planner day, which begins at the day start (DayStart), not midnight.
    static var today: String { dayKey(DayStart.shifted(.now)) }
    /// Midnight at the start of today's planner day, for views that work with dates.
    static var todayDate: Date { Calendar.current.startOfDay(for: DayStart.shifted(.now)) }
    /// The planner day a moment (a completion, a check-in, a habit's creation) counts for.
    static func plannerDay(_ date: Date) -> String { dayKey(DayStart.shifted(date)) }
    /// Daily targets are fractional; weekly habits count a check-in on that day.
    /// Only habits scheduled for that day count, and habits created later never lower an earlier day.
    static func dailyConsistency(habits: [Habit], logs: [HabitLog], on day: Date, calendar: Calendar = .current) -> Double {
        HabitRules.consistency(entries(habits, logs: logs, calendar: calendar), day: dayKey(day, calendar: calendar))
    }
    static func entries(_ habits: [Habit], logs: [HabitLog], calendar: Calendar = .current) -> [HabitRules.Entry] {
        var counts: [UUID: [String: Int]] = [:]
        for log in logs { counts[log.habitID, default: [:]][log.dayKey, default: 0] += log.count }
        return habits.map { HabitRules.Entry(rule: $0.frequencyRule, target: $0.target, createdDay: dayKey(DayStart.shifted($0.createdAt), calendar: calendar), counts: counts[$0.id] ?? [:]) }
    }
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func overlaps(_ start: Date, _ end: Date, _ otherStart: Date, _ otherEnd: Date) -> Bool { start < otherEnd && otherStart < end }
    static func consistencySeries(habits: [Habit], logs: [HabitLog], ending: Date, days: Int, calendar: Calendar = .current, tasks: [PlannerTask] = [], includeTasks: Bool = true) -> [Double] {
        let inputs = entries(habits, logs: logs, calendar: calendar)
        // Each task is filed under its day once (the day it was finished, else its date), rather than
        // being looked at again for every day shown.
        var planned: [String: Int] = [:], finished: [String: Int] = [:]
        if includeTasks {
            for task in tasks where !task.note {
                guard let key = task.completedAt.map({ dayKey(DayStart.shifted($0), calendar: calendar) }) ?? task.day else { continue }
                planned[key, default: 0] += 1
                if task.completedAt != nil { finished[key, default: 0] += 1 }
            }
        }
        return (0..<max(0, days)).reversed().map { offset in
            let key = dayKey(calendar.date(byAdding: .day, value: -offset, to: ending)!, calendar: calendar)
            let active = inputs.filter { ($0.createdDay.map { $0 <= key } ?? true) && HabitRules.scheduledOn(rule: $0.rule, day: key) }
            let habitDone = active.reduce(0.0) { sum, entry in
                sum + min(1, Double(max(0, entry.counts[key] ?? 0)) / Double(HabitRules.dailyTarget(rule: entry.rule, target: entry.target)))
            }
            let total = active.count + (planned[key] ?? 0)
            return total == 0 ? 0 : (habitDone + Double(finished[key] ?? 0)) / Double(total)
        }
    }
    /// The first day anything was planned or done: a habit's start, a check-in, or a task's day or
    /// completion. Read from the planner itself, so every synced device agrees. Never later than `today`.
    static func firstDay(habits: [Habit], logs: [HabitLog], tasks: [PlannerTask], today: String = PlannerLogic.today) -> String {
        var first = today
        for habit in habits { first = min(first, plannerDay(habit.createdAt)) }
        for log in logs where log.count > 0 { first = min(first, log.dayKey) }
        for task in tasks where !task.note {
            if let done = task.completedAt { first = min(first, plannerDay(done)) }
            if let day = task.day { first = min(first, day) }
        }
        return first
    }
    /// The days Recent progress shows: the last `count` days, or, in someone's first days, a run of
    /// `count` days starting on their first day (the days still ahead show as not yet happened).
    static func progressDays(firstDay: String, today: String, count: Int) -> [String] {
        let start = max(HabitRules.addDays(today, -(count - 1)), min(firstDay, today))
        return (0..<count).map { HabitRules.addDays(start, $0) }
    }
    static func dailyProgress(_ habit: Habit, logs: [HabitLog], at date: Date, calendar: Calendar = .current) -> Int {
        max(0, counts(habit, logs: logs)[dayKey(date, calendar: calendar)] ?? 0)
    }
    static func dailyTarget(_ habit: Habit) -> Int { HabitRules.dailyTarget(rule: habit.frequencyRule, target: habit.target) }
    /// Check-ins for one habit by local day key.
    static func counts(_ habit: Habit, logs: [HabitLog]) -> [String: Int] {
        logs.reduce(into: [:]) { result, log in if log.habitID == habit.id { result[log.dayKey, default: 0] += log.count } }
    }
    /// Every habit's check-ins by day, read from the logs once. Screens with many rows use this
    /// instead of scanning all the logs again for each row.
    static func countsByHabit(_ logs: [HabitLog]) -> [UUID: [String: Int]] {
        var result: [UUID: [String: Int]] = [:]
        for log in logs { result[log.habitID, default: [:]][log.dayKey, default: 0] += log.count }
        return result
    }
    static func checkedToday(_ habit: Habit, logs: [HabitLog], at date: Date, calendar: Calendar = .current) -> Bool {
        checkedToday(habit, counts: counts(habit, logs: logs), at: date, calendar: calendar)
    }
    static func checkedToday(_ habit: Habit, counts: [String: Int], at date: Date, calendar: Calendar = .current) -> Bool {
        HabitRules.checked(rule: habit.frequencyRule, target: habit.target, counts: counts, day: dayKey(date, calendar: calendar))
    }
    /// Check-ins in the current period: the day, or the week for weekly habits.
    static func progress(_ habit: Habit, logs: [HabitLog], at date: Date, calendar: Calendar = .current) -> Int {
        progress(habit, counts: counts(habit, logs: logs), at: date, calendar: calendar)
    }
    static func progress(_ habit: Habit, counts: [String: Int], at date: Date, calendar: Calendar = .current) -> Int {
        HabitRules.periodProgress(rule: habit.frequencyRule, counts: counts, day: dayKey(date, calendar: calendar), weekStart: HabitRules.weekStart(calendar))
    }
    static func isDue(_ habit: Habit, logs: [HabitLog], at date: Date, calendar: Calendar = .current) -> Bool {
        isDue(habit, counts: counts(habit, logs: logs), at: date, calendar: calendar)
    }
    static func isDue(_ habit: Habit, counts: [String: Int], at date: Date, calendar: Calendar = .current) -> Bool {
        HabitRules.due(rule: habit.frequencyRule, target: habit.target, counts: counts, day: dayKey(date, calendar: calendar), weekStart: HabitRules.weekStart(calendar))
    }
    /// "X of the last 7 days". Missed days are never counted against anything.
    static func checkedDays(_ habit: Habit, logs: [HabitLog], ending date: Date, days: Int = 7, calendar: Calendar = .current) -> Int {
        checkedDays(habit, counts: counts(habit, logs: logs), ending: date, days: days, calendar: calendar)
    }
    static func checkedDays(_ habit: Habit, counts: [String: Int], ending date: Date, days: Int = 7, calendar: Calendar = .current) -> Int {
        HabitRules.checkedDays(rule: habit.frequencyRule, target: habit.target, counts: counts, day: dayKey(date, calendar: calendar), days: days)
    }
    /// For example "Weekdays · 1 of 1 today" or "2 of 3 this week", as on Windows.
    static func detail(_ habit: Habit, logs: [HabitLog], at date: Date) -> String {
        detail(habit, counts: counts(habit, logs: logs), at: date)
    }
    static func detail(_ habit: Habit, counts: [String: Int], at date: Date) -> String {
        if habit.isAvoid {
            let day = dayKey(date)
            if HabitRules.slipped(rule: habit.frequencyRule, counts: counts, day: day) { return "Slipped today" }
            let ticked = HabitRules.checked(rule: habit.frequencyRule, target: 1, counts: counts, day: day)
            let run = HabitRules.streak(rule: habit.frequencyRule, target: 1, counts: counts, day: ticked ? day : HabitRules.addDays(day, -1), weekStart: HabitRules.weekStart())
            return HabitRules.avoidDetail(ticked: ticked, run: run)
        }
        let schedule = HabitRules.schedule(habit.frequencyRule)
        let unit = HabitRules.period(schedule)
        // A weekdays habit on Saturday (or weekends on a weekday) isn't due: say so instead of "0 of 1 today".
        if unit == nil, !HabitRules.isCounter(habit.frequencyRule), !HabitRules.scheduledOn(rule: habit.frequencyRule, day: dayKey(date)) {
            return HabitRules.label(schedule) + ", not today"
        }
        let count = "\(progress(habit, counts: counts, at: date)) of \(habit.target) \(unit.map { "this " + $0 } ?? "today")"
        return schedule == "DAILY" || unit != nil ? count : HabitRules.label(schedule) + ", " + count
    }

    /// Today's sort choices, in menu order. Mirrors OrbitPlanner.TODAY_SORTS on Mac and Windows.
    static let todaySorts: [(id: String, name: String)] = [
        ("time", "By time"), ("category", "By category"), ("rule", "By @rule"), ("added", "Recently added"), ("title", "A–Z"),
    ]

    /// Today's usual order: timed tasks at their time, then the rest as arranged.
    static func byTime(_ a: PlannerTask, _ b: PlannerTask) -> Bool {
        if a.hasTime != b.hasTime { return a.hasTime }
        if a.hasTime, let x = a.dueDate, let y = b.dueDate, x != y { return x < y }
        return a.sortOrder < b.sortOrder
    }

    /// Task categories as dropdowns: each category that holds any of `tasks`, in `categories` order, with its
    /// open tasks (in time order), how many are done and how many are under way. Tasks without a category
    /// are left out.
    static func categoryGroups(_ tasks: [PlannerTask], categories: [(id: UUID, name: String)], includeEmpty: Bool = false)
        -> [(id: UUID, name: String, open: [PlannerTask], done: Int, started: Int, total: Int)] {
        categories.compactMap { category in
            let members = tasks.filter { $0.listID == category.id }
            guard !members.isEmpty || includeEmpty else { return nil }
            let open = members.filter { $0.completedAt == nil }.sorted(by: byTime)
            return (category.id, category.name, open, members.count - open.count, open.filter { $0.startedAt != nil }.count, members.count)
        }
    }
    /// How full a category's ring is: each finished task counts whole, each one under way counts half.
    static func categoryFraction(done: Int, started: Int, total: Int) -> Double {
        total == 0 ? 0 : (Double(done) + Double(started) / 2) / Double(total)
    }

    /// Today's open tasks for a sort; a nil name is one plain list. category: each category in
    /// `categories` order, then "No category"; rule: under each task's first @tag (tags in `ruled`
    /// order first, then A–Z), then "No @tag"; both keep time order inside a group. added: newest
    /// first; title: A–Z. Mirrors OrbitPlanner.todayGroups on Mac and Windows.
    static func todayGroups(_ open: [PlannerTask], sort: String, categories: [(id: UUID, name: String)], ruled: [String])
        -> [(name: String?, items: [PlannerTask])] {
        let timed = open.sorted(by: byTime)
        switch sort {
        case "added":
            return [(nil, open.sorted { a, b in
                let x = a.createdAt ?? .distantPast, y = b.createdAt ?? .distantPast
                return x != y ? x > y : byTime(a, b)
            })]
        case "title":
            return [(nil, open.sorted { a, b in
                let order = a.title.localizedStandardCompare(b.title)
                return order != .orderedSame ? order == .orderedAscending : byTime(a, b)
            })]
        case "category":
            let known = Set(categories.map(\.id))
            let groups = categories.map { c in (name: Optional(c.name), items: timed.filter { $0.listID == c.id }) }
                + [(name: Optional("No category"), items: timed.filter { $0.listID.map { !known.contains($0) } ?? true })]
            return groups.filter { !$0.items.isEmpty }
        case "rule":
            let first: (PlannerTask) -> String? = { SomedayRules.tagRanges(in: $0.title).first?.tag }
            let found = Array(Set(timed.compactMap(first)))
            var seen = Set<String>()
            let ruledFound = ruled.filter { found.contains($0) && seen.insert($0).inserted }
            let order = ruledFound + found.filter { !ruledFound.contains($0) }.sorted()
            let groups = order.map { tag in (name: Optional("@" + tag), items: timed.filter { first($0) == tag }) }
                + [(name: Optional("No @tag"), items: timed.filter { first($0) == nil })]
            return groups.filter { !$0.items.isEmpty }
        default:
            return [(nil, timed)]
        }
    }
}
