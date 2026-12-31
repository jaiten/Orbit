import XCTest
import SwiftData
import UIKit
@testable import Orbit

@MainActor final class PlannerTests: XCTestCase {
    func testNavigationOrderRepairsDuplicatesAndKeepsAllTabs() {
        XCTAssertEqual(OrbitTab.ordered("notes,notes,invalid,tasks"), [.notes, .tasks, .today, .habits, .calendar])
        XCTAssertEqual(OrbitTab.ordered(OrbitTab.defaultOrder), [.today, .tasks, .notes, .habits, .calendar])
    }
    func testDailyProgressIncludesTasksByDefaultAndOnlyCountsLateCompletionOnce() throws {
        let task = PlannerTask(title: "Finish draft")
        task.schedule(day: "2026-10-26")
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 27)))
        // Midday, so the completion lands on the 27th whatever the day start (before it counts for the day before).
        task.completedAt = day.addingTimeInterval(12 * 3600)
        let note = PlannerTask(title: "A note"); note.isNote = true; note.schedule(day: "2026-10-27")
        XCTAssertEqual(PlannerLogic.consistencySeries(habits: [], logs: [], ending: day, days: 2, calendar: calendar, tasks: [task, note]), [0, 1])
        XCTAssertEqual(PlannerLogic.consistencySeries(habits: [], logs: [], ending: day, days: 1, calendar: calendar, tasks: [task], includeTasks: false), [0])
    }

    func testGroupsKeepTheirScopeThroughSyncAndLegacyGroupsRemainReadable() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let section = TaskList(name: "Work", kind: "notes")
        let category = TaskList(name: "Work", kind: "tasks")
        let legacy = TaskList(name: "Existing group")
        context.insert(section); context.insert(category); context.insert(legacy)
        XCTAssertTrue(section.isNoteSection); XCTAssertFalse(section.isTaskCategory)
        XCTAssertTrue(category.isTaskCategory); XCTAssertFalse(category.isNoteSection)
        XCTAssertTrue(legacy.isNoteSection); XCTAssertTrue(legacy.isTaskCategory)
        let result = try QuickAddSaver.list(for: QuickAdd.parse("Call dentist #Work"), viewing: nil, in: context)
        XCTAssertEqual(result, category.id)
        let snapshots = try SyncRecords.snapshots(context)
        let other = ModelContext(try Persistence.makeContainer(inMemory: true))
        for (key, value) in snapshots { try SyncRecords.apply(["key": key, "payload": try SyncRecords.object(value), "deleted": false], context: other) }
        let restored = try other.fetch(FetchDescriptor<TaskList>())
        XCTAssertEqual(restored.first { $0.id == section.id }?.kind, "notes")
        XCTAssertEqual(restored.first { $0.id == category.id }?.kind, "tasks")
    }

    func testPastCompletionBelongsToTheEditedDay() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let task = PlannerTask(title: "Missed task"); context.insert(task)
        // Midday, so the test means the same thing at any hour (the planner day starts at 2 am).
        let day = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Calendar.current.date(byAdding: .day, value: -3, to: .now)!)!
        task.schedule(day: PlannerLogic.dayKey(day))
        try Mutations.toggle(task, at: day, in: context)
        XCTAssertEqual(task.completedAt.map { PlannerLogic.dayKey($0) }, PlannerLogic.dayKey(day))
        XCTAssertEqual(PlannerLogic.consistencySeries(habits: [], logs: [], ending: day, days: 1, tasks: [task]), [1])
    }

    func testCapturedNotesKeepBodyAndPhotosSurviveSyncAndBackup() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let text = "A note whose entire capture belongs in the body, even if the first sentence sounds like a title."
        let note = try QuickAddSaver.saveNote(text, in: context)
        XCTAssertEqual(note.title, "")
        XCTAssertEqual(note.notes, text)
        note.noteIcon = "book.closed"
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { renderer in
            UIColor.orange.setFill(); renderer.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        var photo = try NotePhotos.save(image)
        photo.position = "6"; photo.wrap = "left"
        defer { if let file = try? NotePhotos.file(photo.id) { try? FileManager.default.removeItem(at: file) } }
        note.photos = [photo]
        try context.save()
        let snapshots = try SyncRecords.snapshots(context)
        let backup = try PlannerBackup.encode(snapshots)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        let files = try XCTUnwrap(object["photoFiles"] as? [String: String])
        XCTAssertNotNil(files[photo.id])
        let records = try PlannerBackup.decode(backup)
        let other = ModelContext(try Persistence.makeContainer(inMemory: true))
        try SyncRecords.apply(records[0], context: other)
        let restored = try XCTUnwrap(other.fetch(FetchDescriptor<PlannerTask>()).first)
        XCTAssertEqual(restored.title, "")
        XCTAssertEqual(restored.photos, [photo])
        XCTAssertEqual(restored.noteIcon, "book.closed")
        try FileManager.default.removeItem(at: NotePhotos.file(photo.id))
        try NotePhotos.restoreFiles(files, records: records)
        XCTAssertNotNil(NotePhotos.local(photo.id))
        XCTAssertThrowsError(try NotePhotos.file("../session"))
    }

    func testNoteIconChoicesAreDistinctSupportedAndHaveASafeDefault() {
        XCTAssertGreaterThanOrEqual(NoteIcons.choices.count, 20)
        XCTAssertEqual(Set(NoteIcons.choices.map(\.symbol)).count, NoteIcons.choices.count)
        for choice in NoteIcons.choices { XCTAssertNotNil(UIImage(systemName: choice.symbol), choice.name) }
        XCTAssertEqual(NoteIcons.symbol(nil), "doc.text")
        XCTAssertEqual(NoteIcons.symbol("unknown-icon"), "doc.text")
    }
    func testShakeTracksRoutineEditsWithoutShowingToast() {
        let journal = UndoJournal()
        let first = ["tasks/test": "{\"title\":\"First\"}"]
        journal.record(before: [:], after: first)
        XCTAssertEqual(journal.shakeChange?.kind, .added)
        XCTAssertNil(journal.change)
        journal.record(before: first, after: ["tasks/test": "{\"title\":\"Edited\"}"])
        XCTAssertEqual(journal.shakeChange?.kind, .edited)
        XCTAssertNil(journal.change)
        journal.record(before: first, after: [:])
        XCTAssertEqual(journal.change?.kind, .deleted)
        journal.dismiss()
        XCTAssertNil(journal.change)
        XCTAssertEqual(journal.shakeChange?.kind, .deleted)
    }
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Vancouver")!
        c.firstWeekday = 2
        return c
    }
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    func testHomeLayoutUpgradePreservesCustomPreferences() {
        let oldDefault = "progress,today,routine,completed,calendar,consistency"
        let upgraded = HomeLayoutEditor.upgradedLayout(sections: oldDefault, hidden: "consistency")
        XCTAssertEqual(upgraded.sections, HomeLayoutEditor.defaultSections)
        XCTAssertEqual(upgraded.hidden, HomeLayoutEditor.defaultHidden)
        let previous = HomeLayoutEditor.upgradedLayout(sections: "progress,routine,today,completed,consistency,calendar", hidden: "")
        XCTAssertEqual(previous.sections, HomeLayoutEditor.defaultSections)
        XCTAssertEqual(previous.hidden, HomeLayoutEditor.defaultHidden)
        let again = HomeLayoutEditor.upgradedLayout(sections: upgraded.sections, hidden: upgraded.hidden)
        XCTAssertEqual(again.sections, upgraded.sections)
        XCTAssertEqual(again.hidden, upgraded.hidden)
        for (order, hidden) in [
            ("routine,today,progress,completed,calendar,consistency", "consistency"),
            (oldDefault + ",list:custom", "consistency"),
            (oldDefault, "progress,consistency"),
            (oldDefault, "")
        ] {
            let result = HomeLayoutEditor.upgradedLayout(sections: order, hidden: hidden)
            XCTAssertEqual(result.sections, order)
            XCTAssertEqual(result.hidden, hidden)
        }
    }

    func testLocalTimeSuggestionRequiresDistinctDays() {
        let name = "OrbitUsageTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let first = Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 14, hour: 10))!
        UsageSignals.recordVisit(now: first, defaults: defaults)
        UsageSignals.recordVisit(now: first.addingTimeInterval(60), defaults: defaults)
        XCTAssertEqual(defaults.integer(forKey: "orbitVisitDays"), 1)
        XCTAssertEqual(UsageSignals.suggestedMinutes(defaults: defaults), 1080)
        for offset in 1...2 { UsageSignals.recordVisit(now: Calendar.current.date(byAdding: .day, value: offset, to: first)!, defaults: defaults) }
        XCTAssertEqual(defaults.integer(forKey: "orbitVisitDays"), 3)
        XCTAssertEqual(UsageSignals.suggestedMinutes(defaults: defaults), 600)
    }
    func testPartialDailyConsistencyAndCreationBoundary() {
        let earlier = date(2026, 9, 13)
        let water = Habit(title: "Water", target: 4); water.createdAt = earlier
        let read = Habit(title: "Read"); read.createdAt = earlier
        let future = Habit(title: "Future"); future.createdAt = date(2026, 9, 16)
        let logs = [HabitLog(habitID: water.id, dayKey: "2026-09-14", count: 2), HabitLog(habitID: read.id, dayKey: "2026-09-14")]
        XCTAssertEqual(PlannerLogic.dailyConsistency(habits: [water, read, future], logs: logs, on: date(2026, 9, 14), calendar: calendar), 0.75, accuracy: 0.001)
        XCTAssertEqual(PlannerLogic.consistencySeries(habits: [water, read, future], logs: logs, ending: date(2026, 9, 14), days: 30, calendar: calendar).last!, 0.75, accuracy: 0.001)
        XCTAssertEqual(PlannerLogic.dailyConsistency(habits: [], logs: logs, on: earlier), 0)
    }
    func testWeeklyCheckIsDailyAndDoesNotCapTheWeek() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let habit = Habit(title: "Gym", frequencyRule: "WEEKLY", target: 5); context.insert(habit)
        let today = date(2026, 9, 14)
        for offset in 0..<6 {
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            try Mutations.log(habit, at: day, in: context)
            try Mutations.log(habit, at: day, in: context)
        }
        let logs = try context.fetch(FetchDescriptor<HabitLog>())
        XCTAssertEqual(logs.reduce(0) { $0 + $1.count }, 6)
        XCTAssertTrue(PlannerLogic.checkedToday(habit, logs: logs, at: today))
        XCTAssertFalse(PlannerLogic.checkedToday(habit, logs: logs, at: date(2026, 9, 20)))
    }
    func testYesterdayBackfillCompletesTheDailyTargetInOneAction() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let habit = Habit(title: "Water", target: 3); context.insert(habit)
        let now = date(2026, 10, 26)
        try Mutations.backfillYesterday(habit, now: now, in: context)
        let logs = try context.fetch(FetchDescriptor<HabitLog>())
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.dayKey, "2026-10-25")
        XCTAssertEqual(logs.first?.count, 3)
    }
    func testOnlyDeletionsAndMovesOfferUndo() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        UndoJournal.shared.dismiss()
        let task = PlannerTask(title: "Read", dueDate: date(2026, 10, 21)); context.insert(task); try Mutations.save(context)
        XCTAssertNil(UndoJournal.shared.change, "creating")
        try Mutations.toggle(task, in: context)
        XCTAssertNil(UndoJournal.shared.change, "ticking off")
        task.title = "Read more"; try Mutations.save(context)
        XCTAssertNil(UndoJournal.shared.change, "renaming")
        let category = TaskList(name: "Errands", kind: "tasks"); context.insert(category)
        TodayRules.moveToList(task, listID: category.id); try Mutations.save(context)
        XCTAssertEqual(UndoJournal.shared.change?.kind, .moved, "Moving to a category")
        XCTAssertNil(task.day); XCTAssertEqual(task.listID, category.id)
        UndoJournal.shared.dismiss()
        context.delete(task); try Mutations.save(context)
        XCTAssertEqual(UndoJournal.shared.change?.kind, .deleted, "deleting")
    }
    func testRemoteApplyUpdatesAndDeletesOnlyTheMatchingRecord() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let first = PlannerTask(title: "First"), second = PlannerTask(title: "Keep")
        context.insert(first); context.insert(second)
        let habit = Habit(title: "Water"); context.insert(habit)
        let firstLog = HabitLog(habitID: habit.id, dayKey: "2026-11-16")
        let secondLog = HabitLog(habitID: habit.id, dayKey: "2026-11-17")
        context.insert(firstLog); context.insert(secondLog); try context.save()
        var payload = SyncRecords.payload(first); payload["title"] = "Remote edit"
        let key = "tasks/" + first.id.uuidString.lowercased()
        try SyncRecords.apply(["key": key, "payload": payload], context: context); try context.save()
        XCTAssertEqual(first.title, "Remote edit"); XCTAssertEqual(second.title, "Keep")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannerTask>()), 2)
        let logKey = "habit_logs/" + habit.id.uuidString.lowercased() + "-" + firstLog.dayKey
        try SyncRecords.apply(["key": logKey, "payload": SyncRecords.payload(firstLog), "deleted": true], context: context)
        try context.save()
        let remaining = try context.fetch(FetchDescriptor<HabitLog>())
        XCTAssertEqual(remaining.map(\.id), [secondLog.id])
    }

    /// A save records only what it touched, yet the outbox ends up the same as a full check would make it.
    func testSaveRecordsOnlyTheChangedItems() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let kept = PlannerTask(title: "Untouched"), changed = PlannerTask(title: "Before")
        let habit = Habit(title: "Water"); context.insert(kept); context.insert(changed); context.insert(habit)
        try Mutations.save(context)
        let keptKey = "tasks/" + kept.id.uuidString.lowercased(), changedKey = "tasks/" + changed.id.uuidString.lowercased()
        func entry(_ key: String) throws -> SyncEntry? { try SyncRecords.entries([key], context: context)[key] }
        let keptMutation = try XCTUnwrap(entry(keptKey)).mutation
        changed.title = "After"; try Mutations.log(habit, at: .now, in: context)
        XCTAssertEqual(try entry(keptKey)?.mutation, keptMutation, "an untouched item is not re-sent")
        XCTAssertEqual(try SyncRecords.object(XCTUnwrap(entry(changedKey)).payload)["title"] as? String, "After")
        let logKey = "habit_logs/" + habit.id.uuidString.lowercased() + "-" + PlannerLogic.dayKey(.now)
        XCTAssertNotNil(try entry(logKey), "a new check-in is recorded")
        XCTAssertEqual(try SyncRecords.snapshot(key: logKey, context: context), try entry(logKey)?.payload)
        context.delete(changed); try Mutations.save(context)
        XCTAssertEqual(try entry(changedKey)?.tombstone, true, "a deletion is recorded")
        // A full check finds nothing left to record.
        let before = try context.fetch(FetchDescriptor<SyncEntry>()).map { $0.key + $0.payload + String($0.tombstone) }.sorted()
        try SyncRecords.capture(context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<SyncEntry>()).map { $0.key + $0.payload + String($0.tombstone) }.sorted(), before)
    }
    func testUndoDeletionAndRemoteEditProtection() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let task = PlannerTask(title: "Keep me"); context.insert(task); try Mutations.save(context)
        context.delete(task); try Mutations.save(context); try UndoJournal.shared.undo(in: context)
        let restored = try XCTUnwrap(context.fetch(FetchDescriptor<PlannerTask>()).first)
        XCTAssertEqual(restored.title, "Keep me")
        restored.listID = TodayRules.somedayID; try Mutations.save(context)
        restored.title = "Changed elsewhere"; try context.save()
        XCTAssertThrowsError(try UndoJournal.shared.undo(in: context))
        XCTAssertEqual(restored.title, "Changed elsewhere")
    }
    func testBackupRoundTripAndInvalidRecordRejection() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let task = PlannerTask(title: "A portable plan"); context.insert(task); try Mutations.save(context)
        let data = try PlannerBackup.encode(SyncRecords.snapshots(context))
        let records = try PlannerBackup.decode(data)
        XCTAssertEqual(records.count, 1)
        let other = ModelContext(try Persistence.makeContainer(inMemory: true))
        for record in records { try SyncRecords.apply(record, context: other) }
        XCTAssertEqual(try other.fetch(FetchDescriptor<PlannerTask>()).first?.title, task.title)
        XCTAssertThrowsError(try PlannerBackup.decode(Data("{\"format\":\"orbit-backup\",\"version\":1,\"records\":[{\"key\":\"owner\",\"payload\":{}}]}".utf8)))
    }
    func testBackupReadsWhateverItWrites() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let note = PlannerTask(title: "Long"); note.isNote = true; note.notes = String(repeating: "a long note ", count: 20_000)
        let habit = Habit(title: "No sugar", frequencyRule: HabitRules.avoid, color: "sage")
        context.insert(note); context.insert(habit)
        try Mutations.save(context)
        context.insert(HabitLog(habitID: habit.id, dayKey: "2026-12-01", count: HabitRules.slip)); try Mutations.save(context)
        let data = try PlannerBackup.encode(SyncRecords.snapshots(context))
        let records = try PlannerBackup.decode(data)
        XCTAssertTrue(records.contains { (($0["payload"] as? [String: Any])?["notes"] as? String)?.count == note.notes.count })
        XCTAssertTrue(records.contains { ($0["key"] as? String)?.hasPrefix("habit_logs/") == true })
        // Files from Windows may hold shared calendars: they are left out rather than refused.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["records"] = (object["records"] as! [[String: Any]]) + [["key": "events/abc", "payload": ["id": "abc"]]]
        XCTAssertEqual(try PlannerBackup.decode(JSONSerialization.data(withJSONObject: object)).count, records.count)
    }
    func testStreaksRunThroughThePeriodBefore() {
        XCTAssertEqual(HabitRules.previousPeriod("DAILY", before: "2026-12-01"), "2026-11-30")
        XCTAssertEqual(HabitRules.previousPeriod("WEEKLY", before: "2026-12-29"), "2026-12-22")
        XCTAssertEqual(HabitRules.previousPeriod("MONTHLY", before: "2026-12-29"), "2026-11-30")
    }
    func testSharedLinkIsKeptWhenTheTextRepeats() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let result = QuickAdd.parse("Read the news every day")
        XCTAssertEqual(result.kind, .habit)
        try QuickAddSaver.save(result, notes: "https://example.com", in: context)
        let task = try XCTUnwrap(context.fetch(FetchDescriptor<PlannerTask>()).first)
        XCTAssertEqual(task.notes, "https://example.com"); XCTAssertEqual(task.repeats, "daily")
        XCTAssertTrue(try context.fetch(FetchDescriptor<Habit>()).isEmpty)
    }
    /// A year of check-ins: rebuilding the reminders runs after every tick, so it reads the logs once.
    func testRemindersStayQuickWithAYearOfHabits() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        for index in 0..<15 {
            let habit = Habit(title: "Habit \(index)", frequencyRule: "DAILY", color: "sage"); habit.reminderMinutes = 23 * 60 + 59
            context.insert(habit)
            for day in 1...330 { context.insert(HabitLog(habitID: habit.id, dayKey: HabitRules.addDays(PlannerLogic.today, -day))) }
        }
        try context.save()
        _ = try context.fetch(FetchDescriptor<HabitLog>())
        let start = ContinuousClock.now
        let reminders = try NotificationScheduler.reminders(context: context)
        let took = ContinuousClock.now - start
        print("REMINDERS took \(took) for \(reminders.count)")
        XCTAssertGreaterThanOrEqual(reminders.count, 15 * 6)
        XCTAssertLessThan(took, .seconds(3))
    }
    func testRepeatingTaskKeepsItsImages() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let task = PlannerTask(title: "Water plants"); task.schedule(day: PlannerLogic.today); task.repeats = "daily"
        task.photos = [NotePhoto(id: UUID().uuidString.lowercased())]
        context.insert(task); try Mutations.save(context)
        try Mutations.toggle(task, in: context)
        let copy = try XCTUnwrap(context.fetch(FetchDescriptor<PlannerTask>()).first { $0.id == task.nextOccurrenceID })
        XCTAssertEqual(copy.photos, task.photos)
        XCTAssertEqual(copy.createdAt, task.createdAt)
    }
    func testRecentProgressStartsOnFirstDay() throws {
        // A new planner: the week starts today, the rest is still to come.
        XCTAssertEqual(PlannerLogic.progressDays(firstDay: "2026-12-01", today: "2026-12-01", count: 7),
                       ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06", "2026-12-07"])
        XCTAssertEqual(PlannerLogic.progressDays(firstDay: "2026-11-29", today: "2026-12-01", count: 7).first, "2026-11-29")
        // After the first week, the usual last seven days.
        XCTAssertEqual(PlannerLogic.progressDays(firstDay: "2026-10-01", today: "2026-12-01", count: 7),
                       ["2026-11-25", "2026-11-26", "2026-11-27", "2026-11-28", "2026-11-29", "2026-11-30", "2026-12-01"])
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        XCTAssertEqual(PlannerLogic.firstDay(habits: [], logs: [], tasks: [], today: "2026-12-01"), "2026-12-01")
        let task = PlannerTask(title: "Earlier"); task.localDate = "2026-11-20"; context.insert(task)
        let log = HabitLog(habitID: UUID(), dayKey: "2026-11-18"); context.insert(log)
        let future = PlannerTask(title: "Later"); future.localDate = "2026-12-10"; context.insert(future)
        XCTAssertEqual(PlannerLogic.firstDay(habits: [], logs: [log], tasks: [task, future], today: "2026-12-01"), "2026-11-18")
        XCTAssertEqual(PlannerLogic.firstDay(habits: [], logs: [], tasks: [future], today: "2026-12-01"), "2026-12-01")
    }
    func testBackupWithPreferencesImports() throws {
        // Export includes @rules, quick add rules and day start once set; import must accept them.
        let records = [
            "preferences/" + SomedayRules.recordID.uuidString.lowercased(): try SyncRecords.json(["id": SomedayRules.recordID.uuidString.lowercased(), "rules": [], "updatedAt": 1]),
            "preferences/" + CaptureRules.recordID.uuidString.lowercased(): try SyncRecords.json(["id": CaptureRules.recordID.uuidString.lowercased(), "shortcuts": [], "updatedAt": 1]),
            "preferences/" + DayStart.recordID.uuidString.lowercased(): try SyncRecords.json(["id": DayStart.recordID.uuidString.lowercased(), "dayStartMinutes": 0, "updatedAt": 1]),
        ]
        XCTAssertEqual(try PlannerBackup.decode(PlannerBackup.encode(records)).count, 3)
        let stranger = UUID().uuidString.lowercased()
        XCTAssertThrowsError(try PlannerBackup.decode(PlannerBackup.encode(["preferences/" + stranger: try SyncRecords.json(["id": stranger])])))
    }
    func testCalendarBoundariesAndRecoveryCallback() {
        XCTAssertFalse(PlannerLogic.overlaps(date(2026, 9, 14, 9), date(2026, 9, 14, 10), date(2026, 9, 14, 10), date(2026, 9, 14, 11)))
        XCTAssertTrue(PlannerLogic.overlaps(date(2026, 9, 14, 9), date(2026, 9, 14, 11), date(2026, 9, 14, 10), date(2026, 9, 14, 12)))
        XCTAssertNil(RecoveryFlow.code(from: URL(string: "orbit://attacker?code=1234567890123456")!))
        XCTAssertEqual(RecoveryFlow.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }
    func testWeeklyTargetUsesCalendarBoundaries() {
        let habit = Habit(title: "Move", frequencyRule: "WEEKLY", target: 3)
        let logs = [13, 14, 15].map { HabitLog(habitID: habit.id, dayKey: PlannerLogic.dayKey(date(2026, 9, $0), calendar: calendar)) }
        XCTAssertEqual(PlannerLogic.progress(habit, logs: logs, at: date(2026, 9, 15), calendar: calendar), 2)
    }
    func testCompletingATaskNeverCreatesAnother() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let task = PlannerTask(title: "Read", dueDate: .now); task.recurrenceRule = "FREQ=DAILY"
        context.insert(task); try Mutations.save(context)
        try Mutations.toggle(task, in: context); try Mutations.toggle(task, in: context); try Mutations.toggle(task, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannerTask>()), 1)
    }
    func testRepeatingTasksMigrateToHabitsWithHistory() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let first = PlannerTask(title: "Stretch", dueDate: date(2026, 10, 17)); first.recurrenceRule = "FREQ=DAILY"; first.completedAt = date(2026, 10, 17, 18)
        let second = PlannerTask(title: "Stretch", dueDate: date(2026, 10, 18)); second.recurrenceRule = "FREQ=DAILY"; second.completedAt = date(2026, 10, 18, 18)
        let open = PlannerTask(title: "Stretch", dueDate: date(2026, 10, 19)); open.recurrenceRule = "FREQ=DAILY"
        first.nextOccurrenceID = second.id; second.nextOccurrenceID = open.id
        let weekdays = PlannerTask(title: "Gym", dueDate: date(2026, 10, 19)); weekdays.recurrenceRule = "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"
        let monthly = PlannerTask(title: "Pay rent", dueDate: date(2026, 11, 1)); monthly.recurrenceRule = "FREQ=MONTHLY"
        for task in [first, second, open, weekdays, monthly] { context.insert(task) }
        try Mutations.save(context)
        XCTAssertEqual(try Migrations.run(context), 3)
        XCTAssertEqual(try Migrations.run(context), 0, "A second run has nothing to do")
        let habits = try context.fetch(FetchDescriptor<Habit>())
        let stretch = try XCTUnwrap(habits.first { $0.id == open.id })
        XCTAssertEqual(stretch.frequencyRule, "DAILY")
        XCTAssertEqual(habits.first { $0.id == weekdays.id }?.frequencyRule, "WEEKDAYS")
        let logs = try context.fetch(FetchDescriptor<HabitLog>()).filter { $0.habitID == open.id }
        XCTAssertEqual(Set(logs.map(\.id)), [first.id, second.id], "Earlier completions become check-ins")
        let tasks = try context.fetch(FetchDescriptor<PlannerTask>())
        XCTAssertEqual(tasks.count, 3, "Completed history and the monthly task remain as tasks")
        XCTAssertEqual(tasks.first { $0.id == monthly.id }?.recurrenceRule, "")
        try Conversions.toTask(stretch, in: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlannerTask>()).first { $0.id == open.id }?.recurrenceRule, "", "Make It a Task never brings the repeat back")
    }
    func testTodayHeadingUsesOrdinalDates() throws {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let date = { (day: Int) in utc.date(from: DateComponents(year: 2026, month: 11, day: day))! }
        XCTAssertEqual(DateText.long(date(2), calendar: utc), "Monday, November 2nd")
        XCTAssertEqual(DateText.long(date(11), calendar: utc), "Wednesday, November 11th")
        XCTAssertEqual(DateText.long(date(21), calendar: utc), "Saturday, November 21st")
        XCTAssertEqual(DateText.long(date(23), calendar: utc), "Monday, November 23rd")
    }
    func testQuickAddSaverMatchesQuickAddRules() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        try QuickAddSaver.save(QuickAdd.parse("stretch weekdays 7am"), in: context)
        try QuickAddSaver.save(QuickAdd.parse("learn piano someday"), in: context)
        try QuickAddSaver.save(QuickAdd.parse("email boss #Work"), notes: "https://example.com", in: context)
        try QuickAddSaver.save(QuickAdd.parse("email team #work"), in: context)
        let habit = try XCTUnwrap(context.fetch(FetchDescriptor<Habit>()).first)
        XCTAssertEqual(habit.frequencyRule, "WEEKDAYS"); XCTAssertEqual(habit.reminderMinutes, 420)
        let tasks = try context.fetch(FetchDescriptor<PlannerTask>())
        let piano = try XCTUnwrap(tasks.first { $0.title == "learn piano" })
        XCTAssertEqual(piano.listID, TodayRules.somedayID); XCTAssertNil(piano.dueDate)
        let lists = try context.fetch(FetchDescriptor<TaskList>())
        XCTAssertEqual(lists.filter { $0.name.lowercased() == "work" }.count, 1, "#work finds the list created by #Work")
        XCTAssertEqual(tasks.first { $0.title == "email boss" }?.notes, "https://example.com")
        XCTAssertEqual(tasks.first { $0.title == "email boss" }?.day, PlannerLogic.today)
    }
    func testExamplesAddOnceAndRemoveOnlyThemselves() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        try Examples.add(in: context, calendar: calendar)
        try Examples.add(in: context, calendar: calendar)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannerTask>()), OnboardingData.exampleTasks.count)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Habit>()), OnboardingData.exampleHabits.count)
        let tasks = try context.fetch(FetchDescriptor<PlannerTask>())
        XCTAssertEqual(tasks.first { $0.title == "Morning walk" }?.hasTime, true)
        XCTAssertEqual(tasks.first { $0.title == "Plan a weekend away" }?.listID, TodayRules.somedayID)
        let personal = try XCTUnwrap(Examples.listIDs.first)
        let mine = PlannerTask(title: "Mine", listID: personal); context.insert(mine)
        let water = try XCTUnwrap(try context.fetch(FetchDescriptor<Habit>()).first { $0.title == "Drink water" })
        try Mutations.log(water, at: .now, in: context)
        XCTAssertTrue(try Examples.present(in: context))
        try Examples.remove(in: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlannerTask>()).map(\.title), ["Mine"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Habit>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitLog>()), 0)
        XCTAssertTrue(try context.fetch(FetchDescriptor<TaskList>()).contains { $0.id == personal }, "The list keeps your own task")
        XCTAssertTrue(try context.fetch(FetchDescriptor<SyncEntry>()).contains { $0.key == "habits/" + water.id.uuidString.lowercased() && $0.tombstone })
    }
    func testHabitLogTargetAndUndo() throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let habit = Habit(title: "Water", target: 2); context.insert(habit)
        try Mutations.log(habit, at: .now, in: context)
        try Mutations.log(habit, at: .now, in: context)
        try Mutations.log(habit, at: .now, in: context)
        var logs = try context.fetch(FetchDescriptor<HabitLog>())
        XCTAssertEqual(logs.count, 1); XCTAssertEqual(logs.first?.count, 2)
        try Mutations.undoLog(habit, at: .now, in: context)
        logs = try context.fetch(FetchDescriptor<HabitLog>())
        XCTAssertEqual(logs.first?.count, 1)
    }
    func testTaskConversionPreservesDetailsAndDeletionOutbox() throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let task = PlannerTask(title: "Read")
        task.notes = "Chapter two"; task.tags = ["personal"]
        // Finished: one still to do would make the task a category (StepCategories).
        task.subtasks = [Subtask(title: "Choose a book", completed: true)]
        let id = task.id
        context.insert(task); try Mutations.save(context)
        try Conversions.toHabit(task, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlannerTask>()), 0)
        let habit = try XCTUnwrap(context.fetch(FetchDescriptor<Habit>()).first)
        try Conversions.toTask(habit, in: context)
        let restored = try XCTUnwrap(context.fetch(FetchDescriptor<PlannerTask>()).first)
        XCTAssertEqual(restored.id, id)
        XCTAssertEqual(restored.notes, "Chapter two")
        XCTAssertEqual(restored.tags, ["personal"])
        XCTAssertEqual(restored.subtasks.first?.title, "Choose a book")
        let entries = try context.fetch(FetchDescriptor<SyncEntry>())
        XCTAssertTrue(try XCTUnwrap(entries.first { $0.key == "habits/" + id.uuidString.lowercased() }).tombstone)
    }
    func testHabitConversionRestoresHistory() throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let habit = Habit(title: "Water", target: 4)
        context.insert(habit)
        context.insert(HabitLog(habitID: habit.id, dayKey: "2026-09-01"))
        try Mutations.save(context)
        try Conversions.toTask(habit, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitLog>()), 0)
        let task = try XCTUnwrap(context.fetch(FetchDescriptor<PlannerTask>()).first)
        try Conversions.toHabit(task, in: context)
        let restored = try XCTUnwrap(context.fetch(FetchDescriptor<Habit>()).first)
        XCTAssertEqual(restored.target, 4)
        XCTAssertEqual(try context.fetch(FetchDescriptor<HabitLog>()).first?.dayKey, "2026-09-01")
    }
    func testEmailCallbackDoesNotImportOrExposeTokens() {
        XCTAssertNil(AuthConfirmation.notice(for: URL(string: "orbit://auth.evil/")!))
        XCTAssertNil(AuthConfirmation.notice(for: URL(string: "https://auth/")!))
        let notice = AuthConfirmation.notice(for: URL(string: "orbit://auth#access_token=private")!)
        XCTAssertTrue(notice?.contains("Sign in") == true)
        XCTAssertFalse(notice?.contains("private") == true)
        XCTAssertTrue(AuthConfirmation.notice(for: URL(string: "orbit://auth#error_code=otp_expired")!)?.contains("fresh email") == true)
    }
    func testSyncIgnoresMetadataAndMergesDifferentFields() throws {
        let base: [String: Any] = ["id": "a", "title": "Read", "notes": "First", "updatedAt": 1]
        var local = base; local["title"] = "Read more"; local["updatedAt"] = 3
        var remote = base; remote["notes"] = "Second"; remote["updatedAt"] = 2
        let merged = try XCTUnwrap(SyncMerge.merge(local: local, remote: remote, base: base))
        XCTAssertEqual(merged["title"] as? String, "Read more")
        XCTAssertEqual(merged["notes"] as? String, "Second")
        XCTAssertNotNil(SyncMerge.merge(local: ["id": "a", "title": "Read", "updatedAt": 1, "conversionData": NSNull()], remote: ["id": "a", "title": "Read", "updatedAt": 2], base: nil))
        XCTAssertNotNil(SyncMerge.merge(local: ["title": "Gym", "reminders": [1792460000000.0002]], remote: ["title": "Gym", "reminders": [1792460000000.0]], base: nil))
        XCTAssertNil(SyncMerge.merge(local: ["title": "Gym"], remote: ["title": "Walk"], base: ["title": "Read"]))
    }
    func testDiskRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        func open() throws -> ModelContainer {
            try ModelContainer(for: Persistence.schema, configurations: [ModelConfiguration(schema: Persistence.schema, url: url, cloudKitDatabase: .none)])
        }
        do {
            let container = try open(); let context = ModelContext(container)
            let task = PlannerTask(title: "Persistent intention")
            task.subtasks = [Subtask(title: "First step")]; task.tags = ["personal"]; task.reminders = [.now]
            context.insert(task); try context.save()
        }
        let container = try open(); let context = ModelContext(container)
        let loaded = try XCTUnwrap(context.fetch(FetchDescriptor<PlannerTask>()).first)
        XCTAssertEqual(loaded.title, "Persistent intention"); XCTAssertEqual(loaded.subtasks.first?.title, "First step")
        XCTAssertEqual(loaded.tags, ["personal"]); XCTAssertEqual(loaded.reminders.count, 1)
    }
    func testNoteChecklistBoxesTickOnlyAtTheStartOfALine() {
        let text = "Shopping\n☐ Milk\n    ☑ Eggs\nA ☐ in the middle"
        let ns = text as NSString
        let milk = ns.range(of: "☐ Milk").location, eggs = ns.range(of: "☑ Eggs").location, middle = ns.range(of: "☐ in").location
        XCTAssertTrue(NoteRules.isBox(text, at: milk))
        XCTAssertTrue(NoteRules.isBox(text, at: eggs), "an indented box counts")
        XCTAssertFalse(NoteRules.isBox(text, at: middle), "a box mid-line is just a character")
        XCTAssertEqual(NoteRules.toggledBox(text, at: milk), "Shopping\n☑ Milk\n    ☑ Eggs\nA ☐ in the middle")
        XCTAssertEqual(NoteRules.toggledBox(text, at: eggs), "Shopping\n☐ Milk\n    ☐ Eggs\nA ☐ in the middle")
        XCTAssertNil(NoteRules.toggledBox(text, at: middle))
    }
    func testFilingTasksInACategoryMakesItOnceAndCountsProgress() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        let wrap = PlannerTask(title: "Wrap gifts"), cards = PlannerTask(title: "Write cards"), milk = PlannerTask(title: "Buy milk")
        [wrap, cards, milk].forEach(context.insert)
        let id = try Mutations.fileInCategory([wrap, cards], named: " Christmas ", in: context)
        // The same name in another case files into the same category instead of making a second one.
        XCTAssertEqual(try Mutations.fileInCategory([milk], named: "christmas", in: context), id)
        let lists = try context.fetch(FetchDescriptor<TaskList>())
        XCTAssertEqual(lists.map(\.name), ["Christmas"]); XCTAssertEqual(lists.first?.kind, "tasks")
        try Mutations.file([milk], in: nil, context: context)
        XCTAssertNil(milk.listID)
        wrap.completedAt = .now
        let groups = PlannerLogic.categoryGroups([wrap, cards, milk], categories: [(id, "Christmas"), (UUID(), "Empty")])
        XCTAssertEqual(groups.map(\.name), ["Christmas"])
        // The Tasks page lists empty categories too, so + can fill them.
        XCTAssertEqual(PlannerLogic.categoryGroups([wrap, cards, milk], categories: [(id, "Christmas"), (UUID(), "Empty")], includeEmpty: true).map { "\($0.name) \($0.total)" }, ["Christmas 2", "Empty 0"])
        XCTAssertEqual(groups.first?.open.map(\.title), ["Write cards"])
        XCTAssertEqual(groups.first.map { [$0.done, $0.total] }, [1, 2])
        // A task under way fills half its share of the ring.
        cards.startedAt = .now
        let started = PlannerLogic.categoryGroups([wrap, cards], categories: [(id, "Christmas")])[0]
        XCTAssertEqual(started.started, 1)
        XCTAssertEqual(PlannerLogic.categoryFraction(done: started.done, started: started.started, total: started.total), 0.75)
    }
    /// Same cases as windows/tests/task-sort.test.cjs.
    func testTodaySortGroupsByCategoryOrRuleOrListsNewestOrAToZ() {
        let family = UUID(), health = UUID()
        let at = { (hour: Int) in Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now)! }
        func task(_ title: String, list: UUID? = nil, hour: Int? = nil, order: Int = 0, added: TimeInterval) -> PlannerTask {
            let t = PlannerTask(title: title, dueDate: hour.map(at), hasTime: hour != nil, listID: list)
            t.sortOrder = order; t.createdAt = Date(timeIntervalSince1970: added); return t
        }
        let open = [task("Gym @gym", list: health, hour: 18, added: 3), task("Buy milk", order: 2, added: 1),
                    task("Call Mom @phone", list: family, hour: 9, added: 2), task("Stretch", list: health, order: 1, added: 4)]
        func groups(_ sort: String) -> [String] {
            PlannerLogic.todayGroups(open, sort: sort, categories: [(family, "Family"), (health, "Health")], ruled: ["phone"])
                .map { "\($0.name ?? "-"): \($0.items.map(\.title).joined(separator: ", "))" }
        }
        XCTAssertEqual(groups("time"), ["-: Call Mom @phone, Gym @gym, Stretch, Buy milk"])
        XCTAssertEqual(groups("category"), ["Family: Call Mom @phone", "Health: Gym @gym, Stretch", "No category: Buy milk"])
        XCTAssertEqual(groups("rule"), ["@phone: Call Mom @phone", "@gym: Gym @gym", "No @tag: Stretch, Buy milk"])
        XCTAssertEqual(groups("added"), ["-: Stretch, Gym @gym, Call Mom @phone, Buy milk"])
        XCTAssertEqual(groups("title"), ["-: Buy milk, Call Mom @phone, Gym @gym, Stretch"])
    }
}
