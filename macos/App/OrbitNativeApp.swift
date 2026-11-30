import SwiftUI
import SwiftData

@main @MainActor struct OrbitNativeApp: App {
    private let container: Result<ModelContainer, Error>
    private let demo: Bool
    @State private var captureRequest = 0

    init() {
        let demo = ProcessInfo.processInfo.arguments.contains("--demo")
        self.demo = demo
        container = Result {
            let store = try Persistence.makeContainer(inMemory: demo)
            if demo { try Self.seedDemo(store.mainContext) }
            return store
        }
    }

    var body: some Scene {
        WindowGroup("Orbit Native") {
            switch container {
            case .success(let store):
                NativePlanner(demo: demo, captureRequest: captureRequest)
                    .modelContainer(store)
                    .frame(minWidth: 800, minHeight: 560)
            case .failure(let error):
                ContentUnavailableView("Couldn’t open the planner", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text(error.localizedDescription))
            }
        }
        .defaultSize(width: 1140, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Quick Add") { captureRequest += 1 }.keyboardShortcut("n")
            }
        }
    }

    private static func seedDemo(_ context: ModelContext) throws {
        for title in ["Review the week", "Plan a weekend away", "Return library books"] {
            try QuickAddSaver.save(QuickAdd.parse(title), in: context)
        }
        try QuickAddSaver.save(QuickAdd.parse("Call tomorrow at 4pm"), in: context)
        try QuickAddSaver.save(QuickAdd.parse("Organize photos someday"), in: context)
        try QuickAddSaver.saveNote("A short list of things to bring for the weekend.", title: "Weekend plans", in: context)
        context.insert(Habit(title: "Read", color: "lavender"))
        context.insert(Habit(title: "Water", frequencyRule: "COUNTER", color: "teal"))
        try Mutations.save(context)
    }
}

@MainActor func refreshReminders(_ context: ModelContext) async throws {
    try await NotificationScheduler.shared.replace(with: NotificationScheduler.reminders(context: context))
}

struct NativeCalendarEvent: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool

    nonisolated static func visible(in records: [[String: Any]]) -> [Self] {
        let active = records.filter { $0["deleted"] as? Bool != true }
        let calendars = Set(active.compactMap { row -> String? in
            guard (row["key"] as? String)?.hasPrefix("calendars/") == true,
                  let payload = row["payload"] as? [String: Any], payload["shown"] as? Bool != false else { return nil }
            return payload["id"] as? String
        })
        return active.compactMap { row -> Self? in
            guard (row["key"] as? String)?.hasPrefix("events/") == true,
                  let payload = row["payload"] as? [String: Any],
                  let calendar = payload["calendarID"] as? String, calendars.contains(calendar),
                  let id = payload["id"] as? String, let title = payload["title"] as? String else { return nil }
            let allDay = payload["allDay"] as? Bool == true
            func date(_ key: String, day: String) -> Date? {
                if allDay, let value = payload[day] as? String { return QuickAdd.start(of: value, time: nil) }
                return (payload[key] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
            }
            guard let start = date("start", day: "startDay"),
                  let end = date("end", day: "endDay") else { return nil }
            return Self(id: id, title: title, start: start, end: end, allDay: allDay)
        }.sorted { $0.start < $1.start }
    }
}
