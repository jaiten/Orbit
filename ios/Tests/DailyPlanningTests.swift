import XCTest
import SwiftData
@testable import Orbit

final class DailyPlanningTests: XCTestCase {
    private func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: Double(minute * 60)) }
    func testFitsAroundOverlappingBusyEventsAndExactBoundaries() {
        let busy = [DailyPlanning.Block(start: at(20), end: at(45)), .init(start: at(40), end: at(60)), .init(start: at(100), end: at(120))]
        let items = [DailyPlanning.Item(id: "a", title: "Walk", minutes: 20), .init(id: "b", title: "Read", minutes: 30), .init(id: "c", title: "Call", minutes: 10)]
        let result = DailyPlanning.suggest(items, from: at(0), to: at(120), busy: busy)
        XCTAssertEqual(result.slots.map(\.start), [at(0), at(60), at(90)])
        XCTAssertEqual(result.slots.map(\.end), [at(20), at(90), at(100)])
        XCTAssertTrue(result.unscheduled.isEmpty)
    }
    func testOversizedItemDoesNotHideSmallerItemsOrOverflowWindow() {
        let items = [DailyPlanning.Item(id: "long", title: "Project", minutes: 90), .init(id: "short", title: "Stretch", minutes: 10)]
        let result = DailyPlanning.suggest(items, from: at(0), to: at(30), busy: [])
        XCTAssertEqual(result.slots.map(\.id), ["short"])
        XCTAssertEqual(result.unscheduled.map(\.id), ["long"])
        let blocked = DailyPlanning.suggest(items, from: at(0), to: at(30), busy: [.init(start: at(-10), end: at(40))])
        XCTAssertTrue(blocked.slots.isEmpty)
        XCTAssertEqual(blocked.unscheduled, items)
        XCTAssertEqual(DailyPlanning.suggest(items, from: at(30), to: at(0), busy: []).unscheduled, items)
    }
    func testUnsortedEventsAndInsertedSlotsNeverOverlap() {
        let items = (0..<8).map { DailyPlanning.Item(id: String($0), title: "Task", minutes: 15) }
        let busy = [DailyPlanning.Block(start: at(70), end: at(90)), .init(start: at(10), end: at(35)), .init(start: at(-5), end: at(5))]
        let result = DailyPlanning.suggest(items, from: at(0), to: at(120), busy: busy)
        let blocks = busy + result.slots.map { DailyPlanning.Block(start: $0.start, end: $0.end) }
        for slot in result.slots {
            XCTAssertTrue(slot.start >= at(0) && slot.end <= at(120))
            XCTAssertEqual(blocks.filter { slot.start < $0.end && $0.start < slot.end }.count, 1)
        }
        XCTAssertEqual(result.slots.count + result.unscheduled.count, items.count)
    }
    @MainActor func testRemovedGeneralCheckInIsIgnoredForExistingUsers() throws {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "generalCheckIn")
        defer { if let previous { defaults.set(previous, forKey: "generalCheckIn") } else { defaults.removeObject(forKey: "generalCheckIn") } }
        defaults.set(true, forKey: "generalCheckIn")
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let task = PlannerTask(title: "Call dentist")
        task.reminders = [Date.now.addingTimeInterval(3600)]
        context.insert(task)
        let reminders = try NotificationScheduler.reminders(context: context)
        XCTAssertEqual(reminders.count, 1)
        XCTAssertTrue(reminders[0].id.hasPrefix("orbit.task."))
        XCTAssertFalse(reminders.contains { $0.id.hasPrefix("orbit.checkin.") })
    }

    @MainActor func testTaskAtATimeRemindsThenUnlessItHasItsOwnReminders() throws {
        // Put back exactly, the change date too: a set one adds a preferences record to every later backup.
        let defaults = DayTheme.sharedDefaults ?? .standard
        let keys = ["captureRuleTaskReminder", "captureRulesUpdatedAt"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, previous) { if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) } } }
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let due = Date.now.addingTimeInterval(7200)
        let dentist = PlannerTask(title: "Dentist", dueDate: due, hasTime: true)
        let own = PlannerTask(title: "Own", dueDate: due, hasTime: true)
        own.reminders = [due.addingTimeInterval(-3600)]
        context.insert(dentist); context.insert(own); context.insert(PlannerTask(title: "Untimed", dueDate: due))
        CaptureRules.save(taskReminder: 0)
        var timed = try NotificationScheduler.reminders(context: context).filter { $0.id.hasPrefix("orbit.time.") }
        XCTAssertEqual(timed.map(\.title), ["Dentist"])
        XCTAssertEqual(timed[0].date, due)
        CaptureRules.save(taskReminder: 30)
        timed = try NotificationScheduler.reminders(context: context).filter { $0.id.hasPrefix("orbit.time.") }
        XCTAssertEqual(timed[0].date, due.addingTimeInterval(-1800))
        CaptureRules.save(taskReminder: -1)
        XCTAssertFalse(try NotificationScheduler.reminders(context: context).contains { $0.id.hasPrefix("orbit.time.") })
    }
    @MainActor func testCompletingASectionIsOneUndo() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let tasks = ["One", "Two", "Three"].map { PlannerTask(title: $0) }
        tasks.forEach { context.insert($0) }
        try Mutations.save(context)
        try Mutations.completeAll(tasks, in: context)
        XCTAssertTrue(tasks.allSatisfy { $0.completedAt != nil })
        XCTAssertEqual(UndoJournal.shared.change?.kind, .completed)
        try UndoJournal.shared.undo(in: context)
        XCTAssertTrue(tasks.allSatisfy { $0.completedAt == nil })
    }
    @MainActor func testOnlyRecordsTheServerTakesAreUploaded() throws {
        let short = SyncEntry(key: "tasks/a", payload: #"{"title":"Short"}"#)
        let long = SyncEntry(key: "tasks/b", payload: #"{"title":"Novel","notes":""# + String(repeating: "é", count: 70_000) + #""}"#)
        XCTAssertFalse(SyncRecords.staysHere(short))
        XCTAssertTrue(SyncRecords.staysHere(long))
        XCTAssertEqual(SyncRecords.longStatus([long]), "“Novel” is too long to sync, so it stays on this device")
        long.tombstone = true
        XCTAssertFalse(SyncRecords.staysHere(long), "Deleting it still reaches other devices")
    }
    func testTaskDateGroupsAreExclusiveAndCompletionWins() {
        let today = "2026-10-22"
        XCTAssertEqual(TaskDateGroup.group(day: today, someday: false, completed: false, today: today), .today)
        XCTAssertEqual(TaskDateGroup.group(day: "2026-10-21", someday: false, completed: false, today: today), .today)
        XCTAssertEqual(TaskDateGroup.group(day: "2026-10-23", someday: false, completed: false, today: today), .upcoming)
        XCTAssertEqual(TaskDateGroup.group(day: nil, someday: false, completed: false, today: today), .someday)
        XCTAssertEqual(TaskDateGroup.group(day: nil, someday: true, completed: false, today: today), .someday)
        XCTAssertEqual(TaskDateGroup.group(day: nil, someday: true, completed: true, today: today), .completed)
    }
}
