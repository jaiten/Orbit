import SwiftUI
import SwiftData
import UIKit

/// Sections (stored as lists) group notes and tasks. Someday is built in.
struct ListsView: View {
    var categoryMode = false
    @Environment(\.orbitAccent) private var accent
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    @State private var name = ""
    @State private var lockNew = false
    @FocusState private var naming: Bool
    @State private var error: String?
    @State private var pendingDelete: TaskList?
    /// Names being edited, by list, until Return, the tick or Done saves them.
    @State private var renames: [UUID: String] = [:]
    private var editable: [TaskList] { lists.filter { categoryMode ? $0.isTaskCategory : $0.isNoteSection } }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(editable) { list in
                        if list.id == TodayRules.somedayID {
                            Label("Someday", systemImage: "moon.zzz").frame(minHeight: 44).deleteDisabled(true)
                        } else {
                            ListNameRow(list: list, categoryMode: categoryMode, name: Binding(get: { renames[list.id] ?? list.name }, set: { renames[list.id] = $0 }), save: { saveName(list) }).frame(minHeight: 44)
                        }
                    }
                        .onMove(perform: moveLists)
                        .onDelete { indices in pendingDelete = indices.first.map { editable[$0] }; if pendingDelete?.id == TodayRules.somedayID { pendingDelete = nil } }
                } header: { Text(categoryMode ? "Categories" : "Sections") }
                Section {
                    HStack(spacing: 12) {
                        TextField(categoryMode ? "New category name" : "New section name", text: $name)
                            .focused($naming).accessibilityIdentifier("new-list-name").onSubmit { addGroup() }
                        Button { addGroup() } label: { Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(.plain).foregroundStyle(.white).background(accent.fill, in: Circle())
                            .accessibilityLabel(categoryMode ? "Add category" : "Add Section")
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    // A note section can be locked from the start: its pages open with the notes password
                    // (set here if there is none yet), or Face ID once it has been typed on this iPhone.
                    if !categoryMode {
                        Toggle(isOn: $lockNew) { Label("Lock this section", systemImage: "lock") }
                            .accessibilityIdentifier("lock-new-section")
                            .onChange(of: lockNew) { _, on in
                                guard on, NotesPassword.current == nil else { return }
                                Task { if !(await NoteLock.shared.ensurePassword(context)) { lockNew = false } }
                            }
                    }

                }
            }.environment(\.editMode, .constant(.active))
                .orbitFormBackground()
                .scrollDismissesKeyboard(.interactively)
                .onAppear { if categoryMode { do { try TodayRules.ensureSomeday(context); try Mutations.save(context, undoable: false) } catch { self.error = error.localizedDescription } } }.tint(accent.fill).navigationTitle(categoryMode ? "Categories" : "Edit Sections")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", action: finish) }
                    // Right above the keyboard, for the new-name field and any name being edited.
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down") {
                            naming = false
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }
                    }
                }
                .modifier(MutationErrorModifier(error: $error))
                .confirmationDialog(categoryMode ? "Delete this category? Its tasks are kept, without a category." : "Delete this section? Its notes are kept, without a section.", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                    Button(categoryMode ? "Delete category" : "Delete section", role: .destructive) {
                        guard let list = pendingDelete else { return }
                        do {
                            let id = list.id
                            let tasks = try context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.listID == id }))
                            for task in tasks where task.note != categoryMode { task.listID = nil; task.updatedAt = .now }
                            if list.kind == nil { list.kind = categoryMode ? "notes" : "tasks"; list.updatedAt = .now } else { context.delete(list) }; try Mutations.save(context); pendingDelete = nil
                        } catch { context.rollback(); self.error = error.localizedDescription }
                    }
                }
        }
    }
    /// Whether another category (or section) here already has this name, ignoring case.
    private func taken(_ name: String, except id: UUID?) -> Bool {
        name.caseInsensitiveCompare("Someday") == .orderedSame
            || editable.contains { $0.id != id && $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame }
    }
    /// Done keeps whatever was typed: a changed name, or a new one not added yet.
    private func finish() {
        for list in editable where renames[list.id] != nil { guard saveName(list) else { return } }
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { guard addGroup() else { return } }
        dismiss()
    }
    @discardableResult private func saveName(_ list: TaskList) -> Bool {
        let trimmed = (renames[list.id] ?? list.name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != list.name else { renames[list.id] = nil; return true }
        if taken(trimmed, except: list.id) {
            error = "There is already a \(categoryMode ? "category" : "section") called \(trimmed)."
            return false
        }
        list.name = trimmed; list.updatedAt = .now
        do { try Mutations.save(context); renames[list.id] = nil; return true }
        catch { self.error = error.localizedDescription; return false }
    }
    @discardableResult private func addGroup() -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if taken(trimmed, except: nil) {
            error = "There is already a \(categoryMode ? "category" : "section") called \(trimmed)."
            return false
        }
        let list = TaskList(name: trimmed, sortOrder: (editable.map(\.sortOrder).max() ?? -1) + 1, kind: categoryMode ? "tasks" : "notes")
        if !categoryMode && lockNew { list.locked = true }
        context.insert(list)
        do { try Mutations.save(context); name = ""; lockNew = false; return true }
        catch { context.rollback(); self.error = error.localizedDescription; return false }
    }
    private func moveLists(from source: IndexSet, to destination: Int) {
        var ordered = editable
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, list) in ordered.enumerated() { list.sortOrder = index; list.updatedAt = .now }
        do { try Mutations.save(context) } catch { context.rollback(); self.error = error.localizedDescription }
    }
}

struct ListNameRow: View {
    let list: TaskList
    var categoryMode = false
    @Binding var name: String
    let save: () -> Void
    var body: some View {
        HStack {
            Circle().fill(DayTheme.color(list.color)).frame(width: 10, height: 10)
            TextField(categoryMode ? "Category name" : "Section name", text: $name).onSubmit(save)
            if name != list.name {
                Button(action: save) { Image(systemName: "checkmark.circle") }
                    .accessibilityLabel(categoryMode ? "Save category name" : "Save section name")
            }
        }
    }
}
