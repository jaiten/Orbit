import Foundation
import SwiftData

/// Steps are not a second kind of group: an open task with steps becomes a category of the same name, each step
/// a task in it with the same day, due date and repeat. The task itself goes unless it holds something of its own
/// (notes, photos, a time, reminders), when it stays in the category. @tags move from the name to each task, so
/// their rules still apply. New IDs come from the records alone, so two devices doing this to the same task make
/// the same records. Mirrors `stepsToCategories` in windows/ui/conversions.js; cases in
/// shared/test-cases/step-categories.json.
@MainActor enum StepCategories {
    /// Whether an open task still has a step to do, so it is due to become a category.
    static func due(_ task: PlannerTask) -> Bool {
        guard !task.isDeleted, task.completedAt == nil, !task.note else { return false }
        return task.subtasks.contains { !$0.completed && !trimmed($0.title).isEmpty }
    }

    /// Converts the tasks that are due, without saving. Ones awaiting conflict review are left alone. A task that
    /// was never inserted (quick add) is inserted only if it stays.
    /// `opening` unfolds the category on Today and Tasks, so what was just typed is in view.
    @discardableResult static func convert(_ tasks: [PlannerTask], in context: ModelContext, opening: Bool = false) throws -> Int {
        let ready = tasks.filter(due).sorted { $0.id.uuidString < $1.id.uuidString }
        guard !ready.isEmpty else { return 0 }
        let conflicted = Set(try context.fetch(FetchDescriptor<SyncEntry>(predicate: #Predicate { $0.conflict != nil })).map(\.key))
        var lists = try context.fetch(FetchDescriptor<TaskList>(sortBy: [SortDescriptor(\.sortOrder)]))
        var converted = 0
        for task in ready where !conflicted.contains("tasks/" + task.id.uuidString.lowercased()) {
            converted += 1
            let title = trimmed(task.title), tags = SomedayRules.tagRanges(in: title)
            let words = tags.map { String(title[$0.range]) }
            var name = title
            for tag in tags.reversed() { name.removeSubrange(tag.range) }
            name = trimmed(name.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression))
            if name.isEmpty { name = title }
            let stamp = task.updatedAt
            let category: TaskList
            if let existing = lists.first(where: { $0.isUserCategory && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                category = existing
            } else {
                category = TaskList(name: name, sortOrder: lists.count, kind: "tasks")
                category.id = task.id; category.updatedAt = stamp
                context.insert(category); lists.append(category)
            }
            if opening { CategoryExpansion.open(category.id) }
            let steps = task.subtasks.filter { !trimmed($0.title).isEmpty }
            for (index, step) in steps.enumerated() {
                var id = step.id
                if let taken = try find(id, in: context) {
                    // Already made, by another device or an earlier pass.
                    if taken.listID == category.id { continue }
                    // A repeating task's copies share their steps' IDs, so an earlier copy may have used this one.
                    id = RepeatRules.occurrenceID(id, day: task.id.uuidString.lowercased())
                    if try find(id, in: context) != nil { continue }
                }
                let made = PlannerTask(title: ([trimmed(step.title)] + words).joined(separator: " "), listID: category.id)
                made.id = id
                if let day = task.day { made.schedule(day: day) }
                made.deadline = task.deadline; made.remindDue = task.remindDue
                made.repeats = task.repeats; made.repeatEvery = task.repeatEvery
                made.priority = task.priority; made.tags = task.tags
                // A repeating step is left to tick again: ticking it is what makes its next copy.
                made.completedAt = step.completed && task.repeats == nil ? stamp : nil
                made.sortOrder = task.sortOrder + index
                made.createdAt = task.createdAt; made.updatedAt = stamp
                context.insert(made)
            }
            let keeps = !trimmed(task.notes).isEmpty || !task.photos.isEmpty || task.hasTime || !task.reminders.isEmpty || task.conversionData != nil
            if keeps {
                task.title = name; task.listID = category.id; task.subtasks = []; task.updatedAt = .now
                if task.modelContext == nil { context.insert(task) }
            } else if task.modelContext != nil { context.delete(task) }
        }
        return converted
    }

    private static func find(_ id: UUID, in context: ModelContext) throws -> PlannerTask? {
        try context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.id == id })).first
    }
    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension QuickAddResult {
    /// Adding straight into a category, "Shopping: milk, eggs" stays one task: a category can't hold another.
    func keptWhole(in listID: UUID?) -> QuickAddResult {
        guard !steps.isEmpty, listID != nil, listID != TodayRules.somedayID else { return self }
        var whole = self
        whole.title = title + ": " + steps.joined(separator: ", "); whole.steps = []
        return whole
    }
}
