import SwiftUI
import SwiftData
import UIKit

struct TaskActions: ViewModifier {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let task: PlannerTask
    var edit: (() -> Void)? = nil
    /// Ruled @tags in the title: the menu can open each one's rule.
    var ruleTags: [String] = []
    @State private var error: String?
    @State private var calendarDraft: CalendarDraft?
    @State private var naming = false
    @State private var newCategory = ""
    func body(content: Content) -> some View {
        // A short menu, so the lifted row hardly moves: the everyday actions first, the rest in two groups.
        content.contextMenu {
            if let edit { Button("Edit", systemImage: "pencil", action: edit) }
            Button("Select", systemImage: "checkmark.circle") { withAnimation(.orbit) { RowSelection.shared.toggle(task: task.id) } }
            ForEach(ruleTags, id: \.self) { tag in
                Button("Open @\(tag) Rule", systemImage: "at") { RuleLink.shared.open(tag) }
            }
            // Do on…: choose another planned day or file the task in Someday.
            if task.completedAt == nil {
                Menu("Do on…", systemImage: "sunrise") {
                    ForEach(laterDays, id: \.self) { day in
                        Button(dayName(day)) { move { TodayRules.moveToDay(task, day: day); try Mutations.save(context) } }
                    }
                    if task.listID != TodayRules.somedayID {
                        Button("Someday", systemImage: "moon.zzz", action: moveToSomeday)
                    }
                }
            }
            if !task.note {
                Menu("Move to Category", systemImage: "folder") {
                    CategoryMenuItems(task: task, pick: { list in
                        move {
                            try Mutations.file([task], in: list?.id, context: context)
                            if let list { CategoryFill.offer(id: list.id, name: list.name, context: context) }
                        }
                    }, new: { newCategory = ""; naming = true })
                }
            }
            Menu("Start focus timer", systemImage: "timer") {
                ForEach(FocusSession.options(for: task), id: \.self) { minutes in
                    Button(FocusSession.label(minutes)) { startTimer(minutes) }
                }
            }
            Menu("Move", systemImage: "arrow.turn.up.right") {
                if task.day != PlannerLogic.today || task.listID == TodayRules.somedayID {
                    Button("Add to Today", systemImage: "sun.max") { move { TodayRules.moveToDay(task, day: PlannerLogic.todayDate); try Mutations.save(context) } }
                }
                if task.listID != TodayRules.somedayID {
                    Button("Move to Someday", systemImage: "moon.zzz", action: moveToSomeday)
                }
            }
            Menu("More", systemImage: "ellipsis.circle") {
                if task.completedAt == nil && task.startedAt == nil {
                    Button("Mark in progress", systemImage: "play.circle") { change { try Mutations.setProgress(task, enabled: true, start: true, in: context) } }
                }
                Button("Send to calendar", systemImage: "calendar.badge.plus") { Task { do { calendarDraft = try await CalendarBridge.shared.draft(for: task) } catch { self.error = error.localizedDescription } } }
                Button("Make It a Habit", systemImage: "repeat") { move { try Conversions.toHabit(task, in: context) } }
                Button("Make It a Note", systemImage: "doc.text") { move { try NoteRules.makeNote(task, in: context) } }
            }
            Button("Copy text", systemImage: "doc.on.doc") {
                let text = NoteRules.withoutRepeat(title: task.title, notes: task.notes)
                UIPasteboard.general.string = text.notes.isEmpty ? text.title : text.title + "\n\n" + text.notes
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { move { context.delete(task); try Mutations.save(context) } }
        }
            .sheet(item: $calendarDraft) { CalendarEventEditor(draft: $0).presentationDragIndicator(.visible) }
            .alert("New Category", isPresented: $naming) {
                TextField("Name", text: $newCategory).accessibilityIdentifier("category-name")
                Button("Add") {
                    let name = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        move {
                            let id = try Mutations.fileInCategory([task], named: name, in: context)
                            CategoryFill.offer(id: id, name: name, context: context)
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("“\(task.title)” goes into it. A category you already have with this name is used instead.") }
            .modifier(MutationErrorModifier(error: $error))
    }
    private func moveToSomeday() {
        move { try TodayRules.moveToSomeday(task, in: context); try Mutations.save(context) }
    }
    /// Tomorrow and the five days after it, leaving out the day the task is already on.
    private var laterDays: [Date] {
        (0...6).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: PlannerLogic.todayDate) }
            .filter { PlannerLogic.dayKey($0) != task.day }
    }
    private func dayName(_ day: Date) -> String {
        if Calendar.current.isDate(day, inSameDayAs: PlannerLogic.todayDate) { return "Today" }
        return Calendar.current.isDate(day, inSameDayAs: Calendar.current.date(byAdding: .day, value: 1, to: PlannerLogic.todayDate) ?? .distantPast)
            ? "Tomorrow" : day.formatted(.dateTime.weekday(.wide))
    }
    /// A timer means the task is under way.
    private func startTimer(_ minutes: Int) {
        // Not through change(), which stops this task's timer after an edit.
        if task.completedAt == nil && task.startedAt == nil {
            do { try Mutations.setProgress(task, enabled: true, start: true, in: context) } catch { self.error = error.localizedDescription }
        }
        Task { do { try await FocusSession.shared.start(task, minutes: minutes) } catch { self.error = error.localizedDescription } }
    }
    private func change(_ action: () throws -> Void) {
        let id = task.id
        do { try action(); Task { await FocusSession.shared.stopIfMatching(id); do { try await refreshReminders(context) } catch { self.error = error.localizedDescription } } }
        catch { context.rollback(); self.error = error.localizedDescription }
    }
    /// A change that takes the row out of its list (another day, Someday, a habit, deleted). The menu
    /// closes first, its lifted card settling back into the row; then the row leaves and its
    /// neighbours close the gap. (Removing the row while the menu is still closing leaves the system
    /// animating towards a row that is no longer there.)
    private func move(_ action: @escaping () throws -> Void) {
        CompletionHold.shared.cancel("task-" + task.id.uuidString)
        Task {
            try? await Task.sleep(for: MenuDismissal.pause)
            guard task.modelContext != nil, !task.isDeleted else { return }
            withAnimation(reduceMotion ? nil : .orbitFold) { change(action) }
        }
    }
}

struct HabitActions: ViewModifier {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let habit: Habit
    var edit: (() -> Void)? = nil
    /// An avoid habit marked as slipped today.
    var slipped = false
    /// Today's check-ins, for Take One Off (0 hides it).
    var todayCount = 0
    @State private var error: String?
    func body(content: Content) -> some View {
        content.contextMenu {
            Button("Select", systemImage: "checkmark.circle") { withAnimation(.orbit) { RowSelection.shared.toggle(habit: habit.id) } }
            if habit.isAvoid {
                if slipped { Button("Take Back Today's Slip", systemImage: "arrow.uturn.backward") { mark(false) } }
                else { Button("I Slipped Today", systemImage: "xmark.circle") { mark(true) } }
            } else if !habit.isCounter && todayCount > 0 {
                Button("Take One Off", systemImage: "minus.circle") { takeOneOff() }
            }
            if let edit { Button("Edit", systemImage: "pencil", action: edit) }
            Button("Copy text", systemImage: "doc.on.doc") { UIPasteboard.general.string = habit.title }
            Button("Make It a Task", systemImage: "checklist") { change { try Conversions.toTask(habit, in: context) } }
            Divider()
            Button("Delete habit", systemImage: "trash", role: .destructive) { change { try Conversions.remove(habit, in: context) } }
        }.modifier(MutationErrorModifier(error: $error))
    }

    private func takeOneOff() {
        CompletionHold.shared.cancel("habit-" + habit.id.uuidString)
        apply { try Mutations.undoLog(habit, at: PlannerLogic.todayDate, in: context) }
    }
    private func mark(_ slip: Bool) {
        CompletionHold.shared.cancel("habit-" + habit.id.uuidString)
        apply { try Mutations.slip(habit, at: PlannerLogic.todayDate, slipped: slip, in: context) }
    }
    /// The menu closes first; then the row leaves (see TaskActions.move).
    private func change(_ action: @escaping () throws -> Void) {
        CompletionHold.shared.cancel("habit-" + habit.id.uuidString)
        Task {
            try? await Task.sleep(for: MenuDismissal.pause)
            guard habit.modelContext != nil, !habit.isDeleted else { return }
            withAnimation(reduceMotion ? nil : .orbitFold) { apply(action) }
        }
    }
    private func apply(_ action: () throws -> Void) {
        do { try action(); Task { do { try await refreshReminders(context) } catch { self.error = error.localizedDescription } } }
        catch { context.rollback(); self.error = error.localizedDescription }
    }
}

/// The categories in a task's Move to Category menu, read only when the menu opens (not for every row).
private struct CategoryMenuItems: View {
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    let task: PlannerTask
    let pick: (TaskList?) -> Void
    let new: () -> Void
    var body: some View {
        let categories = lists.filter(\.isUserCategory)
        ForEach(categories) { list in
            Button { if task.listID != list.id { pick(list) } } label: {
                if task.listID == list.id { Label(list.name, systemImage: "checkmark") } else { Text(list.name) }
            }
        }
        Button("New Category…", systemImage: "plus", action: new)
        if let id = task.listID, categories.contains(where: { $0.id == id }) {
            Divider()
            Button("Remove from Category", systemImage: "folder.badge.minus") { pick(nil) }
        }
    }
}

/// After a task goes into a category, offers to pick other open tasks to move there too. Shown from the
/// app's root, since the task's own row can leave the screen once it is filed.
@MainActor final class CategoryFill: ObservableObject {
    static let shared = CategoryFill()
    struct Target: Identifiable, Equatable { let id: UUID; let name: String }
    @Published var target: Target?
    /// Opens the picker when there is any other open task to add.
    static func offer(id: UUID, name: String, context: ModelContext) {
        let open = (try? context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.completedAt == nil }))) ?? []
        guard open.contains(where: { !$0.note && $0.listID != id }) else { return }
        shared.target = Target(id: id, name: name)
    }
}

/// "Add more to Christmas": the other open tasks, ticked to move them into the category in one go.
struct CategoryFillSheet: View {
    let target: CategoryFill.Target
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitAccent) private var accent
    @Query(filter: #Predicate<PlannerTask> { $0.completedAt == nil }, sort: \PlannerTask.sortOrder) private var open: [PlannerTask]
    @State private var chosen: Set<UUID> = []
    @State private var error: String?
    private var candidates: [PlannerTask] {
        open.filter { !$0.note && $0.listID != target.id }.sorted { ($0.day ?? "9999", $0.sortOrder) < ($1.day ?? "9999", $1.sortOrder) }
    }
    var body: some View {
        NavigationStack {
            // The system's own multi-select list: a circle on each row, ticked with a tap.
            List(candidates, id: \.id, selection: $chosen) { task in
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title).lineLimit(2)
                    Text(when(task)).font(.footnote).foregroundStyle(.secondary)
                }.frame(minHeight: 36)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("category-fill-task")
            }
            .environment(\.editMode, .constant(.active))
            // The hint above sits right on the list, without the grouped list's tall top margin.
            .contentMargins(.top, 4, for: .scrollContent)
            .tint(accent.fill)
            .navigationTitle("Add to \(target.name)").navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top) {
                Text("Tick other tasks to move them into \(target.name) too.").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 2)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not Now") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") {
                        do { try Mutations.file(candidates.filter { chosen.contains($0.id) }, in: target.id, context: context); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }.disabled(chosen.isEmpty).accessibilityIdentifier("category-fill-add")
                }
            }
            .modifier(MutationErrorModifier(error: $error))
        }
        // A half-height sheet first, so the task just filed stays in view behind it.
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(20)
    }
    private func when(_ task: PlannerTask) -> String {
        if task.listID == TodayRules.somedayID { return "Someday" }
        guard let day = task.day else { return "No date" }
        if day <= PlannerLogic.today { return day == PlannerLogic.today ? "Today" : "Earlier" }
        return TaskRow.dayLabel(day)
    }
}
