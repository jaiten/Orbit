import EventKit
import SwiftUI

/// An event title seen in a shown calendar, offered while typing an @rule's event. Same as Windows (capture-rules.js).
struct EventSuggestion: Identifiable {
    var id: String { calendar + "|" + title.lowercased() }
    let title: String
    let calendar: String
    let color: Color
    let count: Int
    /// The next time it happens (today or later), if it does.
    let next: Date?
}

extension CalendarBridge {
    /// Distinct event titles from the past two months and the next three, most frequent first.
    func eventSuggestions() -> [EventSuggestion] {
        let today = PlannerLogic.todayDate
        let calendar = Calendar.current
        guard let start = calendar.date(byAdding: .day, value: -60, to: today),
              let end = calendar.date(byAdding: .day, value: 90, to: today) else { return [] }
        var found: [String: EventSuggestion] = [:]
        for event in events(from: start, to: end) where event.status != .canceled {
            let title = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, let source = event.calendar else { continue }
            let key = source.title + "|" + title.lowercased()
            let upcoming = event.endDate >= today ? event.startDate : nil
            let previous = found[key]
            let next = [previous?.next, upcoming].compactMap { $0 }.min()
            found[key] = EventSuggestion(title: previous?.title ?? title, calendar: source.title,
                                         color: Color(cgColor: source.cgColor), count: (previous?.count ?? 0) + 1, next: next)
        }
        for event in sharedRuleEvents(from: start, to: end) {
            let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let key = event.calendarTitle + "|" + title.lowercased()
            let upcoming = event.end >= today ? event.start : nil
            let previous = found[key]
            found[key] = EventSuggestion(title: previous?.title ?? title, calendar: event.calendarTitle, color: SharedCalendars.color(event.color),
                                         count: (previous?.count ?? 0) + 1, next: [previous?.next, upcoming].compactMap { $0 }.min())
        }
        return found.values.sorted { ($0.count, $1.title) > ($1.count, $0.title) }
    }

    /// A day's events in the shown calendars (this iPhone's and those other devices share), as (calendar title, event title).
    func todayEvents(on day: Date = PlannerLogic.todayDate) -> [(calendar: String, title: String)] {
        let shown = Set(calendars.filter(isShown).map(\.calendarIdentifier))
        return events(on: day)
            .filter { $0.status != .canceled && shown.contains($0.calendar?.calendarIdentifier ?? "") }
            .map { (calendar: $0.calendar?.title ?? "", title: $0.title ?? "") }
            + sharedRuleEvents(from: Calendar.current.startOfDay(for: day), to: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: day))!)
                .map { (calendar: $0.calendarTitle, title: $0.title) }
    }
}

/// One @rule in Settings → Quick add rules. The event field suggests events from your calendars as you type
/// (and fills in their calendar), still takes any text, and the footer says what the rule does today.
struct SomedayRuleSection: View {
    @Binding var rule: SomedayRules.Rule
    let suggestions: [EventSuggestion]
    let todayEvents: [(calendar: String, title: String)]
    let calendars: [String]
    let connected: Bool
    /// Scrolls the event field to the top, so its suggestions sit above the keyboard.
    var reveal: (String) -> Void = { _ in }
    /// Opened from a ruled @tag in a task: the rule is tinted for a moment.
    var highlighted = false
    let onRemove: () -> Void
    @Environment(\.orbitAccent) private var accent
    @FocusState private var eventFocused: Bool

    var body: some View {
        Section {
            HStack(spacing: 2) {
                Text("@").foregroundStyle(.secondary)
                TextField("Tag, e.g. office", text: $rule.tag)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier(highlighted ? "focused-rule-tag" : "rule-tag")
            }
            .id("rule-" + rule.id)
            .listRowBackground(highlighted ? accent.fill.opacity(0.18) : nil)
            Picker("Show on Today", selection: $rule.trigger) {
                ForEach(SomedayRules.Trigger.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if rule.trigger.usesCalendar {
                HStack {
                    Text("Event")
                    TextField("Event", text: $rule.title, prompt: Text("Start typing, e.g. Office day"))
                        .multilineTextAlignment(.trailing)
                        .focused($eventFocused).autocorrectionDisabled().submitLabel(.done)
                        .accessibilityIdentifier("rule-event")
                }
                .id("event-" + rule.id)
                if eventFocused { suggestionRows }
                Picker("In calendar", selection: $rule.calendar) {
                    Text("Any calendar").tag(SomedayRules.anyCalendar)
                    ForEach(calendarChoices, id: \.self) { Text($0).tag($0) }
                }
            } else {
                DatePicker("Start date", selection: dayBinding($rule.start), displayedComponents: .date)
                if rule.trigger == .dates {
                    Toggle("Use an end date", isOn: Binding(get: { !rule.end.isEmpty }, set: {
                        rule.end = $0 ? (rule.start.isEmpty ? PlannerLogic.today : rule.start) : ""
                    }))
                    if !rule.end.isEmpty { DatePicker("End date", selection: dayBinding($rule.end), displayedComponents: .date) }
                } else {
                    Stepper("Every \(rule.interval) \(rule.trigger == .weeks ? "week(s)" : "month(s)")",
                            value: $rule.interval, in: 1...52)
                }
            }
            Button("Remove rule", role: .destructive, action: onRemove)
        } header: {
            Text(rule.tag.isEmpty ? "New rule" : "@" + rule.tag.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "@", with: ""))
                .foregroundStyle(highlighted ? accent.text : .secondary)
        } footer: {
            if let status { Label(status.text, systemImage: status.on ? "checkmark.circle.fill" : "moon.zzz").foregroundStyle(status.on ? Color.green : .secondary) }
        }
        .onChange(of: rule.trigger) { _, value in
            if !value.usesCalendar && rule.start.isEmpty { rule.start = PlannerLogic.today }
            if value.usesCalendar && rule.calendar.isEmpty { rule.calendar = SomedayRules.anyCalendar }
        }
        .onChange(of: eventFocused) { _, focused in
            guard focused else { return }
            // After the keyboard is up, so the suggestions land in the space above it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { reveal("event-" + rule.id) }
        }
        .onAppear { if rule.trigger.usesCalendar && rule.calendar.isEmpty { rule.calendar = SomedayRules.anyCalendar } }
    }

    private var calendarChoices: [String] {
        var names = Set(calendars)
        if !rule.calendar.isEmpty && !rule.anyCalendar { names.insert(rule.calendar) }
        return names.sorted()
    }

    private var matches: [EventSuggestion] {
        let query = rule.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let chosen = suggestions.first { $0.title.lowercased() == query && $0.calendar == rule.calendar }
        guard chosen == nil else { return [] }
        let found = query.isEmpty ? suggestions : suggestions.filter { $0.title.lowercased().contains(query) }
        return Array(found.sorted { a, b in
            let pa = a.title.lowercased().hasPrefix(query), pb = b.title.lowercased().hasPrefix(query)
            return pa != pb ? pa : a.count > b.count
        }.prefix(6))
    }

    @ViewBuilder private var suggestionRows: some View {
        if !connected {
            Text("Connect your calendar in Settings → Calendar to pick from your events.").font(.footnote).foregroundStyle(.secondary)
        } else if matches.isEmpty {
            if !rule.title.trimmingCharacters(in: .whitespaces).isEmpty, suggestions.first(where: { $0.title.lowercased() == rule.title.trimmingCharacters(in: .whitespaces).lowercased() }) == nil {
                Text("Not in your calendars yet. The rule still works once an event with this in its title appears.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            ForEach(matches) { suggestion in
                Button { pick(suggestion) } label: {
                    HStack(spacing: 10) {
                        Circle().fill(suggestion.color).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(suggestion.title).foregroundStyle(.primary)
                            Text(detail(suggestion)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("event-suggestion")
            }
        }
    }

    private func pick(_ suggestion: EventSuggestion) {
        rule.title = suggestion.title
        rule.calendar = suggestion.calendar
        eventFocused = false
    }

    private func detail(_ suggestion: EventSuggestion) -> String {
        var parts = [suggestion.calendar]
        if let next = suggestion.next {
            let key = PlannerLogic.dayKey(next)
            parts.append(key <= PlannerLogic.today ? "today" : "next " + next.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
        }
        if suggestion.count > 1 { parts.append("\(suggestion.count)×") }
        return parts.joined(separator: " · ")
    }

    /// What the rule does today, so you can see at a glance whether it reads your calendar the way you expect.
    private var status: (on: Bool, text: String)? {
        let name = rule.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rule.trigger.usesCalendar else {
            guard !rule.start.isEmpty else { return nil }
            return rule.matches(PlannerLogic.today, eventTitles: nil) ? (true, "On Today today.") : (false, "Not on Today today.")
        }
        guard !name.isEmpty else { return nil }
        guard connected else { return (false, "Connect your calendar in Settings → Calendar for this rule to work.") }
        if !rule.anyCalendar && !calendars.contains(rule.calendar) {
            return (false, "The “\(rule.calendar)” calendar is hidden or missing, so this rule never shows tasks. Pick another calendar.")
        }
        let found = rule.matchingEvents(todayEvents)
        if rule.trigger == .event {
            guard let event = found.first else { return (false, "Not on Today today: no event with “\(name)” in its title.") }
            return (true, "On Today today: “\(event.title)” in \(event.calendar).")
        }
        if let event = found.first { return (false, "Not on Today today: “\(event.title)” is in \(event.calendar).") }
        return (true, "On Today today: no event with “\(name)” in its title.")
    }

    private func dayBinding(_ key: Binding<String>) -> Binding<Date> {
        Binding(get: {
            let parts = key.wrappedValue.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return PlannerLogic.todayDate }
            return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? PlannerLogic.todayDate
        }, set: { key.wrappedValue = PlannerLogic.dayKey($0) })
    }
}
