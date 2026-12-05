import Foundation
import SwiftData

@Model final class TaskList {
    /// Nil keeps legacy shared groups readable; new groups belong to one feature.
    var kind: String? = nil
    var isNoteSection: Bool { kind != "tasks" && kind != "group" && id != TodayRules.somedayID }
    var isTaskCategory: Bool { kind != "notes" }
    /// A category the user made (not the built-in Someday list).
    var isUserCategory: Bool { isTaskCategory && id != TodayRules.somedayID }
    /// A note section whose pages need Face ID or the passcode (the password on Windows).
    var locked: Bool? = nil
    /// A note section whose pages show without their titles or text in lists and search.
    var hidden: Bool? = nil

    @Attribute(.unique) var id: UUID
    var name: String
    var color: String
    var sortOrder: Int
    var updatedAt: Date
    init(name: String, color: String = "sage", sortOrder: Int = 0, kind: String? = nil) {
        self.kind = kind
        id = UUID(); self.name = name; self.color = color
        self.sortOrder = sortOrder; updatedAt = .now
    }
}

@Model final class PlannerTask {
    var conversionData: String? = nil
    var progressTracking: Bool? = nil
    var startedAt: Date? = nil
    /// A note: a titled page of text in Notes, never a to-do. Nil on older records means a task.
    var isNote: Bool? = nil
    var noteIcon: String? = nil
    /// A note that needs Face ID or the passcode (the password on Windows) to open. Nil means unlocked.
    var locked: Bool? = nil
    /// An optional due date ("YYYY-MM-DD"), separate from the day the task is planned for. Nil means none.
    var deadline: String? = nil
    /// A recurring task's rule ("daily", "weekdays", "weekly", "monthly", "yearly") and how many of them
    /// apart (`repeatEvery`); synced as `repeat`. Ticking it off makes the next copy (RepeatRules).
    var repeats: String? = nil
    var repeatEvery: Int? = nil
    /// "Remind me the day before" the due date (9 AM). Nil means off.
    var remindDue: Bool? = nil
    var photoData: String? = nil
    /// When the task was added (Mac/Windows sort by it). Nil on tasks from before it was recorded.
    var createdAt: Date? = nil
    @Attribute(.unique) var id: UUID
    var title: String
    var notes: String
    var listID: UUID?
    /// Timed tasks: the absolute start. All-day tasks: local midnight of `localDate`, kept as a cache.
    var dueDate: Date?
    /// All-day tasks: the floating local calendar day ("YYYY-MM-DD") from the device that set it.
    var localDate: String? = nil
    var hasTime: Bool
    var durationMinutes: Int
    var reminders: [Date]
    var recurrenceRule: String
    var priority: Int
    var tags: [String]
    var subtasks: [Subtask]
    var completedAt: Date?
    var nextOccurrenceID: UUID?
    var sortOrder: Int
    var updatedAt: Date
    init(title: String, dueDate: Date? = nil, hasTime: Bool = false, listID: UUID? = nil) {
        id = UUID(); self.title = title; notes = ""; self.listID = listID
        self.dueDate = dueDate; self.hasTime = hasTime; durationMinutes = 60
        if !hasTime { localDate = dueDate.map { PlannerLogic.dayKey($0) } }
        reminders = []; recurrenceRule = ""; priority = 0; tags = []; subtasks = []
        completedAt = nil; sortOrder = 0; updatedAt = .now; createdAt = .now
    }
}

struct Subtask: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var completed = false
}

@Model final class Habit {
    var conversionData: String? = nil
    @Attribute(.unique) var id: UUID
    var title: String
    /// DAILY, WEEKDAYS, WEEKENDS, WEEKLY or MONTHLY (or COUNTER); target is completions in the calendar
    /// period: a day, or the week or month for weekly and monthly habits.
    var frequencyRule: String
    var target: Int
    var color: String
    var icon: String
    var reminderMinutes: Int?
    var nudgeMinutes: Int?
    /// A counter's optional daily goal, and whether it is "atLeast" (the default) or "atMost".
    var goal: Int? = nil
    var goalKind: String? = nil
    var createdAt: Date
    var updatedAt: Date
    init(title: String, frequencyRule: String = "DAILY", target: Int = 1,
         color: String = "sage", icon: String = "automatic") {
        id = UUID(); self.title = title; self.frequencyRule = frequencyRule
        self.target = target; self.color = color; self.icon = icon
        createdAt = .now; updatedAt = .now
    }
}

@Model final class HabitLog {
    @Attribute(.unique) var id: UUID
    var habitID: UUID
    /// Local calendar day, not a UTC midnight timestamp.
    var dayKey: String
    var count: Int
    var updatedAt: Date
    init(habitID: UUID, dayKey: String, count: Int = 1) {
        id = UUID(); self.habitID = habitID; self.dayKey = dayKey
        self.count = count; updatedAt = .now
    }
}

@Model final class IdeaPrompt {
    @Attribute(.unique) var id: UUID
    var text: String
    var shownAt: Date?
    var dismissed: Bool
    var updatedAt: Date
    init(text: String) {
        id = UUID(); self.text = text; dismissed = false; updatedAt = .now
    }
}

extension Habit {
    /// A counter adds one on every tap and has no target (HabitRules.counter).
    var isCounter: Bool { HabitRules.isCounter(frequencyRule) }
    /// Kept every day unless a slip is logged (HabitRules.avoid).
    var isAvoid: Bool { HabitRules.isAvoid(frequencyRule) }
}

extension PlannerTask {
    var note: Bool { isNote == true }
    /// The task's local calendar day ("YYYY-MM-DD"), or nil when it has no date.
    /// All-day tasks keep their floating day in any time zone; timed tasks use the local day of their instant.
    var day: String? { hasTime ? dueDate.map { PlannerLogic.dayKey($0) } : localDate ?? dueDate.map { PlannerLogic.dayKey($0) } }

    /// Sets the date: an instant when `hasTime`, otherwise the local calendar day of `date`.
    func schedule(_ date: Date?, hasTime: Bool, calendar: Calendar = .current) {
        guard let date else { dueDate = nil; localDate = nil; self.hasTime = false; return }
        self.hasTime = hasTime
        dueDate = hasTime ? date : calendar.startOfDay(for: date)
        localDate = hasTime ? nil : PlannerLogic.dayKey(date, calendar: calendar)
    }
    /// Sets a floating all-day date.
    func schedule(day: String, calendar: Calendar = .current) {
        hasTime = false; localDate = day; dueDate = QuickAdd.start(of: day, time: nil, calendar: calendar)
    }
}
