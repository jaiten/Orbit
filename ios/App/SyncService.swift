import Foundation
import SwiftData
import SwiftUI
import Security
import WidgetKit
#if canImport(UIKit)
import UIKit
#endif
import OSLog

struct ConnectedDevice: Identifiable {
    let id: String
    let name: String
    let current: Bool
    let seen: String
    var lastSeen: Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: seen) ?? ISO8601DateFormatter().date(from: seen)
    }
}

@MainActor final class SyncService: ObservableObject {
    static let shared = SyncService()
    @Published var status = "Saved on this device"
    @Published var email: String?
    @Published var recoveryReady = false
    private let base = "https://uwcwnjwijvawvvffaxdr.supabase.co"
    private let key = "sb_publishable_m0nf1UT5Q2vLryIVocVbXA_-q5tDD53"
    private var session: [String: Any]?
    #if os(macOS)
    private static let sessionService = "OrbitNativeSession"
    @Published private(set) var desktopTodayLayout: [String: String] = [:]
    @Published private(set) var sharedCalendarEvents: [NativeCalendarEvent] = []
    private var lastLayoutRead = Date.distantPast
    #else
    private static let sessionService = "OrbitSession"
    #endif
    private var busy = false
    private var again = false
    private var lastDeviceCheck = Date.distantPast
    /// When sync last compared every record with the outbox (see run).
    private var lastFullCapture = Date.distantPast
    /// A full pass was asked for while another pass ran.
    private var againFull = false
    /// Shared-calendar records as last seen, and when this iPhone's calendars were last shared (see run).
    private var lastCalendarRevisions: [String: Int] = [:]
    private var lastCalendarChange = -1
    private var lastCalendarShare = Date.distantPast
    @Published var syncing = false
    private let realtime = RealtimeWakeup()
    private var realtimeAllowed = true
    private let logger = Logger(subsystem: "com.jaiten.orbit", category: "sync")
    private init() {
        #if os(macOS)
        if ProcessInfo.processInfo.arguments.contains("--demo") { return }
        #endif
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.sessionService, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data { session = try? JSONSerialization.jsonObject(with: data) as? [String: Any]; email = (session?["user"] as? [String: Any])?["email"] as? String }
    }
    private func saveSession(_ value: [String: Any]?) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.sessionService]
        var value = value
        if value != nil, value?["expires_at"] == nil, let seconds = value?["expires_in"] as? Double {
            value?["expires_at"] = Date.now.timeIntervalSince1970 + seconds
        }
        if let value {
            let data = try JSONSerialization.data(withJSONObject: value)
            var attributes: [String: Any] = [kSecValueData as String: data]
            #if !os(macOS)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            #endif
            var result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if result == errSecItemNotFound { result = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) }
            guard result == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
        } else { SecItemDelete(query as CFDictionary) }
        #if os(macOS)
        if value == nil { desktopTodayLayout = [:]; sharedCalendarEvents = []; lastLayoutRead = .distantPast }
        #else
        if value == nil { CalendarBridge.shared.setShared(.empty) }
        #endif
        session = value; email = (value?["user"] as? [String: Any])?["email"] as? String
    }
    private func request(_ path: String, body: [String: Any]? = nil, authenticated: Bool = true, method: String? = nil) async throws -> Any {
        var request = URLRequest(url: URL(string: base + path)!); request.timeoutInterval = 20
        request.setValue(key, forHTTPHeaderField: "apikey")
        if authenticated, let token = session?["access_token"] as? String { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body { request.httpMethod = "POST"; request.httpBody = try JSONSerialization.data(withJSONObject: body); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let method { request.httpMethod = method }
        let interactiveAuth = path.hasPrefix("/auth/v1/") && !path.contains("grant_type=refresh_token")
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch let error as URLError where interactiveAuth && error.code != .cancelled {
            throw NSError(domain: "Orbit", code: error.code.rawValue, userInfo: [
                NSLocalizedDescriptionKey: "Couldn’t reach Orbit. Check your internet connection and try again."
            ])
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let error = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let message = interactiveAuth
                ? AuthInput.errorMessage(code: error?["error_code"] as? String ?? error?["code"] as? String, status: status, path: path)
                : error?["msg"] as? String ?? error?["message"] as? String ?? error?["error_description"] as? String ?? "Couldn’t reach sync. Your changes are saved locally."
            throw NSError(domain: "Orbit", code: status, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return data.isEmpty ? [:] : try JSONSerialization.jsonObject(with: data)
    }
    func signIn(email: String, password: String, create: Bool, context: ModelContext) async throws -> String {
        guard !busy else { return "Sync is finishing. Please try again." }
        let path = create ? "/auth/v1/signup?redirect_to=orbit%3A%2F%2Fauth" : "/auth/v1/token?grant_type=password"
        guard let result = try await request(path, body: ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password], authenticated: false) as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
        guard result["access_token"] != nil else { return "Open the newest confirmation email, tap its link, then sign in here." }
        guard let user = result["user"] as? [String: Any], let id = user["id"] as? String else { throw CocoaError(.coderReadCorrupt) }
        try SyncRecords.bind(id, context: context); try saveSession(result); await run(context); return "Signed in"
    }
    func requestRecovery(email: String) async throws {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let challenge = try RecoveryFlow.create(email: email)
        _ = try await request("/auth/v1/recover?redirect_to=orbit%3A%2F%2Fauth", body: ["email": email, "code_challenge": challenge, "code_challenge_method": "s256"], authenticated: false)
    }
    func acceptRecovery(code: String, context: ModelContext) async throws {
        let pending = try RecoveryFlow.pending()
        guard let result = try await request("/auth/v1/token?grant_type=pkce", body: ["auth_code": code, "code_verifier": pending.verifier], authenticated: false) as? [String: Any],
              result["access_token"] is String, let user = result["user"] as? [String: Any], let id = user["id"] as? String, let email = user["email"] as? String, email.lowercased() == pending.email else { throw CocoaError(.coderReadCorrupt) }
        try SyncRecords.bind(id, context: context); try saveSession(result); RecoveryFlow.clear(); recoveryReady = true
    }
    func changePassword(_ password: String) async throws {
        guard session != nil, password.count >= 8 else { throw CocoaError(.coderInvalidValue) }
        _ = try await request("/auth/v1/user", body: ["password": password], method: "PUT")
        recoveryReady = false
    }
    func requestSignInCode(email: String) async throws {
        _ = try await request("/auth/v1/otp", body: [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "create_user": false
        ], authenticated: false)
    }
    func resendConfirmation(email: String) async throws {
        _ = try await request("/auth/v1/resend?redirect_to=orbit%3A%2F%2Fauth", body: ["type": "signup", "email": email.trimmingCharacters(in: .whitespacesAndNewlines)], authenticated: false)
    }
    func confirm(email: String, code: String, context: ModelContext) async throws {
        guard !busy else { throw NSError(domain: "Orbit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Sync is finishing. Please try again."]) }
        guard let result = try await request("/auth/v1/verify", body: ["type": "email", "email": email.trimmingCharacters(in: .whitespacesAndNewlines), "token": code.trimmingCharacters(in: .whitespacesAndNewlines)], authenticated: false) as? [String: Any],
              result["access_token"] != nil, let user = result["user"] as? [String: Any], let id = user["id"] as? String else { throw CocoaError(.coderReadCorrupt) }
        try SyncRecords.bind(id, context: context); try saveSession(result); await run(context)
    }
    func suspendRealtime() { realtimeAllowed = false; realtime.stop() }
    func resumeRealtime() { realtimeAllowed = true }
    /// Seconds between background checks while Orbit is open: rare while realtime is listening (it wakes
    /// sync on every change), frequent when it isn't.
    var pollInterval: Double { realtime.listening ? 120 : 20 }
    /// A pass after an edit on this device only needs to upload; anything another device changed arrives
    /// through realtime (or the next poll). Falls back to a full pass when realtime isn't listening.
    func runAfterLocalChange(_ context: ModelContext) async {
        await run(context, uploadOnly: realtime.listening)
    }
    func devices() async throws -> [ConnectedDevice] {
        #if os(macOS)
        let deviceName = "Mac (Native preview)"
        #else
        let deviceName = UIDevice.current.model
        #endif
        guard let values = try await request("/rest/v1/rpc/orbit_devices_list", body: ["p_name": deviceName]) as? [[String: Any]] else { throw CocoaError(.coderReadCorrupt) }
        return values.compactMap { value in
            guard let id = value["id"] as? String, let name = value["name"] as? String else { return nil }
            return ConnectedDevice(id: id, name: name, current: value["current"] as? Bool ?? false, seen: value["last_seen"] as? String ?? "")
        }
    }
    func removeDevice(_ id: String) async throws {
        _ = try await request("/rest/v1/rpc/orbit_device_remove", body: ["p_session": id])
    }
    func signOut() async throws {
        guard !busy else { throw NSError(domain: "Orbit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Sync is finishing. Please try again."]) }
        _ = try await request("/auth/v1/logout?scope=local", body: [:])
        realtime.stop(); try saveSession(nil); lastDeviceCheck = .distantPast; lastFullCapture = .distantPast; status = "Saved on this device"
    }
    func deleteAccount(context: ModelContext) async throws {
        guard !busy, session != nil else { throw NSError(domain: "Orbit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Sync is finishing. Please try again."]) }
        busy = true; syncing = true; again = false
        realtime.stop()
        defer { busy = false; syncing = false }
        try await eraseRemotePhotos()
        _ = try await request("/rest/v1/rpc/orbit_delete_account", body: [:])
        let uid = (session?["user"] as? [String: Any])?["id"] as? String
        try saveSession(nil)
        try SyncRecords.erasePlanner(context)
        // The planner is empty again: a later sign-in starts with the full check.
        if let uid { SyncCursor(user: uid).reset() }
        NotePhotos.eraseLocal()
        lastDeviceCheck = .distantPast
        status = "Account and synced data deleted"
        WidgetCenter.shared.reloadAllTimelines()
        try? await refreshReminders(context)
    }
    func run(_ context: ModelContext, uploadOnly: Bool = false) async {
        if busy { if !uploadOnly { againFull = true }; again = true; return }
        let uploadOnly = uploadOnly && !againFull
        againFull = false
        guard session != nil else { return }
        busy = true; syncing = true; again = false
        let started = Date.now
        var uploaded = 0, pulled = 0, listed = 0, applied = 0
        defer {
            busy = false; syncing = false
            if again { let full = againFull; Task { await self.run(context, uploadOnly: !full && self.realtime.listening) } }
        }
        do {
            if let expires = session?["expires_at"] as? Double, expires < Date.now.timeIntervalSince1970 + 60, let token = session?["refresh_token"] as? String {
                guard let renewed = try await request("/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": token], authenticated: false) as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }; try saveSession(renewed)
            }
            guard let user = session?["user"] as? [String: Any], let uid = user["id"] as? String else { throw CocoaError(.coderReadCorrupt) }
            if Date.now.timeIntervalSince(lastDeviceCheck) > 60 { _ = try await devices(); lastDeviceCheck = .now }
            if realtimeAllowed { realtime.start(token: session?["access_token"] as? String ?? "", userID: uid) { [weak self] in
                Task { await self?.run(context) }
            } }
            try SyncRecords.bind(uid, context: context)
            #if os(macOS)
            if Date.now.timeIntervalSince(lastLayoutRead) >= 20,
               let account = try? await request("/auth/v1/user") as? [String: Any] {
                desktopTodayLayout = (account["user_metadata"] as? [String: Any])?["orbit_today_layout"] as? [String: String] ?? [:]
                lastLayoutRead = .now
            }
            #endif
            // Each edit records itself (Mutations.save); the local check that compares every item with the
            // outbox is a safety net. It runs when Orbit opens and then every half hour, reading off the main
            // thread; only the keys it finds are re-read and recorded here.
            var captured = 0
            if Date.now.timeIntervalSince(lastFullCapture) > 1800 {
                let found = try await SyncRecords.candidates(in: context.container)
                captured = try SyncRecords.captureCandidates(context, changed: found.changed, removed: found.removed)
                lastFullCapture = .now
            }
            try context.save(); status = "Syncing…"
            for entry in try context.fetch(FetchDescriptor<SyncEntry>(predicate: #Predicate { $0.conflict != nil })) {
                try receive(try SyncRecords.object(entry.conflict!), context: context)
            }
            let pending = try context.fetch(FetchDescriptor<SyncEntry>(predicate: #Predicate { $0.dirty && $0.conflict == nil && $0.key != "owner" }))
            // Photos go up before the notes that show them: those of notes waiting to upload, or all after the local check.
            try await uploadPhotos(context, uid: uid, keys: captured > 0 || lastFullCapture > started ? nil : Set(pending.map(\.key)))
            for entry in pending where !SyncRecords.staysHere(entry) {
                let mutation = entry.mutation
                var payload = try SyncRecords.object(entry.payload)
                // Deleting a long note still reaches the other devices, without its text.
                if SyncRecords.tooLong(entry.payload) { payload["notes"] = ""; payload["photos"] = [Any]() }
                let body: [String: Any] = ["p_key": entry.key, "p_payload": payload, "p_deleted": entry.tombstone, "p_base": entry.revision, "p_mutation": mutation]
                guard let response = try await request("/rest/v1/rpc/orbit_put", body: body) as? [String: Any], let record = response["record"] as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
                if response["accepted"] as? Bool == true { entry.basePayload = try SyncRecords.json(record["payload"] ?? [:]); entry.revision = record["revision"] as? Int ?? entry.revision; if entry.mutation == mutation { entry.dirty = false; entry.conflict = nil }; try context.save() }
                else { try receive(record, context: context) }
                uploaded += 1
            }
            if uploadOnly {
                if uploaded > 0 { WidgetCenter.shared.reloadAllTimelines() }
                let conflicts = try context.fetchCount(FetchDescriptor<SyncEntry>(predicate: #Predicate { $0.conflict != nil }))
                let (waiting, long) = try waitingEntries(context)
                status = conflicts > 0 ? "Changes need review in Settings" : waiting > 0 ? "Changes waiting to sync" : long ?? "All changes synced"
                if waiting > 0 { again = true }
                return
            }
            // Only records changed since the last pass (see SyncPull); the full key/revision check runs on the
            // first sync, every few hours, and while the server has no change stamps.
            let cursor = SyncCursor(user: uid)
            let transport = RestTransport(base: base, key: key, token: session?["access_token"] as? String ?? "")
            let get: SyncPull.Get = { try await transport.get($0) }
            func fullPull() async throws -> SyncPull.Result {
                var light = FetchDescriptor<SyncEntry>(); light.propertiesToFetch = [\.key, \.revision]
                let known = Dictionary(try context.fetch(light).map { ($0.key, $0.revision) }, uniquingKeysWith: max)
                return try await SyncPull.full(known: known, isCalendar: { Self.isCalendarKey($0) }, get: get)
            }
            var result: SyncPull.Result
            if !SyncPull.needsFull(cursor: cursor.cursor, lastFull: cursor.lastFull), let since = cursor.cursor {
                do { result = try await SyncPull.changes(since: since, get: get) }
                catch where SyncPull.missingStamps(error) { result = try await fullPull() }
            } else { result = try await fullPull() }
            var calendarRowsChanged = false, legacyRecords = false
            for record in result.rows {
                if Self.isCalendarKey(record["key"] as? String ?? "") { calendarRowsChanged = true; continue }
                if try receive(record, context: context) {
                    applied += 1
                    let payload = record["payload"] as? [String: Any]
                    if !(payload?["recurrenceRule"] as? String ?? "").isEmpty || !(payload?["subtasks"] as? [Any] ?? []).isEmpty { legacyRecords = true }
                }
            }
            pulled = result.fetched; listed = result.listed
            cursor.cursor = result.cursor
            if result.full { cursor.lastFull = .now }
            // Calendars: only when a shared calendar record changed, the iPhone's calendars changed, or every few minutes.
            var calendarsChanged = calendarRowsChanged || (result.full && result.calendarRevisions != lastCalendarRevisions)
            #if !os(macOS)
            calendarsChanged = calendarsChanged || CalendarBridge.shared.changeCount != lastCalendarChange
            #endif
            if calendarsChanged || Date.now.timeIntervalSince(lastCalendarShare) > 300 {
                let calendarRecords = try await records(prefix: "calendars/") + records(prefix: "events/")
                #if os(macOS)
                sharedCalendarEvents = NativeCalendarEvent.visible(in: calendarRecords)
                lastCalendarShare = .now
                #else
                CalendarBridge.shared.setShared(SharedCalendars.read(calendarRecords, device: CalendarShare.device))
                try await CalendarShare.sync(calendarRecords) { key, payload, deleted, base in
                    // A refused write means another device changed the record first; the next sync looks again.
                    _ = try await self.request("/rest/v1/rpc/orbit_put", body: ["p_key": key, "p_payload": payload, "p_deleted": deleted, "p_base": base, "p_mutation": UUID().uuidString.lowercased()])
                }
                lastCalendarChange = CalendarBridge.shared.changeCount; lastCalendarShare = .now
                #endif
                if result.full { lastCalendarRevisions = result.calendarRevisions }
            }
            let changed = uploaded > 0 || applied > 0 || captured > 0
            // Records from older devices may still contain repeating tasks or steps. Orbit converts its own at launch,
            // so this looks again only when such a record arrived, or after a full check.
            if legacyRecords || (result.full && changed), try Migrations.run(context) > 0 { again = true }
            // Counts, not every entry: this runs on every pass.
            let conflicts = try context.fetchCount(FetchDescriptor<SyncEntry>(predicate: #Predicate { $0.conflict != nil }))
            let (waiting, long) = try waitingEntries(context)
            status = conflicts > 0 ? "Changes need review in Settings" : waiting > 0 ? "Changes waiting to sync" : long ?? "All changes synced"
            // Widgets and reminders are rebuilt only when something actually changed.
            if changed { WidgetCenter.shared.reloadAllTimelines(); try await refreshReminders(context) }
            if waiting > 0 { again = true }
            logger.info("completed duration_ms=\(Int(Date.now.timeIntervalSince(started) * 1000), privacy: .public) mode=\(result.full ? "full" : "changes", privacy: .public) listed=\(listed, privacy: .public) pulled=\(pulled, privacy: .public) applied=\(applied, privacy: .public) uploaded=\(uploaded, privacy: .public) captured=\(captured, privacy: .public)")
        } catch {
            again = false; status = "Saved locally · " + error.localizedDescription
            let value = error as NSError
            logger.error("failed duration_ms=\(Int(Date.now.timeIntervalSince(started) * 1000), privacy: .public) domain=\(value.domain, privacy: .public) code=\(value.code, privacy: .public)")
        }
    }
    /// Changes still to upload, and what to say about records too long for the server, which stay on this device.
    private func waitingEntries(_ context: ModelContext) throws -> (waiting: Int, long: String?) {
        let dirty = try context.fetch(FetchDescriptor<SyncEntry>(predicate: #Predicate { $0.dirty && $0.conflict == nil && $0.key != "owner" }))
        let long = dirty.filter(SyncRecords.staysHere)
        return (dirty.count - long.count, SyncRecords.longStatus(long))
    }
    nonisolated private static func isCalendarKey(_ key: String) -> Bool {
        key.hasPrefix("calendars/") || key.hasPrefix("events/")
    }
    /// Every record whose key starts with `prefix`, a page at a time.
    private func records(prefix: String) async throws -> [[String: Any]] {
        var result: [[String: Any]] = [], page = 0
        while true {
            var parts = URLComponents()
            parts.queryItems = [URLQueryItem(name: "select", value: "*"), URLQueryItem(name: "key", value: "like." + prefix + "*"),
                                URLQueryItem(name: "order", value: "key"), URLQueryItem(name: "limit", value: "500"), URLQueryItem(name: "offset", value: String(page))]
            guard let query = parts.percentEncodedQuery,
                  let rows = try await request("/rest/v1/orbit_records?" + query) as? [[String: Any]] else { throw CocoaError(.coderReadCorrupt) }
            result += rows
            if rows.count < 500 { break }; page += 500
        }
        return result
    }
    private func photoRequest(_ path: String, bytes: Data? = nil) async throws -> Data {
        guard let token = session?["access_token"] as? String else { throw CocoaError(.fileReadNoPermission) }
        var request = URLRequest(url: URL(string: base + "/storage/v1/object/" + (bytes == nil ? "authenticated/" : "") + NotePhotos.bucket + "/" + path)! )
        request.timeoutInterval = 30
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let bytes {
            request.httpMethod = "POST"; request.httpBody = bytes
            request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            request.setValue("true", forHTTPHeaderField: "x-upsert")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw CocoaError(.fileReadNoPermission) }
        return data
    }
    /// Uploads photos not yet on the server: of the tasks with these outbox `keys`, or of every task (nil).
    private func uploadPhotos(_ context: ModelContext, uid: String, keys: Set<String>?) async throws {
        var descriptor = FetchDescriptor<PlannerTask>()
        if let keys {
            let ids = keys.compactMap { $0.hasPrefix("tasks/") ? UUID(uuidString: String($0.dropFirst(6))) : nil }
            guard !ids.isEmpty else { return }
            descriptor.predicate = #Predicate { ids.contains($0.id) }
        }
        for task in try context.fetch(descriptor) {
            for photo in task.photos {
                let file = try NotePhotos.file(photo.id)
                let marker = file.appendingPathExtension("uploaded")
                guard FileManager.default.fileExists(atPath: file.path), (try? String(contentsOf: marker, encoding: .utf8)) != uid else { continue }
                _ = try await photoRequest(uid + "/" + photo.id + ".jpg", bytes: Data(contentsOf: file))
                try uid.write(to: marker, atomically: true, encoding: .utf8)
            }
        }
    }
    func loadPhoto(_ id: String) async throws -> OrbitNoteImage {
        if let image = NotePhotos.local(id) { return image }
        guard let uid = (session?["user"] as? [String: Any])?["id"] as? String else { throw CocoaError(.fileReadNoPermission) }
        let data = try await photoRequest(uid + "/" + id + ".jpg")
        try NotePhotos.cache(data, id: id)
        try uid.write(to: NotePhotos.file(id).appendingPathExtension("uploaded"), atomically: true, encoding: .utf8)
        guard let image = NotePhotos.local(id) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
    private func eraseRemotePhotos() async throws {
        guard let uid = (session?["user"] as? [String: Any])?["id"] as? String else { throw CocoaError(.fileReadNoPermission) }
        var previous: [String] = []
        while true {
            guard let files = try await request("/storage/v1/object/list/" + NotePhotos.bucket, body: ["prefix": uid, "limit": 1000]) as? [[String: Any]] else { throw CocoaError(.coderReadCorrupt) }
            if files.isEmpty { break }
            let paths = files.compactMap { $0["name"] as? String }.map { uid + "/" + $0 }
            // The same files again means the last delete removed nothing: stop rather than loop forever.
            guard paths != previous else { throw NSError(domain: "Orbit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Couldn’t remove your note photos. Try again in a moment."]) }
            previous = paths
            _ = try await request("/storage/v1/object/" + NotePhotos.bucket, body: ["prefixes": paths], method: "DELETE")
        }
    }
    /// Applies one server record; true when it changed anything on this device.
    @discardableResult private func receive(_ record: [String: Any], context: ModelContext) throws -> Bool {
        guard let key = record["key"] as? String, let revision = record["revision"] as? Int, let payload = record["payload"] as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
        // Reads only this record's entry: a sync looks at every record, so reading them all here made
        // each sync take time proportional to the square of the planner's size.
        let old = try SyncRecords.entries([key], context: context)[key]
        // Most records are already up to date: nothing to do (both branches below need a newer revision).
        if let old, revision <= old.revision { return false }
        let value = try SyncRecords.json(payload), deleted = record["deleted"] as? Bool ?? false
        if let old, old.dirty {
            if revision > old.revision {
                let local = try SyncRecords.object(old.payload)
                let base = try old.basePayload.map { try SyncRecords.object($0) }
                if old.tombstone == deleted, let merged = SyncMerge.merge(local: local, remote: payload, base: base) {
                    let mergedJSON = try SyncRecords.json(merged)
                    try SyncRecords.apply(["key": key, "payload": merged, "deleted": deleted], context: context)
                    old.payload = try SyncRecords.snapshot(key: key, context: context) ?? mergedJSON
                    old.revision = revision; old.basePayload = value; old.conflict = nil
                    old.dirty = mergedJSON != value
                    if old.dirty { old.mutation = UUID().uuidString.lowercased(); again = true }
                } else { old.conflict = try SyncRecords.json(record) }
                try context.save()
                return true
            }
            return false
        }
        if let old, old.revision >= revision { return false }
        do {
            try SyncRecords.apply(record, context: context)
            let entry = old ?? SyncEntry(key: key, payload: value); if old == nil { context.insert(entry) }
            // Use the local canonical representation to avoid spurious re-uploads.
            entry.payload = try SyncRecords.snapshot(key: key, context: context) ?? value; entry.tombstone = deleted; entry.basePayload = value; entry.revision = revision; entry.dirty = false; entry.conflict = nil; entry.mutation = record["mutation"] as? String ?? UUID().uuidString.lowercased(); try context.save()
            return true
        } catch { context.rollback(); throw error }
    }
    func resolve(_ entry: SyncEntry, local: Bool, context: ModelContext) async throws {
        guard !busy, let conflict = entry.conflict else { return }
        let record = try SyncRecords.object(conflict)
        if local { entry.revision = record["revision"] as? Int ?? entry.revision; entry.basePayload = try SyncRecords.json(record["payload"] ?? [:]); entry.conflict = nil; entry.mutation = UUID().uuidString.lowercased(); try context.save() }
        else { entry.dirty = false; entry.revision = 0; try receive(record, context: context) }
        await run(context)
    }
}
