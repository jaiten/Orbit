import EventKit
import SwiftUI
import SwiftData

/// A calendar another device shares through sync (a Google or Outlook calendar connected in Orbit on a computer,
/// or another iPhone's calendars). Read-only here: it is edited where it is connected.
struct SharedCalendar: Codable, Equatable, Identifiable {
    let id: String
    let device: String
    let title: String
    let account: String
    let color: String
}

/// One event (occurrence) from a shared calendar.
struct SharedCalendarEvent: Codable, Equatable, Identifiable {
    let id: String
    let calendarID: String
    let calendarTitle: String
    let color: String
    let title: String
    let start: Date
    /// For an all-day event, the start of the day after its last day.
    let end: Date
    let allDay: Bool
    let location: String
    func overlaps(_ from: Date, _ to: Date) -> Bool { start < to && max(end, start.addingTimeInterval(1)) > from }
}

enum SharedCalendars {
    struct Snapshot: Codable, Equatable {
        var calendars: [SharedCalendar] = []
        var events: [SharedCalendarEvent] = []
        static let empty = Snapshot()
    }

    /// The shown, live calendars and their events that other devices share in `records` (sync rows with key,
    /// payload and deleted). This device's own records are left out, and when two devices share a calendar with
    /// the same title (case aside) only the one with the lower device id is used, as on Windows.
    static func read(_ records: [[String: Any]], device: String) -> Snapshot {
        var calendars: [String: SharedCalendar] = [:]
        var events: [[String: Any]] = []
        for record in records where record["deleted"] as? Bool != true {
            guard let key = record["key"] as? String, let payload = record["payload"] as? [String: Any],
                  let owner = payload["device"] as? String, owner != device else { continue }
            if key.hasPrefix("events/") { events.append(payload); continue }
            guard key.hasPrefix("calendars/"), payload["shown"] as? Bool != false,
                  let id = payload["id"] as? String, let title = payload["title"] as? String else { continue }
            calendars[id] = SharedCalendar(id: id, device: owner, title: title, account: payload["account"] as? String ?? "", color: payload["color"] as? String ?? "#8e8e93")
        }
        var byTitle: [String: SharedCalendar] = [:]
        for calendar in calendars.values.sorted(by: { ($0.device, $0.id) < ($1.device, $1.id) }) where byTitle[calendar.title.lowercased()] == nil {
            byTitle[calendar.title.lowercased()] = calendar
        }
        let kept = Dictionary(uniqueKeysWithValues: byTitle.values.map { ($0.id, $0) })
        let list = events.compactMap { payload -> SharedCalendarEvent? in
            guard let id = payload["id"] as? String, let calendarID = payload["calendarID"] as? String, let calendar = kept[calendarID],
                  (payload["device"] as? String) == calendar.device else { return nil }
            let allDay = payload["allDay"] as? Bool == true
            let start: Date?, end: Date?
            if allDay {
                start = (payload["startDay"] as? String).flatMap(day)
                end = (payload["endDay"] as? String).flatMap(day) ?? start.flatMap { Calendar.current.date(byAdding: .day, value: 1, to: $0) }
            } else {
                start = (payload["start"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
                end = (payload["end"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } ?? start
            }
            guard let start, let end else { return nil }
            let title = (payload["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Event"
            return SharedCalendarEvent(id: id, calendarID: calendarID, calendarTitle: calendar.title, color: calendar.color, title: title,
                                       start: start, end: max(end, start), allDay: allDay, location: payload["location"] as? String ?? "")
        }
        return Snapshot(calendars: byTitle.values.sorted { $0.title.lowercased() < $1.title.lowercased() },
                        events: list.sorted { ($0.start, $0.title) < ($1.start, $1.title) })
    }

    /// Leaves out calendars this device also reads itself (same title, case aside): its own copy is shown instead.
    static func withoutLocal(_ snapshot: Snapshot, localTitles: Set<String>) -> Snapshot {
        let local = Set(localTitles.map { $0.lowercased() })
        guard !local.isEmpty else { return snapshot }
        let calendars = snapshot.calendars.filter { !local.contains($0.title.lowercased()) }
        let ids = Set(calendars.map(\.id))
        return Snapshot(calendars: calendars, events: snapshot.events.filter { ids.contains($0.calendarID) })
    }

    /// A day key ("2026-12-03") as the start of that day here.
    static func day(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func color(_ hex: String) -> Color {
        let value = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard value.count == 6, let number = UInt32(value, radix: 16) else { return .gray }
        return Color(red: Double((number >> 16) & 0xff) / 255, green: Double((number >> 8) & 0xff) / 255, blue: Double(number & 0xff) / 255)
    }
}

/// An event on a day: from a calendar on this iPhone, or from one another device shares.
enum DayEvent: Identifiable {
    case local(EKEvent)
    case shared(SharedCalendarEvent)
    var id: String {
        switch self {
        case .local(let event): "local|" + event.calendarItemIdentifier + "|" + String(event.startDate.timeIntervalSince1970)
        case .shared(let event): "shared|" + event.id
        }
    }
    var start: Date { switch self { case .local(let event): event.startDate; case .shared(let event): event.start } }
    var end: Date { switch self { case .local(let event): event.endDate ?? event.startDate; case .shared(let event): event.end } }
    var allDay: Bool { switch self { case .local(let event): event.isAllDay; case .shared(let event): event.allDay } }

    /// This iPhone's events and the shared ones, in time order.
    static func merged(_ local: [EKEvent], _ shared: [SharedCalendarEvent]) -> [DayEvent] {
        (local.map(DayEvent.local) + shared.map(DayEvent.shared)).sorted { $0.start < $1.start }
    }
}

extension CalendarBridge {
    /// Shared calendars and events, without those this iPhone also reads itself.
    var sharedVisible: SharedCalendars.Snapshot {
        SharedCalendars.withoutLocal(shared, localTitles: connected ? Set(store.calendars(for: .event).map(\.title)) : [])
    }
    func sharedEvents(from start: Date, to end: Date) -> [SharedCalendarEvent] {
        sharedVisible.events.filter { $0.overlaps(start, end) }
    }
    func sharedEvents(on day: Date) -> [SharedCalendarEvent] {
        let start = Calendar.current.startOfDay(for: day)
        return sharedEvents(from: start, to: Calendar.current.date(byAdding: .day, value: 1, to: start)!)
    }
    /// Every event on a day, this iPhone's and shared ones.
    func dayEvents(on day: Date) -> [DayEvent] { DayEvent.merged(events(on: day), sharedEvents(on: day)) }
}

/// A row for either kind of event.
struct DayEventRow: View {
    let event: DayEvent
    var body: some View {
        switch event {
        case .local(let event): CalendarEventRow(event: event)
        case .shared(let event): SharedEventRow(event: event)
        }
    }
}

/// An event from a calendar another device shares. Read-only: touch and hold to copy it or add it as a task.
struct SharedEventRow: View {
    let event: SharedCalendarEvent
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(\.groupedRows) private var grouped
    @State private var message: String?
    var body: some View {
        row
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: place.map { EventPlace.isLink($0) ? "Join Meeting" : "Open in Maps" } ?? "Copy Text") {
                if let place { open(place) } else { UIPasteboard.general.string = copyText }
            }
            .contextMenu {
                if let place {
                    Button(EventPlace.isLink(place) ? "Join Meeting" : "Open in Maps", systemImage: EventPlace.isLink(place) ? "video" : "map") { open(place) }
                    Button("Copy Address", systemImage: "mappin.and.ellipse") { UIPasteboard.general.string = event.location }
                }
                Button("Copy text", systemImage: "doc.on.doc") { UIPasteboard.general.string = copyText }
                Button("Add as a task", systemImage: "checklist") { addTask() }
            }
            .accessibilityHint("From a calendar on another device. Touch and hold for more.")
            .alert("Calendar", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
    }
    private var place: String? {
        let value = event.location.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
    private func open(_ place: String) { if let url = EventPlace.url(place) { openURL(url) } }
    private var copyText: String {
        let when = event.allDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened) + "–" + event.end.formatted(date: .omitted, time: .shortened)
        return [event.title, when, event.location].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    private func addTask() {
        let task = PlannerTask(title: event.title, dueDate: event.allDay ? Calendar.current.startOfDay(for: event.start) : event.start, hasTime: !event.allDay)
        if !event.allDay { task.durationMinutes = min(1440, max(5, Int(event.end.timeIntervalSince(event.start) / 60))) }
        context.insert(task)
        do { try Mutations.save(context) } catch { message = error.localizedDescription }
    }
    private var row: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(SharedCalendars.color(event.color)).frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title).font(.subheadline.weight(.medium))
                Text(event.calendarTitle).font(.caption).foregroundStyle(.secondary)
                if let place {
                    Button { open(place) } label: {
                        Label(EventPlace.oneLine(place), systemImage: EventPlace.isLink(place) ? "video" : "mappin.and.ellipse")
                            .font(.caption).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if typeSize.isAccessibilitySize { timeLabel }
            }
            if !typeSize.isAccessibilitySize { Spacer(); timeLabel }
        }.padding(.horizontal, grouped ? 14 : 12).padding(.vertical, grouped ? 10 : 12).frame(minHeight: grouped ? 50 : 60)
            .background(grouped ? Color.clear : DayTheme.surface, in: RoundedRectangle(cornerRadius: grouped ? 0 : DayTheme.rowRadius, style: .continuous))
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: DayTheme.rowRadius, style: .continuous))
    }
    private var timeLabel: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(event.allDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
            if !event.allDay { Text(event.end.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary) }
        }.font(.caption).monospacedDigit()
    }
}
