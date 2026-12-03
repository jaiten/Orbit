import XCTest
import EventKit
@testable import Orbit

final class SharedCalendarsTests: XCTestCase {
    private func calendar(_ id: String, device: String, title: String, shown: Bool = true, deleted: Bool = false) -> [String: Any] {
        ["key": "calendars/" + id, "deleted": deleted, "revision": 1,
         "payload": ["id": id, "device": device, "title": title, "account": "me@example.com", "color": "#4285f4", "writable": false, "shown": shown, "apple": false, "provider": "google"]]
    }
    private func event(_ id: String, calendar: String, device: String, payload extra: [String: Any], deleted: Bool = false) -> [String: Any] {
        var payload: [String: Any] = ["id": id, "device": device, "calendarID": calendar, "title": "Event " + id, "recurring": false, "location": ""]
        payload.merge(extra) { _, new in new }
        return ["key": "events/" + id, "deleted": deleted, "revision": 1, "payload": payload]
    }

    func testRecordsBecomeTimedAndAllDayEvents() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let records = [
            calendar("work", device: "desk", title: "Work"),
            event("a", calendar: "work", device: "desk", payload: ["allDay": false, "start": Int64(start.timeIntervalSince1970 * 1000), "end": Int64(start.addingTimeInterval(3600).timeIntervalSince1970 * 1000), "location": "Room 4"]),
            event("b", calendar: "work", device: "desk", payload: ["allDay": true, "startDay": "2026-12-03", "endDay": "2026-12-05", "title": "Offsite"]),
        ]
        let snapshot = SharedCalendars.read(records, device: "phone")
        XCTAssertEqual(snapshot.calendars.map(\.title), ["Work"])
        XCTAssertEqual(snapshot.events.count, 2)
        let timed = try XCTUnwrap(snapshot.events.first { $0.id == "a" })
        XCTAssertFalse(timed.allDay)
        XCTAssertEqual(timed.start, start)
        XCTAssertEqual(timed.end, start.addingTimeInterval(3600))
        XCTAssertEqual(timed.calendarTitle, "Work")
        XCTAssertEqual(timed.location, "Room 4")
        let allDay = try XCTUnwrap(snapshot.events.first { $0.id == "b" })
        XCTAssertTrue(allDay.allDay)
        XCTAssertEqual(allDay.title, "Offsite")
        let first = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3))!
        XCTAssertEqual(allDay.start, first)
        XCTAssertEqual(allDay.end, Calendar.current.date(byAdding: .day, value: 2, to: first))
        // Shows on both of its days and not the day after.
        XCTAssertTrue(allDay.overlaps(first, Calendar.current.date(byAdding: .day, value: 1, to: first)!))
        XCTAssertTrue(allDay.overlaps(Calendar.current.date(byAdding: .day, value: 1, to: first)!, Calendar.current.date(byAdding: .day, value: 2, to: first)!))
        XCTAssertFalse(allDay.overlaps(Calendar.current.date(byAdding: .day, value: 2, to: first)!, Calendar.current.date(byAdding: .day, value: 3, to: first)!))
    }

    func testOwnHiddenAndDeletedCalendarsAreLeftOut() {
        let day: [String: Any] = ["allDay": true, "startDay": "2026-12-03", "endDay": "2026-12-04"]
        let records = [
            calendar("mine", device: "phone", title: "Home"),
            event("1", calendar: "mine", device: "phone", payload: day),
            calendar("hidden", device: "desk", title: "Hidden", shown: false),
            event("2", calendar: "hidden", device: "desk", payload: day),
            calendar("gone", device: "desk", title: "Gone", deleted: true),
            event("3", calendar: "gone", device: "desk", payload: day),
            calendar("work", device: "desk", title: "Work"),
            event("4", calendar: "work", device: "desk", payload: day, deleted: true),
            event("5", calendar: "work", device: "desk", payload: day),
        ]
        let snapshot = SharedCalendars.read(records, device: "phone")
        XCTAssertEqual(snapshot.calendars.map(\.id), ["work"])
        XCTAssertEqual(snapshot.events.map(\.id), ["5"])
    }

    func testSameTitleFromTwoDevicesShowsOnce() {
        let day: [String: Any] = ["allDay": true, "startDay": "2026-12-03", "endDay": "2026-12-04"]
        let records = [
            calendar("b-work", device: "b", title: "Work"),
            event("1", calendar: "b-work", device: "b", payload: day),
            calendar("a-work", device: "a", title: "work"),
            event("2", calendar: "a-work", device: "a", payload: day),
        ]
        let snapshot = SharedCalendars.read(records, device: "phone")
        XCTAssertEqual(snapshot.calendars.map(\.id), ["a-work"])
        XCTAssertEqual(snapshot.events.map(\.id), ["2"])
    }

    func testCalendarReadHereShowsOnlyItsOwnCopy() {
        let day: [String: Any] = ["allDay": true, "startDay": "2026-12-03", "endDay": "2026-12-04"]
        let snapshot = SharedCalendars.read([
            calendar("work", device: "desk", title: "Work"),
            event("1", calendar: "work", device: "desk", payload: day),
            calendar("team", device: "desk", title: "Team"),
            event("2", calendar: "team", device: "desk", payload: day),
        ], device: "phone")
        let visible = SharedCalendars.withoutLocal(snapshot, localTitles: ["WORK", "Home"])
        XCTAssertEqual(visible.calendars.map(\.title), ["Team"])
        XCTAssertEqual(visible.events.map(\.id), ["2"])
        XCTAssertEqual(SharedCalendars.withoutLocal(snapshot, localTitles: []), snapshot)
    }

    func testSameEventFromTwoDevicesUnderTwoNamesShowsOnce() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let timed: [String: Any] = ["allDay": false, "title": "Dentist", "start": Int64(start.timeIntervalSince1970 * 1000), "end": Int64(start.addingTimeInterval(3600).timeIntervalSince1970 * 1000)]
        let snapshot = SharedCalendars.read([
            // The iPhone names Google's primary calendar as it shows it; a computer names it by its email.
            calendar("phone-google", device: "b-phone", title: "Jaiten K"),
            event("1", calendar: "phone-google", device: "b-phone", payload: timed),
            calendar("desk-google", device: "a-desk", title: "me@example.com"),
            event("2", calendar: "desk-google", device: "a-desk", payload: timed.merging(["title": " dentist"]) { _, new in new }),
            event("3", calendar: "desk-google", device: "a-desk", payload: timed.merging(["title": "Checkup"]) { _, new in new }),
        ], device: "phone")
        // @rules read every copy; Calendar and Today show the lower device's.
        XCTAssertEqual(snapshot.events.map(\.id).sorted(), ["1", "2", "3"])
        XCTAssertEqual(SharedCalendars.unique(snapshot.events).map(\.id).sorted(), ["2", "3"])
    }

    @MainActor func testSharedEventAlsoOnThisIPhoneShowsOnce() throws {
        let store = EKEventStore()
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3))!
        let start = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: day)!
        let local = EKEvent(eventStore: store)
        local.title = "Dentist"; local.startDate = start; local.endDate = start.addingTimeInterval(3600)
        let localAllDay = EKEvent(eventStore: store)
        localAllDay.title = "Kidz @ James'"; localAllDay.isAllDay = true; localAllDay.startDate = day
        localAllDay.endDate = Calendar.current.date(byAdding: .second, value: 86399, to: day)
        let snapshot = SharedCalendars.read([
            calendar("desk", device: "desk", title: "me@example.com"),
            event("timed", calendar: "desk", device: "desk", payload: ["allDay": false, "title": "dentist", "start": Int64(start.timeIntervalSince1970 * 1000), "end": Int64(start.addingTimeInterval(3600).timeIntervalSince1970 * 1000)]),
            event("allday", calendar: "desk", device: "desk", payload: ["allDay": true, "title": "Kidz @ James'", "startDay": "2026-12-03", "endDay": "2026-12-04"]),
            event("other", calendar: "desk", device: "desk", payload: ["allDay": true, "title": "Kidz @ James'", "startDay": "2026-12-04", "endDay": "2026-12-05"]),
        ], device: "phone")
        XCTAssertEqual(SharedCalendars.withoutDuplicates(snapshot.events, of: [local, localAllDay]).map(\.id), ["other"])
    }

    func testEventsEndWhenTheyAreOver() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let timed = DayEvent.shared(SharedCalendarEvent(id: "a", calendarID: "c", calendarTitle: "Work", color: "#000000", title: "Standup", start: start, end: start.addingTimeInterval(900), allDay: false, location: ""))
        XCTAssertFalse(timed.ended(at: start.addingTimeInterval(899)))
        XCTAssertTrue(timed.ended(at: start.addingTimeInterval(900)))
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3))!
        let allDay = DayEvent.shared(SharedCalendarEvent(id: "b", calendarID: "c", calendarTitle: "Work", color: "#000000", title: "Offsite", start: day, end: Calendar.current.date(byAdding: .day, value: 1, to: day)!, allDay: true, location: ""))
        XCTAssertFalse(allDay.ended(at: day.addingTimeInterval(23 * 3600)))
        XCTAssertTrue(allDay.ended(at: Calendar.current.date(byAdding: .day, value: 1, to: day)!.addingTimeInterval(60)))
    }
}
