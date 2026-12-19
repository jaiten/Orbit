import Foundation
import SwiftData

enum NoteIcons {
    struct Choice: Identifiable {
        let symbol: String
        let name: String
        var id: String { symbol }
    }
    static let defaultSymbol = "doc.text"
    static let choices: [Choice] = [
        .init(symbol: "doc.text", name: "Document"), .init(symbol: "book.closed", name: "Book"),
        .init(symbol: "pencil", name: "Pencil"), .init(symbol: "lightbulb", name: "Idea"),
        .init(symbol: "star", name: "Star"), .init(symbol: "heart", name: "Heart"),
        .init(symbol: "bookmark", name: "Bookmark"), .init(symbol: "flag", name: "Flag"),
        .init(symbol: "calendar", name: "Calendar"), .init(symbol: "checklist", name: "Checklist"),
        .init(symbol: "briefcase", name: "Work"), .init(symbol: "house", name: "Home"),
        .init(symbol: "leaf", name: "Leaf"), .init(symbol: "sun.max", name: "Sun"),
        .init(symbol: "moon", name: "Moon"), .init(symbol: "cup.and.saucer", name: "Coffee"),
        .init(symbol: "airplane", name: "Travel"), .init(symbol: "map", name: "Map"),
        .init(symbol: "music.note", name: "Music"), .init(symbol: "gift", name: "Gift"),
        .init(symbol: "camera", name: "Camera"), .init(symbol: "globe", name: "Globe"),
        .init(symbol: "flame", name: "Fire"), .init(symbol: "paintpalette", name: "Art")
    ]
    static func symbol(_ value: String?) -> String { choices.first { $0.symbol == value }?.symbol ?? defaultSymbol }
    static func name(_ value: String) -> String { choices.first { $0.symbol == value }?.name ?? "Document" }
}

/// Long captures become a titled note instead of a to-do.
/// Mirrors windows/ui/notes.js; cases in shared/test-cases/notes.json.
enum NoteRules {
    /// Captures longer than this, with more than `wordLimit` words, or with a line break become notes.
    /// Date and time words ("on friday at 6pm") don't count: they belong to a task.
    static let threshold = 120
    static let wordLimit = 8
    private static let titleLimit = 60
    private static let whenWord = #"^(today|tonight|tomorrow|tmrw|tmr|yesterday|mon|monday|tue|tues|tuesday|wed|wednesday|thu|thur|thurs|thursday|fri|friday|sat|saturday|sun|sunday|next|this|at|on|by|before|every|daily|weekly|morning|afternoon|evening|noon|midnight|am|pm|\d{1,2}(:\d{2})?(am|pm)?)[.,!?]?$"#

    /// Checklist boxes: "☐ " or "☑ " at the start of a line (after any indent), as on Mac and Windows.
    static let unchecked = "☐", checked = "☑"
    /// The box at UTF-16 offset `at`, when it is a line's checklist marker.
    static func isBox(_ text: String, at: Int) -> Bool {
        let source = text as NSString
        guard at >= 0, at + 1 < source.length else { return false }
        let char = source.substring(with: NSRange(location: at, length: 1))
        guard char == unchecked || char == checked, source.character(at: at + 1) == 32 else { return false }
        let start = source.lineRange(for: NSRange(location: at, length: 0)).location
        return source.substring(with: NSRange(location: start, length: at - start)).allSatisfy { $0 == " " || $0 == "\t" }
    }
    /// The text with the box at `at` ticked (or unticked); nil when there is no box there.
    static func toggledBox(_ text: String, at: Int) -> String? {
        guard isBox(text, at: at) else { return nil }
        let source = text as NSString
        let flipped = source.substring(with: NSRange(location: at, length: 1)) == unchecked ? checked : unchecked
        return source.replacingCharacters(in: NSRange(location: at, length: 1), with: flipped)
    }

    static func countedWords(_ value: String) -> Int {
        value.split(whereSeparator: \.isWhitespace).filter { word in
            String(word).range(of: whenWord, options: [.regularExpression, .caseInsensitive]) == nil
        }.count
    }

    /// Choices for Settings → Quick add rules; 0 means only a line break makes a note.
    static let wordChoices = [8, 15, 25, 40, 0]
    /// `words` is the person's own limit; the character limit grows with it (15 characters a word).
    static func isNote(_ text: String, words: Int = CaptureRules.noteWords) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.contains("\n") { return true }
        guard words > 0 else { return false }
        return value.count > words * (threshold / wordLimit) || countedWords(value) > words
    }

    /// The first line, the first short sentence, or the opening words become the title.
    static func split(_ text: String) -> (title: String, body: String) {
        let value = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = value.components(separatedBy: "\n")
        if lines.count > 1 {
            return (lines[0].trimmingCharacters(in: .whitespaces),
                    lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let regex = try! NSRegularExpression(pattern: #"^(.+?[.!?])\s+(\S.*)$"#)
        if let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
           let first = Range(match.range(at: 1), in: value), let rest = Range(match.range(at: 2), in: value),
           value[first].count <= 80 {
            var title = String(value[first])
            if title.hasSuffix(".") { title.removeLast() }
            return (title, String(value[rest]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if value.count <= titleLimit { return (value, "") }
        var title = ""
        for word in value.split(whereSeparator: \.isWhitespace) {
            if !title.isEmpty && title.count + 1 + word.count > titleLimit { break }
            title = title.isEmpty ? String(word.prefix(titleLimit)) : title + " " + word
        }
        return (title + "…", value)
    }

    /// An untitled note made into a task keeps all its words without repeating them: the whole first line
    /// becomes the title (the row shortens it only when there is no room) and only the lines after it stay
    /// as notes. Mirrors noteToTask in windows/ui/core.js.
    static func taskParts(_ text: String) -> (title: String, notes: String) {
        let value = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = value.components(separatedBy: "\n")
        let first = (lines.first ?? "").trimmingCharacters(in: .whitespaces)
        guard first.count <= 500 else {
            let parts = split(value)
            return (parts.title, parts.body)
        }
        return (first, lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A task whose notes repeat its title (made from a note before this was fixed): the repeat goes, and a
    /// title cut short with "…" gets its whole first line back. Mirrors withoutRepeat in windows/ui/notes.js.
    static func withoutRepeat(title: String, notes: String) -> (title: String, notes: String) {
        let text = notes.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        var stem = trimmed
        if stem.hasSuffix("…") { stem.removeLast() }
        stem = stem.trimmingCharacters(in: .whitespaces)
        guard !stem.isEmpty, text.hasPrefix(stem) else { return (title, notes) }
        if trimmed.hasSuffix("…") {
            let parts = taskParts(text)
            return parts.title.count <= 500 ? parts : (title: title, notes: notes)
        }
        // Only the old split's repeats: the title was the first line, or the first sentence.
        var rest = Substring(text.dropFirst(stem.count))
        let lineBreak = rest.drop { $0 == " " || $0 == "\t" }.first == "\n"
        let sentence = rest.hasPrefix(". ") || ((stem.hasSuffix("!") || stem.hasSuffix("?")) && rest.first?.isWhitespace == true)
        guard rest.isEmpty || lineBreak || sentence else { return (title, notes) }
        if rest.hasPrefix(".") { rest = rest.dropFirst() }
        return (title, rest.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// One line under a note's title: the start of its body.
    static func snippet(_ body: String) -> String {
        String(body.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(140))
    }
}

/// Turning a note into a task and back. Mirrors noteToTask/taskToNote in windows/ui/core.js.
@MainActor extension NoteRules {
    /// Note → task: it lands on Today, so it is easy to find, and leaves a note-only section.
    static func makeTask(_ note: PlannerTask, in context: ModelContext) throws {
        if note.title.isEmpty {
            let parts = taskParts(note.notes)
            note.title = parts.title.isEmpty ? "Photo note" : parts.title
            note.notes = parts.notes
        }
        note.isNote = nil; note.locked = nil
        if try !keepsList(note.listID, otherKind: "notes", in: context) { note.listID = nil }
        TodayRules.moveToDay(note, day: PlannerLogic.todayDate)
        try Mutations.save(context)
    }
    /// Task → note: no date, reminders or progress, and out of a task-only category.
    static func makeNote(_ task: PlannerTask, in context: ModelContext) throws {
        task.isNote = true; task.schedule(nil, hasTime: false); task.reminders = []
        task.progressTracking = nil; task.startedAt = nil
        if try !keepsList(task.listID, otherKind: "tasks", in: context) { task.listID = nil }
        task.updatedAt = .now
        try Mutations.save(context)
    }
    /// Whether `id` names a list that still exists and is not only for `otherKind` items.
    private static func keepsList(_ id: UUID?, otherKind: String, in context: ModelContext) throws -> Bool {
        guard let id else { return true }
        let lists = try context.fetch(FetchDescriptor<TaskList>(predicate: #Predicate { $0.id == id }))
        return lists.first.map { $0.kind != otherKind } ?? false
    }
}
