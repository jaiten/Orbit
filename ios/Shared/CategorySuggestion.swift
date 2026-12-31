import Foundation
import SwiftData

/// Suggests a category for a new task from earlier tasks with similar titles.
/// Mirrors suggestCategory in windows/ui/planner.js; cases in shared/test-cases/category-suggestions.json.
enum CategorySuggestion {
    private static let stopWords: Set<String> = ["the", "and", "for", "with", "from", "into", "about", "this", "that", "your",
                                                 "our", "get", "make", "some", "more", "then", "than", "have", "need", "new", "week"]

    /// Words of three or more letters, minus common words, with a trailing "s" dropped.
    static func words(_ title: String) -> Set<String> {
        var result = Set<String>()
        for part in title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let word = String(part)
            guard word.count >= 3, !stopWords.contains(word) else { continue }
            result.insert(word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : word)
        }
        return result
    }

    /// Each category scores the words its tasks share with `title`; tasks with no category (nil) score too,
    /// and only compete. The top category wins only with a score of 2 or more (two similar tasks, or two
    /// shared words) and a clear lead over every other, so one shared word never files a task on its own.
    static func suggest<Category: Hashable>(_ title: String, history: [(title: String, category: Category?)]) -> Category? {
        suggest(words(title), known: history.map { (words: words($0.title), category: $0.category) })
    }
    static func suggest<Category: Hashable>(_ wanted: Set<String>, known history: [(words: Set<String>, category: Category?)]) -> Category? {
        guard !wanted.isEmpty else { return nil }
        var scores: [Category?: Int] = [:]
        for item in history {
            let shared = item.words.intersection(wanted).count
            if shared > 0 { scores[item.category, default: 0] += shared }
        }
        let ranked = scores.sorted { $0.value > $1.value }
        guard let best = ranked.first, let category = best.key, best.value >= 2,
              ranked.count == 1 || best.value > ranked[1].value else { return nil }
        return category
    }
}

@MainActor extension CategorySuggestion {
    /// Earlier tasks' words, read at most every two seconds: quick add asks on every letter, and reading and
    /// splitting every task each time made typing lag.
    private struct Known { weak var context: ModelContext?; let at: Date; let history: [(words: Set<String>, category: UUID?)] }
    private static var known: Known?
    private static func history(_ context: ModelContext, categories: Set<UUID>) -> [(words: Set<String>, category: UUID?)] {
        if let known, known.context === context, Date.now.timeIntervalSince(known.at) < 2 { return known.history }
        let tasks = (try? context.fetch(FetchDescriptor<PlannerTask>())) ?? []
        // Tasks with no category count too, so a word they share as often never files the task.
        let history = tasks.compactMap { task -> (words: Set<String>, category: UUID?)? in
            guard !task.note, task.listID == nil || categories.contains(task.listID!) else { return nil }
            return (words(task.title), task.listID)
        }
        known = Known(context: context, at: .now, history: history)
        return history
    }
    /// After tasks change, the next read sees them.
    static func forget() { known = nil }

    /// The suggested category for a quick add, or nil when the text already chooses a list or Someday.
    static func suggest(for result: QuickAddResult, in context: ModelContext) -> TaskList? {
        guard result.kind == .task, !result.someday, result.list == nil, result.steps.isEmpty, !words(result.title).isEmpty,
              let lists = try? context.fetch(FetchDescriptor<TaskList>()) else { return nil }
        let categories = lists.filter(\.isUserCategory)
        guard !categories.isEmpty else { return nil }
        let id = suggest(words(result.title), known: history(context, categories: Set(categories.map(\.id))))
        return categories.first { $0.id == id }
    }
}
