import CryptoKit
import EventKit
import Foundation

/// Shares every calendar Orbit reads on this iPhone (iCloud, On My iPhone, and Google, Outlook or other accounts
/// added to the iPhone) with Orbit's other devices through sync, so a calendar is connected once, and applies
/// changes made there. Each calendar is a `calendars/<id>` record and each event occurrence in a window
/// around today an `events/<id>` record. Windows can't reach the calendar itself, so it asks for an edit
/// or a delete by adding a `request` to an event record; this device makes the change in the calendar,
/// then writes the event back without the request. Records are written only by the device that shares
/// them, so a second iPhone or iPad never removes another device's calendars.
@MainActor enum CalendarShare {
    static let daysBack = 14, daysAhead = 120
    typealias Put = (_ key: String, _ payload: [String: Any], _ deleted: Bool, _ base: Int) async throws -> Void
    private struct Record { let payload: [String: Any]; let revision: Int; let deleted: Bool }

    /// iCloud or On My iPhone. Other calendars are shared too, marked `apple: false`, so a desktop that also
    /// connects that Google or Outlook account itself shows its own copy instead of both.
    static func isApple(_ calendar: EKCalendar) -> Bool {
        guard let source = calendar.source else { return false }
        return source.sourceType == .local || (source.sourceType == .calDAV && source.title == "iCloud")
    }
    /// Whether another device is already the source of a Google, Outlook or other calendar called `title`
    /// (the first device to share a calendar stays its source; two that shared it at once settle on the lower
    /// device id). Same rule as Windows (calendar-share.cjs). `others` are other devices' non-Apple calendars.
    static func sharedElsewhere(_ title: String, alreadyMine: Bool, device: String, others: [(device: String, title: String)]) -> Bool {
        others.contains { $0.title.lowercased() == title.lowercased() && (!alreadyMine || $0.device < device) }
    }
    nonisolated static func owns(_ key: String) -> Bool { key.hasPrefix("calendars/") || key.hasPrefix("events/") }

    /// This installation's id, so records shared by other devices are left alone.
    static var device: String {
        if let value = UserDefaults.standard.string(forKey: "calendarShareDevice") { return value }
        let value = UUID().uuidString.lowercased(); UserDefaults.standard.set(value, forKey: "calendarShareDevice"); return value
    }
    /// Sharing is on while calendars are connected, unless it was turned off in Settings.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "calendarShareEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "calendarShareEnabled") }
    }

    static func hash(_ text: String) -> String { String(SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32)) }
    static func calendarID(_ calendar: EKCalendar) -> String { hash("calendar|" + calendar.calendarIdentifier) }
    static func occurrence(_ event: EKEvent) -> Date {
        let occurrence: Date? = event.occurrenceDate, start: Date? = event.startDate
        return occurrence ?? start ?? .distantPast
    }
    static func eventID(_ event: EKEvent) -> String {
        hash("event|" + (event.eventIdentifier ?? event.calendarItemIdentifier) + "|" + String(Int64(occurrence(event).timeIntervalSince1970 * 1000)))
    }
    static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
    static func dayKey(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    static func day(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
    static func hex(_ color: CGColor?) -> String {
        guard let color, let rgb = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, rgb.count >= 3 else { return "#8e8e93" }
        return String(format: "#%02x%02x%02x", Int(max(0, min(1, rgb[0])) * 255), Int(max(0, min(1, rgb[1])) * 255), Int(max(0, min(1, rgb[2])) * 255))
    }

    /// `window` is the days whose events are shared (first day, day after the last), so another device can tell
    /// that a day inside it really has no matching event (Someday "no matching event" rules).
    static func payload(_ calendar: EKCalendar, shown: Bool, window: (from: String, through: String)? = nil) -> [String: Any] {
        var value: [String: Any] = ["id": calendarID(calendar), "device": device, "title": calendar.title, "account": calendar.source?.title ?? "", "color": hex(calendar.cgColor), "writable": calendar.allowsContentModifications, "shown": shown, "apple": isApple(calendar)]
        if let window { value["eventsFrom"] = window.from; value["eventsThrough"] = window.through }
        return value
    }
    static func payload(_ event: EKEvent) -> [String: Any] {
        var value: [String: Any] = ["id": eventID(event), "device": device, "ref": event.eventIdentifier ?? event.calendarItemIdentifier, "occurrence": ms(occurrence(event)), "calendarID": calendarID(event.calendar), "title": event.title ?? "Event", "allDay": event.isAllDay, "recurring": event.hasRecurrenceRules]
        let startDate: Date = event.startDate, endDate: Date = event.endDate ?? event.startDate
        value["location"] = event.location ?? ""
        if event.isAllDay {
            // EventKit ends an all-day event at the end of its last day; Orbit stores the day after.
            let last: Date = max(startDate, endDate.addingTimeInterval(-1))
            value["startDay"] = dayKey(startDate)
            value["endDay"] = dayKey(Calendar.current.date(byAdding: .day, value: 1, to: last) ?? last)
        } else {
            value["start"] = ms(startDate); value["end"] = ms(max(endDate, startDate))
        }
        return value
    }

    /// Runs after each sync's download with the calendar records it received.
    static func sync(_ records: [[String: Any]], put: Put) async throws {
        let bridge = CalendarBridge.shared
        var server: [String: Record] = [:]
        for record in records {
            guard let key = record["key"] as? String, owns(key), let payload = record["payload"] as? [String: Any] else { continue }
            server[key] = Record(payload: payload, revision: record["revision"] as? Int ?? 0, deleted: record["deleted"] as? Bool ?? false)
        }
        let mine = server.filter { !$0.value.deleted && ($0.value.payload["device"] as? String) == device }
        guard bridge.connected, enabled else {
            // Disconnected or sharing turned off: take this device's calendars off the other devices.
            for (key, record) in mine { try await put(key, record.payload, true, record.revision) }
            return
        }
        // Changes asked for on another device.
        var changed = false
        for (key, record) in mine where key.hasPrefix("events/") {
            if let request = record.payload["request"] as? [String: Any] { try apply(request, to: record.payload, store: bridge.store); changed = true }
        }
        if changed { bridge.reload() }
        // Calendars, keeping a show/hide choice made on another device.
        var desired: [String: [String: Any]] = [:]
        let start = Calendar.current.date(byAdding: .day, value: -daysBack, to: Calendar.current.startOfDay(for: .now))!
        let end = Calendar.current.date(byAdding: .day, value: daysAhead, to: start)!
        var synced = UserDefaults.standard.dictionary(forKey: "calendarShownSynced") as? [String: Bool] ?? [:]
        let others = server.filter { $0.key.hasPrefix("calendars/") }.values.compactMap { record -> (device: String, title: String)? in
            guard !record.deleted, record.payload["apple"] as? Bool == false, let owner = record.payload["device"] as? String, owner != device,
                  let title = record.payload["title"] as? String, record.payload["calendarID"] == nil else { return nil }
            return (owner, title)
        }
        var skipped: Set<String> = []
        for calendar in bridge.store.calendars(for: .event) {
            let id = calendarID(calendar), local = bridge.isShown(calendar), last = synced[id]
            if !isApple(calendar), sharedElsewhere(calendar.title, alreadyMine: mine["calendars/" + id] != nil, device: device, others: others) {
                skipped.insert(calendar.calendarIdentifier); continue
            }
            var shown = local
            if let remote = server["calendars/" + id], !remote.deleted, let value = remote.payload["shown"] as? Bool, let last, local == last, value != last {
                shown = value; bridge.setShown(calendar, value)
            }
            synced[id] = shown
            desired["calendars/" + id] = payload(calendar, shown: shown, window: shown ? (dayKey(start), dayKey(end)) : nil)
        }
        UserDefaults.standard.set(synced, forKey: "calendarShownSynced")
        // Events in the shared window, from the calendars that are shown.
        for event in bridge.events(from: start, to: end) where !skipped.contains(event.calendar.calendarIdentifier) { desired["events/" + eventID(event)] = payload(event) }
        for (key, value) in desired {
            if let current = server[key], !current.deleted, NSDictionary(dictionary: current.payload).isEqual(to: value) { continue }
            if let current = server[key], !current.deleted, (current.payload["device"] as? String) != device { continue }
            try await put(key, value, false, server[key]?.revision ?? 0)
        }
        for (key, record) in mine where desired[key] == nil { try await put(key, record.payload, true, record.revision) }
    }

    /// Mutates the EventKit draft before committing, preserving absent optional fields.
    static func edit(_ request: [String: Any], event: EKEvent) {
        if let location = request["location"] as? String { event.location = location }
        if let title = (request["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { event.title = title }
        if request["allDay"] as? Bool == true, let first = (request["startDay"] as? String).flatMap(day) {
            let after = (request["endDay"] as? String).flatMap(day) ?? Calendar.current.date(byAdding: .day, value: 1, to: first)!
            event.isAllDay = true; event.startDate = first
            event.endDate = max(first, Calendar.current.date(byAdding: .day, value: -1, to: after) ?? first)
        } else if let start = (request["start"] as? NSNumber)?.doubleValue, let end = (request["end"] as? NSNumber)?.doubleValue {
            event.isAllDay = false
            event.startDate = Date(timeIntervalSince1970: start / 1000)
            event.endDate = Date(timeIntervalSince1970: max(end, start + 5 * 60000) / 1000)
        }
    }

    /// Failed writes must leave the request pending, rather than publishing the old event as success.
    static func apply(_ request: [String: Any], to payload: [String: Any], store: EKEventStore) throws {
        guard let ref = payload["ref"] as? String, let stamp = (payload["occurrence"] as? NSNumber)?.doubleValue else {
            throw NSError(domain: "Orbit.Calendar", code: 1, userInfo: [NSLocalizedDescriptionKey: "The calendar change is missing its event reference."])
        }
        let date = Date(timeIntervalSince1970: stamp / 1000)
        let nearby = store.events(matching: store.predicateForEvents(withStart: date.addingTimeInterval(-2 * 86400), end: date.addingTimeInterval(2 * 86400), calendars: nil))
        guard let event = nearby.first(where: { $0.eventIdentifier == ref && abs(occurrence($0).timeIntervalSince(date)) < 1 }), event.calendar.allowsContentModifications else {
            throw NSError(domain: "Orbit.Calendar", code: 2, userInfo: [NSLocalizedDescriptionKey: "The calendar event could not be changed. Check that it still exists in a writable calendar."])
        }
        switch request["kind"] as? String {
        case "delete":
            try store.remove(event, span: .thisEvent, commit: true)
        case "edit":
            edit(request, event: event)
            try store.save(event, span: .thisEvent, commit: true)
        default: break
        }
    }
}
