import SwiftUI
import SwiftData
import UIKit
import PhotosUI

/// Where a note opens: an existing page, or a fresh one in a section. `token` makes each new page distinct.
enum NoteRoute: Hashable {
    case open(UUID)
    case new(section: UUID?, token: UUID)
}

/// Notes: titled pages of text, grouped into sections (Personal, Work, Someday…). Long text typed into
/// Add a task lands here too. Notes are task records marked `isNote`, so they sync, back up and undo
/// like everything else, but never appear as to-dos.
struct NotesView: View {
    @Environment(\.orbitAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @Query(sort: \PlannerTask.updatedAt, order: .reverse) private var items: [PlannerTask]
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    @State private var search = ""
    @State private var path: [NoteRoute] = []
    @State private var managing = false
    @State private var deletingSection: TaskList?
    @Environment(\.modelContext) private var context
    @State private var error: String?
    @AppStorage("collapsedNoteSections") private var collapsedStorage = ""
    @ObservedObject private var lock = NoteLock.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var collapsed: Set<String> { Set(collapsedStorage.split(separator: ",").map(String.init)) }
    /// Search never matches a hidden page, and only the title of a locked one.
    private var notes: [PlannerTask] {
        items.filter { item in
            guard item.note, !sealedSection(item.listID) else { return false }
            if search.isEmpty { return true }
            if NoteLock.isHidden(item, lists: lists) { return false }
            return item.title.localizedCaseInsensitiveContains(search)
                || (!NoteLock.isLocked(item, lists: lists) && item.notes.localizedCaseInsensitiveContains(search))
        }
    }
    /// A locked section's pages stay out of every list until unlocked.
    private func sealedSection(_ id: UUID?) -> Bool {
        !lock.unlocked && id.flatMap { id in lists.first { $0.id == id } }?.locked == true
    }
    private var noteSectionIDs: Set<UUID> { Set(lists.filter(\.isNoteSection).map(\.id)) }
    private var anyLocks: Bool { lists.contains { $0.locked == true } || items.contains { $0.note && $0.locked == true } }
    /// General (notes without a section, the default spot) first, then your sections in order.
    /// `color` is nil for General, which uses the accent chosen in Settings.
    private struct NoteSection: Identifiable { let id: String; let name: String; let color: String?; let listID: UUID? }
    private var sections: [NoteSection] {
        [NoteSection(id: "none", name: "General", color: nil, listID: nil)]
            + lists.filter(\.isNoteSection).map { NoteSection(id: $0.id.uuidString, name: $0.name, color: $0.color, listID: $0.id) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: CGFloat(DesignTokens.spaceL)) {
                    PageHeader(eyebrow: "", title: "Notes") {
                        Button { managing = true } label: {
                            Image(systemName: "folder.badge.gearshape").font(.system(size: 18)).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("Manage sections").accessibilityIdentifier("edit-sections")
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search notes", text: $search).textInputAutocapitalization(.never).submitLabel(.search)
                        if !search.isEmpty {
                            Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                                .buttonStyle(.plain).frame(width: 32, height: 44).contentShape(Rectangle())
                                .accessibilityLabel("Clear search")
                        }
                    }.padding(.horizontal, 14).frame(minHeight: 44).orbitSurface(radius: CGFloat(DesignTokens.radiusInput))
                    if items.filter(\.note).isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No notes yet").font(.headline)
                            Text("Tap Write a note below to start a page. Anything long you type into Add a task becomes a note too.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.orbitCard()
                    }
                    ForEach(sections) { section in
                        // General holds notes without a section (or whose section is gone); a note in a
                        // section, locked or not, shows only there.
                        let pages = notes.filter { note in
                            section.listID == nil ? !noteSectionIDs.contains(note.listID ?? UUID()) : note.listID == section.listID
                        }
                        // Your own sections always show, so a new one has somewhere to start.
                        if !pages.isEmpty || (section.listID != nil && section.listID != TodayRules.somedayID && search.isEmpty) {
                            sectionView(section.id, name: section.name, color: section.color, listID: section.listID, pages: pages)
                        }
                    }
                    if !search.isEmpty && notes.isEmpty && !items.filter(\.note).isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No matches").font(.headline)
                            Text("No note title or text contains “\(search)”.").font(.subheadline).foregroundStyle(.secondary)
                        }.orbitCard().accessibilityIdentifier("notes-no-matches")
                    }
                    if lock.unlocked && anyLocks {
                        Button { lock.lock() } label: {
                            Label("Lock Now", systemImage: "lock")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("lock-notes-now")
                    }
                }.padding(.horizontal, CGFloat(DesignTokens.screenPadding)).padding(.vertical, CGFloat(DesignTokens.spaceS))
                    .frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            // The same bottom bar as Today; what you type here becomes a note.
            .captureDock(scheme) { WriteNoteBar { withAnimation(.orbit) { path.append(.new(section: nil, token: UUID())) } } }
            .background(DayTheme.canvas(scheme)).tint(accent.fill)
            .navigationTitle("Notes").navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: NoteRoute.self) { route in
                switch route {
                case .open(let id): LockedNoteGate(note: items.first { $0.id == id })
                case .new(let section, _): NoteEditor(note: nil, sectionID: section)
                }
            }
            .sheet(isPresented: $managing) { ListsView().presentationDragIndicator(.visible) }
            .confirmationDialog(deletingSection.map { "Delete \($0.name)?" } ?? "", isPresented: Binding(get: { deletingSection != nil }, set: { if !$0 { deletingSection = nil } }), titleVisibility: .visible) {
                Button("Delete Section, Keep Notes", role: .destructive) { deleteSection(keepingNotes: true) }
                Button("Delete Section and Notes", role: .destructive) { deleteSection(keepingNotes: false) }
            } message: { Text("Kept notes move to General.") }
            .modifier(MutationErrorModifier(error: $error))
        }
    }

    /// A Notion-style toggle: chevron, coloured dot, name and count; pages sit in one quiet card below.
    private func sectionView(_ id: String, name: String, color: String?, listID: UUID?, pages: [PlannerTask]) -> some View {
        let list = listID.flatMap { id in lists.first { $0.id == id } }
        let sealed = sealedSection(listID)
        // A locked section stays closed until Face ID or the passcode opens it.
        let open = !sealed && (!collapsed.contains(id) || !search.isEmpty)
        return VStack(alignment: .leading, spacing: CGFloat(DesignTokens.spaceS)) {
            HStack(spacing: 8) {
                Button { openSection(id, sealed: sealed) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(open ? 90 : 0))
                        Circle().fill(color.map(DayTheme.color) ?? accent.fill).frame(width: 8, height: 8)
                        Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        if list?.locked == true { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("Locked") }
                        if list?.hidden == true { Image(systemName: "eye.slash").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("Titles hidden") }
                        if !sealed { Text("\(pages.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                        Spacer(minLength: 0)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(sealed ? "\(name), locked" : "\(name), \(pages.count) notes").accessibilityValue(open ? "Expanded" : "Collapsed")
                    .contextMenu {
                        if let list {
                            SectionLockItems(list: list)
                            Button("Delete Section", systemImage: "trash", role: .destructive) { deletingSection = list }
                        }
                    }
                // + always starts a page here; Manage sections adds, renames, reorders and deletes sections.
                // A locked section opens with Face ID or the passcode before a page can be added to it.
                Button { newNote(in: listID, sealed: sealed) } label: {
                    Image(systemName: "plus").font(.system(size: 16, weight: .medium)).frame(width: 44, height: 44)
                }.foregroundStyle(.secondary).accessibilityLabel("New note in \(name)")
            }.padding(.horizontal, 4)
            if open {
                // With no notes anywhere, the card above already says so; one empty message is enough.
                if pages.isEmpty {
                    if !notes.isEmpty { Text("No notes in \(name) yet.").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4) }
                } else {
                    // Grouped by when each page was last edited, as in Apple Notes.
                    ForEach(NoteDateGroup.groups(pages, date: \.updatedAt), id: \.title) { group in
                    VStack(alignment: .leading, spacing: 6) {
                    Text(group.title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 4).padding(.top, 2).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        ForEach(Array(group.items.enumerated()), id: \.element.id) { index, note in
                            // The row (or a swipe right) opens the page; a swipe left deletes it; ⋯ or touch
                            // and hold shows Copy text, Move, Make It a Task and Delete.
                            VStack(spacing: 0) {
                                if index > 0 { Divider().padding(.leading, 48) }
                                NoteListRow(note: note, title: NoteRow.displayTitle(note, lists: lists), detail: NoteRow.detail(note, lists: lists)) {
                                    withAnimation(.orbit) { path.append(.open(note.id)) }
                                }
                            }.transition(.orbitRow)
                        }
                    }.orbitSurface(radius: CGFloat(DesignTokens.radiusCard))
                        .clipShape(RoundedRectangle(cornerRadius: CGFloat(DesignTokens.radiusCard), style: .continuous))
                        .animation(reduceMotion ? nil : .orbitFold, value: group.items.map(\.id))
                    }
                    }
                }
            }
        }
        .animation(.orbit, value: open)
    }

    /// Deletes a note section; its notes move to General or go with it. A shared legacy group stays
    /// as a task category, as in Manage sections.
    private func deleteSection(keepingNotes: Bool) {
        guard let list = deletingSection else { return }
        deletingSection = nil
        let id = list.id
        do {
            let pages = try context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.listID == id })).filter(\.note)
            for page in pages {
                if keepingNotes { page.listID = nil; page.updatedAt = .now } else { context.delete(page) }
            }
            if list.kind == nil { list.kind = "tasks"; list.locked = nil; list.hidden = nil; list.updatedAt = .now } else { context.delete(list) }
            try Mutations.save(context)
        } catch { context.rollback(); self.error = error.localizedDescription }
    }

    private func newNote(in section: UUID?, sealed: Bool) {
        guard sealed else { withAnimation(.orbit) { path.append(.new(section: section, token: UUID())) }; return }
        Task {
            guard await lock.unlock(reason: "Add a note to this locked section") else { return }
            withAnimation(.orbit) { path.append(.new(section: section, token: UUID())) }
        }
    }
    /// A locked section asks for Face ID or the passcode, then opens with its pages; others just toggle.
    private func openSection(_ id: String, sealed: Bool) {
        guard sealed else { toggle(id); return }
        Task {
            guard await lock.unlock(reason: "Open this locked section") else { return }
            var values = collapsed; values.remove(id); collapsedStorage = values.sorted().joined(separator: ",")
        }
    }
    private func toggle(_ id: String) {
        var values = collapsed
        if values.contains(id) { values.remove(id) } else { values.insert(id) }
        collapsedStorage = values.sorted().joined(separator: ",")
    }
}

/// A page in a section: icon, title, the start of the text and when it last changed. Every row is the
/// same height: one line of title and one of text (left blank when there is none). A locked page shows
/// a lock and no text; a page in a hidden section shows neither title nor text.
struct NoteRow: View {
    let note: PlannerTask
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    /// The first line of a page without a title stands in for one, as in Apple Notes.
    private static func lines(_ text: String) -> (first: String, rest: String) {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        return (parts.first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? "",
                parts.count > 1 ? NoteRules.snippet(String(parts[1])) : "")
    }
    static func displayTitle(_ note: PlannerTask, lists: [TaskList]) -> String {
        if NoteLock.isHidden(note, lists: lists) { return "Hidden note" }
        if !note.title.isEmpty { return note.title }
        if NoteLock.isLocked(note, lists: lists) { return "Locked note" }
        let first = lines(note.notes).first
        return first.isEmpty ? (note.photos.isEmpty ? "New note" : "Photo note") : first
    }
    /// The line under the title: the start of the text, or "No additional text" when there is none.
    static func detail(_ note: PlannerTask, lists: [TaskList]) -> String {
        if NoteLock.isLocked(note, lists: lists) { return "Locked" }
        if NoteLock.isHidden(note, lists: lists) { return "Hidden" }
        let text = note.title.isEmpty ? lines(note.notes).rest : NoteRules.snippet(note.notes)
        return text.isEmpty ? "No additional text" : text
    }
    var body: some View {
        let locked = NoteLock.isLocked(note, lists: lists), hidden = NoteLock.isHidden(note, lists: lists)
        let snippet = Self.detail(note, lists: lists)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: locked ? "lock.fill" : NoteIcons.symbol(note.noteIcon)).font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 24).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.displayTitle(note, lists: lists)).font(.body.weight(.semibold)).foregroundStyle(hidden ? Color.secondary : Color.primary)
                    .italic(hidden).lineLimit(1)
                // Always one line, so every row matches.
                Text(snippet).font(.subheadline).foregroundStyle(snippet == "No additional text" ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(note.updatedAt.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityHint("Opens the note")
    }
}

/// Touch and hold a note: copy it, move it to another section, turn it into a task, or delete it.
/// The note actions, shared by touch and hold and the row's ⋯ button.
struct NoteMenuItems: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    let note: PlannerTask
    @Binding var error: String?
    /// Locked pages ask for the notes password (or Face ID) before their text is copied or moved.
    private func mayOpen() async -> Bool { NoteLock.isLocked(note, lists: lists) ? await NoteLock.shared.unlock() : true }
    var body: some View {
        Button("Copy text", systemImage: "doc.on.doc") {
            Task { if await mayOpen() { UIPasteboard.general.string = NoteActions.text(of: note) } }
        }
        if note.locked == true {
            Button("Remove Lock", systemImage: "lock.open") {
                Task { if await NoteLock.shared.unlock(reason: "Remove the lock from this note") { change { note.locked = nil; note.updatedAt = .now; try Mutations.save(context) } } }
            }
        } else {
            Button("Lock Note", systemImage: "lock") {
                // The first lock asks for a notes password, which then opens it on every device.
                Task { if await NoteLock.shared.ensurePassword(context) { change { note.locked = true; note.updatedAt = .now; try Mutations.save(context) } } }
            }
        }
        Menu("Move to section", systemImage: "folder") {
            Button("General") { move(nil) }
            ForEach(lists.filter(\.isNoteSection)) { list in Button(list.name) { move(list.id) } }
            Button("Someday") { move(TodayRules.somedayID) }
        }
        Button("Make It a Task", systemImage: "checklist") {
            Task { if await mayOpen() { leave { try NoteRules.makeTask(note, in: context) } } }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { leave { context.delete(note); try Mutations.save(context) } }
    }
    private func move(_ id: UUID?) {
        Task {
            guard await NoteLock.shared.mayWrite(to: id, lists: lists) else { return }
            leave {
                if id == TodayRules.somedayID { try TodayRules.ensureSomeday(context) }
                note.listID = id; note.updatedAt = .now; try Mutations.save(context)
            }
        }
    }
    private func change(_ action: () throws -> Void) {
        do { try action() } catch { context.rollback(); self.error = error.localizedDescription }
    }
    /// Moving or deleting takes the row out of its list. The menu closes first; then the row leaves
    /// and its neighbours close the gap.
    private func leave(_ action: @escaping () throws -> Void) {
        Task {
            try? await Task.sleep(for: MenuDismissal.pause)
            guard note.modelContext != nil, !note.isDeleted else { return }
            withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .orbitFold) { change(action) }
        }
    }
}

/// The row's ⋯ button.
struct NoteMenu: View {
    let note: PlannerTask
    @State private var error: String?
    var body: some View {
        Menu { NoteMenuItems(note: note, error: $error) } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("More for " + (note.title.isEmpty ? "Untitled" : note.title))
        .modifier(MutationErrorModifier(error: $error))
    }
}

/// A page in the list. Tap it, or swipe right, to open it; swipe left for Delete (all the way deletes);
/// ⋯ or touch and hold to copy it, move it to another section, turn it into a task, or delete it.
struct NoteListRow: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let note: PlannerTask
    let title: String
    let detail: String
    var open: () -> Void
    @State private var error: String?
    @State private var pressed = false
    var body: some View {
        SwipeRow(edit: open, editSymbol: "square.and.pencil", deleteLabel: "Delete note", remove: remove) { swipe in
            HStack(spacing: 0) {
                Button { if !swipe.takesTap() { open() } } label: { NoteRow(note: note) }
                    .buttonStyle(RowPress(pressed: $pressed))
                    .accessibilityLabel(title).accessibilityValue(detail).accessibilityHint("Opens the note")
                    .accessibilityIdentifier("note-row")
                NoteMenu(note: note)
            }
            .background { RowHighlight(pressed: pressed) }
            // Opaque inside its card, so the row slides and lifts as one solid piece.
            .background(Color.orbitSurface)
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: CGFloat(DesignTokens.radiusRow), style: .continuous))
        .contextMenu { NoteMenuItems(note: note, error: $error) }
        .modifier(MutationErrorModifier(error: $error))
    }
    private func remove() {
        withAnimation(reduceMotion ? nil : .orbitFold) {
            do { context.delete(note); try Mutations.save(context) }
            catch { context.rollback(); self.error = error.localizedDescription }
        }
    }
}

enum NoteActions {
    static func text(of note: PlannerTask) -> String {
        [note.title, note.notes].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// Lock or unlock a note section, and hide or show its titles (touch and hold the section).
struct SectionLockItems: View {
    @Environment(\.modelContext) private var context
    let list: TaskList
    var body: some View {
        if list.locked == true {
            Button("Unlock Section", systemImage: "lock.open") {
                Task { if await NoteLock.shared.unlock(reason: "Remove the lock from this section") { save { list.locked = nil } } }
            }
        } else {
            Button("Lock Section", systemImage: "lock") { Task { if await NoteLock.shared.ensurePassword(context) { save { list.locked = true } } } }
        }
        Button(list.hidden == true ? "Show Titles" : "Hide Titles", systemImage: list.hidden == true ? "eye" : "eye.slash") {
            save { list.hidden = list.hidden == true ? nil : true }
        }
    }
    private func save(_ change: () -> Void) {
        change(); list.updatedAt = .now
        do { try Mutations.save(context) } catch { context.rollback() }
    }
}

/// Opens a note, asking for the notes password (or Face ID) first when it is locked.
struct LockedNoteGate: View {
    let note: PlannerTask?
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    @ObservedObject private var lock = NoteLock.shared
    var body: some View {
        if let note, lock.isSealed(note, lists: lists) {
            LockedNotePlaceholder(title: note.title)
        } else {
            NoteEditor(note: note)
        }
    }
}

private struct NoteIconPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.orbitAccent) private var accent
    @Binding var selection: String
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 12) {
                    ForEach(NoteIcons.choices) { choice in
                        Button {
                            selection = choice.symbol; dismiss()
                        } label: {
                            Image(systemName: choice.symbol).font(.system(size: 24))
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(selection == choice.symbol ? accent.fill.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).foregroundStyle(accent.text)
                            .accessibilityLabel(choice.name).accessibilityIdentifier("note-icon-" + choice.symbol)
                            .accessibilityAddTraits(selection == choice.symbol ? .isSelected : [])
                    }
                }.padding(20)
            }.navigationTitle("Note icon").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// A note as a page: an icon, a large title, a few properties and the text below, like Notion.
/// Changes save shortly after typing pauses and when leaving the page. A new page is created only
/// once something is written.
struct NoteEditor: View {
    @Environment(\.orbitAccent) private var accent
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    @State var note: PlannerTask?
    var sectionID: UUID? = nil
    /// The title and text as last loaded or saved here, to tell typing from a change made elsewhere.
    @State private var base: (title: String, text: String)?
    @State private var title = ""
    @State private var text = ""
    @State private var section: UUID?
    @State private var loaded = false
    @State private var displayedEdited: Date?
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var icon = NoteIcons.defaultSymbol
    @State private var choosingIcon = false
    @State private var photos: [NotePhoto] = []
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var focus: Field?
    private enum Field { case title, body }

    private var sectionName: String {
        if section == TodayRules.somedayID { return "Someday" }
        return lists.first { $0.id == section }?.name ?? "All"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button { focus = nil; choosingIcon = true } label: {
                    Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(accent.fill)
                        .frame(width: 48, height: 48)
                }.buttonStyle(.plain).padding(.top, 8).accessibilityLabel("Change note icon")
                    .accessibilityValue(NoteIcons.name(icon))
                CaptureTextField(text: $title, focused: Binding(get: { focus == .title }, set: { editing in
                    if editing { focus = .title } else if focus == .title { focus = nil }
                }), identifier: "note-title", placeholder: "Untitled", minimumHeight: 56, maximumLines: 6,
                   onPasteImage: addPhoto, textStyle: .largeTitle, bold: true) { focus = .body }
                VStack(alignment: .leading, spacing: 2) {
                    property("Section", icon: "folder") {
                        Menu {
                            Picker("Section", selection: $section) {
                                Text("All").tag(nil as UUID?)
                                ForEach(lists.filter(\.isNoteSection)) { Text($0.name).tag(Optional($0.id)) }
                                Text("Someday").tag(Optional(TodayRules.somedayID))
                            }
                        } label: { Text(sectionName).foregroundStyle(.primary) }
                    }
                    if let note {
                        property("Edited", icon: "clock") {
                            Text((displayedEdited ?? note.updatedAt).formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                        }
                    }
                }.font(.subheadline)
                Divider().padding(.vertical, 4)
                CaptureTextField(text: $text, focused: Binding(get: { focus == .body }, set: { editing in
                    if editing { focus = .body } else if focus == .body { focus = nil }
                }), identifier: "note-body", placeholder: "Start writing…", minimumHeight: 240, maximumLines: 0,
                   allowsNewlines: true, onPasteImage: addPhoto, textStyle: .body, detectsLinks: true) {}
                ForEach(photos) { photo in
                    NotePhotoView(photo: photo) {
                        photos.removeAll { $0.id == photo.id }; save()
                    }
                }

            }
            .padding(.horizontal, 24).padding(.bottom, 24)
            .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DayTheme.canvas(scheme).ignoresSafeArea()).tint(accent.fill)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task {
                defer { selectedPhoto = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
                    addPhoto(image)
                } catch { self.error = error.localizedDescription }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) { PhotosPicker(selection: $selectedPhoto, matching: .images) { Image(systemName: "photo.badge.plus") }.accessibilityLabel("Add photo") }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Copy text", systemImage: "doc.on.doc") { UIPasteboard.general.string = [title, text].filter { !$0.isEmpty }.joined(separator: "\n\n") }
                    if note != nil {
                        Button("Make It a Task", systemImage: "checklist") { makeTask() }
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Note options")
            }
        }
        .onAppear(perform: load)
        .onDisappear { save() }
        .onChange(of: note?.updatedAt) { _, _ in takeNewer() }
        .onChange(of: phase) { _, value in if value != .active { save() } }
        .onChange(of: section) { old, new in
            guard loaded else { return }
            // Choosing a locked section asks for Face ID or the passcode; cancelling keeps the old one.
            Task {
                if await NoteLock.shared.mayWrite(to: new, lists: lists) { save() } else { section = old }
            }
        }
        .onChange(of: icon) { _, _ in if loaded { save() } }
        .sheet(isPresented: $choosingIcon) {
            NoteIconPicker(selection: $icon).presentationDetents([.height(440), .large]).presentationDragIndicator(.visible)
        }
        .onChange(of: text) { old, new in if loaded { photos = NotePhotos.reanchor(photos, from: old, to: new) } }
        // Return in the title moves to the text, as in Notion.
        .onChange(of: title) { _, value in
            guard value.contains("\n") else { return }
            title = value.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            focus = .body
        }
        .task(id: title + "\u{1F}" + text) {
            // Save once typing pauses, so sync sends one change rather than one per key.
            guard loaded else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { save() }
        }
        .confirmationDialog("Delete this note?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete note", role: .destructive) {
                guard let note else { return }
                do { context.delete(note); try Mutations.save(context); self.note = nil; title = ""; text = ""; dismiss() }
                catch { context.rollback(); self.error = error.localizedDescription }
            }
        }
        .modifier(MutationErrorModifier(error: $error))
    }

    private func property<Content: View>(_ name: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Label(name, systemImage: icon).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }.frame(minHeight: 36)
    }

    /// The note changed underneath the editor (sync, or another window). With nothing typed here since the last save
    /// the newer text shows; otherwise what is being typed is kept and saved over it.
    private func takeNewer() {
        guard loaded, let note, let base, note.title != base.title || note.notes != base.text else { return }
        guard title == base.title, text == base.text else { return }
        loaded = false
        title = note.title; text = note.notes; section = note.listID; photos = note.photos; icon = NoteIcons.symbol(note.noteIcon)
        self.base = (note.title, note.notes)
        Task { await Task.yield(); loaded = true }
    }
    private func load() {
        guard !loaded else { return }
        if let note { displayedEdited = note.updatedAt; title = note.title; text = note.notes; section = note.listID; photos = note.photos; icon = NoteIcons.symbol(note.noteIcon) }
        else { section = sectionID; Task { try? await Task.sleep(for: .milliseconds(250)); focus = .title } }
        base = (title, text)
        loaded = true
    }

    /// Creates the page on first content; afterwards writes only real changes.
    private func save() {
        takeNewer()
        guard loaded else { return }
        defer { if let note { base = (note.title, note.notes) } }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedIcon = icon == NoteIcons.defaultSymbol ? nil : icon
        do {
            if let note {
                let newTitle = trimmedTitle
                guard note.title != newTitle || note.notes != text || note.listID != section || note.photos != photos || note.noteIcon != savedIcon else { return }
                if section == TodayRules.somedayID { try TodayRules.ensureSomeday(context) }
                note.title = newTitle; note.notes = text; note.listID = section; note.photos = photos; note.noteIcon = savedIcon; note.updatedAt = .now
                try Mutations.save(context)
            } else if !trimmedTitle.isEmpty || !trimmedText.isEmpty || !photos.isEmpty {
                let created = PlannerTask(title: trimmedTitle, listID: section)
                created.isNote = true; created.notes = text; created.photos = photos; created.noteIcon = savedIcon
                if section == TodayRules.somedayID { try TodayRules.ensureSomeday(context) }
                context.insert(created)
                try Mutations.save(context)
                note = created
                if displayedEdited == nil { displayedEdited = created.updatedAt }
            }
        } catch { context.rollback(); self.error = error.localizedDescription }
    }

    private func addPhoto(_ image: UIImage) {
        guard photos.count < 12 else { error = "A note can hold up to 12 photos."; return }
        do { photos.append(try NotePhotos.save(image)); save() }
        catch { self.error = error.localizedDescription }
    }

    private func makeTask() {
        save()
        guard let note else { return }
        do { try NoteRules.makeTask(note, in: context); dismiss() }
        catch { context.rollback(); self.error = error.localizedDescription }
    }
}

private struct NotePhotoView: View {
    let photo: NotePhoto
    let remove: () -> Void
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 500).clipShape(RoundedRectangle(cornerRadius: 10))
                    .contextMenu {
                        Button("Copy photo", systemImage: "doc.on.doc") { UIPasteboard.general.image = image }
                        Button("Remove photo", systemImage: "trash", role: .destructive, action: remove)
                    }
                    .overlay(alignment: .topTrailing) { Button(role: .destructive, action: remove) { Image(systemName: "trash").padding(12).background(.regularMaterial, in: Circle()) }.accessibilityLabel("Remove photo").padding(8) }
            } else {
                Button { Task { await load() } } label: { Label(failed ? "Photo unavailable — tap to retry" : "Loading photo…", systemImage: "photo").frame(maxWidth: .infinity, minHeight: 100) }
            }
        }.task(id: photo.id) { await load() }
    }
    private func load() async {
        do { image = try await SyncService.shared.loadPhoto(photo.id); failed = false }
        catch { failed = true }
    }
}

/// Notes' "Write a note" bar: the same height, shape and shadow as the quick add bar on Today, with its
/// icon and words where the quick add's are, so the dock looks the same on every tab.
struct WriteNoteBar: View {
    @Environment(\.orbitAccent) private var accent
    var action: () -> Void
    private var lineHeight: CGFloat { max(44, UIFont.preferredFont(forTextStyle: .title3).lineHeight + 22) }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil").font(.system(size: 20)).foregroundStyle(accent.text).frame(width: 44, height: lineHeight)
                Text("Write a note").font(.title3).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }.padding(.vertical, 4).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .orbitSurface(radius: CGFloat(DesignTokens.radiusInput))
            .shadow(color: .black.opacity(0.06), radius: 12, y: 3)
            .accessibilityLabel("Write a note")
    }
}
