import SwiftUI
import SwiftData

/// Tasks and habits picked with Select (touch and hold a row): while any are picked, a tap on a row picks or
/// drops it, and the selection bar acts on them all at once, as right-clicking a selection does on Mac and Windows.
@MainActor final class RowSelection: ObservableObject {
    static let shared = RowSelection()
    @Published private(set) var tasks: Set<UUID> = []
    @Published private(set) var habits: Set<UUID> = []
    var active: Bool { !tasks.isEmpty || !habits.isEmpty }
    var count: Int { tasks.count + habits.count }
    func toggle(task id: UUID) { if tasks.remove(id) == nil { tasks.insert(id) } }
    func toggle(habit id: UUID) { if habits.remove(id) == nil { habits.insert(id) } }
    func clear() { tasks = []; habits = [] }
}

/// The bar shown while rows are selected: what is picked, and what can be done to all of it.
struct SelectionBar: View {
    @ObservedObject private var selection = RowSelection.shared
    @Environment(\.modelContext) private var context
    @Environment(\.orbitAccent) private var accent
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    @State private var confirmingDelete = false
    @State private var naming = false
    @State private var newCategory = ""
    @State private var error: String?

    var body: some View {
        if selection.active {
            HStack(spacing: 6) {
                Button { selection.clear() } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 36, height: 36)
                }.accessibilityLabel("Clear selection").accessibilityIdentifier("selection-clear")
                Text("\(selection.count) selected").font(.subheadline.weight(.semibold)).monospacedDigit()
                    .accessibilityIdentifier("selection-count")
                Spacer(minLength: 4)
                Button { run(complete) } label: { Image(systemName: allDone ? "arrow.uturn.backward.circle" : "checkmark.circle") .frame(width: 40, height: 40) }
                    .accessibilityLabel(allDone ? "Reopen" : "Complete").accessibilityIdentifier("selection-complete")
                if !selection.tasks.isEmpty {
                    Menu {
                        ForEach(days, id: \.self) { day in
                            Button(dayName(day)) { run { for task in openTasks { TodayRules.moveToDay(task, day: day) }; try Mutations.save(context) } }
                        }
                        Button("Someday", systemImage: "moon.zzz") {
                            run { for task in openTasks { try TodayRules.moveToSomeday(task, in: context) }; try Mutations.save(context) }
                        }
                    } label: { Image(systemName: "sunrise").frame(width: 40, height: 40) }
                        .accessibilityLabel("Do on").accessibilityIdentifier("selection-do-on")
                    Menu {
                        ForEach(lists.filter(\.isUserCategory)) { list in
                            Button(list.name) { run { try Mutations.file(selectedTasks, in: list.id, context: context) } }
                        }
                        Button("New Category…", systemImage: "plus") { newCategory = ""; naming = true }
                        if selectedTasks.contains(where: { $0.listID != nil && $0.listID != TodayRules.somedayID }) {
                            Divider()
                            Button("Remove from Category", systemImage: "folder.badge.minus") {
                                run { try Mutations.file(selectedTasks.filter { $0.listID != TodayRules.somedayID }, in: nil, context: context) }
                            }
                        }
                    } label: { Image(systemName: "folder").frame(width: 40, height: 40) }
                        .accessibilityLabel("Move to Category").accessibilityIdentifier("selection-category")
                }
                Button(role: .destructive) { confirmingDelete = true } label: { Image(systemName: "trash").frame(width: 40, height: 40) }
                    .accessibilityLabel("Delete").accessibilityIdentifier("selection-delete")
            }
            .font(.body.weight(.medium)).foregroundStyle(accent.text)
            .padding(.leading, 6).padding(.trailing, 8).padding(.vertical, 4)
            .background(Color.orbitSurface, in: Capsule()).overlay(Capsule().strokeBorder(Color.orbitLine))
            .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
            .padding(.horizontal, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .confirmationDialog("Delete \(selection.count) selected?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { run(deleteAll) }
            }
            .alert("New Category", isPresented: $naming) {
                TextField("Name", text: $newCategory)
                Button("Add") {
                    let name = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { run { try Mutations.fileInCategory(selectedTasks, named: name, in: context) } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Couldn't change these", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
    }

    private var selectedTasks: [PlannerTask] {
        let ids = selection.tasks
        return (try? context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
    }
    private var selectedHabits: [Habit] {
        let ids = selection.habits
        return (try? context.fetch(FetchDescriptor<Habit>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
    }
    private var openTasks: [PlannerTask] { selectedTasks.filter { $0.completedAt == nil } }
    /// Every selected task is finished (and no habits are picked): the tick reopens them instead.
    private var allDone: Bool { selection.habits.isEmpty && !selectedTasks.isEmpty && openTasks.isEmpty }
    /// Today and the six days after it.
    private var days: [Date] { (0...6).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: PlannerLogic.todayDate) } }
    private func dayName(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(day, inSameDayAs: PlannerLogic.todayDate) { return "Today" }
        if calendar.isDate(day, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: PlannerLogic.todayDate) ?? .distantPast) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide))
    }
    private func complete() throws {
        if allDone {
            for task in selectedTasks { try Mutations.toggle(task, in: context) }
        } else {
            for task in openTasks { try Mutations.toggle(task, in: context) }
            // Habits already checked today stay as they are.
            for habit in selectedHabits { try Mutations.log(habit, at: .now, in: context) }
        }
    }
    private func deleteAll() throws {
        for task in selectedTasks { context.delete(task) }
        for habit in selectedHabits { try Conversions.remove(habit, in: context) }
        try Mutations.save(context)
    }
    /// Does it to everything picked, then ends the selection.
    private func run(_ action: () throws -> Void) {
        do {
            try action()
            withAnimation(.orbit) { selection.clear() }
            Task { try? await refreshReminders(context) }
        } catch { context.rollback(); self.error = error.localizedDescription }
    }
}
