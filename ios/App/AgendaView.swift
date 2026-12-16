import SwiftUI
import SwiftData

/// How much of the plan the Overview shows: a week, a month, or everything.
enum AgendaScope: String, CaseIterable, Identifiable {
    case day, week, month, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        case .all: return "All"
        }
    }
    var title: String {
        switch self {
        case .day: return "Today"
        case .week: return "This week"
        case .month: return "This month"
        case .all: return "Everything"
        }
    }
}

/// Week, month and everything: tasks grouped by day (or by when, for everything) and how each habit is going.
struct AgendaView: View {
    let scope: AgendaScope
    let day: Date
    var edit: (PlannerTask) -> Void
    var editHabit: (Habit) -> Void
    @Environment(\.orbitAccent) private var accent
    @Query(sort: \PlannerTask.sortOrder) private var allTasks: [PlannerTask]
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var logs: [HabitLog]
    @AppStorage("compactRows") private var compactRows = false
    @AppStorage("agendaCompletedExpanded") private var showCompleted = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var rowSpacing: CGFloat { DayTheme.rowSpacing(compact: compactRows, typeSize: typeSize) }
    private var tasks: [PlannerTask] { allTasks.filter { !$0.note } }
    /// A titled run of tasks: a day key, or a TaskDateGroup name for everything.
    private struct TaskRun: Identifiable { let id: String; let items: [PlannerTask] }
    private var today: String { PlannerLogic.today }

    /// The local days in the week or month, in order.
    private var dayKeys: [String] {
        let calendar = Calendar.current
        let component: Calendar.Component = scope == .week ? .weekOfYear : .month
        guard scope != .all, scope != .day, let interval = calendar.dateInterval(of: component, for: day) else { return [] }
        var keys: [String] = []
        var date = interval.start
        while date < interval.end {
            keys.append(PlannerLogic.dayKey(date))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        return keys
    }
    private var inRange: [PlannerTask] {
        if scope == .all { return tasks }
        let keys = Set(dayKeys)
        return tasks.filter { $0.day.map(keys.contains) == true }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CGFloat(DesignTokens.spaceL)) {
            let planned = inRange
            PlanCard(done: planned.filter { $0.completedAt != nil }.count, total: planned.count, accent: accent.fill)
            if scope == .all { everything } else { byDay }
            habitSection
        }
    }

    @ViewBuilder private var byDay: some View {
        // Open tasks from earlier days are shown on today, as on Today.
        let earlier = tasks.filter { $0.completedAt == nil && ($0.day ?? today) < today && $0.listID != TodayRules.somedayID }
        let days = dayKeys.map { key in TaskRun(id: key, items: (key == today ? earlier : []) + inRange.filter { $0.day == key }) }.filter { !$0.items.isEmpty }
        if days.isEmpty {
            Text(scope == .week ? "Nothing planned this week." : "Nothing planned this month.")
                .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
        ForEach(days) { group in
            let date = QuickAdd.start(of: group.id, time: nil) ?? .now
            section(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()), note: group.id == today ? "Today" : "\(group.items.filter { $0.completedAt != nil }.count) of \(group.items.count) done", group.items)
        }
    }

    @ViewBuilder private var everything: some View {
        let groups = TaskDateGroup.allCases.map { group in
            TaskRun(id: group.rawValue, items: tasks.filter { TaskDateGroup.group(day: $0.day, someday: $0.listID == TodayRules.somedayID, completed: $0.completedAt != nil, today: today) == group })
        }.filter { !$0.items.isEmpty }
        if groups.isEmpty { Text("No tasks yet. Add one above.").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4) }
        ForEach(groups) { group in
            if group.id == TaskDateGroup.completed.rawValue {
                DisclosureGroup(isExpanded: $showCompleted) {
                    rows(group.items).padding(.top, 8)
                } label: {
                    Text("Completed (\(group.items.count))").font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary.opacity(0.75))
                }
            } else {
                section(group.id, note: "\(group.items.count)", group.items)
            }
        }
    }

    @ViewBuilder private var habitSection: some View {
        // Counters have no schedule to summarise.
        let regular = habits.filter { !$0.isCounter }
        if !regular.isEmpty {
            VStack(alignment: .leading, spacing: CGFloat(DesignTokens.spaceS)) {
                SectionLabel(title: "Habits", note: scope == .all ? "Since added" : scope.title)
                VStack(spacing: rowSpacing) {
                    ForEach(regular) { habit in
                        let summary = self.summary(habit)
                        Button { editHabit(habit) } label: { HabitSummaryRow(habit: habit, done: summary.done, due: summary.due) }
                            .buttonStyle(OrbitPress())
                    }
                }
            }
        }
    }

    private func section(_ title: String, note: String, _ items: [PlannerTask]) -> some View {
        VStack(alignment: .leading, spacing: CGFloat(DesignTokens.spaceS)) {
            SectionLabel(title: title, note: note)
            rows(items)
        }
    }

    private func rows(_ items: [PlannerTask]) -> some View {
        VStack(spacing: rowSpacing) {
            ForEach(items.sorted(by: order)) { task in TaskRow(task: task) { edit(task) }.equatable().transition(.orbitRow) }
        }.animation(reduceMotion ? nil : .orbitFold, value: items.sorted(by: order).map(\.id))
    }

    private func order(_ a: PlannerTask, _ b: PlannerTask) -> Bool {
        if (a.completedAt == nil) != (b.completedAt == nil) { return a.completedAt == nil }
        if a.hasTime != b.hasTime { return a.hasTime }
        return a.hasTime ? (a.dueDate ?? .distantFuture) < (b.dueDate ?? .distantFuture) : a.sortOrder < b.sortOrder
    }

    /// Scheduled days in the period, up to today and not before the habit existed, and how many were checked.
    private func summary(_ habit: Habit) -> (done: Int, due: Int) {
        let created = PlannerLogic.plannerDay(habit.createdAt)
        var keys: [String]
        if scope == .all {
            keys = []
            var key = created
            while key <= today && keys.count < 3660 { keys.append(key); key = HabitRules.addDays(key, 1) }
        } else {
            keys = dayKeys.filter { $0 <= today && $0 >= created }
        }
        let counts = PlannerLogic.counts(habit, logs: logs)
        let scheduled = keys.filter { HabitRules.scheduledOn(rule: habit.frequencyRule, day: $0) }
        let done = scheduled.filter { HabitRules.checked(rule: habit.frequencyRule, target: habit.target, counts: counts, day: $0) }.count
        return (done, scheduled.count)
    }
}

/// A habit over a period: its icon, title, "4 of 6 days" and a small bar in the habit's colour.
struct HabitSummaryRow: View {
    let habit: Habit
    let done: Int
    let due: Int
    var body: some View {
        let color = DayTheme.color(habit.color)
        HStack(spacing: 12) {
            Image(systemName: ItemIcons.symbol(habit.icon, title: habit.title)).font(.system(size: 18)).foregroundStyle(color).frame(width: 24)
            Text(habit.title).font(.body).foregroundStyle(.primary).lineLimit(2)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text(due == 0 ? "Not due yet" : "\(done) of \(due) days").font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                Capsule().fill(Color.orbitTrack(DesignTokens.tintProgressTrack)).frame(width: 64, height: 4)
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: due == 0 ? 0 : 64 * CGFloat(done) / CGFloat(due), height: 4)
                    }
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 56)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: DayTheme.rowRadius, style: .continuous))
        .orbitSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(habit.title), \(done) of \(due) scheduled days checked")
        .accessibilityHint("Opens the habit")
    }
}

/// Calendar's Overview: every task in the week, the month or everything, and how each habit is going.
struct AgendaSheet: View {
    var day: Date = .now
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.orbitAccent) private var accent
    @AppStorage("overviewScope") private var scope = AgendaScope.week
    @State private var editing: PlannerTask?
    @State private var editingHabit: Habit?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CGFloat(DesignTokens.spaceL)) {
                    Picker("Show", selection: $scope) {
                        ForEach(AgendaScope.allCases.filter { $0 != .day }) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("overview-scope")
                    AgendaView(scope: scope == .day ? .week : scope, day: day, edit: { editing = $0 }, editHabit: { editingHabit = $0 })
                }
                .padding(.horizontal, CGFloat(DesignTokens.screenPadding)).padding(.vertical, CGFloat(DesignTokens.spaceS))
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .background(DayTheme.canvas(scheme)).tint(accent.fill)
            .navigationTitle(scope == .day ? AgendaScope.week.title : scope.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $editing) { TaskEditor(task: $0).presentationDragIndicator(.visible) }
            .sheet(item: $editingHabit) { HabitEditor(habit: $0).presentationDragIndicator(.visible) }
        }
    }
}

/// Tasks: Someday first, then tasks without a category by day (Today, including earlier days, then Upcoming), then each
/// category. Groups and completed items can stay folded away. Rows match Today's spacing.
struct TasksView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("compactRows") private var compactRows = false
    @Query(sort: \PlannerTask.sortOrder) private var tasks: [PlannerTask]
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    @State private var scope = "All tasks"
    @State private var search = ""
    @State private var editing: PlannerTask?
    @State private var managing = false
    @State private var showCompleted = false
    @State private var collapsedCategories: Set<String> = []
    /// A category tile tapped on the board: the list below shows only that category. Tap it again for all.
    @State private var focusCategory: UUID?
    @AppStorage(CategoryExpansion.key) private var expandedCategories = ""
    @Environment(\.orbitAccent) private var accent
    private var visible: [PlannerTask] {
        let today = PlannerLogic.today
        let interval = Calendar.current.dateInterval(of: .weekOfYear, for: PlannerLogic.todayDate)!
        let start = PlannerLogic.dayKey(interval.start), end = PlannerLogic.dayKey(interval.end)
        return tasks.filter { task in
            guard !task.note, search.isEmpty || task.title.localizedCaseInsensitiveContains(search) || task.notes.localizedCaseInsensitiveContains(search) else { return false }
            switch scope {
            case "Today": return task.listID != TodayRules.somedayID && (task.day == today || (task.completedAt == nil && (task.day ?? "9999") < today))
            case "This week": return task.listID != TodayRules.somedayID && (task.day ?? "") >= start && (task.day ?? "9999") < end
            case "Future": return task.listID != TodayRules.somedayID && (task.day ?? "") > today
            case "Someday": return task.day == nil || task.listID == TodayRules.somedayID
            default: return true
            }
        }.sorted { a, b in
            if a.day != b.day { return (a.day ?? "9999") < (b.day ?? "9999") }
            return a.sortOrder < b.sortOrder
        }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PageHeader(eyebrow: "", title: "Tasks") {
                        Button { managing = true } label: { Label("Categories", systemImage: "folder").font(.body).frame(minHeight: 44).fixedSize(horizontal: true, vertical: false) }
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search tasks", text: $search).textInputAutocapitalization(.never)
                    }.padding(.horizontal, 14).frame(minHeight: 44).orbitSurface(radius: CGFloat(DesignTokens.radiusInput))
                    // A plain menu in the text colour, like Today's "By time": the accent stays for today.
                    Menu {
                        Picker("Show tasks", selection: $scope) {
                            ForEach(["All tasks", "Today", "This week", "Future", "Someday"], id: \.self) { Text($0) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(scope)
                            Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Color.secondary)
                        }.font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
                            .padding(.horizontal, 12).frame(minHeight: 36)
                            .orbitSurface(radius: 10)
                    }.tint(.primary).accessibilityLabel("Show tasks").accessibilityValue(scope)
                    if visible.isEmpty { ContentUnavailableView("No tasks in this view", systemImage: "checklist") }
                    let allGroups = PlannerLogic.categoryGroups(visible, categories: categories.map { ($0.id, $0.name) },
                                                                includeEmpty: scope == "All tasks" && search.isEmpty)
                    // The board: a tinted tile per category with a ring for how much is done. Tiles pick which category
                    // to show, so with only one there is nothing to pick and the tile would repeat the list below.
                    if allGroups.count > 1 && search.isEmpty {
                        LazyVGrid(columns: HabitsView.boardColumns(typeSize), spacing: 12) {
                            ForEach(allGroups, id: \.id) { group in
                                let list = categories.first { $0.id == group.id }
                                CategoryTile(name: group.name, open: group.open.count, done: group.done, total: group.total,
                                             color: list.map { DayTheme.color($0.color) } ?? accent.fill,
                                             selected: focusCategory == group.id) {
                                    withAnimation(reduceMotion ? nil : .orbitFold) { focusCategory = focusCategory == group.id ? nil : group.id }
                                }
                            }
                        }
                    }
                    let focused = search.isEmpty ? focusCategory.flatMap { id in allGroups.contains { $0.id == id } ? id : nil } : nil
                    let open = visible.filter { $0.completedAt == nil && (focused == nil || $0.listID == focused) }
                    // Someday tasks whose @rule is on today are listed apart, above Someday.
                    let active = SomedayRules.activeTags(on: PlannerLogic.todayDate, rules: SomedayRules.rules, bridge: CalendarBridge.shared)
                    let showing = { (task: PlannerTask) in task.listID == TodayRules.somedayID && SomedayRules.isSomedayShown(task.title, active: active) }
                    category("Showing today", id: "showing-today", items: open.filter { someday($0) && showing($0) })
                    category("Someday", id: TodayRules.somedayID.uuidString, items: open.filter { someday($0) && !showing($0) })
                    ForEach([TaskDateGroup.today, .upcoming]) { group in
                        category(group.rawValue, id: group.rawValue, items: open.filter { !someday($0) && dateGroup($0) == group })
                    }
                    // Each category is a dropdown whose ring shows how much of it is done.
                    // With everything showing, empty categories are listed too, so + can fill them.
                    ForEach(allGroups.filter { focused == nil || $0.id == focused }, id: \.id) { group in
                        let list = categories.first { $0.id == group.id }
                        CategoryGroup(name: group.name, done: group.done, started: group.started, total: group.total,
                                      color: list.map { DayTheme.color($0.color) } ?? accent.fill,
                                      expanded: search.isEmpty ? CategoryExpansion.binding($expandedCategories, id: group.id) : .constant(true),
                                      listID: group.id, defaultDay: captureDay,
                                      ungroup: list.map { list in { try? Mutations.ungroup(list, context: context) } }) {
                            if group.open.isEmpty && group.total > 0 {
                                Text("All done.").font(.subheadline).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 44).padding(.vertical, 12)
                            }
                            ForEach(Array(group.open.enumerated()), id: \.element.id) { index, task in
                                VStack(spacing: 0) {
                                    if index > 0 { Divider().padding(.leading, 44) }
                                    TaskRow(task: task) { editing = task }.equatable()
                                }.transition(.orbitRow)
                            }
                        }.animation(reduceMotion ? nil : .orbitFold, value: group.open.map(\.id))
                    }
                    let completed = visible.filter { $0.completedAt != nil && (focused == nil || $0.listID == focused) }
                    if !completed.isEmpty {
                        DisclosureGroup(isExpanded: $showCompleted) {
                            rows(completed)
                        } label: { Text("Completed (\(completed.count))").font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary.opacity(0.75)) }
                    }
                }
                .padding(.top, CGFloat(DesignTokens.spaceS))
                .padding(.horizontal, CGFloat(DesignTokens.screenPadding)).padding(.bottom, CGFloat(DesignTokens.spaceSection))
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .captureDock(scheme) { InlineCapture(defaultDay: captureDay) }
            .background(DayTheme.canvas(scheme))
            .navigationTitle("Tasks").toolbar(.hidden, for: .navigationBar)
            .sheet(item: $editing) { TaskEditor(task: $0).presentationDragIndicator(.visible) }
            .sheet(isPresented: $managing) { ListsView(categoryMode: true).presentationDragIndicator(.visible) }
        }
    }
    private var categories: [TaskList] { lists.filter(\.isUserCategory) }
    /// The day new tasks get on this page: none for All tasks and Someday, tomorrow for Future, else today.
    private var captureDay: DefaultDay {
        scope == "Someday" || scope == "All tasks" ? .undated : scope == "Future" ? .day(HabitRules.addDays(PlannerLogic.today, 1)) : .today
    }
    /// Tasks filed in a category that no longer exists (or in a note section) count as uncategorized,
    /// so nothing disappears from this page.
    private func uncategorized(_ task: PlannerTask) -> Bool {
        guard let id = task.listID else { return true }
        return id != TodayRules.somedayID && !categories.contains { $0.id == id }
    }
    /// The Someday list, plus undated tasks with no category.
    private func someday(_ task: PlannerTask) -> Bool {
        task.listID == TodayRules.somedayID || (uncategorized(task) && task.day == nil)
    }
    private func dateGroup(_ task: PlannerTask) -> TaskDateGroup? {
        guard uncategorized(task) else { return nil }
        return TaskDateGroup.group(day: task.day, someday: false, completed: false, today: PlannerLogic.today)
    }
    private func rows(_ items: [PlannerTask]) -> some View {
        VStack(spacing: DayTheme.rowSpacing(compact: compactRows, typeSize: typeSize)) {
            ForEach(items) { task in TaskRow(task: task) { editing = task }.equatable().transition(.orbitRow) }
        }.padding(.top, CGFloat(DesignTokens.spaceS))
            .animation(reduceMotion ? nil : .orbitFold, value: items.map(\.id))
    }
    @ViewBuilder private func category(_ name: String, id: String, items: [PlannerTask]) -> some View {
        if !items.isEmpty {
            DisclosureGroup(isExpanded: Binding(get: { !collapsedCategories.contains(id) || !search.isEmpty }, set: { expanded in
                if expanded { collapsedCategories.remove(id) } else { collapsedCategories.insert(id) }
            })) {
                rows(items)
            } label: {
                HStack(spacing: 6) {
                    Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("\(items.count)").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine)
            }.tint(.secondary)
        }
    }
}

/// A category on the Tasks board: tinted in its colour, a ring for how much of it is done, its name and what
/// is left. Tapping it shows only that category below; the selected tile is outlined.
struct CategoryTile: View {
    let name: String
    let open: Int
    let done: Int
    let total: Int
    let color: Color
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var share: Double { total == 0 ? 0 : Double(done) / Double(total) }
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    Circle().stroke(color.opacity(0.2), lineWidth: 3.5)
                    if share > 0 {
                        Circle().trim(from: 0, to: share).stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                }.frame(width: 34, height: 34).animation(reduceMotion ? nil : .orbit, value: share)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
                    Text(open == 0 ? (total == 0 ? "Empty" : "All done") : "\(open) open").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(14).frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .background(Color.orbitSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(selected ? color : Color.primary.opacity(0.06), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(OrbitPress())
        .accessibilityLabel(name)
        .accessibilityValue("\(done) of \(total) done, \(open) open")
        .accessibilityHint(selected ? "Shows every category again" : "Shows only this category")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
