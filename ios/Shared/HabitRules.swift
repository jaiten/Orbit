import Foundation

/// Habit schedule rules on floating calendar days ("YYYY-MM-DD"), shared with Windows
/// (windows/ui/habits.js) and checked against shared/test-cases/habits.json.
/// Day arithmetic uses a UTC Gregorian calendar purely as a calendar, so daylight-saving
/// changes never shift a day.
enum HabitRules {
    static let schedules = ["DAILY", "WEEKDAYS", "WEEKENDS", "WEEKLY", "MONTHLY"]
    /// "week" or "month" for habits counted towards a target over their week or calendar month, else nil.
    static func period(_ rule: String) -> String? { ["WEEKLY": "week", "MONTHLY": "month"][schedule(rule)] }
    /// A counter is a habit with no target: every tap adds one to the day's count ("no phone in the
    /// washroom: 3 today"). It is never due, never checked and never part of progress, streaks or
    /// reminders; its check-ins are simply how many times it happened that day. Same as Windows.
    static let counter = "COUNTER"
    static func isCounter(_ rule: String) -> Bool { rule == counter }
    /// An avoid habit ("no alcohol") is ticked off like a daily habit, usually at night once the day is kept.
    /// A slip is the day's count set to -1 (`slip`): that day is failed, can't be ticked, and ends the streak. Same as Windows.
    static let avoid = "AVOID"
    static let slip = -1
    static func isAvoid(_ rule: String) -> Bool { rule == avoid }
    /// A counter's optional goal: at least `goal` a day ("met" once reached) or at most ("over" once passed).
    /// nil without a goal, else "met", "short", "within" or "over". Same as Windows.
    static func goalState(rule: String, goal: Int?, kind: String?, count: Int) -> String? {
        guard isCounter(rule), let goal, goal > 0 else { return nil }
        if kind == "atMost" { return count > goal ? "over" : "within" }
        return count >= goal ? "met" : "short"
    }
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c
    }()

    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
    static func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    static func addDays(_ key: String, _ days: Int) -> String {
        guard let date = date(key), let moved = calendar.date(byAdding: .day, value: days, to: date) else { return key }
        return self.key(moved)
    }
    /// 0 = Sunday … 6 = Saturday, matching JavaScript's Date#getDay.
    static func weekday(_ key: String) -> Int {
        date(key).map { calendar.component(.weekday, from: $0) - 1 } ?? 0
    }
    static func weekStartKey(_ key: String, weekStart: Int) -> String {
        addDays(key, -((weekday(key) - weekStart + 7) % 7))
    }
    /// First day of the calendar month containing `key`, and of the months either side.
    static func monthStartKey(_ key: String) -> String { String(key.prefix(8)) + "01" }
    static func addMonths(_ key: String, _ months: Int) -> String {
        guard let date = date(monthStartKey(key)), let moved = calendar.date(byAdding: .month, value: months, to: date) else { return key }
        return self.key(moved)
    }
    /// The device's first weekday in the same numbering (0 = Sunday).
    static func weekStart(_ calendar: Calendar = .current) -> Int { calendar.firstWeekday - 1 }

    /// A day in the period before `day`'s: yesterday, or for a weekly or monthly habit a day of last week or month.
    static func previousPeriod(_ rule: String, before day: String) -> String {
        switch period(rule) {
        case "week": return addDays(day, -7)
        case "month": return addDays(String(day.prefix(8)) + "01", -1)
        default: return addDays(day, -1)
        }
    }
    static func schedule(_ rule: String) -> String { schedules.contains(rule) ? rule : "DAILY" }
    static func label(_ rule: String) -> String {
        if isCounter(rule) { return "Counter" }
        if isAvoid(rule) { return "Avoid" }
        return ["DAILY": "Daily", "WEEKDAYS": "Weekdays", "WEEKENDS": "Weekends", "WEEKLY": "Weekly", "MONTHLY": "Monthly"][schedule(rule)]!
    }
    static let colors = ["sage", "lavender", "clay", "honey", "teal", "rose", "blue", "plum"]
    /// A new habit's default colour, so habits mix: the least used so far, never the newest habit's,
    /// trying colours in order after the newest one. `existing` is habit colours, oldest first. Same as Windows.
    static func nextColor(_ existing: [String]) -> String {
        var counts = Dictionary(uniqueKeysWithValues: colors.map { ($0, 0) })
        for color in existing where counts[color] != nil { counts[color]! += 1 }
        let last = existing.last
        let start = last.flatMap { colors.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        let order = colors.indices.map { colors[(start + $0) % colors.count] }
        let fewest = colors.map { counts[$0]! }.min() ?? 0
        return order.first { counts[$0] == fewest && $0 != last } ?? order.first { $0 != last } ?? "sage"
    }
    static func dailyTarget(rule: String, target: Int) -> Int { period(rule) != nil ? 1 : max(1, target) }
    static func scheduledOn(rule: String, day: String) -> Bool {
        if isCounter(rule) { return false }
        switch schedule(rule) {
        case "WEEKDAYS": return (1...5).contains(weekday(day))
        case "WEEKENDS": return [0, 6].contains(weekday(day))
        default: return true
        }
    }

    /// `counts` holds this habit's check-ins by day key.
    static func checked(rule: String, target: Int, counts: [String: Int], day: String) -> Bool {
        return !isCounter(rule) && (counts[day] ?? 0) >= dailyTarget(rule: rule, target: target)
    }
    /// An avoid habit marked as slipped on `day`.
    static func slipped(rule: String, counts: [String: Int], day: String) -> Bool { isAvoid(rule) && (counts[day] ?? 0) < 0 }
    /// An avoid habit's line: "Kept 5 days" once ticked, else the run so far ("4 days in a row") or "Tick off tonight".
    /// `run` is the streak through today when ticked, else through yesterday.
    static func avoidDetail(ticked: Bool, run: Int) -> String {
        if ticked { return run <= 1 ? "Kept today" : "Kept \(run) days" }
        return run > 0 ? "\(run) \(run == 1 ? "day" : "days") in a row" : "Tick off tonight"
    }
    /// How many times in the `days` days ending with `day` (a counter's "12 in 7 days").
    static func countOver(counts: [String: Int], day: String, days: Int = 7) -> Int {
        (0..<days).reduce(0) { $0 + (counts[addDays(day, -$1)] ?? 0) }
    }
    static func periodProgress(rule: String, counts: [String: Int], day: String, weekStart: Int) -> Int {
        guard let unit = period(rule) else { return max(0, counts[day] ?? 0) }
        let start = unit == "month" ? monthStartKey(day) : weekStartKey(day, weekStart: weekStart)
        let end = unit == "month" ? addMonths(day, 1) : addDays(start, 7)
        return counts.filter { $0.key >= start && $0.key < end }.reduce(0) { $0 + $1.value }
    }
    /// Shown on days it is scheduled; a weekly or monthly habit stops asking once its period's target is met.
    static func due(rule: String, target: Int, counts: [String: Int], day: String, weekStart: Int) -> Bool {
        guard scheduledOn(rule: rule, day: day) else { return false }
        guard period(rule) != nil else { return true }
        return checked(rule: rule, target: target, counts: counts, day: day)
            || periodProgress(rule: rule, counts: counts, day: day, weekStart: weekStart) < max(1, target)
    }
    /// One habit's inputs for consistency: its schedule, the day it was created and its check-ins by day.
    struct Entry { var rule: String; var target: Int; var createdDay: String?; var counts: [String: Int] }
    /// Share of habits scheduled on `day` (and created by then) that were checked, with partial
    /// credit for daily targets; a weekly habit counts a check-in on that day. No habits gives 0.
    static func consistency(_ habits: [Entry], day: String) -> Double {
        let active = habits.filter { ($0.createdDay.map { $0 <= day } ?? true) && scheduledOn(rule: $0.rule, day: day) }
        guard !active.isEmpty else { return 0 }
        return active.reduce(0.0) { sum, habit in
            let count = max(0, habit.counts[day] ?? 0)
            return sum + min(1, Double(count) / Double(dailyTarget(rule: habit.rule, target: habit.target)))
        } / Double(active.count)
    }
    /// Scheduled days checked in a row ending on `day` (unscheduled days are skipped), or for a weekly
    /// habit, weeks in a row that met the weekly target. Cases: shared/test-cases/streaks.json.
    static func streak(rule: String, target: Int, counts: [String: Int], day: String, weekStart: Int) -> Int {
        var count = 0
        if isCounter(rule) { return 0 }
        if schedule(rule) == "WEEKLY" {
            var week = weekStartKey(day, weekStart: weekStart)
            while count < 520, periodProgress(rule: rule, counts: counts, day: week, weekStart: weekStart) >= max(1, target) {
                count += 1; week = addDays(week, -7)
            }
            return count
        }
        if schedule(rule) == "MONTHLY" {
            var month = monthStartKey(day)
            while count < 120, periodProgress(rule: rule, counts: counts, day: month, weekStart: weekStart) >= max(1, target) {
                count += 1; month = addMonths(month, -1)
            }
            return count
        }
        var current = day
        for _ in 0..<3660 {
            defer { current = addDays(current, -1) }
            if !scheduledOn(rule: rule, day: current) { continue }
            if !checked(rule: rule, target: target, counts: counts, day: current) { break }
            count += 1
        }
        return count
    }
    /// "7 days in a row" (or weeks, or months) when a streak lands exactly on a milestone, otherwise nil.
    static func milestone(rule: String, streak: Int) -> String? {
        let unit = period(rule) ?? "day"
        let marks = ["day": [7, 14, 30, 50, 100, 200, 365], "week": [4, 8, 12, 26, 52], "month": [3, 6, 12, 24]][unit]!
        return marks.contains(streak) ? "\(streak) \(unit)s in a row" : nil
    }
    /// Days checked in the `days` days ending with `day`. Missed days only lower the count.
    static func checkedDays(rule: String, target: Int, counts: [String: Int], day: String, days: Int = 7) -> Int {
        (0..<days).filter { checked(rule: rule, target: target, counts: counts, day: addDays(day, -$0)) }.count
    }
}
