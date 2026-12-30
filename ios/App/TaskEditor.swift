import SwiftUI
import SwiftData
import UserNotifications
import PhotosUI

struct TaskEditor: View {
    @Environment(\.orbitAccent) private var accent
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    var task: PlannerTask?
    var initialDate: Date?
    @State private var title = ""
    @State private var notes = ""
    /// The title takes the cursor when the editor opens, ready to type.
    @FocusState private var titleFocused: Bool
    @State private var progressTracking = false
    @State private var listID: UUID?
    @State private var scheduled = false
    @State private var date = Date.now
    @State private var populated = false
    @State private var hasTime = false
    @State private var duration = 60
    @State private var priority = 0
    /// An optional due date, apart from the day the task is planned for (PlannerTask.deadline).
    /// "weekly:2" style, or "" for no repeat (RepeatRules.choices).
    @State private var repeatChoice = ""
    @State private var hasDeadline = false
    @State private var remindDue = false
    @State private var deadline = Date.now
    @State private var tags = ""
    @State private var subtasks: [Subtask] = []
    @State private var subtaskTitle = ""
    @FocusState private var stepFocused: Bool
    /// Only then does the reminders footer point to Settings (undecided asks when a reminder is first added).
    @State private var notificationsOff = false
    @State private var reminders: [Date] = []
    @State private var photos: [NotePhoto] = []
    @State private var loadingPhotos = 0
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var conflicts: [String] = []
    @State private var confirmConflict = false
    @State private var calendarDraft: CalendarDraft?
    /// What the form held when it opened, so closing can ask before losing changes.
    @State private var original: Draft?
    @State private var confirmDiscard = false
    // The form in pieces: one long expression is slow to compile.
    var body: some View {
        NavigationStack {
            form
                .modifier(KeepChanges(changed: changed, asking: $confirmDiscard, canSave: canSave, save: save) { dismiss() })
                .confirmationDialog("This time overlaps another plan", isPresented: $confirmConflict, titleVisibility: .visible) {
                    Button("Save anyway", action: saveConfirmed)
                    Button("Change time", role: .cancel) {}
                } message: { Text(conflicts.joined(separator: ", ")) }
                .confirmationDialog("Delete this task?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete task", role: .destructive) { guard let task else { return }; context.delete(task); persistAndClose() }
                }
        }
    }
    private var canSave: Bool { loadingPhotos == 0 && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var form: some View {
        Form {
            detailsSection
            TaskPhotosSection(photos: $photos, loading: $loadingPhotos, error: $error)
            stepsSection
            if listID != TodayRules.somedayID { daySection }
            repeatSection
            dueSection
            optionSections
            remindersSection
            actionSections
        }
        .orbitFormBackground()
        // The title takes the keyboard on open; scrolling down the form puts it away so every section shows.
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(task == nil ? "New Task" : "Edit Task").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if changed { confirmDiscard = true } else { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
        }
        .sheet(item: $calendarDraft) { CalendarEventEditor(draft: $0).presentationDragIndicator(.visible) }
        .onAppear(perform: populate).modifier(MutationErrorModifier(error: $error))
        // A new task is ready to type, after the sheet has risen so the keyboard doesn't fight its animation. An
        // existing one opens without the keyboard, which would hide half of what there is to change.
        .task { guard task == nil else { return }; try? await Task.sleep(for: .milliseconds(350)); titleFocused = true }
    }
    private var detailsSection: some View {
        Section {
            TextField("Title", text: $title, axis: .vertical).font(.title3).focused($titleFocused).accessibilityIdentifier("task-title-input")
            TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...8)
            Picker("Category", selection: $listID) {
                Text("No category").tag(nil as UUID?)
                Text("Someday").tag(Optional(TodayRules.somedayID))
                ForEach(lists.filter(\.isUserCategory)) { Text($0.name).tag(Optional($0.id)) }
            }
        }
    }
    private var stepsSection: some View {
        Section("Steps") {
            ForEach($subtasks) { $item in
                HStack {
                    // A round check like the rows on Today, not a switch.
                    Button { item.completed.toggle() } label: {
                        Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(item.completed ? AnyShapeStyle(accent.fill) : AnyShapeStyle(.tertiary))
                            .frame(width: 32, height: 32).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(item.completed ? "Reopen \(item.title)" : "Complete \(item.title)")
                        .sensoryFeedback(.selection, trigger: item.completed)
                    TextField("Step", text: $item.title)
                        .strikethrough(item.completed).foregroundStyle(item.completed ? .secondary : .primary)
                }
            }.onDelete { subtasks.remove(atOffsets: $0) }
            HStack {
                // Return adds the step and stays in the field for the next one.
                TextField("Add a step", text: $subtaskTitle)
                    .focused($stepFocused).submitLabel(.next)
                    .onSubmit { addStep(); stepFocused = true }
                    .accessibilityIdentifier("add-step-input")
                Button { addStep() } label: { Image(systemName: "plus.circle.fill").font(.title3).frame(width: 44, height: 44).contentShape(Rectangle()) }.padding(.vertical, -8)
                    .buttonStyle(.plain).foregroundStyle(accent.text).accessibilityLabel("Add subtask")
            }
        }
    }
    private var daySection: some View {
        Section { DisclosureGroup {
            Toggle("Schedule a day", isOn: $scheduled)
            if scheduled {
                DatePicker("Day", selection: $date, displayedComponents: .date)
                Toggle("Time block", isOn: $hasTime)
                    .onChange(of: hasTime) { _, timed in
                        // Only a day without a time yet (stored at midnight); a loaded time block keeps its time.
                        if timed, populated, date == Calendar.current.startOfDay(for: date) { date = Self.suggestedStart(on: date) }
                    }
                if hasTime {
                    DatePicker("Start", selection: $date, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                }
            }
        } label: { LabeledContent("Date & Time", value: dayLabel) }
        }
    }
    /// The planned day beside the closed Date & Time row, so seeing it takes no tap.
    private var dayLabel: String {
        guard scheduled else { return "None" }
        let day = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return hasTime ? day + ", " + date.formatted(date: .omitted, time: .shortened) : day
    }
    private var repeatSection: some View {
        Section {
            Picker("Repeat", selection: $repeatChoice) {
                ForEach(repeatOptions.indices, id: \.self) { index in
                    Text(repeatOptions[index].label).tag(repeatOptions[index].value)
                }
            }
        } footer: { if !repeatChoice.isEmpty { Text("Ticking it off adds the next one, with its day and due date moved forward.") } }
    }
    private var dueSection: some View {
        Section {
            Toggle("Due date", isOn: $hasDeadline.animation())
            if hasDeadline {
                DatePicker("Due", selection: $deadline, displayedComponents: .date)
                Toggle("Remind me the day before", isOn: $remindDue)
            }
        } footer: { if hasDeadline { Text("When it needs to be done by. The day it's planned for stays the same.") } }
    }
    @ViewBuilder private var optionSections: some View {
        Section {
            Toggle("Track start & finish", isOn: $progressTracking)
        } footer: { Text("Start shows this task as in progress. Finish marks it complete.") }
        // How long only means something once there is a time to start.
        if scheduled && hasTime && listID != TodayRules.somedayID {
            Section("Duration") {
                Stepper("\(duration) minutes", value: $duration, in: 5...1440, step: 5)
            }
        }
        Section { DisclosureGroup("Priority & tags") {
            Picker("Priority", selection: $priority) {
                Text("None").tag(0); Text("Low").tag(1); Text("Medium").tag(2); Text("High").tag(3)
            }
            TextField("Tags, separated by commas", text: $tags)
        }
        }
    }
    private var remindersSection: some View {
        Section { DisclosureGroup("Reminders") {
            ForEach(reminders.indices, id: \.self) { index in DatePicker("Reminder \(index + 1)", selection: $reminders[index]) }
                .onDelete { reminders.remove(atOffsets: $0) }
            Button("Add reminder", systemImage: "bell.badge") { reminders.append(max(date, Date.now.addingTimeInterval(3600))) }
        } } footer: { Text(remindersFooter) }
        .task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            notificationsOff = status == .denied
        }
    }
    private var remindersFooter: String {
        (notificationsOff ? "Enable notifications in Settings. " : "") + "Without one, a task with a time reminds you then. Swipe a reminder to remove it."
    }
    @ViewBuilder private var actionSections: some View {
        if let task {
            Section { DisclosureGroup("More actions") {
                Button("Send to calendar", systemImage: "calendar.badge.plus") { Task { do { calendarDraft = try await CalendarBridge.shared.draft(for: task) } catch { self.error = error.localizedDescription } } }
                Button("Start focus timer", systemImage: "timer") { Task { do { try await FocusSession.shared.start(task); dismiss() } catch { self.error = error.localizedDescription } } }
                Button("Make It a Habit", systemImage: "repeat") { do { try Conversions.toHabit(task, in: context); Task { try? await refreshReminders(context) }; dismiss() } catch { self.error = error.localizedDescription } }
            } }
        }
        if task != nil { Section { Button("Delete task", role: .destructive) { confirmDelete = true } } }
    }
    /// Everything the form holds, to tell whether something was changed.
    private struct Draft: Equatable {
        var title: String, notes: String, listID: UUID?, scheduled: Bool, date: Date, hasTime: Bool, duration: Int, priority: Int
        var repeatChoice: String, deadline: Date?, remindDue: Bool, tags: String, subtasks: [Subtask], step: String, reminders: [Date]
        var photos: [String], progressTracking: Bool
    }
    private var draft: Draft {
        Draft(title: title, notes: notes, listID: listID, scheduled: scheduled, date: date, hasTime: hasTime, duration: duration, priority: priority,
              repeatChoice: repeatChoice, deadline: hasDeadline ? deadline : nil, remindDue: remindDue, tags: tags, subtasks: subtasks,
              step: subtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines), reminders: reminders, photos: photos.map(\.id), progressTracking: progressTracking)
    }
    private var changed: Bool { original.map { $0 != draft } ?? false }
    /// The choices, plus this task's own rule if the list doesn't offer it (every 3 months, from Windows).
    private var repeatOptions: [(value: String, label: String)] {
        let own = RepeatRules.choice(rule: task?.repeats, every: task?.repeatEvery)
        guard !own.isEmpty, !RepeatRules.choices.contains(where: { $0.value == own }) else { return RepeatRules.choices }
        return RepeatRules.choices + [(own, RepeatRules.label(rule: task?.repeats, every: task?.repeatEvery))]
    }
    /// An untimed day is stored at midnight; a new time block starts at the next whole hour instead
    /// (9 AM on another day, or when the next hour would spill past midnight).
    static func suggestedStart(on day: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day)
        if calendar.isDate(day, inSameDayAs: now), let next = calendar.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime),
           calendar.isDate(next, inSameDayAs: now) { return next }
        return calendar.date(byAdding: .hour, value: 9, to: start) ?? day
    }
    private func addStep() {
        let value = subtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { subtasks.append(Subtask(title: value)); subtaskTitle = "" }
    }
    private func populate() {
        guard !populated else { return }
        populated = true
        defer { original = draft }
        guard let task else { if let initialDate { scheduled = true; date = initialDate }; return }
        progressTracking = task.progressTracking == true
        (title, notes) = NoteRules.withoutRepeat(title: task.title, notes: task.notes); listID = task.listID; scheduled = task.dueDate != nil
        date = task.dueDate ?? .now; hasTime = task.hasTime; duration = task.durationMinutes
        priority = task.priority; tags = task.tags.joined(separator: ", ")
        if let due = task.deadline.flatMap({ QuickAdd.start(of: $0, time: nil) }) { hasDeadline = true; deadline = due }
        remindDue = task.remindDue == true
        repeatChoice = RepeatRules.choice(rule: task.repeats, every: task.repeatEvery)
        subtasks = task.subtasks; reminders = task.reminders; photos = task.photos
    }
    private func save() {
        // A step typed but not added yet is part of the task.
        addStep()
        do {
            conflicts = scheduled && hasTime ? CalendarBridge.shared.conflictTitles(start: date, duration: duration, excluding: task?.id, tasks: try context.fetch(FetchDescriptor<PlannerTask>())) : []
            if !conflicts.isEmpty { confirmConflict = true } else { saveConfirmed() }
        } catch { self.error = error.localizedDescription }
    }
    private func saveConfirmed() {
        let item = task ?? PlannerTask(title: title)
        if task == nil { context.insert(item) }
        // Reminders keep their distance from the time when the task moves, unless changed here too.
        if let old = task?.dueDate, scheduled, date != old, let before = task?.reminders {
            reminders = reminders.map { before.contains($0) ? date.addingTimeInterval($0.timeIntervalSince(old)) : $0 }
        }
        item.title = title.trimmingCharacters(in: .whitespacesAndNewlines); item.notes = notes; item.listID = listID
        item.schedule(scheduled ? date : nil, hasTime: hasTime); item.durationMinutes = duration
        item.priority = priority; item.recurrenceRule = ""
        item.deadline = hasDeadline ? PlannerLogic.dayKey(deadline) : nil
        item.remindDue = hasDeadline && remindDue ? true : nil
        let parts = repeatChoice.split(separator: ":")
        if let rule = parts.first.map(String.init), RepeatRules.valid(rule) {
            item.repeats = rule; item.repeatEvery = parts.count > 1 ? Int(parts[1]) ?? 1 : 1
        } else { item.repeats = nil; item.repeatEvery = nil }
        item.tags = Array(Set(tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })).sorted()
        item.subtasks = subtasks.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // Keep an unanswered suggestion available when the option was left off.
        if progressTracking { item.progressTracking = true }
        else if item.progressTracking == true { item.progressTracking = false; item.startedAt = nil }
        item.reminders = reminders; item.photos = photos; item.updatedAt = .now
        if listID == TodayRules.somedayID {
            // Someday items have no date and never remind.
            do { try TodayRules.moveToSomeday(item, in: context) } catch { self.error = error.localizedDescription; return }
        }
        persistAndClose()
    }
    private func persistAndClose() {
        do { try Mutations.save(context)
            // The reminders follow once the sheet is on its way out, so Save never waits for them.
            let timed = scheduled && hasTime || !reminders.isEmpty
            dismiss()
            Task {
                if timed { _ = await NotificationScheduler.shared.requestIfUndecided() }
                try? await refreshReminders(context)
            }
        } catch { self.error = error.localizedDescription }
    }
}

/// Closing an editor with something changed asks first: Cancel asks, and a swipe down doesn't close it.
struct KeepChanges: ViewModifier {
    let changed: Bool
    @Binding var asking: Bool
    var canSave = true
    let save: () -> Void
    let discard: () -> Void
    func body(content: Content) -> some View {
        content.interactiveDismissDisabled(changed)
            .confirmationDialog("Save your changes?", isPresented: $asking, titleVisibility: .visible) {
                if canSave { Button("Save", action: save) }
                Button("Discard changes", role: .destructive, action: discard)
                Button("Keep editing", role: .cancel) {}
            }
    }
}

/// The editor's images: add from Photos or the clipboard. A view of its own, so the editor's long form stays
/// quick to compile.
private struct TaskPhotosSection: View {
    @Binding var photos: [NotePhoto]
    @Binding var loading: Int
    @Binding var error: String?
    @Environment(\.scenePhase) private var phase
    @State private var picked: [PhotosPickerItem] = []
    @State private var canPaste = false
    var body: some View {
        Section("Images") {
            if !photos.isEmpty { strip }
            PhotosPicker(selection: $picked, maxSelectionCount: 12, matching: .images) {
                Label("Add image", systemImage: "photo.badge.plus")
            }
            .accessibilityIdentifier("add-task-photo")
            .onAppear { canPaste = UIPasteboard.general.hasImages }
            .onChange(of: phase) { _, value in if value == .active { canPaste = UIPasteboard.general.hasImages } }
            .onChange(of: picked) { _, items in load(items) }
            if canPaste {
                Button("Paste image", systemImage: "doc.on.clipboard") {
                    for image in UIPasteboard.general.images ?? [] { add(image) }
                }.accessibilityIdentifier("paste-task-photo")
            }
        }
    }
    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(photos) { photo in
                    TaskPhotoThumb(photo: photo) { photos.removeAll { $0.id == photo.id } }
                }
            }.padding(.vertical, 4)
        }
    }
    private func load(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        picked = []
        loading += 1
        Task {
            defer { loading -= 1 }
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                    error = "One of the images couldn't be read."; continue
                }
                add(image)
            }
        }
    }
    private func add(_ image: UIImage) {
        guard photos.count < 12 else { error = "A task can hold up to 12 images."; return }
        do { photos.append(try NotePhotos.save(image)) } catch { self.error = error.localizedDescription }
    }
}

/// One of a task's images in its editor: hold to copy it, × to take it off.
private struct TaskPhotoThumb: View {
    let photo: NotePhoto
    let remove: () -> Void
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else {
                Image(systemName: failed ? "arrow.clockwise" : "photo").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.secondary.opacity(0.1))
                    .onTapGesture { if failed { Task { await load() } } }
            }
        }
        .frame(width: 120, height: 90).clipShape(RoundedRectangle(cornerRadius: 10))
        .contextMenu {
            if let image { Button("Copy image", systemImage: "doc.on.doc") { UIPasteboard.general.image = image } }
            Button("Remove image", systemImage: "trash", role: .destructive, action: remove)
        }
        .accessibilityElement().accessibilityLabel(failed ? "Image unavailable" : "Task image")
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22).background(.black.opacity(0.55), in: Circle())
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Remove image")
        }
        .task(id: photo.id) { await load() }
    }
    private func load() async {
        do { image = try await SyncService.shared.loadPhoto(photo.id); failed = false } catch { failed = true }
    }
}
