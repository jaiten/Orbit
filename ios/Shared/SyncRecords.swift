import Foundation
import SwiftData

/// Durable outbox and server revision, saved in the same transaction as each edit.
@Model final class SyncEntry {
    @Attribute(.unique) var key: String
    var payload: String
    var tombstone: Bool
    var revision: Int
    var mutation: String
    var dirty: Bool
    var conflict: String?
    var basePayload: String? = nil
    init(key: String, payload: String) {
        self.key = key; self.payload = payload; tombstone = false; revision = 0
        mutation = UUID().uuidString.lowercased(); dirty = true
    }
}

@MainActor enum SyncRecords {
    /// The server takes 128 KB a record, and its copy of the JSON is a little longer than ours (desktop: SYNC_BYTES).
    static func tooLong(_ payload: String) -> Bool { payload.utf8.count > 125_000 }
    /// A record too long for the server stays on this device, without holding up the rest.
    static func staysHere(_ entry: SyncEntry) -> Bool { !entry.tombstone && tooLong(entry.payload) }
    static func longStatus(_ entries: [SyncEntry]) -> String? {
        guard let first = entries.first else { return nil }
        if entries.count > 1 { return "\(entries.count) notes are too long to sync, so they stay on this device" }
        let title = (try? object(first.payload))?["title"] as? String ?? ""
        return (title.isEmpty ? "A note" : "“\(title.prefix(40))”") + " is too long to sync, so it stays on this device"
    }
    nonisolated static func json(_ object: Any) throws -> String {
        String(data: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), encoding: .utf8)!
    }
    static func object(_ string: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
        return object
    }
    nonisolated static func stamp(_ date: Date?) -> Any { date.map { $0.timeIntervalSince1970 * 1000 } ?? NSNull() }
    nonisolated static func id(_ uuid: UUID?) -> Any { uuid.map { $0.uuidString.lowercased() } ?? NSNull() }
    nonisolated static func payload(_ t: PlannerTask) -> [String: Any] {
        var payload: [String: Any] = ["conversionData": t.conversionData ?? NSNull() as Any, "id": id(t.id), "title": t.title, "notes": t.notes, "listID": id(t.listID), "dueDate": t.hasTime ? stamp(t.dueDate) : NSNull(), "localDate": t.day ?? NSNull() as Any, "hasTime": t.hasTime, "durationMinutes": t.durationMinutes, "reminders": t.reminders.map { $0.timeIntervalSince1970 * 1000 }, "recurrenceRule": t.recurrenceRule, "priority": t.priority, "tags": t.tags, "subtasks": t.subtasks.map { ["id": id($0.id), "title": $0.title, "completed": $0.completed] }, "completedAt": stamp(t.completedAt), "nextOccurrenceID": id(t.nextOccurrenceID), "sortOrder": t.sortOrder, "updatedAt": stamp(t.updatedAt)]
        if let tracking = t.progressTracking { payload["progressTracking"] = tracking }
        if let started = t.startedAt { payload["startedAt"] = stamp(started) }
        if let created = t.createdAt { payload["createdAt"] = stamp(created) }
        if t.isNote == true { payload["isNote"] = true }
        if let icon = t.noteIcon { payload["noteIcon"] = icon }
        if t.locked == true { payload["locked"] = true }
        if let deadline = t.deadline { payload["deadline"] = deadline }
        if t.remindDue == true { payload["remindDue"] = true }
        if let rule = t.repeats { payload["repeat"] = rule; payload["repeatEvery"] = t.repeatEvery ?? 1 }
        if !t.photos.isEmpty { payload["photos"] = t.photos.map { photo -> [String: String] in
            var value = ["id": photo.id, "contentType": photo.contentType]
            if let position = photo.position { value["position"] = position }
            if let wrap = photo.wrap { value["wrap"] = wrap }
            return value
        } }
        return payload
    }
    nonisolated static func payload(_ h: Habit) -> [String: Any] {
        var payload: [String: Any] = ["conversionData": h.conversionData ?? NSNull() as Any, "id": id(h.id), "title": h.title, "frequencyRule": h.frequencyRule, "target": h.target, "color": h.color, "icon": h.icon, "reminderMinutes": h.reminderMinutes ?? NSNull() as Any, "nudgeMinutes": h.nudgeMinutes ?? NSNull() as Any, "createdAt": stamp(h.createdAt), "updatedAt": stamp(h.updatedAt)]
        // Only a counter with a goal carries these, as on Windows (and in shared/test-cases/export-sample.json).
        if let goal = h.goal { payload["goal"] = goal }
        if let kind = h.goalKind { payload["goalKind"] = kind }
        return payload
    }
    nonisolated static func payload(_ l: HabitLog) -> [String: Any] {
        ["id": id(l.id), "habitID": id(l.habitID), "dayKey": l.dayKey, "count": l.count, "updatedAt": stamp(l.updatedAt)]
    }
    nonisolated static func payload(_ l: TaskList) -> [String: Any] {
        var payload: [String: Any] = ["id": id(l.id), "name": l.name, "color": l.color, "sortOrder": l.sortOrder, "updatedAt": stamp(l.updatedAt)]
        if let kind = l.kind { payload["kind"] = kind }
        if l.locked == true { payload["locked"] = true }
        if l.hidden == true { payload["hidden"] = true }
        return payload
    }
    nonisolated static func payload(_ i: IdeaPrompt) -> [String: Any] {
        ["id": id(i.id), "text": i.text, "shownAt": stamp(i.shownAt), "dismissed": i.dismissed, "updatedAt": stamp(i.updatedAt)]
    }
    /// The synced key of a planner model ("tasks/<id>", "habit_logs/<habit id>-<day>"), nil for anything else.
    nonisolated static func key(_ model: any PersistentModel) -> String? {
        switch model {
        case let t as PlannerTask: "tasks/" + t.id.uuidString.lowercased()
        case let h as Habit: "habits/" + h.id.uuidString.lowercased()
        // The stable key makes independent check-ins on two devices conflict safely.
        case let l as HabitLog: "habit_logs/" + l.habitID.uuidString.lowercased() + "-" + l.dayKey
        case let l as TaskList: "lists/" + l.id.uuidString.lowercased()
        case let i as IdeaPrompt: "idea_prompts/" + i.id.uuidString.lowercased()
        default: nil
        }
    }
    /// A planner model's key and payload, nil for anything else (such as outbox entries).
    nonisolated static func record(_ model: any PersistentModel) throws -> (key: String, payload: String)? {
        guard let key = key(model) else { return nil }
        switch model {
        case let t as PlannerTask: return (key, try json(payload(t)))
        case let h as Habit: return (key, try json(payload(h)))
        case let l as HabitLog: return (key, try json(payload(l)))
        case let l as TaskList: return (key, try json(payload(l)))
        case let i as IdeaPrompt: return (key, try json(payload(i)))
        default: return nil
        }
    }
    /// The preferences records (Day starts at, Quick add rules, the notes password), once someone has set them, so a new device
    /// never overrides them with the defaults.
    static func preferenceSnapshots() throws -> [String: String] {
        var result: [String: String] = [:]
        if DayStart.updatedAt > 0 {
            result["preferences/" + DayStart.recordID.uuidString.lowercased()] = try json(["id": id(DayStart.recordID), "dayStartMinutes": DayStart.minutes, "updatedAt": DayStart.updatedAt])
        }
        if CaptureRules.updatedAt > 0 {
            result["preferences/" + CaptureRules.recordID.uuidString.lowercased()] = try json(CaptureRules.payload.merging(["id": id(CaptureRules.recordID)]) { $1 })
        }
        if SomedayRules.updatedAt > 0 {
            result["preferences/" + SomedayRules.recordID.uuidString.lowercased()] = try json(SomedayRules.record())
        }
        // The notes password's salted verifier, never the password (NotesPassword).
        if NotesPassword.updatedAt > 0 {
            result["preferences/" + NotesPassword.recordID.uuidString.lowercased()] = try json(NotesPassword.record())
        }
        return result
    }
    /// Every record, as the server should hold it. Reads everything: for sync's full check and backups,
    /// not for each edit (see Mutations.save, which handles only what changed).
    static func snapshots(_ context: ModelContext) throws -> [String: String] {
        let pendingDeletions = Set(context.deletedModelsArray.map(\.persistentModelID))
        var result = try preferenceSnapshots()
        func add(_ models: [any PersistentModel]) throws {
            for model in models where !model.isDeleted && !pendingDeletions.contains(model.persistentModelID) {
                if let record = try record(model) { result[record.key] = record.payload }
            }
        }
        try add(context.fetch(FetchDescriptor<PlannerTask>()))
        try add(context.fetch(FetchDescriptor<Habit>()))
        try add(context.fetch(FetchDescriptor<HabitLog>()))
        try add(context.fetch(FetchDescriptor<TaskList>()))
        try add(context.fetch(FetchDescriptor<IdeaPrompt>()))
        return result
    }
    /// The full check's reading half, off the main thread: a separate context reads every item and every
    /// outbox entry and returns the keys whose stored payload differs (`changed`) or whose item is gone
    /// (`removed`). Nothing is written; `captureCandidates` re-reads each key on the main context first,
    /// so an edit made meanwhile is never overwritten. Preferences are left to the main context.
    nonisolated static func candidates(in container: ModelContainer) async throws -> (changed: Set<String>, removed: Set<String>) {
        try await Task.detached(priority: .utility) {
            let context = ModelContext(container)
            var current: [String: String] = [:]
            func add(_ models: [any PersistentModel]) throws {
                for model in models { if let record = try record(model) { current[record.key] = record.payload } }
            }
            try add(context.fetch(FetchDescriptor<PlannerTask>()))
            try add(context.fetch(FetchDescriptor<Habit>()))
            try add(context.fetch(FetchDescriptor<HabitLog>()))
            try add(context.fetch(FetchDescriptor<TaskList>()))
            try add(context.fetch(FetchDescriptor<IdeaPrompt>()))
            var changed = Set<String>(), removed = Set<String>(), seen = Set<String>()
            for entry in try context.fetch(FetchDescriptor<SyncEntry>()) where entry.key != "owner" && !entry.key.hasPrefix("preferences/") {
                seen.insert(entry.key)
                if let payload = current[entry.key] { if payload != entry.payload || entry.tombstone { changed.insert(entry.key) } }
                else if !entry.tombstone { removed.insert(entry.key) }
            }
            for key in current.keys where !seen.contains(key) { changed.insert(key) }
            return (changed, removed)
        }.value
    }
    /// The full check's writing half, on the main context: records `candidates` (re-read here) and the
    /// preferences in the outbox, as `capture(_:)` would. Returns how many outbox entries it queued.
    @discardableResult
    static func captureCandidates(_ context: ModelContext, changed: Set<String>, removed: Set<String>) throws -> Int {
        var records = try preferenceSnapshots(), gone = Set<String>()
        for key in changed.union(removed) {
            if let payload = try snapshot(key: key, context: context) { records[key] = payload } else if removed.contains(key) { gone.insert(key) }
        }
        let preferences = try context.fetch(FetchDescriptor<SyncEntry>(predicate: #Predicate { $0.key.starts(with: "preferences/") }))
        for entry in preferences where records[entry.key] == nil { gone.insert(entry.key) }
        var entries = try self.entries(Set(records.keys).union(gone), context: context)
        for entry in preferences { entries[entry.key] = entry }
        let mutations = entries.mapValues(\.mutation)
        capture(context, records: records, removed: gone, entries: entries)
        let after = try self.entries(Set(records.keys).union(gone), context: context)
        return after.values.filter { mutations[$0.key] != $0.mutation }.count
    }
    /// One record as it is stored on this device now, reading only that item (nil if it isn't here).
    static func snapshot(key: String, context: ModelContext) throws -> String? {
        if key.hasPrefix("preferences/") { return try preferenceSnapshots()[key] }
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let rest = parts[1]
        func first<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> T? {
            var limited = descriptor; limited.fetchLimit = 1
            return try context.fetch(limited).first { !$0.isDeleted }
        }
        let model: (any PersistentModel)?
        switch parts[0] {
        case "habit_logs":
            guard rest.count > 37, let habitID = UUID(uuidString: String(rest.prefix(36))) else { return nil }
            let day = String(rest.dropFirst(37))
            model = try first(FetchDescriptor<HabitLog>(predicate: #Predicate { $0.habitID == habitID && $0.dayKey == day }))
        default:
            guard let uuid = UUID(uuidString: rest) else { return nil }
            switch parts[0] {
            case "tasks": model = try first(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.id == uuid }))
            case "habits": model = try first(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == uuid }))
            case "lists": model = try first(FetchDescriptor<TaskList>(predicate: #Predicate { $0.id == uuid }))
            case "idea_prompts": model = try first(FetchDescriptor<IdeaPrompt>(predicate: #Predicate { $0.id == uuid }))
            default: model = nil
            }
        }
        return try model.flatMap { try record($0)?.payload }
    }
    /// The outbox entries for `keys`, by key, reading only those.
    static func entries(_ keys: Set<String>, context: ModelContext) throws -> [String: SyncEntry] {
        guard !keys.isEmpty else { return [:] }
        let wanted = Array(keys)
        let found = try context.fetch(FetchDescriptor<SyncEntry>(predicate: #Predicate { wanted.contains($0.key) }))
        return Dictionary(found.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }
    /// Records the changed items in the outbox: `records` hold new payloads, `removed` keys were deleted.
    static func capture(_ context: ModelContext, records: [String: String], removed: Set<String>, entries existing: [String: SyncEntry]) {
        for (key, payload) in records {
            if let entry = existing[key] {
                if entry.payload != payload || entry.tombstone { entry.payload = payload; entry.tombstone = false; entry.dirty = true; entry.mutation = UUID().uuidString.lowercased() }
            } else { context.insert(SyncEntry(key: key, payload: payload)) }
        }
        for key in removed where records[key] == nil {
            if let entry = existing[key], !entry.tombstone { entry.tombstone = true; entry.dirty = true; entry.mutation = UUID().uuidString.lowercased() }
        }
    }
    /// `fetched` is every outbox entry, when the caller has just read them.
    static func capture(_ context: ModelContext, snapshots supplied: [String: String]? = nil, entries fetched: [SyncEntry]? = nil) throws {
        let snapshots = try supplied ?? snapshots(context)
        let entries = try (fetched ?? context.fetch(FetchDescriptor<SyncEntry>())).filter { $0.key != "owner" }
        let existing = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0) })
        for (key, payload) in snapshots {
            if let entry = existing[key] {
                if entry.payload != payload || entry.tombstone { entry.payload = payload; entry.tombstone = false; entry.dirty = true; entry.mutation = UUID().uuidString.lowercased() }
            } else { context.insert(SyncEntry(key: key, payload: payload)) }
        }
        for entry in entries where snapshots[entry.key] == nil && !entry.tombstone { entry.tombstone = true; entry.dirty = true; entry.mutation = UUID().uuidString.lowercased() }
    }
    static func bind(_ user: String, context: ModelContext) throws {
        // Only the owner entry: this runs on every sync pass.
        let owner = try context.fetch(FetchDescriptor<SyncEntry>(predicate: #Predicate { $0.key == "owner" })).first
        if let owner {
            guard owner.payload == user else { throw NSError(domain: "Orbit", code: 1, userInfo: [NSLocalizedDescriptionKey: "This planner belongs to another account. Sign in with the original account."]) }
        } else { let owner = SyncEntry(key: "owner", payload: user); owner.dirty = false; context.insert(owner); try context.save() }
    }
    /// Used only after the server confirms permanent account deletion.
    static func erasePlanner(_ context: ModelContext) throws {
        for value in try context.fetch(FetchDescriptor<PlannerTask>()) { context.delete(value) }
        for value in try context.fetch(FetchDescriptor<Habit>()) { context.delete(value) }
        for value in try context.fetch(FetchDescriptor<HabitLog>()) { context.delete(value) }
        for value in try context.fetch(FetchDescriptor<TaskList>()) { context.delete(value) }
        for value in try context.fetch(FetchDescriptor<IdeaPrompt>()) { context.delete(value) }
        for value in try context.fetch(FetchDescriptor<SyncEntry>()) { context.delete(value) }
        try context.save()
    }
    static func apply(_ record: [String: Any], context: ModelContext) throws {
        guard let key = record["key"] as? String, let p = record["payload"] as? [String: Any], let rawID = p["id"] as? String, let uuid = UUID(uuidString: rawID) else { throw CocoaError(.coderReadCorrupt) }
        let deleted = record["deleted"] as? Bool ?? false
        func date(_ name: String) -> Date? { (p[name] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } }
        func uid(_ name: String) -> UUID? { (p[name] as? String).flatMap(UUID.init(uuidString:)) }
        switch key.split(separator: "/").first {
        case "tasks":
            let old = try context.fetch(FetchDescriptor<PlannerTask>(predicate: #Predicate { $0.id == uuid })).first
            if deleted { if let old { context.delete(old) }; return }
            let t = old ?? PlannerTask(title: p["title"] as? String ?? "Task"); if old == nil { t.id = uuid; context.insert(t) }
            t.conversionData = p["conversionData"] as? String; t.title = p["title"] as? String ?? t.title; t.notes = p["notes"] as? String ?? ""; t.listID = uid("listID"); t.hasTime = p["hasTime"] as? Bool ?? false
            // Timed tasks are instants; all-day tasks are floating calendar days.
            if t.hasTime { t.dueDate = date("dueDate"); t.localDate = nil } else if let day = p["localDate"] as? String { t.schedule(day: day) } else { t.dueDate = nil; t.localDate = nil }
            t.durationMinutes = p["durationMinutes"] as? Int ?? 30; t.reminders = (p["reminders"] as? [Double] ?? []).map { Date(timeIntervalSince1970: $0 / 1000) }; t.recurrenceRule = p["recurrenceRule"] as? String ?? ""; t.priority = p["priority"] as? Int ?? 0; t.tags = p["tags"] as? [String] ?? []
            t.subtasks = (p["subtasks"] as? [[String: Any]] ?? []).compactMap { s in guard let id = (s["id"] as? String).flatMap(UUID.init(uuidString:)), let title = s["title"] as? String else { return nil }; return Subtask(id: id, title: title, completed: s["completed"] as? Bool ?? false) }
            t.progressTracking = p["progressTracking"] as? Bool; t.startedAt = date("startedAt"); t.isNote = (p["isNote"] as? Bool) == true ? true : nil
            t.noteIcon = p["noteIcon"] as? String
            t.locked = (p["locked"] as? Bool) == true ? true : nil
            t.deadline = (p["deadline"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            t.remindDue = (p["remindDue"] as? Bool) == true ? true : nil
            t.repeats = (p["repeat"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            t.repeatEvery = t.repeats == nil ? nil : max(1, p["repeatEvery"] as? Int ?? 1)
            t.photos = (p["photos"] as? [[String: String]] ?? []).compactMap { value in
                guard let id = value["id"], UUID(uuidString: id) != nil else { return nil }
                return NotePhoto(id: id.lowercased(), position: value["position"], wrap: value["wrap"])
            }
            t.createdAt = date("createdAt")
            t.completedAt = date("completedAt"); t.nextOccurrenceID = uid("nextOccurrenceID"); t.sortOrder = p["sortOrder"] as? Int ?? 0; t.updatedAt = date("updatedAt") ?? .now
        case "habits":
            let old = try context.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == uuid })).first
            if deleted { if let old { context.delete(old) }; return }
            let h = old ?? Habit(title: p["title"] as? String ?? "Habit"); if old == nil { h.id = uuid; context.insert(h) }
            h.conversionData = p["conversionData"] as? String; h.title = p["title"] as? String ?? h.title; h.target = max(1, p["target"] as? Int ?? 1); h.frequencyRule = p["frequencyRule"] as? String ?? "DAILY"; h.color = p["color"] as? String ?? "clay"; h.icon = p["icon"] as? String ?? "leaf"; h.reminderMinutes = p["reminderMinutes"] as? Int; h.nudgeMinutes = p["nudgeMinutes"] as? Int; h.goal = (p["goal"] as? Int).flatMap { $0 > 0 ? $0 : nil }; h.goalKind = p["goalKind"] as? String == "atMost" ? "atMost" : nil; h.createdAt = date("createdAt") ?? .now; h.updatedAt = date("updatedAt") ?? .now
        case "habit_logs":
            guard let habitID = uid("habitID"), let day = p["dayKey"] as? String else { throw CocoaError(.coderReadCorrupt) }
            let old = try context.fetch(FetchDescriptor<HabitLog>(predicate: #Predicate { $0.habitID == habitID && $0.dayKey == day })).first
            if deleted { if let old { context.delete(old) }; return }
            let l = old ?? HabitLog(habitID: habitID, dayKey: day); if old == nil { context.insert(l) }; l.id = uuid; l.count = max(HabitRules.slip, p["count"] as? Int ?? 0); l.updatedAt = date("updatedAt") ?? .now
        case "lists":
            let old = try context.fetch(FetchDescriptor<TaskList>(predicate: #Predicate { $0.id == uuid })).first; if deleted { if let old { context.delete(old) }; return }
            let l = old ?? TaskList(name: p["name"] as? String ?? "List"); if old == nil { l.id = uuid; context.insert(l) }; l.kind = p["kind"] as? String; l.locked = (p["locked"] as? Bool) == true ? true : nil; l.hidden = (p["hidden"] as? Bool) == true ? true : nil; l.name = p["name"] as? String ?? l.name; l.color = p["color"] as? String ?? "sage"; l.sortOrder = p["sortOrder"] as? Int ?? 0; l.updatedAt = date("updatedAt") ?? .now
        case "preferences":
            if uuid == CaptureRules.recordID { if !deleted { CaptureRules.receive(p) }; return }
            if uuid == SomedayRules.recordID { if !deleted { SomedayRules.receive(p) }; return }
            if uuid == NotesPassword.recordID { if !deleted { NotesPassword.receive(p) }; return }
            guard uuid == DayStart.recordID else { return }
            if !deleted { DayStart.receive(minutes: p["dayStartMinutes"] as? Int, updatedAt: p["updatedAt"] as? Double ?? 0) }
        case "idea_prompts":
            let old = try context.fetch(FetchDescriptor<IdeaPrompt>(predicate: #Predicate { $0.id == uuid })).first; if deleted { if let old { context.delete(old) }; return }
            let i = old ?? IdeaPrompt(text: p["text"] as? String ?? ""); if old == nil { i.id = uuid; context.insert(i) }; i.text = p["text"] as? String ?? ""; i.shownAt = date("shownAt"); i.dismissed = p["dismissed"] as? Bool ?? false; i.updatedAt = date("updatedAt") ?? .now
        default: throw CocoaError(.coderReadCorrupt)
        }
    }
}
