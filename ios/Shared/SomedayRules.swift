import Foundation
import WidgetKit

/// Visibility rules keep a task in Someday and decide whether Today should include it.
enum SomedayRules {
    enum Trigger: String, CaseIterable, Codable {
        case event, noEvent, dates, weeks, months

        var label: String {
            switch self {
            case .event: "On days with an event"
            case .noEvent: "On days without an event"
            case .dates: "On a date or date range"
            case .weeks: "Every few weeks"
            case .months: "Every few months"
            }
        }
        var usesCalendar: Bool { self == .event || self == .noEvent }
    }

    struct Rule: Identifiable, Codable, Equatable {
        var id = UUID().uuidString.lowercased()
        var tag = ""
        var trigger: Trigger = .event
        var calendar = ""
        var title = ""
        var start = ""
        var end = ""
        var interval = 1

        var valid: Bool {
            guard SomedayRules.tags(in: "@" + tag) == [tag], !tag.isEmpty else { return false }
            if trigger.usesCalendar { return !calendar.isEmpty && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard let date = HabitRules.date(start), HabitRules.key(date) == start else { return false }
            if trigger == .dates {
                return end.isEmpty || (HabitRules.date(end).map(HabitRules.key) == end && end >= start)
            }
            return (1...52).contains(interval)
        }

        /// "Any calendar": the rule looks in every shown calendar.
        var anyCalendar: Bool { calendar == SomedayRules.anyCalendar }
        /// The events the rule looks for among `events` (calendar title, event title): same calendar, title contains.
        func matchingEvents(_ events: [(calendar: String, title: String)]) -> [(calendar: String, title: String)] {
            let needle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trigger.usesCalendar, !needle.isEmpty else { return [] }
            return events.filter { (anyCalendar || $0.calendar == calendar) && $0.title.range(of: needle, options: .caseInsensitive) != nil }
        }

        func matches(_ day: String, eventTitles: [String]?) -> Bool {
            guard valid else { return false }
            if trigger.usesCalendar {
                guard let eventTitles else { return false }
                let found = eventTitles.contains { $0.range(of: title.trimmingCharacters(in: .whitespacesAndNewlines), options: .caseInsensitive) != nil }
                return trigger == .event ? found : !found
            }
            guard day >= start else { return false }
            if trigger == .dates { return day <= (end.isEmpty ? start : end) }
            guard let anchor = HabitRules.date(start), let target = HabitRules.date(day) else { return false }
            // Every few weeks: the whole week (seven days from the start's weekday) of every Nth week.
            if trigger == .weeks { return (Int((target.timeIntervalSince(anchor) / 86400).rounded()) / 7) % interval == 0 }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let a = calendar.dateComponents([.year, .month, .day], from: anchor)
            let b = calendar.dateComponents([.year, .month, .day], from: target)
            guard let ay = a.year, let by = b.year, let am = a.month, let bm = b.month else { return false }
            // Every few months: the whole month of every Nth month (from the start date on).
            return ((by - ay) * 12 + bm - am) % interval == 0
        }

    }

    /// The calendar value for "Any calendar" (older versions treat it as a calendar that never shows).
    static let anyCalendar = "*"

    /// Tags whose rules match `day`. `calendars` are the titles of the shown calendars; `events` gives the
    /// day's events in them as (calendar title, event title), read only when a calendar rule needs it.
    /// Every calendar with a rule's title counts, so one that appears twice still works. Same as Windows.
    static func activeTags(on day: String, rules: [Rule], calendars: () -> Set<String>,
                           events: () -> [(calendar: String, title: String)]) -> Set<String> {
        guard !rules.isEmpty else { return [] }
        let usesCalendar = rules.contains { $0.trigger.usesCalendar }
        let shown = usesCalendar ? calendars() : []
        let found = usesCalendar && !shown.isEmpty ? events() : []
        return Set(rules.filter { rule in
            guard rule.trigger.usesCalendar else { return rule.matches(day, eventTitles: nil) }
            guard rule.anyCalendar ? !shown.isEmpty : shown.contains(rule.calendar) else { return false }
            return rule.matches(day, eventTitles: found.filter { rule.anyCalendar || $0.calendar == rule.calendar }.map(\.title))
        }.map(\.tag))
    }

    /// Whether an open task belongs to a rule on Today: its title carries a tag that has a rule, wherever the
    /// task is filed (made before the rule, or tagged later). It then shows only on matching days or when due.
    static func governs(_ title: String, ruled: Set<String>) -> Bool {
        !ruled.isEmpty && !tags(in: title).isDisjoint(with: ruled)
    }
    /// On Today for `today`, for an open task a rule governs (Windows: pages/today.js).
    static func governedOnToday(_ title: String, deadline: String?, today: String, active: Set<String>) -> Bool {
        if let deadline, deadline <= today { return true }
        return isSomedayShown(title, active: active)
    }

    /// Whether a task is on Today for `day`: a Someday task with an active @tag, otherwise the usual rules.
    static func isSomedayShown(_ title: String, active: Set<String>) -> Bool {
        !active.isEmpty && !tags(in: title).isDisjoint(with: active)
    }

    /// Calendar rules need EventKit, which widgets don't read: the app keeps today's result for them.
    private static let cacheKey = "somedayCalendarTags"
    static func cacheCalendarTags(_ tags: Set<String>, on day: String) {
        let value = [day] + tags.sorted()
        guard defaults.stringArray(forKey: cacheKey) != value else { return }
        defaults.set(value, forKey: cacheKey)
        // An event added or removed changes which @tag tasks are on Today: the widget shows it now, not at its next refresh.
        WidgetCenter.shared.reloadAllTimelines()
    }
    static func cachedCalendarTags(on day: String) -> Set<String> {
        guard let value = defaults.stringArray(forKey: cacheKey), value.first == day else { return [] }
        return Set(value.dropFirst())
    }

    static let recordID = UUID(uuidString: "00000000-0000-4000-8000-000000000004")!
    static let storageKey = "somedayVisibilityRules"
    static var defaults: UserDefaults { DayTheme.sharedDefaults ?? .standard }
    static var updatedAt: Double { defaults.double(forKey: storageKey + "UpdatedAt") }
    static var rules: [Rule] { decode(defaults.data(forKey: storageKey) ?? Data()) }
    static func decode(_ data: Data) -> [Rule] {
        ((try? JSONDecoder().decode([Rule].self, from: data)) ?? []).filter(\.valid)
    }
    static func tags(in title: String) -> Set<String> { Set(tagRanges(in: title).map(\.tag)) }
    /// Each @tag in a title, in order: where it sits (from the "@") and the tag in lower case. Same as Windows.
    static func tagRanges(in title: String) -> [(range: Range<String.Index>, tag: String)] {
        // Full tokens only. An address like name@domain does not opt a task in.
        let pattern = #"(?<![\p{L}\p{N}_@'-])@([\p{L}\p{N}_'-]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: title, range: NSRange(title.startIndex..., in: title)).compactMap { match in
            guard let whole = Range(match.range, in: title), let tag = Range(match.range(at: 1), in: title) else { return nil }
            return (whole, title[tag].lowercased())
        }
    }
    /// The tags in `title` that have a rule, in the order they appear, each once.
    static func ruledTags(in title: String, rules: [Rule]) -> [String] {
        let ruled = Set(rules.map(\.tag))
        var seen = Set<String>()
        return tagRanges(in: title).map(\.tag).filter { ruled.contains($0) && seen.insert($0).inserted }
    }

    /// A title cut into plain text and ruled @tags (`tag` set), for rows that draw ruled tags as links to their rule.
    static func titleParts(_ title: String, ruled: Set<String>) -> [(text: String, tag: String?)] {
        var parts: [(text: String, tag: String?)] = []
        var at = title.startIndex
        for item in tagRanges(in: title) where ruled.contains(item.tag) {
            if at < item.range.lowerBound { parts.append((String(title[at..<item.range.lowerBound]), nil)) }
            parts.append((String(title[item.range]), item.tag))
            at = item.range.upperBound
        }
        if at < title.endIndex { parts.append((String(title[at...]), nil)) }
        return parts
    }

    /// When a rule shows its tasks, in a few words: "Shows on Office day", "Shows every 2 weeks". Same as Windows.
    static func summary(_ rule: Rule) -> String {
        let title = rule.title.trimmingCharacters(in: .whitespacesAndNewlines)
        func every(_ unit: String) -> String { rule.interval > 1 ? "Shows every \(rule.interval) \(unit)s" : "Shows every \(unit)" }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        func day(_ key: String) -> String {
            let parts = key.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, (1...12).contains(parts[1]) else { return key }
            return "\(months[parts[1] - 1]) \(parts[2])"
        }
        switch rule.trigger {
        case .event:
            return title.range(of: #"\bday$"#, options: [.regularExpression, .caseInsensitive]) != nil ? "Shows on \(title)" : "Shows on days with \(title)"
        case .noEvent: return "Shows on days without \(title)"
        case .dates:
            if rule.end.isEmpty || rule.end == rule.start { return "Shows on \(day(rule.start))" }
            if rule.start.prefix(4) == rule.end.prefix(4) { return "Shows \(day(rule.start)) – \(day(rule.end))" }
            return "Shows \(day(rule.start)), \(rule.start.prefix(4)) – \(day(rule.end)), \(rule.end.prefix(4))"
        case .weeks: return every("week")
        case .months: return every("month")
        }
    }

    /// The capture chip's part for a title whose @tags have rules: "Rule @office · Shows on Office day", one pair
    /// per ruled tag in the order they appear; several rules for a tag join with "or". "" without one. Same as Windows.
    static func ruleChip(for title: String, rules: [Rule]) -> String {
        ruledTags(in: title, rules: rules).flatMap { tag -> [String] in
            let shows = rules.filter { $0.tag == tag }.map(summary)
            let joined = ([shows[0]] + shows.dropFirst().map { $0.hasPrefix("Shows ") ? String($0.dropFirst(6)) : $0 }).joined(separator: " or ")
            return ["Rule @" + tag, joined]
        }.joined(separator: " · ")
    }
    static func save(_ rules: [Rule]) throws {
        defaults.set(try JSONEncoder().encode(rules), forKey: storageKey)
        defaults.set((Date.now.timeIntervalSince1970 * 1000).rounded(), forKey: storageKey + "UpdatedAt")
    }
    static func record() throws -> [String: Any] {
        ["id": recordID.uuidString.lowercased(), "rules": try JSONSerialization.jsonObject(with: JSONEncoder().encode(rules)), "updatedAt": updatedAt]
    }
    static func receive(_ payload: [String: Any]) {
        guard let rules = payload["rules"] as? [[String: Any]], let data = try? JSONSerialization.data(withJSONObject: rules) else { return }
        defaults.set(data, forKey: storageKey)
        defaults.set(payload["updatedAt"] as? Double ?? 0, forKey: storageKey + "UpdatedAt")
    }
}
