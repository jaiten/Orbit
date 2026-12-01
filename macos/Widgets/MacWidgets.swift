import AppIntents
import SwiftUI
import WidgetKit

enum TodayStyle: String, AppEnum {
    case progress, checklist, grid
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Style"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .progress: "Progress", .checklist: "Checklist", .grid: "Grid"
    ]
}

struct HabitChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Habit"
    static let defaultQuery = HabitChoiceQuery()
    let id: String
    let title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct HabitChoiceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [HabitChoice] {
        let habits = try await suggestedEntities()
        return identifiers.compactMap { id in habits.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [HabitChoice] {
        WidgetExchange.snapshot()?.habits.map { HabitChoice(id: $0.id.uuidString, title: $0.title) } ?? []
    }
}

struct TodayConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Today"
    @Parameter(title: "Style", default: .progress) var style: TodayStyle
    @Parameter(title: "Grid habits") var habits: [HabitChoice]?
}

enum HistoryRange: String, AppEnum {
    case followToday, week, month
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "History range"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .followToday: "Follow Today", .week: "Past week", .month: "Past month"
    ]
}

struct HistoryConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Habit consistency"
    @Parameter(title: "Show", default: .followToday) var range: HistoryRange
}

struct CheckOffItem: AppIntent {
    static let title: LocalizedStringResource = "Check off an Orbit item"
    @Parameter(title: "Item") var item: String
    @Parameter(title: "Planner day") var day: String
    @Parameter(title: "Planner") var generation: String
    @Parameter(title: "Check-in number") var count: Int

    init() {}

    init(_ item: WidgetSnapshot.Item, in snapshot: WidgetSnapshot) {
        self.item = item.id.uuidString
        day = snapshot.day
        generation = snapshot.generation
        count = item.count
    }

    func perform() async throws -> some IntentResult {
        guard let snapshot = WidgetExchange.snapshot(), snapshot.isCurrent, snapshot.day == day,
              snapshot.generation == generation, let id = UUID(uuidString: item),
              let entry = snapshot.items.first(where: { $0.id == id && $0.count == count }) else {
            return .result()
        }
        try WidgetExchange.enqueue(WidgetAction(id: UUID(), generation: generation, day: day,
                                                item: id, habit: entry.habit, count: count))
        return .result()
    }
}

struct MacWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    var style = TodayStyle.progress
    var habitIDs: Set<String> = []
    var range = HistoryRange.followToday

    static let example: WidgetSnapshot = {
        let values = (0..<42).map { Double(($0 * 7 + $0 / 3) % 5) / 4 }
        let habit = WidgetSnapshot.Habit(id: UUID(), title: "Read a few pages", color: "sage",
                                         values: values, scheduled: Array(repeating: true, count: 42))
        let now = Date.now.timeIntervalSince1970 * 1_000
        return WidgetSnapshot(generation: "", day: "", nextDay: now + 86_400_000, accent: "coral", range: 7,
                              items: [.init(id: UUID(), title: "Morning walk", subtitle: "8:00 AM", habit: false, count: 0)],
                              remaining: 1, done: 2, total: 3, habitsDone: 1, habitsTotal: 2,
                              habits: [habit], consistency: values,
                              focus: .init(title: "Morning walk", startedAt: now, endsAt: now + 1_800_000))
    }()

    var current: WidgetSnapshot? { snapshot.flatMap { $0.isCurrent ? $0 : nil } }

    func timeline() -> Timeline<Self> {
        var refresh = date.addingTimeInterval(900)
        if let snapshot, snapshot.isCurrent {
            refresh = min(refresh, Date(timeIntervalSince1970: snapshot.nextDay / 1_000))
        }
        if let end = snapshot?.focus?.end, end > date { refresh = min(refresh, end) }
        return Timeline(entries: [self], policy: .after(refresh))
    }
}

struct TodayProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MacWidgetEntry { .init(date: .now, snapshot: MacWidgetEntry.example) }
    func snapshot(for configuration: TodayConfiguration, in context: Context) async -> MacWidgetEntry {
        .init(date: .now, snapshot: context.isPreview ? MacWidgetEntry.example : WidgetExchange.snapshot(),
              style: configuration.style, habitIDs: Set(configuration.habits?.map(\.id) ?? []))
    }
    func timeline(for configuration: TodayConfiguration, in context: Context) async -> Timeline<MacWidgetEntry> {
        await snapshot(for: configuration, in: context).timeline()
    }
}

struct HistoryProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MacWidgetEntry { .init(date: .now, snapshot: MacWidgetEntry.example) }
    func snapshot(for configuration: HistoryConfiguration, in context: Context) async -> MacWidgetEntry {
        .init(date: .now, snapshot: context.isPreview ? MacWidgetEntry.example : WidgetExchange.snapshot(), range: configuration.range)
    }
    func timeline(for configuration: HistoryConfiguration, in context: Context) async -> Timeline<MacWidgetEntry> {
        await snapshot(for: configuration, in: context).timeline()
    }
}

struct FocusProvider: TimelineProvider {
    func placeholder(in context: Context) -> MacWidgetEntry { .init(date: .now, snapshot: MacWidgetEntry.example) }
    func getSnapshot(in context: Context, completion: @escaping (MacWidgetEntry) -> Void) {
        completion(.init(date: .now, snapshot: context.isPreview ? MacWidgetEntry.example : WidgetExchange.snapshot()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MacWidgetEntry>) -> Void) {
        let entry = MacWidgetEntry(date: .now, snapshot: WidgetExchange.snapshot())
        if let end = entry.snapshot?.focus?.end, end > entry.date {
            completion(Timeline(entries: [entry, MacWidgetEntry(date: end, snapshot: entry.snapshot)],
                                policy: .after(end)))
        } else {
            completion(entry.timeline())
        }
    }
}

private func color(_ hex: Int) -> Color {
    Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
}

struct OrbitWidgetTile<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { Color(nsColor: .windowBackgroundColor) }
        .widgetURL(URL(string: "orbit://today"))
    }
}

private struct Checklist: View {
    let snapshot: WidgetSnapshot
    let accent: Color
    let limit: Int

    var body: some View {
        if snapshot.items.isEmpty { Text("Nothing left today.").font(.subheadline) }
        ForEach(snapshot.items.prefix(limit)) { item in
            HStack(spacing: 6) {
                Button(intent: CheckOffItem(item, in: snapshot)) {
                    Image(systemName: "circle").foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.habit ? "Log" : "Complete") \(item.title)")
                Text(item.title).lineLimit(1).privacySensitive()
                Spacer(minLength: 0)
                if !item.subtitle.isEmpty && limit != 3 {
                    Text(item.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .font(.caption)
        }
        if snapshot.remaining > limit { Text("+\(snapshot.remaining - limit) more in Orbit").font(.caption2).foregroundStyle(.secondary) }
    }
}

private struct HistoryBoxes: View {
    let values: [Double]
    let columns: Int
    let accent: Color

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: columns), spacing: 3) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, fraction in
                RoundedRectangle(cornerRadius: 3)
                    .fill(fraction < 0 ? .clear : accent.opacity(0.13 + 0.87 * min(1, fraction)))
                    .frame(height: values.count > 7 ? 9 : 24)
                    .accessibilityLabel(fraction < 0 ? "" : "Day \(index + 1), \(Int(fraction * 100)) percent")
                    .accessibilityHidden(fraction < 0)
            }
        }
    }
}

struct TodayView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MacWidgetEntry

    var body: some View {
        OrbitWidgetTile(title: entry.style == .checklist ? "Checklist" : entry.style == .grid ? "Habit grid" : "Today",
                        symbol: entry.style == .grid ? "square.grid.3x3" : "checklist") {
            if let snapshot = entry.current {
                let accent = color(DesignTokens.accentFill[snapshot.accent] ?? 0xc94f36)
                switch entry.style {
                case .progress:
                    Text("\(snapshot.done) of \(snapshot.total) done").font(.title3.bold()).monospacedDigit()
                    ProgressView(value: Double(snapshot.done), total: Double(max(snapshot.total, 1))).tint(accent)
                    Checklist(snapshot: snapshot, accent: accent, limit: family == .systemLarge ? 5 : 1)
                case .checklist:
                    Checklist(snapshot: snapshot, accent: accent, limit: family == .systemLarge ? 7 : 3)
                case .grid:
                    let selected = snapshot.habits.filter { entry.habitIDs.contains($0.id.uuidString) }
                    let shown = selected.isEmpty ? snapshot.habits : selected
                    if family == .systemLarge && !shown.isEmpty {
                        ForEach(shown.prefix(3)) { habit in
                            Text(habit.title).font(.caption).lineLimit(1).privacySensitive()
                            HistoryBoxes(values: weekGrid(habit.values, days: 14), columns: 7,
                                         accent: color(DesignTokens.palette[habit.color] ?? 0x709181))
                        }
                    } else {
                        HistoryBoxes(values: monthGrid(selected.isEmpty ? snapshot.consistency : snapshot.progress(for: selected),
                                                       plannerDay: snapshot.day), columns: 7, accent: accent)
                    }
                }
            } else {
                Text("Open Orbit to see today’s plan.").font(.subheadline)
            }
        }
    }

    private func weekGrid(_ values: [Double], days: Int) -> [Double] { Array(values.suffix(days)) }

    private func monthGrid(_ values: [Double], plannerDay: String) -> [Double] {
        let calendar = Calendar.current
        let parts = plannerDay.split(separator: "-").compactMap { Int($0) }
        let date = parts.count == 3 ? calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) : nil
        let today = date ?? .now
        guard let month = calendar.dateInterval(of: .month, for: today) else { return values }
        let leading = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        let day = calendar.component(.day, from: today)
        let total = calendar.range(of: .day, in: .month, for: today)?.count ?? day
        return Array(repeating: -1, count: leading) + Array(repeating: 0, count: max(0, day - values.count))
            + values.suffix(day) + Array(repeating: -1, count: total - day)
    }
}

struct HistoryView: View {
    let entry: MacWidgetEntry

    var body: some View {
        OrbitWidgetTile(title: "Habit consistency", symbol: "leaf") {
            if let snapshot = entry.current {
                let count = entry.range == .month || (entry.range == .followToday && snapshot.range == 30) ? 30 : 7
                Text(count == 30 ? "Past month" : "Past week").font(.caption)
                HistoryBoxes(values: Array(snapshot.consistency.suffix(count)), columns: count == 30 ? 10 : 7,
                             accent: color(DesignTokens.accentFill[snapshot.accent] ?? 0xc94f36))
                Text("\(snapshot.habitsDone)/\(snapshot.habitsTotal) checked today")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("Open Orbit to see your habit history.").font(.subheadline)
            }
        }
    }
}

struct FocusView: View {
    let entry: MacWidgetEntry

    var body: some View {
        OrbitWidgetTile(title: "Focus", symbol: "timer") {
            if let focus = entry.snapshot?.focus, focus.end > focus.start, focus.end > entry.date {
                Text(focus.title).font(.headline).lineLimit(2).privacySensitive()
                Text(timerInterval: focus.start...focus.end, countsDown: true)
                    .font(.title.monospacedDigit())
            } else {
                Text("Start a focus timer in Orbit.").font(.subheadline)
            }
        }
    }
}

struct MacTodayWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitMacToday", intent: TodayConfiguration.self, provider: TodayProvider()) {
            TodayView(entry: $0)
        }
        .configurationDisplayName("Today")
        .description("Progress, a checklist, or a grid of your habit history.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct MacHistoryWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OrbitMacConsistency", intent: HistoryConfiguration.self, provider: HistoryProvider()) {
            HistoryView(entry: $0)
        }
        .configurationDisplayName("Habit consistency")
        .description("Habit check-ins over the past week or month.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct MacFocusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OrbitMacFocus", provider: FocusProvider()) { FocusView(entry: $0) }
            .configurationDisplayName("Focus timer")
            .description("The time left in your current Orbit focus session.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main struct OrbitMacWidgetBundle: WidgetBundle {
    var body: some Widget {
        MacTodayWidget()
        MacHistoryWidget()
        MacFocusWidget()
    }
}
