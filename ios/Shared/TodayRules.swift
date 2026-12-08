import Foundation
import SwiftData

/// What belongs on Today, and the moves between Today, Someday and categories.
/// Mirrors windows/ui/planner.js; cases in shared/test-cases/today.json.
enum TodayRules {
    /// The built-in Someday list has the same ID on every device, so creating it twice never conflicts.
    static let somedayID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    struct Item { var day: String?; var completedDay: String?; var someday: Bool; var deadline: String? = nil }

    /// Today shows items dated today or earlier that are still open, plus anything finished today.
    /// Another day shows open items dated that day and items completed that day.
    /// Undated and Someday items never appear.
    static func onDay(_ item: Item, day: String, today: String) -> Bool {
        // A task due today or overdue is on Today wherever it is planned (even undated or in Someday).
        if day == today, item.completedDay == nil, let due = item.deadline, due <= today { return true }
        guard !item.someday, let date = item.day else { return false }
        if let completed = item.completedDay { return completed == day }
        return day == today ? date <= day : date == day
    }
    static func isOverdue(_ item: Item, today: String) -> Bool {
        !item.someday && item.completedDay == nil && (item.day.map { $0 < today } ?? false)
    }
    static func item(_ task: PlannerTask) -> Item {
        Item(day: task.day, completedDay: task.completedAt.map { PlannerLogic.plannerDay($0) }, someday: task.listID == somedayID, deadline: task.deadline)
    }
    /// "from Tue" within the last week, otherwise "from Oct 12".
    static func overdueLabel(_ day: String, today: String) -> String {
        guard let date = HabitRules.date(day), let now = HabitRules.date(today) else { return "" }
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let recent = utc.dateComponents([.day], from: date, to: now).day ?? 99 < 7
        var style: Date.FormatStyle = recent ? .dateTime.weekday(.abbreviated) : .dateTime.month(.abbreviated).day()
        style.timeZone = utc.timeZone
        return "from " + date.formatted(style)
    }

    /// How close a task's due date is: past, today, within the next 6 days, or later.
    enum DeadlineState: String { case overdue, today, soon, later }
    /// A task's optional due date ("YYYY-MM-DD"), apart from the day it is planned for: "Due Fri",
    /// "Due today", "Overdue since Nov 20". Mirrors windows/ui/planner.js `deadlineLabel`; cases in
    /// shared/test-cases/deadlines.json.
    static func deadlineLabel(_ deadline: String?, today: String) -> (text: String, state: DeadlineState)? {
        guard let deadline, deadline.count == 10, let due = HabitRules.date(deadline), let now = HabitRules.date(today) else { return nil }
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let days = utc.dateComponents([.day], from: now, to: due).day ?? 0
        let parts = deadline.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]) else { return nil }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let date = "\(months[parts[1] - 1]) \(parts[2])" + (deadline.prefix(4) == today.prefix(4) ? "" : ", \(parts[0])")
        if days < 0 { return ("Overdue since " + date, .overdue) }
        if days == 0 { return ("Due today", .today) }
        if days == 1 { return ("Due tomorrow", .soon) }
        if days < 7 { return ("Due " + weekdays[utc.component(.weekday, from: due) - 1], .soon) }
        return ("Due " + date, .later)
    }
}

@MainActor extension TodayRules {
    static func ensureSomeday(_ context: ModelContext) throws {
        let id = somedayID
        guard try context.fetch(FetchDescriptor<TaskList>(predicate: #Predicate { $0.id == id })).isEmpty else { return }
        let list = TaskList(name: "Someday", color: "lavender", sortOrder: -1); list.id = id
        context.insert(list)
    }
    /// Moves a task to `day`, keeping its time of day and reminder offsets. Someday items leave Someday.
    static func moveToDay(_ task: PlannerTask, day: Date, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: day)
        if task.hasTime, let old = task.dueDate {
            let clock = calendar.dateComponents([.hour, .minute], from: old)
            let next = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: start)!
            task.reminders = task.reminders.map { next.addingTimeInterval($0.timeIntervalSince(old)) }
            task.schedule(next, hasTime: true)
        } else { task.schedule(start, hasTime: false, calendar: calendar) }
        if task.listID == somedayID { task.listID = nil }
        task.updatedAt = .now
    }
    /// Files a task in a category (or Someday) with no date or reminders, so it leaves Today.
    static func moveToList(_ task: PlannerTask, listID: UUID) {
        task.schedule(nil, hasTime: false); task.reminders = []; task.listID = listID; task.updatedAt = .now
    }
    /// Someday: no date, no reminders, never on Today.
    static func moveToSomeday(_ task: PlannerTask, in context: ModelContext) throws {
        try ensureSomeday(context); moveToList(task, listID: somedayID)
    }
}
