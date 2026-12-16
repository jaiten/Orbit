import SwiftUI
import SwiftData
import WidgetKit

/// "Reminders" on the Home Screen: what Orbit will remind you about next, today and tomorrow. Task reminders,
/// timed tasks and habit reminder times, soonest first; each leaves once its time has passed or it is done.
struct ReminderItem: Identifiable {
    let id: String
    let title: String
    let time: Date
    let habit: Bool
}

struct RemindersEntry: TimelineEntry {
    let date: Date
    let items: [ReminderItem]
    var unavailable = false
    static let placeholder = RemindersEntry(date: .now, items: [
        ReminderItem(id: "1", title: "Call the dentist", time: .now.addingTimeInterval(3600), habit: false),
        ReminderItem(id: "2", title: "Evening walk", time: .now.addingTimeInterval(4 * 3600), habit: true),
        ReminderItem(id: "3", title: "Pay rent", time: .now.addingTimeInterval(20 * 3600), habit: false),
    ])
}

struct RemindersProvider: TimelineProvider {
    func placeholder(in context: Context) -> RemindersEntry { .placeholder }
    func getSnapshot(in context: Context, completion: @escaping (RemindersEntry) -> Void) {
        if context.isPreview { completion(.placeholder) } else { Task { @MainActor in completion(Self.read(at: .now)) } }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<RemindersEntry>) -> Void) {
        Task { @MainActor in
            let entry = Self.read(at: .now)
            // Redraw as each reminder passes, and at least every 15 minutes for changes made in the app.
            let next = entry.items.first.map { $0.time.addingTimeInterval(60) } ?? .distantFuture
            completion(Timeline(entries: [entry], policy: .after(min(next, Date.now.addingTimeInterval(900)))))
        }
    }

    @MainActor static func read(at now: Date) -> RemindersEntry {
        do {
            let context = ModelContext(try Persistence.makeContainer())
            let calendar = Calendar.current
            let end = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 2, to: now) ?? now)
            var items: [ReminderItem] = []
            for task in try context.fetch(FetchDescriptor<PlannerTask>()) where task.completedAt == nil && !task.note {
                var times = task.reminders
                if task.hasTime, let due = task.dueDate { times.append(due) }
                if let soonest = times.filter({ $0 > now && $0 < end }).min() {
                    items.append(ReminderItem(id: task.id.uuidString, title: task.title, time: soonest, habit: false))
                }
            }
            let logs = try context.fetch(FetchDescriptor<HabitLog>())
            for habit in try context.fetch(FetchDescriptor<Habit>()) {
                guard let minutes = habit.reminderMinutes, !habit.isAvoid else { continue }
                for offset in 0...1 {
                    guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                          let time = calendar.date(byAdding: .minute, value: minutes, to: day), time > now,
                          PlannerLogic.isDue(habit, logs: logs, at: day),
                          offset > 0 || !PlannerLogic.checkedToday(habit, logs: logs, at: day) else { continue }
                    items.append(ReminderItem(id: habit.id.uuidString, title: habit.title, time: time, habit: true))
                    break
                }
            }
            return RemindersEntry(date: now, items: items.sorted { $0.time < $1.time })
        } catch { return RemindersEntry(date: now, items: [], unavailable: true) }
    }
}

struct RemindersWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RemindersEntry
    private var limit: Int {
        switch family {
        case .systemSmall: 3
        case .systemMedium: 3
        case .systemLarge: 8
        case .accessoryRectangular: 2
        default: 3
        }
    }
    var body: some View {
        content.containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
            .widgetURL(URL(string: "orbit://today"))
    }
    @ViewBuilder private var content: some View {
        if entry.unavailable {
            Text("Open Orbit to set up your planner.").font(.caption)
        } else if family == .accessoryRectangular {
            VStack(alignment: .leading, spacing: 1) {
                if entry.items.isEmpty { Text("No reminders").font(.headline) }
                ForEach(entry.items.prefix(limit)) { item in
                    Text("\(time(item.time)) \(item.title)").font(.caption).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
                Label("Reminders", systemImage: "bell").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if entry.items.isEmpty {
                    Spacer(minLength: 0)
                    Text("Nothing to be reminded of today or tomorrow.").font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    ForEach(entry.items.prefix(limit)) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: item.habit ? "repeat" : "circle").font(.caption2).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(family == .systemSmall ? 1 : 2)
                                Text(time(item.time)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
    /// "4:30 PM" today, "Tomorrow 9:00 AM" after that.
    private func time(_ date: Date) -> String {
        let clock = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? clock : "Tomorrow " + clock
    }
}

struct RemindersWidget: Widget {
    let kind = "OrbitReminders"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RemindersProvider()) { RemindersWidgetView(entry: $0) }
            .configurationDisplayName("Reminders")
            .description("What Orbit will remind you about next, today and tomorrow.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}
