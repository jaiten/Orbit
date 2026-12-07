import SwiftUI
import SwiftData

/// Home layout is a device preference, never a destructive edit to planner data.
struct HomeLayoutEditor: View {
    @Environment(\.orbitAccent) private var accent
    /// The plan card, then the day's tasks and habits; history follows the actionable lists.
    static let defaultSections = "consistency,today,routine,completed,calendar,progress"
    static let defaultHidden = "progress"

    /// Upgrade only the previous default profile. Preserve customized orders, pins and visibility.
    static func upgradedLayout(sections: String, hidden: String) -> (sections: String, hidden: String) {
        let original = sections == "progress,today,routine,completed,calendar,consistency" && hidden == "consistency"
        let previous = sections == "progress,routine,today,completed,consistency,calendar" && hidden.isEmpty
        let habitsFirst = sections == "routine,today,completed,calendar,progress,consistency" && hidden == "progress,consistency"
        guard original || previous || habitsFirst else { return (sections, hidden) }
        return (defaultSections, defaultHidden)
    }
    @AppStorage("homeSections") private var stored = defaultSections
    @AppStorage("hiddenHomeSections") private var hidden = defaultHidden
    @AppStorage("showOverallProgress") private var showOverall = false
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    @Environment(\.dismiss) private var dismiss
    private var sections: [String] { let values = stored.split(separator: ",").map(String.init); return values.contains("overall") ? values : values + ["overall"] }
    static func title(_ id: String, lists: [TaskList]) -> String {
        switch id {
        case "consistency": return "Recent progress"
        case "overall": return "Overall progress"
        case "progress": return "Your plan"
        case "today": return "Your day"
        case "routine": return "Habits"
        case "completed": return "Completed"
        case "calendar": return "Calendar"
        default: return lists.first { "list:" + $0.id.uuidString == id }?.name ?? "List"
        }
    }
    /// Everything but Completed, which stays at the bottom of Today.
    private var arranged: [String] { sections.filter { $0 != "completed" } }
    private func visibility(_ id: String) -> some View {
        Toggle(Self.title(id, lists: lists), isOn: Binding(get: { id == "overall" ? showOverall : !hidden.split(separator: ",").contains(Substring(id)) }, set: { visible in
            if id == "overall" { showOverall = visible; return }
            var values = Set(hidden.split(separator: ",").map(String.init))
            if visible { values.remove(id) } else { values.insert(id) }
            hidden = values.sorted().joined(separator: ",")
        }))
    }
    var body: some View {
        NavigationStack {
            List {
                Section("Drag to arrange · switch off to hide") {
                    ForEach(arranged, id: \.self) { id in visibility(id) }
                        .onMove { from, to in var values = arranged; values.move(fromOffsets: from, toOffset: to); stored = (values + ["completed"]).joined(separator: ",") }
                }
                Section {
                    visibility("completed").moveDisabled(true)
                } footer: { Text("Always at the bottom of Today.") }
                Section("Pin a list") {
                    ForEach(lists.filter { $0.isTaskCategory && !sections.contains("list:" + $0.id.uuidString) }) { list in
                        Button(list.name, systemImage: "plus") { stored += ",list:" + list.id.uuidString }
                    }
                    Text("Pinned lists show their unfinished tasks. Hiding a section never deletes anything.").font(.footnote).foregroundStyle(.secondary)
                }
            }.environment(\.editMode, .constant(.active))
                .orbitFormBackground()
                .navigationTitle("Edit Today").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ConsistencyStrip: View {
    @Environment(\.orbitAccent) private var accent
    let habits: [Habit]
    let logs: [HabitLog]
    /// Passed in by Today, which has already read them.
    let tasks: [PlannerTask]
    private let range = 7
    @AppStorage("progressIncludesTasks") private var includeTasks = true
    /// The whole card opens habit history: the heading is the link, and tapping the rings does the same.
    @State private var showHistory = false
    var body: some View {
        let today = PlannerLogic.today
        // In someone's first week the strip starts on their first day; later days show as still to come.
        let keys = PlannerLogic.progressDays(firstDay: PlannerLogic.firstDay(habits: habits, logs: logs, tasks: tasks, today: today), today: today, count: range)
        let days = keys.map(Self.date)
        let fractions = PlannerLogic.consistencySeries(habits: habits, logs: logs, ending: days.last ?? PlannerLogic.todayDate, days: range, tasks: tasks, includeTasks: includeTasks)
        VStack(alignment: .leading, spacing: 10) {
            Button { showHistory = true } label: {
                HStack(spacing: 4) {
                    Text("Recent progress").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Recent progress").accessibilityHint("Opens habit history")
            .accessibilityIdentifier("recent-progress-history")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: range == 7 ? 7 : 10), spacing: 6) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    let ahead = keys[index] > today
                    let ratio = ahead ? 0 : fractions[index]
                    let isToday = keys[index] == today
                    // Terracotta only for today; earlier days show how far they got in a quiet ink.
                    let stroke = isToday ? accent.fill : Color.primary.opacity(0.42)
                    VStack(spacing: 4) {
                        // A neutral track under each day; the colour shows only how far each day got.
                        Circle().strokeBorder(ahead ? Color.clear : Color.orbitTrack(0.08), lineWidth: 3)
                            .overlay {
                                if ahead { Circle().strokeBorder(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])) }
                                else if ratio >= 1 { Circle().stroke(stroke, lineWidth: 3).padding(1.5) }
                                else { Circle().trim(from: 0, to: ratio).stroke(stroke, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)).padding(1.5) }
                            }.frame(width: range == 7 ? 30 : 20, height: range == 7 ? 30 : 20)
                        if range == 7 {
                            Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(isToday ? .semibold : .regular))
                                .foregroundStyle(isToday ? AnyShapeStyle(accent.text) : ahead ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                        }
                    }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.formatted(date: .abbreviated, time: .omitted)), " + (ahead ? "still to come" : "\(Int(ratio * 100)) percent complete"))
                    .accessibilityIdentifier("progress-day-" + keys[index])
                    .accessibilityAddTraits(.isImage)
                }
            }
            // A see-through layer takes the tap, so each day stays its own image for VoiceOver (the heading is the button).
            .overlay { Color.clear.contentShape(Rectangle()).onTapGesture { showHistory = true }.accessibilityHidden(true) }
        }
        .navigationDestination(isPresented: $showHistory) { HabitHistoryIndex() }
    }
}

extension ConsistencyStrip {
    static func date(_ key: String) -> Date {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return PlannerLogic.todayDate }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? PlannerLogic.todayDate
    }
}

struct OrbitMark: View {
    @Environment(\.orbitAccent) private var accent
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(accent.fill)
            Circle().trim(from: 0, to: 0.75).stroke(.white, style: StrokeStyle(lineWidth: 4.5, lineCap: .round)).frame(width: 23, height: 23)
            Circle().fill(.white).frame(width: 6, height: 6).offset(x: 9, y: -9)
        }.frame(width: 48, height: 48).accessibilityHidden(true)
    }
}

struct OverallProgressCard: View {
    let habits: [Habit]
    let logs: [HabitLog]
    let tasks: [PlannerTask]
    @AppStorage("overallProgressRange") private var range = 30
    @AppStorage("progressIncludesTasks") private var includesTasks = true
    @Environment(\.orbitAccent) private var accent
    var body: some View {
        let count = range == 7 ? 7 : 30
        let fractions = PlannerLogic.consistencySeries(habits: habits, logs: logs, ending: PlannerLogic.todayDate, days: count, tasks: tasks, includeTasks: includesTasks)
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Overall progress").font(.subheadline.weight(.semibold)); Spacer(); Text(count == 7 ? "Past week" : "Past month").font(.caption).foregroundStyle(.secondary) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                ForEach(Array(fractions.enumerated()), id: \.offset) { index, value in
                    let date = Calendar.current.date(byAdding: .day, value: index - count + 1, to: PlannerLogic.todayDate)!
                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(value == 0 ? 0.05 : 0.08 + 0.2 * value))
                        .frame(height: 28).overlay { Text(date.formatted(.dateTime.day())).font(.caption2).foregroundStyle(.secondary) }
                        .accessibilityLabel("\(date.formatted(date: .abbreviated, time: .omitted)), \(Int(value * 100)) percent complete")
                }
            }
        }.orbitCard()
    }
}
