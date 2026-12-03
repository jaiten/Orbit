import EventKit
import Foundation
import SwiftUI

/// A ruled @tag tapped in a task row: the app opens Settings → Quick add rules at that tag's rule (see OrbitApp).
@MainActor final class RuleLink: ObservableObject {
    static let shared = RuleLink()
    struct Focus: Identifiable, Equatable { let tag: String; var id: String { tag } }
    @Published var focus: Focus?
    func open(_ tag: String) { focus = Focus(tag: tag) }
    /// The link a ruled tag carries in a row title, and the tag back from it.
    static func url(_ tag: String) -> URL? { URL(string: "orbit-rule:" + (tag.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? tag)) }
    static func tag(from url: URL) -> String? {
        guard url.scheme == "orbit-rule" else { return nil }
        return url.absoluteString.dropFirst("orbit-rule:".count).removingPercentEncoding
    }
}

extension SomedayRules {
    /// Tags whose rules match `day`, reading the shown calendars through CalendarBridge.
    @MainActor static func activeTags(on day: Date, rules: [Rule], bridge: CalendarBridge) -> Set<String> {
        let key = PlannerLogic.dayKey(day)
        let active = activeTags(on: key, rules: rules,
                   calendars: { Set(bridge.calendars.filter(bridge.isShown).map(\.title) + bridge.sharedVisible.calendars.map(\.title)) },
                   events: { bridge.todayEvents(on: day) })
        // Widgets can't read calendars: keep today's calendar-rule result for them.
        if key == PlannerLogic.today, bridge.connected || !bridge.shared.calendars.isEmpty {
            let calendarTags = Set(rules.filter { $0.trigger.usesCalendar && active.contains($0.tag) }.map(\.tag))
                .subtracting(rules.filter { !$0.trigger.usesCalendar && $0.matches(key, eventTitles: nil) }.map(\.tag))
            cacheCalendarTags(calendarTags, on: key)
        }
        return active
    }

    /// The capture chip: "Someday" becomes "Today" when the task's @tag has a rule that's on today,
    /// since the task then shows on Today straight away. Same as Windows (describeCapture).
    @MainActor static func chip(_ text: String, for result: QuickAddResult) -> String {
        guard result.kind == .task, text.hasPrefix("Someday") else { return text }
        let tags = SomedayRules.tags(in: result.title)
        guard !tags.isEmpty else { return text }
        let active = activeTags(on: PlannerLogic.todayDate, rules: rules, bridge: CalendarBridge.shared)
        return tags.isDisjoint(with: active) ? text : "Today" + text.dropFirst("Someday".count)
    }

    /// Open Someday tasks a rule brings to `day` (today or later), for Calendar.
    @MainActor static func tasks(_ tasks: [PlannerTask], on day: Date, rules: [Rule], bridge: CalendarBridge) -> [PlannerTask] {
        guard !rules.isEmpty, PlannerLogic.dayKey(day) >= PlannerLogic.today else { return [] }
        let tagged = tasks.filter { !$0.note && $0.completedAt == nil && $0.listID == TodayRules.somedayID && !SomedayRules.tags(in: $0.title).isEmpty }
        guard !tagged.isEmpty else { return [] }
        let active = activeTags(on: day, rules: rules, bridge: bridge)
        guard !active.isEmpty else { return [] }
        return tagged.filter { !SomedayRules.tags(in: $0.title).isDisjoint(with: active) }
    }

    /// Open tasks outside Someday that already carry a tag with a rule: made before the rule, so still on their own day.
    static func untaggedByRule(_ tasks: [PlannerTask], rules: [Rule]) -> [PlannerTask] {
        let ruled = Set(rules.map(\.tag))
        guard !ruled.isEmpty else { return [] }
        return tasks.filter { !$0.note && $0.completedAt == nil && $0.listID != TodayRules.somedayID && !SomedayRules.tags(in: $0.title).isDisjoint(with: ruled) }
    }
}
