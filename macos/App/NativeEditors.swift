import SwiftData
import SwiftUI

@MainActor struct NativeTaskEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    let task: PlannerTask
    let apply: (() throws -> Void) -> Void
    @State private var title = ""
    @State private var bodyText = ""
    @State private var planned = false
    @State private var timeBlock = false
    @State private var date = PlannerLogic.todayDate
    @State private var category: UUID?
    @State private var tags = ""
    @State private var steps: [Subtask] = []
    @State private var hasDeadline = false
    @State private var deadline = PlannerLogic.todayDate
    @State private var remindDue = false
    @State private var reminders: [Date] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(task.note ? "Edit note" : "Edit task").font(.title2.bold())
            TextField("Title", text: $title)
            if !task.note {
                Toggle("Schedule a day", isOn: $planned)
                if planned {
                    Toggle("Time block", isOn: $timeBlock)
                    DatePicker("Scheduled for", selection: $date, displayedComponents: timeBlock ? [.date, .hourAndMinute] : .date)
                }
                Picker("Category", selection: $category) {
                    Text("None").tag(nil as UUID?)
                    Text("Someday").tag(Optional(TodayRules.somedayID))
                    ForEach(lists.filter(\.isUserCategory)) { list in Text(list.name).tag(Optional(list.id)) }
                }
                DisclosureGroup("Details") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Tags, separated by commas", text: $tags)
                        Toggle("Due date", isOn: $hasDeadline)
                        if hasDeadline {
                            DatePicker("Due on", selection: $deadline, displayedComponents: .date)
                            Toggle("Remind the day before", isOn: $remindDue)
                        }
                        ForEach($steps) { $step in
                            HStack {
                                Toggle("Complete step", isOn: $step.completed).labelsHidden()
                                TextField("Step", text: $step.title)
                                Button("Remove", systemImage: "minus.circle") {
                                    steps.removeAll { $0.id == step.id }
                                }.labelStyle(.iconOnly)
                            }
                        }
                        Button("Add step", systemImage: "plus") { steps.append(Subtask(title: "")) }
                        ForEach(reminders.indices, id: \.self) { index in
                            HStack {
                                DatePicker("Reminder", selection: $reminders[index])
                                Button("Remove", systemImage: "minus.circle") { reminders.remove(at: index) }.labelStyle(.iconOnly)
                            }
                        }
                        Button("Add reminder", systemImage: "bell.badge") { reminders.append(.now.addingTimeInterval(3600)) }
                    }.padding(.top, 8)
                }
            }
            TextEditor(text: $bodyText).font(.body).frame(minHeight: 100)
                .accessibilityLabel(task.note ? "Note text" : "Task notes")
            if task.note && !task.photos.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(task.photos) { photo in NativePhoto(id: photo.id) }
                    }
                }.frame(height: 96)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(!task.note && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20)
            .onAppear {
                title = task.title; bodyText = task.notes
                planned = task.day != nil; timeBlock = task.hasTime
                date = task.dueDate ?? PlannerLogic.todayDate
                category = task.listID
                tags = task.tags.joined(separator: ", ")
                steps = task.subtasks
                hasDeadline = task.deadline != nil
                deadline = task.deadline.flatMap { QuickAdd.start(of: $0, time: nil) } ?? PlannerLogic.todayDate
                remindDue = task.remindDue == true
                reminders = task.reminders
            }
    }

    private func save() {
        apply {
            task.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if task.note { task.photos = NotePhotos.reanchor(task.photos, from: task.notes, to: bodyText) }
            task.notes = bodyText
            if !task.note {
                task.listID = category
                task.tags = Array(Set(tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })).sorted()
                task.subtasks = steps.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                task.deadline = hasDeadline ? PlannerLogic.dayKey(deadline) : nil
                task.remindDue = hasDeadline && remindDue ? true : nil
                task.reminders = reminders
                if category == TodayRules.somedayID {
                    try TodayRules.moveToSomeday(task, in: context)
                } else {
                    task.schedule(planned ? date : nil, hasTime: planned && timeBlock)
                }
            }
            task.updatedAt = .now
            try Mutations.save(context)
            dismiss()
        }
    }
}

private struct NativePhoto: View {
    let id: String
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFit().accessibilityLabel("Note attachment") }
            else { Image(systemName: "photo").foregroundStyle(.secondary) }
        }.frame(height: 88).task(id: id) { image = try? await SyncService.shared.loadPhoto(id) }
    }
}

@MainActor struct NativeAccount: View {
    let demo: Bool
    @Environment(\.modelContext) private var context
    @ObservedObject private var sync = SyncService.shared
    @State private var email = ""
    @State private var password = ""
    @State private var pending = false
    @State private var message = ""

    var body: some View {
        DayCard {
            SectionHeading(title: "Account", detail: sync.status)
            if demo {
                Text("Sample data is stored only for this session.").foregroundStyle(.secondary)
            } else if let account = sync.email {
                Text(account)
                HStack {
                    Button("Sync now") { Task { await sync.run(context) } }.disabled(sync.syncing)
                    Button("Sign out") { perform { try await sync.signOut() } }.disabled(pending || sync.syncing)
                }
            } else {
                TextField("Email", text: $email).textContentType(.emailAddress)
                SecureField("Password", text: $password).textContentType(.password)
                Button("Sign in") {
                    let address = email, secret = password
                    perform {
                        message = try await sync.signIn(email: address, password: secret, create: false, context: context)
                        password = ""
                    }
                }.disabled(pending || !AuthInput.validEmail(email) || password.isEmpty)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) {
        pending = true; message = ""
        Task {
            defer { pending = false }
            do { try await action() } catch { message = error.localizedDescription }
        }
    }
}

@MainActor struct NativeHabitEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let habit: Habit?
    let apply: (() throws -> Void) -> Void
    @State private var title = ""
    @State private var frequency = "DAILY"
    @State private var target = 1

    var body: some View {
        Form {
            TextField("Title", text: $title)
            Picker("Schedule", selection: $frequency) {
                ForEach(HabitRules.schedules + [HabitRules.counter, HabitRules.avoid], id: \.self) { rule in
                    Text(rule.capitalized).tag(rule)
                }
            }
            if frequency != HabitRules.counter && frequency != HabitRules.avoid {
                Stepper("Target  \(target)", value: $target, in: 1...100)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 420)
            .onAppear {
                title = habit?.title ?? ""; frequency = habit?.frequencyRule ?? "DAILY"; target = habit?.target ?? 1
            }
    }

    private func save() {
        apply {
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let item = try habit ?? Habit(title: name, color: QuickAddSaver.nextHabitColor(in: context))
            if habit == nil { context.insert(item) }
            item.title = name; item.frequencyRule = frequency; item.target = target; item.updatedAt = .now
            try Mutations.save(context)
            dismiss()
        }
    }
}
