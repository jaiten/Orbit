import SwiftData
import SwiftUI
import LocalAuthentication

private enum PlannerPage: String, CaseIterable, Identifiable {
    case today = "Today", calendar = "Calendar", tasks = "Tasks", notes = "Notes", habits = "Habits", settings = "Settings"
    var id: Self { self }
    var icon: String {
        switch self {
        case .today: "sun.max"
        case .calendar: "calendar"
        case .tasks: "checklist"
        case .notes: "note.text"
        case .habits: "repeat"
        case .settings: "gearshape"
        }
    }
}

@MainActor struct NativePlanner: View {
    let demo: Bool
    let captureRequest: Int
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \PlannerTask.sortOrder) private var entries: [PlannerTask]
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var logs: [HabitLog]
    @Query private var sections: [TaskList]
    @Query(filter: #Predicate<SyncEntry> { $0.conflict != nil }) private var conflicts: [SyncEntry]
    @ObservedObject private var sync = SyncService.shared
    @State private var page: PlannerPage? = .today
    @State private var day = PlannerLogic.todayDate
    @State private var search = ""
    @State private var draft = ""
    @State private var edited: PlannerTask?
    @State private var editedHabit: Habit?
    @State private var addingHabit = false
    @State private var error: String?
    @FocusState private var captureFocused: Bool

    private var tasks: [PlannerTask] { entries.filter { !$0.note } }
    private var notes: [PlannerTask] { entries.filter(\.note) }
    private var todayKey: String { PlannerLogic.today }
    private var todayTasks: [PlannerTask] {
        tasks.filter { task in
            TodayRules.onDay(.init(day: task.day, completedDay: task.completedAt.map(PlannerLogic.plannerDay),
                                  someday: task.listID == TodayRules.somedayID, deadline: task.deadline),
                             day: todayKey, today: todayKey)
        }
    }

    var body: some View {
        NavigationSplitView {
            List(PlannerPage.allCases, selection: $page) { item in
                Label(item.rawValue, systemImage: item.icon).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 200)
            .safeAreaInset(edge: .bottom) {
                Label(demo ? "Sample data" : sync.status, systemImage: "circle.fill")
                    .font(.caption).foregroundStyle(.secondary).padding(12)
            }
        } detail: {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text((page ?? .today).rawValue).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        details
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                }
                if page != .settings && page != .notes {
                    Divider()
                    HStack(spacing: 12) {
                        TextField("Add a task, like gym tomorrow 6pm", text: $draft)
                            .textFieldStyle(.roundedBorder).focused($captureFocused).onSubmit(add)
                        Button(action: add) { Label("Add", systemImage: "arrow.up") }
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }.padding(16)
                }
            }.background(DayTheme.surface.opacity(0.25))
        }
        .onChange(of: captureRequest) { _, _ in
            if page == .notes || page == .settings { page = .today }
            captureFocused = true
        }
        .task(id: demo) {
            guard !demo else { return }
            while !Task.isCancelled {
                await sync.run(context)
                try? await Task.sleep(for: .seconds(sync.pollInterval))
            }
        }
        .onChange(of: scenePhase) { _, scene in
            if scene == .active && !demo { Task { await sync.run(context) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("OrbitLocalChange"))) { _ in
            guard !demo else { return }
            Task { await sync.runAfterLocalChange(context); try? await refreshReminders(context) }
        }
        .sheet(item: $edited) { task in
            NativeTaskEditor(task: task) { commit in change(commit) }.frame(minWidth: 480, minHeight: 390)
        }
        .sheet(item: $editedHabit) { habit in NativeHabitEditor(habit: habit) { commit in change(commit) } }
        .sheet(isPresented: $addingHabit) { NativeHabitEditor(habit: nil) { commit in change(commit) } }
        .alert("Orbit", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    @ViewBuilder private var details: some View {
        switch page ?? .today {
        case .today:
            todayBoard
        case .calendar:
            HStack(alignment: .top, spacing: 20) {
                DatePicker("Day", selection: $day, displayedComponents: .date).datePickerStyle(.graphical).frame(width: 255)
                VStack(alignment: .leading, spacing: 12) {
                    taskCard("Scheduled tasks", tasks.filter { $0.day == PlannerLogic.dayKey(day) })
                    card("Calendar events") { events(on: day) }
                }
            }
        case .tasks:
            TextField("Search tasks", text: $search).textFieldStyle(.roundedBorder)
            let matching = tasks.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
            taskCard("To-dos", matching.filter { $0.completedAt == nil && $0.listID != TodayRules.somedayID })
            taskCard("Someday", matching.filter { $0.completedAt == nil && $0.listID == TodayRules.somedayID })
            taskCard("Completed", matching.filter { $0.completedAt != nil })
        case .notes:
            Button("New note", systemImage: "square.and.pencil") {
                change {
                    let note = PlannerTask(title: "New note")
                    note.isNote = true; context.insert(note)
                    try Mutations.save(context)
                    edited = note
                }
            }
            card("Notes") {
                if notes.isEmpty { Text("No notes yet.").foregroundStyle(.secondary) }
                ForEach(notes) { note in
                    let section = sections.first { $0.id == note.listID }
                    let locked = note.locked == true || section?.locked == true
                    Button(locked ? "Locked note" : section?.hidden == true ? "Hidden note" : note.title.isEmpty ? "Untitled" : note.title,
                           systemImage: locked ? "lock" : "note.text") { openNote(note, locked: locked) }
                }
            }
        case .habits:
            Button("New habit", systemImage: "plus") { addingHabit = true }
            habitCard("Habits and counters", habits)
        case .settings:
            NativeAccount(demo: demo)
            if !demo && !conflicts.isEmpty {
                card("Sync conflicts") {
                    ForEach(conflicts) { entry in
                        HStack {
                            Text(entry.key)
                            Spacer()
                            Button("Keep this Mac’s version") { resolve(entry, local: true) }
                            Button("Use synced version") { resolve(entry, local: false) }
                        }
                    }
                }
            }
        }
    }

    private struct Placement: Decodable { var column: String; var order: Int }

    private var todayBoard: some View {
        let layout = sync.desktopTodayLayout
        let positions = layout["todayPanelLayout"].flatMap { try? JSONDecoder().decode([String: Placement].self, from: Data($0.utf8)) } ?? [:]
        let visibility = layout["todayPanelVisibility"].flatMap { try? JSONDecoder().decode([String: Bool].self, from: Data($0.utf8)) } ?? [:]
        let split = layout["todayHabitsSplit"] == "on"
        let panels = ["tasks", "upcoming", "recent", "plan", "habits", "habits-weekly", "habits-monthly", "habits-avoid", "counters", "heatmap"]
        func column(_ side: String) -> [String] {
            panels.enumerated().filter { _, id in
                let fallback = id == "tasks" ? "main" : "side"
                let visible = id != "heatmap" || visibility[id] == true
                return (positions[id]?.column ?? fallback) == side && visible &&
                    (id == "tasks" || visibility[id.hasPrefix("habits-") ? "habits" : id] != false) &&
                    (!id.hasPrefix("habits-") || split)
            }.sorted { (positions[$0.element]?.order ?? $0.offset) < (positions[$1.element]?.order ?? $1.offset) }.map(\.element)
        }
        let width = min(75, max(35, Double(layout["todayColumnShare"] ?? "") ?? 65))
        return HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 12) { ForEach(column("main"), id: \.self) { panel($0, split: split) } }
                .frame(maxWidth: .infinity, alignment: .top)
                .layoutPriority(1)
            VStack(spacing: 12) { ForEach(column("side"), id: \.self) { panel($0, split: split) } }
                .containerRelativeFrame(.horizontal) { length, _ in max(215, (length - 66) * (100 - width) / 100) }
        }
    }

    @ViewBuilder private func panel(_ id: String, split: Bool) -> some View {
        let todayHabits = habits.filter { !$0.isCounter && PlannerLogic.isDue($0, logs: logs, at: PlannerLogic.todayDate) }
        switch id {
        case "tasks":
            taskCard("To-dos", todayTasks)
        case "upcoming":
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: PlannerLogic.todayDate) ?? .now
            let horizon = Calendar.current.date(byAdding: .day, value: Int(sync.desktopTodayLayout["upcomingDays"] ?? "") ?? 7,
                                                to: PlannerLogic.todayDate) ?? tomorrow
            card("Coming up") {
                let planned = tasks.filter { ($0.day ?? "") > todayKey && ($0.day ?? "") <= PlannerLogic.dayKey(horizon) && $0.completedAt == nil }
                if planned.isEmpty { Text("Nothing planned ahead.").foregroundStyle(.secondary) }
                ForEach(planned.prefix(6)) { task in
                    Button(task.title) { edited = task }.buttonStyle(.plain)
                }
            }
        case "recent", "heatmap":
            card(id == "recent" ? "Recent progress" : "Overall progress") {
                let days = id == "recent" || sync.desktopTodayLayout["overallProgressRange"] == "7" ? 7 : 30
                let progress = PlannerLogic.consistencySeries(habits: habits, logs: logs, ending: PlannerLogic.todayDate,
                                                              days: days, tasks: tasks)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 8) {
                    ForEach(Array(progress.enumerated()), id: \.offset) { _, value in
                        Circle().stroke(DayTheme.accent.opacity(0.15), lineWidth: 3)
                            .overlay {
                                Circle().trim(from: 0, to: value).stroke(DayTheme.accent, style: .init(lineWidth: 3, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            }.frame(width: 20, height: 20)
                            .accessibilityLabel(value.formatted(.percent))
                    }
                }
            }
        case "plan":
            card("Your plan") {
                Text("\(todayTasks.filter { $0.completedAt != nil }.count) of \(todayTasks.count) tasks completed")
                    .foregroundStyle(.secondary)
            }
        case "habits":
            habitCard(split ? "Daily habits" : "Habits", split ? todayHabits.filter { !["WEEKLY", "MONTHLY"].contains($0.frequencyRule) && !$0.isAvoid } : todayHabits)
        case "habits-weekly":
            habitCard("Weekly habits", todayHabits.filter { $0.frequencyRule == "WEEKLY" })
        case "habits-monthly":
            habitCard("Monthly habits", todayHabits.filter { $0.frequencyRule == "MONTHLY" })
        case "habits-avoid":
            habitCard("Avoiding", todayHabits.filter(\.isAvoid))
        case "counters":
            habitCard("Counters", habits.filter(\.isCounter))
        default:
            EmptyView()
        }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        DayCard {
            SectionHeading(title: title)
            content()
        }.overlay { RoundedRectangle(cornerRadius: DayTheme.radius).strokeBorder(.secondary.opacity(0.2)) }
    }

    private func taskCard(_ title: String, _ tasks: [PlannerTask]) -> some View {
        card(title) {
            if tasks.isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary) }
            ForEach(tasks) { task in
                HStack {
                    Button {
                        change { try Mutations.toggle(task, in: context) }
                    } label: {
                        Image(systemName: task.completedAt == nil ? "circle" : "checkmark.circle.fill").foregroundStyle(DayTheme.accent)
                    }.buttonStyle(.plain).accessibilityLabel(task.completedAt == nil ? "Complete \(task.title)" : "Reopen \(task.title)")
                    Button(task.title) { edited = task }.buttonStyle(.plain).strikethrough(task.completedAt != nil)
                    Spacer()
                    if let due = TodayRules.deadlineLabel(task.deadline, today: todayKey) {
                        Text(due.text).font(.caption).foregroundStyle(DayTheme.accent)
                    }
                }.contextMenu {
                    Button("Edit") { edited = task }
                    if task.completedAt == nil {
                        Menu("Do on…") {
                            ForEach(0..<7, id: \.self) { offset in
                                if let day = Calendar.current.date(byAdding: .day, value: offset, to: PlannerLogic.todayDate) {
                                    Button(offset == 0 ? "Today" : offset == 1 ? "Tomorrow" : day.formatted(.dateTime.weekday(.wide))) {
                                        change { TodayRules.moveToDay(task, day: day); try Mutations.save(context) }
                                    }
                                }
                            }
                            if task.listID != TodayRules.somedayID {
                                Button("Someday") { change { try TodayRules.moveToSomeday(task, in: context); try Mutations.save(context) } }
                            }
                        }
                    }
                    Button("Delete", role: .destructive) { change { context.delete(task); try Mutations.save(context) } }
                }
            }
        }
    }

    private func habitCard(_ title: String, _ habits: [Habit]) -> some View {
        card(title) {
            if habits.isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary) }
            ForEach(habits) { habit in
                HStack {
                    let checked = PlannerLogic.checkedToday(habit, logs: logs, at: PlannerLogic.todayDate)
                    Button {
                        change {
                            if checked && !habit.isCounter { try Mutations.undoLog(habit, at: PlannerLogic.todayDate, in: context) }
                            else { try Mutations.log(habit, at: PlannerLogic.todayDate, in: context) }
                        }
                    } label: {
                        Image(systemName: habit.isCounter ? "plus.circle" : checked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(DayTheme.color(habit.color))
                    }.buttonStyle(.plain).accessibilityLabel("Log \(habit.title)")
                    Text(habit.title)
                    Spacer()
                    Text(PlannerLogic.detail(habit, logs: logs, at: PlannerLogic.todayDate)).font(.caption).foregroundStyle(.secondary)
                }.contextMenu {
                    Button("Edit habit") { editedHabit = habit }
                    Button("Take one off") { change { try Mutations.undoLog(habit, at: PlannerLogic.todayDate, in: context) } }
                    if habit.isAvoid {
                        let slipped = PlannerLogic.counts(habit, logs: logs)[todayKey] == HabitRules.slip
                        Button(slipped ? "Take back today’s slip" : "I slipped today") {
                            change { try Mutations.slip(habit, at: PlannerLogic.todayDate, slipped: !slipped, in: context) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func events(on date: Date) -> some View {
        let start = Calendar.current.startOfDay(for: date)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
        let events = sync.sharedCalendarEvents.filter { $0.start < end && $0.end >= start }
        if events.isEmpty { Text("No synced events for this day.").foregroundStyle(.secondary) }
        ForEach(events) { event in
            LabeledContent(event.title, value: event.allDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
        }
    }

    private func add() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        change {
            let defaultDay: DefaultDay = page == .calendar ? .day(PlannerLogic.dayKey(day)) : page == .tasks ? .undated : .today
            try QuickAddSaver.save(QuickAdd.parse(text, defaultDay: defaultDay), in: context)
            draft = ""
        }
    }

    private func openNote(_ note: PlannerTask, locked: Bool) {
        guard locked else { edited = note; return }
        Task {
            do {
                if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock this Orbit note") { edited = note }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func resolve(_ entry: SyncEntry, local: Bool) {
        Task {
            do { try await sync.resolve(entry, local: local, context: context) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func change(_ operation: () throws -> Void) {
        do { try operation() } catch { self.error = error.localizedDescription }
    }
}
