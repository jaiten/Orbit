import Foundation
import SwiftData

/// Saves a quick add result. Used by quick capture, the Add to Orbit intent and the share extension,
/// so text becomes the same task or habit wherever it is entered.
@MainActor enum QuickAddSaver {
    /// - Parameters:
    ///   - listID: the list being viewed, if any; a #list in the text or "someday" wins.
    ///   - notes: extra text for a task, such as a shared web address.
    @discardableResult
    static func save(_ result: QuickAddResult, listID: UUID? = nil, notes: String = "", in context: ModelContext) throws -> String {
        guard !result.title.isEmpty else { throw CocoaError(.validationMissingMandatoryProperty) }
        var result = result.keptWhole(in: listID)
        if result.kind == .habit, !notes.isEmpty {
            // A habit has nowhere to keep a shared link, so it becomes a repeating task instead.
            result.repeats = ["WEEKLY": "weekly", "MONTHLY": "monthly", "WEEKDAYS": "weekdays"][result.schedule ?? ""] ?? "daily"
            result.kind = .task; result.schedule = nil
            result.date = result.date ?? PlannerLogic.today
        }
        if result.kind == .habit {
            // Anything that repeats is a habit; a time becomes its reminder.
            let habit = Habit(title: result.title, frequencyRule: result.schedule ?? "DAILY", color: try nextHabitColor(in: context))
            habit.reminderMinutes = result.time
            context.insert(habit)
        } else {
            let start = result.date.flatMap { QuickAdd.start(of: $0, time: result.time) }
            let task = PlannerTask(title: result.title, dueDate: start, hasTime: start != nil && result.time != nil, listID: try list(for: result, viewing: listID, in: context))
            task.notes = notes
            task.deadline = result.deadline
            if result.repeats != nil, task.listID != TodayRules.somedayID { task.repeats = result.repeats; task.repeatEvery = result.every }
            if task.hasTime, let minutes = result.duration { task.durationMinutes = minutes }
            task.subtasks = result.steps.map { Subtask(id: UUID(), title: $0, completed: false) }
            // Start & finish, learned from similar earlier tasks (or a rule word): on from the second time.
            if TaskProgress.learned(for: result.title, in: context) == .auto { task.progressTracking = true }
            // "Shopping: milk, eggs" is a category with two tasks, never a task with steps.
            if try StepCategories.convert([task], in: context, opening: true) > 0 { try Mutations.save(context); return QuickAdd.describe(result) }
            context.insert(task)
            if task.listID == TodayRules.somedayID { try TodayRules.moveToSomeday(task, in: context) }
        }
        try Mutations.save(context)
        return QuickAdd.describe(result)
    }

    /// Saves long text as a note: an undated page in Notes, never a to-do.
    @discardableResult
    static func saveNote(_ text: String, title: String = "", listID: UUID? = nil, in context: ModelContext) throws -> PlannerTask {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw CocoaError(.validationMissingMandatoryProperty) }
        let note = PlannerTask(title: title.trimmingCharacters(in: .whitespacesAndNewlines), listID: listID)
        note.isNote = true; note.notes = body
        context.insert(note)
        if listID == TodayRules.somedayID { try TodayRules.ensureSomeday(context) }
        try Mutations.save(context)
        return note
    }

    /// A new habit's default colour, so habits mix (HabitRules.nextColor over existing habits, oldest first).
    /// `adding` are colours of habits about to be inserted.
    static func nextHabitColor(in context: ModelContext, adding: [String] = []) throws -> String {
        let habits = try context.fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.createdAt)]))
        return HabitRules.nextColor(habits.map(\.color) + adding)
    }

    /// Someday wins; then a #list (created when new); then the list being viewed; then a category
    /// suggested from similar earlier tasks. A dated item can't stay in Someday.
    static func list(for result: QuickAddResult, viewing listID: UUID?, in context: ModelContext) throws -> UUID? {
        if result.someday { try TodayRules.ensureSomeday(context); return TodayRules.somedayID }
        if let name = result.list {
            let lists = try context.fetch(FetchDescriptor<TaskList>(sortBy: [SortDescriptor(\.sortOrder)]))
            if let existing = lists.first(where: { $0.isUserCategory && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return existing.id }
            let list = TaskList(name: name, sortOrder: lists.count, kind: "tasks"); context.insert(list); return list.id
        }
        if listID == TodayRules.somedayID && result.date != nil { return nil }
        if listID == TodayRules.somedayID { try TodayRules.ensureSomeday(context) }
        return listID ?? CategorySuggestion.suggest(for: result, in: context)?.id
    }
}
