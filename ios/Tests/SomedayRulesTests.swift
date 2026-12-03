import XCTest
@testable import Orbit

final class SomedayRulesTests: XCTestCase {
    func testCalendarAbsenceNeedsAvailableCalendarData() {
        let office = SomedayRules.Rule(tag: "office", trigger: .event, calendar: "Work", title: "Office day")
        let home = SomedayRules.Rule(tag: "home", trigger: .noEvent, calendar: office.calendar, title: office.title)
        XCTAssertTrue(office.matches("2026-11-18", eventTitles: ["Team office day"]))
        XCTAssertFalse(home.matches("2026-11-18", eventTitles: [office.title]))
        XCTAssertTrue(home.matches("2026-11-18", eventTitles: []))
        XCTAssertFalse(home.matches("2026-11-18", eventTitles: nil))
    }

    func testAnyCalendarLooksInEveryShownCalendar() {
        let gym = SomedayRules.Rule(tag: "gym", trigger: .event, calendar: SomedayRules.anyCalendar, title: "Gym")
        let work = SomedayRules.Rule(tag: "office", trigger: .event, calendar: "Work", title: "Office")
        let events = [(calendar: "Home", title: "Gym session"), (calendar: "Home", title: "Office cleanup")]
        let active = SomedayRules.activeTags(on: "2026-11-30", rules: [gym, work], calendars: { ["Home", "Work"] }, events: { events })
        XCTAssertEqual(active, ["gym"])
        XCTAssertEqual(gym.matchingEvents(events).map(\.title), ["Gym session"])
        XCTAssertTrue(work.matchingEvents(events).isEmpty)
        XCTAssertTrue(SomedayRules.activeTags(on: "2026-11-30", rules: [gym], calendars: { [] }, events: { events }).isEmpty)
    }

    func testCalendarDayRecurrenceAndRanges() {
        let weekly = SomedayRules.Rule(tag: "school", trigger: .weeks, start: "2026-03-01", interval: 2)
        XCTAssertTrue(weekly.matches("2026-03-15", eventTitles: nil))
        XCTAssertFalse(weekly.matches("2026-03-08", eventTitles: nil))
        let monthly = SomedayRules.Rule(tag: "school", trigger: .months, start: "2026-01-31", interval: 2)
        XCTAssertFalse(monthly.matches("2026-02-28", eventTitles: nil))
        XCTAssertTrue(monthly.matches("2026-03-31", eventTitles: nil))
        // The whole week of an on-week, the whole month of an on-month.
        XCTAssertTrue(weekly.matches("2026-03-18", eventTitles: nil))
        XCTAssertTrue(weekly.matches("2026-03-07", eventTitles: nil))
        XCTAssertFalse(weekly.matches("2026-03-10", eventTitles: nil))
        XCTAssertTrue(monthly.matches("2026-03-02", eventTitles: nil))
        XCTAssertFalse(monthly.matches("2026-01-30", eventTitles: nil))
        let range = SomedayRules.Rule(tag: "school", trigger: .dates, start: "2026-03-01", end: "2026-03-08")
        XCTAssertTrue(range.matches("2026-03-08", eventTitles: nil))
        XCTAssertFalse(range.matches("2026-03-09", eventTitles: nil))
    }

    func testTaggedCaptureStaysInSomeday() {
        XCTAssertEqual(SomedayRules.tags(in: "Email me@home, then pack @OFFICE."), ["office"])
        let office = SomedayRules.Rule(tag: "office", trigger: .event, calendar: "Work", title: "Office day")
        let result = QuickAdd.parse("Pack laptop @office", visibilityRules: [office])
        XCTAssertTrue(result.someday)
        XCTAssertNil(result.date)
        XCTAssertEqual(result.title, "Pack laptop @office")
    }

    /// Whichever device shares a Google or Outlook calendar first stays its source.
    @MainActor func testTheFirstDeviceToShareACalendarStaysItsSource() {
        let others = [(device: "b-desktop", title: "Jaiten K")]
        XCTAssertTrue(CalendarShare.sharedElsewhere("jaiten k", alreadyMine: false, device: "c-iphone", others: others))
        XCTAssertFalse(CalendarShare.sharedElsewhere("Work", alreadyMine: false, device: "c-iphone", others: others))
        XCTAssertFalse(CalendarShare.sharedElsewhere("Jaiten K", alreadyMine: true, device: "a-iphone", others: others), "shared first here")
        XCTAssertTrue(CalendarShare.sharedElsewhere("Jaiten K", alreadyMine: true, device: "c-iphone", others: others), "both at once: lower id wins")
    }

    func testTagRangesTitlePartsAndRuleChip() {
        XCTAssertEqual(SomedayRules.tagRanges(in: "Print @Office slides, mail me@home").map(\.tag), ["office"])
        let parts = SomedayRules.titleParts("Print @Office slides @home", ruled: ["office"])
        XCTAssertEqual(parts.map(\.text), ["Print ", "@Office", " slides @home"])
        XCTAssertEqual(parts.map(\.tag), [nil, "office", nil])
        XCTAssertEqual(SomedayRules.titleParts("No tags", ruled: ["office"]).map(\.text), ["No tags"])

        let office = SomedayRules.Rule(tag: "office", trigger: .event, calendar: SomedayRules.anyCalendar, title: "Office day")
        let gym = SomedayRules.Rule(tag: "gym", trigger: .noEvent, calendar: "Work", title: "Late shift")
        XCTAssertEqual(SomedayRules.ruleChip(for: "Print slides @office", rules: [office]), "Rule @office · Shows on Office day")
        XCTAssertEqual(SomedayRules.ruleChip(for: "Print slides @home", rules: [office]), "")
        XCTAssertEqual(SomedayRules.ruleChip(for: "Pack @gym bag @office @gym", rules: [office, gym]),
                       "Rule @gym · Shows on days without Late shift · Rule @office · Shows on Office day")
        let biweekly = SomedayRules.Rule(tag: "office", trigger: .weeks, start: "2026-01-05", interval: 2)
        XCTAssertEqual(SomedayRules.ruleChip(for: "x @office", rules: [office, biweekly]), "Rule @office · Shows on Office day or every 2 weeks")
        XCTAssertEqual(SomedayRules.summary(.init(tag: "a", trigger: .event, title: "Gym")), "Shows on days with Gym")
        XCTAssertEqual(SomedayRules.summary(.init(tag: "a", trigger: .dates, start: "2026-11-18")), "Shows on Nov 18")
        XCTAssertEqual(SomedayRules.summary(.init(tag: "a", trigger: .dates, start: "2026-11-18", end: "2026-12-02")), "Shows Nov 18 – Dec 2")
        XCTAssertEqual(SomedayRules.summary(.init(tag: "a", trigger: .dates, start: "2026-12-28", end: "2027-01-03")), "Shows Dec 28, 2026 – Jan 3, 2027")
        XCTAssertEqual(SomedayRules.summary(.init(tag: "a", trigger: .weeks, start: "2026-11-18", interval: 1)), "Shows every week")
        XCTAssertEqual(SomedayRules.summary(.init(tag: "a", trigger: .months, start: "2026-11-18", interval: 3)), "Shows every 3 months")
    }
}
