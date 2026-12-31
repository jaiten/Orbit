import XCTest
import SwiftData
@testable import Orbit

/// Runs the cross-platform case tables in shared/test-cases, the same files the Windows tests read.
final class SharedCaseTests: XCTestCase {
    static func cases(_ name: String, _ key: String = "cases") throws -> [[String: Any]] {
        // Simulator tests can read the checked-out repository directly.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../shared/test-cases/\(name).json").standardizedFileURL
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try XCTUnwrap(object?[key] as? [[String: Any]])
    }

    func testAutomaticIconCasesAndManualChoices() throws {
        for row in try Self.cases("icons") {
            XCTAssertEqual(ItemIcons.suggested(for: row["title"] as! String), row["expect"] as? String)
        }
        XCTAssertEqual(ItemIcons.symbol("leaf", title: "Gym"), "leaf")
        XCTAssertEqual(ItemIcons.symbol("automatic", title: "Gym"), "dumbbell")
        XCTAssertEqual(ItemIcons.symbol("unknown.symbol", title: "Gym"), "checklist")
        XCTAssertEqual(Set(ItemIcons.all.map(\.id)).count, ItemIcons.all.count)
    }

    func testDayStartCases() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../shared/test-cases/day-start.json").standardizedFileURL
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(DayStart.choices, object["choices"] as? [Int])
        let parser = DateFormatter(); parser.locale = Locale(identifier: "en_US_POSIX"); parser.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        for row in try Self.cases("day-start") {
            let time = try XCTUnwrap(parser.date(from: row["time"] as! String))
            XCTAssertEqual(PlannerLogic.dayKey(DayStart.shifted(time, minutes: row["dayStart"] as? Int)), row["expect"] as? String, row["name"] as! String)
        }
        for row in object["labels"] as! [[String: Any]] {
            XCTAssertEqual(DayStart.label(row["dayStart"] as! Int), row["expect"] as? String)
        }
    }

    func testStreakCases() throws {
        for row in try Self.cases("streaks") {
            let habit = row["habit"] as! [String: Any]
            let rule = habit["frequencyRule"] as! String, target = habit["target"] as! Int
            var counts: [String: Int] = [:]
            for day in row["checkedDays"] as! [String] { counts[day] = HabitRules.dailyTarget(rule: rule, target: target) }
            for day in row["partialDays"] as? [String] ?? [] { counts[day] = 1 }
            let streak = HabitRules.streak(rule: rule, target: target, counts: counts, day: row["day"] as! String, weekStart: row["weekStart"] as! Int)
            let expect = row["expect"] as! [String: Any]
            XCTAssertEqual(streak, expect["streak"] as! Int, row["name"] as! String)
            XCTAssertEqual(HabitRules.milestone(rule: rule, streak: streak), expect["milestone"] as? String, row["name"] as! String)
        }
    }

    func testVoiceTaskCases() throws {
        for row in try Self.cases("voice-tasks") {
            let spoken = VoiceTasks.split(row["transcript"] as! String, categories: row["categories"] as! [String])
            let expect = (row["expect"] as! [[Any]]).map { VoiceTasks.Spoken(text: $0[0] as! String, category: $0[1] as? String) }
            XCTAssertEqual(spoken, expect, row["name"] as! String)
        }
    }

    func testCategorySuggestionCases() throws {
        for row in try Self.cases("category-suggestions") {
            let history = (row["history"] as! [[Any]]).map { (title: $0[0] as! String, category: $0[1] as? String) }
            XCTAssertEqual(CategorySuggestion.suggest(row["title"] as! String, history: history), row["expect"] as? String, row["name"] as! String)
        }
    }

    func testNoteLengthChoices() throws {
        for row in try Self.cases("notes", "limits") {
            let text = row["text"] as! String, words = row["words"] as! Int
            XCTAssertEqual(NoteRules.isNote(text, words: words), row["isNote"] as! Bool, "\(words): \(text)")
        }
    }

    func testNoteCases() throws {
        for row in try Self.cases("notes") {
            let text = row["text"] as! String
            XCTAssertEqual(NoteRules.isNote(text, words: NoteRules.wordLimit), row["isNote"] as! Bool, text)
            let parts = NoteRules.split(text)
            XCTAssertEqual(parts.title, row["title"] as? String, text)
            XCTAssertEqual(parts.body, row["body"] as? String, text)
        }
    }

    func testTaskProgressSuggestions() throws {
        for row in try Self.cases("task-progress") {
            XCTAssertEqual(TaskProgress.suggests(row["title"] as! String), row["expect"] as! Bool, row["title"] as! String)
        }
    }

    func testHabitColorCases() throws {
        for c in try Self.cases("habit-colors") {
            XCTAssertEqual(HabitRules.nextColor(c["existing"] as! [String]), c["expect"] as? String, c["name"] as? String ?? "")
        }
    }

    func testHabitCases() throws {
        let cases = try Self.cases("habits")
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as! String
            let habit = c["habit"] as! [String: Any]
            let rule = habit["frequencyRule"] as! String, target = habit["target"] as! Int
            let counts = (c["logs"] as! [[String: Any]]).reduce(into: [String: Int]()) { $0[$1["dayKey"] as! String, default: 0] += $1["count"] as! Int }
            let day = c["day"] as! String, weekStart = c["weekStart"] as! Int
            let expect = c["expect"] as! [String: Any]
            XCTAssertEqual(HabitRules.due(rule: rule, target: target, counts: counts, day: day, weekStart: weekStart), expect["due"] as? Bool, name)
            XCTAssertEqual(HabitRules.checked(rule: rule, target: target, counts: counts, day: day), expect["checked"] as? Bool, name)
            XCTAssertEqual(HabitRules.periodProgress(rule: rule, counts: counts, day: day, weekStart: weekStart), expect["progress"] as? Int, name)
            XCTAssertEqual(HabitRules.checkedDays(rule: rule, target: target, counts: counts, day: day), expect["lastSeven"] as? Int, name)
            if let slipped = expect["slipped"] as? Bool { XCTAssertEqual(HabitRules.slipped(rule: rule, counts: counts, day: day), slipped, name) }
        }
    }

    func testTodayCases() throws {
        for c in try Self.cases("today") {
            let name = c["name"] as! String, today = c["today"] as! String
            let day = c["day"] as? String ?? today
            let items = (c["items"] as! [[String: Any]]).map { i in
                (title: i["title"] as! String, item: TodayRules.Item(day: i["day"] as? String, completedDay: i["completedDay"] as? String, someday: i["someday"] as? Bool ?? false, deadline: i["deadline"] as? String))
            }
            XCTAssertEqual(items.filter { TodayRules.onDay($0.item, day: day, today: today) }.map(\.title), c["expect"] as! [String], name)
            XCTAssertEqual(items.filter { TodayRules.isOverdue($0.item, today: today) }.map(\.title), c["overdue"] as! [String], name)
        }
        XCTAssertEqual(TodayRules.overdueLabel("2026-10-20", today: "2026-10-22"), "from Tue")
    }

    func testRepeatCases() throws {
        for c in try Self.cases("repeats") {
            let name = c["name"] as! String, task = c["task"] as! [String: Any], expect = c["expect"] as! [String: Any]
            let next = try XCTUnwrap(RepeatRules.nextDays(day: task["day"] as? String, deadline: task["deadline"] as? String,
                                                          rule: task["repeat"] as? String, every: task["repeatEvery"] as? Int ?? 1,
                                                          completedDay: c["completedDay"] as! String), name)
            XCTAssertEqual(next.day, expect["day"] as? String, name)
            XCTAssertEqual(next.deadline, expect["deadline"] as? String, name)
            let id = RepeatRules.occurrenceID(UUID(uuidString: task["id"] as! String)!, day: (next.day ?? next.deadline)!)
            XCTAssertEqual(id.uuidString.lowercased(), expect["id"] as? String, name)
        }
        XCTAssertEqual(RepeatRules.label(rule: "weekly", every: 2), "Every 2 weeks")
        XCTAssertEqual(RepeatRules.choice(rule: "monthly", every: nil), "monthly:1")
        XCTAssertNil(RepeatRules.nextDays(day: "2026-11-27", deadline: nil, rule: "hourly", every: 1, completedDay: "2026-11-27"))
    }

    func testDeadlineCases() throws {
        for c in try Self.cases("deadlines") {
            let label = TodayRules.deadlineLabel(c["deadline"] as? String, today: c["today"] as! String)
            XCTAssertEqual(label?.text, c["text"] as? String, c["name"] as! String)
            XCTAssertEqual(label?.state.rawValue, c["state"] as? String, c["name"] as! String)
        }
        XCTAssertNil(TodayRules.deadlineLabel(nil, today: "2026-11-26"))
        XCTAssertNil(TodayRules.deadlineLabel("soon", today: "2026-11-26"))
    }

    func testQuickAddPhrases() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../shared/test-cases/quick-add.json").standardizedFileURL
        let table = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        // "now" is local wall-clock time, so the table holds in any time zone.
        let calendar = Calendar.current
        func wallClock(_ text: String) throws -> Date {
            let parts = text.split(whereSeparator: { "-T:".contains($0) }).map { Int($0)! }
            return try XCTUnwrap(calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4])))
        }
        let now = try wallClock(table["now"] as! String)
        for c in table["cases"] as! [[String: Any]] {
            let input = c["input"] as! String
            // A case may set its own "now" (bare hours depend on the time of day).
            let now = try c["now"].map { try wallClock($0 as! String) } ?? now
            var defaultDay = DefaultDay.today
            if let key = c["defaultDate"] as? String { defaultDay = key == "undated" ? .undated : .day(key) }
            let result = QuickAdd.parse(input, defaultDay: defaultDay, now: now, calendar: calendar, visibilityRules: [], shortcuts: [])
            let expect = c["expect"] as! [String: Any]
            XCTAssertEqual(result.kind.rawValue, expect["kind"] as? String, input)
            XCTAssertEqual(result.title, expect["title"] as? String, input)
            XCTAssertEqual(result.time, expect["time"] as? Int, input)
            XCTAssertEqual(result.schedule, expect["schedule"] as? String, input)
            XCTAssertEqual(result.someday, expect["someday"] as? Bool ?? false, input)
            XCTAssertEqual(result.list, expect["list"] as? String, input)
            if result.kind == .task { XCTAssertEqual(result.date, expect["date"] as? String, input) }
            if expect.keys.contains("deadline") { XCTAssertEqual(result.deadline, expect["deadline"] as? String, input) }
            if let steps = expect["steps"] as? [String] { XCTAssertEqual(result.steps, steps, input) }
            XCTAssertEqual(result.repeats, expect["repeat"] as? String, input)
            if result.kind == .task && !result.someday {
                XCTAssertEqual(result.every, expect["every"] as? Int ?? 1, input)
                XCTAssertEqual(result.duration, expect["duration"] as? Int, input)
            }
        }
        XCTAssertEqual(QuickAdd.describe(QuickAdd.parse("stretch weekdays 7am", now: now), now: now), "Habit · Weekdays · 7:00 AM")
        XCTAssertEqual(QuickAdd.describe(QuickAdd.parse("gym tomorrow 6pm #health", now: now), now: now), "Task · Tomorrow · 6:00 PM · List: health")
        XCTAssertEqual(QuickAdd.describe(QuickAdd.parse("learn piano someday", now: now), now: now), "Someday")
        XCTAssertEqual(QuickAdd.describe(QuickAdd.parse("Gifts: mum, dad, sis", now: now, visibilityRules: [], shortcuts: []), now: now), "Category · Today · 3 tasks")
        XCTAssertEqual(QuickAdd.describe(QuickAdd.parse("pay rent due tomorrow", now: now), now: now), "Task · Today · Due tomorrow")
    }

    @MainActor func testStepsBecomeCategories() throws {
        for c in try Self.cases("step-categories") {
            let name = c["name"] as! String, record = c["task"] as! [String: Any]
            let context = ModelContext(try Persistence.makeContainer(inMemory: true))
            for list in c["lists"] as! [[String: Any]] { try SyncRecords.apply(["key": "lists/" + (list["id"] as! String), "payload": list], context: context) }
            try SyncRecords.apply(["key": "tasks/" + (record["id"] as! String), "payload": record], context: context)
            try context.save()
            let id = UUID(uuidString: record["id"] as! String)!
            let changed = try Migrations.run(context)
            let tasks = try context.fetch(FetchDescriptor<PlannerTask>(sortBy: [SortDescriptor(\.sortOrder)]))
            guard let expect = c["expect"] as? [String: Any] else {
                XCTAssertEqual(changed, 0, name); XCTAssertEqual(tasks.map(\.id), [id], name); continue
            }
            XCTAssertEqual(changed, 1, name)
            XCTAssertEqual(try Migrations.run(context), 0, name)
            let lists = try context.fetch(FetchDescriptor<TaskList>()), category = expect["category"] as! [String: Any]
            XCTAssertEqual(lists.map { $0.id.uuidString }, [category["id"] as! String], name)
            XCTAssertEqual(lists.first?.name, category["name"] as? String, name)
            let own = tasks.first { $0.id == id }
            XCTAssertEqual(own != nil, expect["keepsTask"] as? Bool, name)
            if let own { XCTAssertEqual(own.listID, lists[0].id, name); XCTAssertEqual(own.subtasks, [], name) }
            let made = tasks.filter { $0.id != id }, wanted = expect["tasks"] as! [[String: Any]]
            XCTAssertEqual(made.map { $0.id.uuidString }, wanted.map { $0["id"] as! String }, name)
            XCTAssertEqual(made.map(\.title), wanted.map { $0["title"] as! String }, name)
            XCTAssertEqual(made.map(\.day), wanted.map { $0["day"] as? String }, name)
            XCTAssertEqual(made.map { $0.completedAt != nil }, wanted.map { $0["done"] as! Bool }, name)
            XCTAssertEqual(made.map(\.repeats), wanted.map { $0["repeat"] as? String }, name)
            XCTAssertTrue(made.allSatisfy { $0.listID == lists[0].id }, name)
        }
    }

    @MainActor func testQuickAddListMakesACategory() throws {
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        func parse(_ text: String) -> QuickAddResult { QuickAdd.parse(text, visibilityRules: [], shortcuts: []) }
        try QuickAddSaver.save(parse("Shopping: milk, eggs"), in: context)
        let list = try XCTUnwrap(try context.fetch(FetchDescriptor<TaskList>()).first)
        XCTAssertEqual(list.name, "Shopping")
        var tasks = try context.fetch(FetchDescriptor<PlannerTask>())
        XCTAssertEqual(Set(tasks.map(\.title)), ["milk", "eggs"])
        XCTAssertTrue(tasks.allSatisfy { $0.listID == list.id && $0.subtasks.isEmpty })
        // Into a category already chosen: one task, whole.
        try QuickAddSaver.save(parse("Dairy: butter, cream"), listID: list.id, in: context)
        tasks = try context.fetch(FetchDescriptor<PlannerTask>())
        XCTAssertEqual(tasks.count, 3); XCTAssertTrue(tasks.contains { $0.title == "Dairy: butter, cream" })
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskList>()), 1)
        // An old finished task with steps, reopened, becomes a category too.
        let old = PlannerTask(title: "Gravity"); old.subtasks = [Subtask(title: "mcp")]; old.completedAt = .now
        context.insert(old); try Mutations.save(context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskList>()), 1)
        try Mutations.toggle(old, in: context)
        XCTAssertTrue(try context.fetch(FetchDescriptor<TaskList>()).contains { $0.name == "Gravity" })
        tasks = try context.fetch(FetchDescriptor<PlannerTask>())
        XCTAssertTrue(tasks.contains { $0.title == "mcp" }); XCTAssertFalse(tasks.contains { $0.title == "Gravity" })
    }

    func testAbbreviationCases() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../shared/test-cases/shortcuts.json").standardizedFileURL
        let table = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let shortcuts = (table["shortcuts"] as! [[String: String]]).map { CaptureRules.Shortcut(abbr: $0["abbr"]!, text: $0["text"]!) }
        for c in table["expand"] as! [[String: String]] {
            XCTAssertEqual(CaptureRules.expand(c["input"]!, shortcuts: shortcuts), c["expect"]!, c["input"]!)
        }
        let parts = (table["now"] as! String).split(whereSeparator: { "-T:".contains($0) }).map { Int($0)! }
        let now = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4])))
        for c in table["cases"] as! [[String: Any]] {
            let input = c["input"] as! String, expect = c["expect"] as! [String: Any]
            let result = QuickAdd.parse(input, now: now, visibilityRules: [], shortcuts: shortcuts)
            XCTAssertEqual(result.title, expect["title"] as? String, input)
            XCTAssertEqual(result.date, expect["date"] as? String, input)
            XCTAssertEqual(result.time, expect["time"] as? Int, input)
            XCTAssertEqual(result.list, expect["list"] as? String, input)
        }
        XCTAssertEqual(CaptureRules.parseShortcuts("MTG = meeting\nbad line\ngs -> groceries #errands\nmtg = team meeting"),
                       [.init(abbr: "mtg", text: "team meeting"), .init(abbr: "gs", text: "groceries #errands")])
    }

    func testConsistencyCases() throws {
        for c in try Self.cases("consistency") {
            let logs = c["logs"] as! [[String: Any]]
            let habits = (c["habits"] as! [[String: Any]]).map { h in
                HabitRules.Entry(rule: h["frequencyRule"] as! String, target: h["target"] as! Int, createdDay: h["createdDay"] as? String,
                                 counts: logs.filter { $0["habitID"] as? String == h["id"] as? String }.reduce(into: [String: Int]()) { $0[$1["dayKey"] as! String, default: 0] += $1["count"] as! Int })
            }
            XCTAssertEqual(HabitRules.consistency(habits, day: c["day"] as! String), c["expect"] as! Double, accuracy: 1e-9, c["name"] as! String)
        }
    }

    @MainActor func testExportRoundTripAndCSVMatchWindows() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../shared/test-cases").standardizedFileURL
        let data = try Data(contentsOf: folder.appendingPathComponent("export-sample.json"))
        let sample = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        let original = NSTimeZone.default; defer { NSTimeZone.default = original }
        NSTimeZone.default = TimeZone(identifier: "UTC")! // The CSV has local times; the sample is checked in UTC.
        let records = try PlannerBackup.decode(data)
        let context = ModelContext(try Persistence.makeContainer(inMemory: true))
        for record in records { try SyncRecords.apply(record, context: context) }
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let exported = try PlannerBackup.encode(SyncRecords.snapshots(context), exportedAt: try XCTUnwrap(formatter.date(from: sample["exportedAt"] as! String)))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: exported) as? NSDictionary, sample)
        let csv = try String(contentsOf: folder.appendingPathComponent("export-sample.csv"), encoding: .utf8)
        XCTAssertEqual(PlannerBackup.tasksCSV(records), csv)
        // Importing never silently overwrites: the same file again is all "same"; an edit shows as changed.
        var current = try SyncRecords.snapshots(context)
        XCTAssertEqual(PlannerBackup.plan(current: current, records: records).same.count, records.count)
        let key = records[3]["key"] as! String
        var edited = try SyncRecords.object(current[key]!); edited["title"] = "Edited here"; current[key] = try SyncRecords.json(edited)
        let plan = PlannerBackup.plan(current: current, records: records)
        XCTAssertEqual(plan.changed.map { $0["key"] as! String }, [key])
    }

    func testCalendarArithmeticIgnoresDaylightSaving() {
        XCTAssertEqual(HabitRules.addDays("2026-03-07", 1), "2026-03-08")
        XCTAssertEqual(HabitRules.addDays("2026-11-01", 1), "2026-11-02")
        XCTAssertEqual(HabitRules.addDays("2026-03-01", -1), "2026-02-28")
        XCTAssertEqual(HabitRules.weekday("2026-10-19"), 1, "Monday")
    }

    /// shared/test-cases/rewards.json: things done, active days, badges and unlocked accents.
    func testRewardCases() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../shared/test-cases/rewards.json").standardizedFileURL
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        for row in cases {
            let name = row["name"] as? String ?? ""
            let tasks = (row["tasks"] as? [[String: Any]] ?? []).map { (completedDay: $0["completedDay"] as? String, isNote: $0["isNote"] as? Bool ?? false) }
            let logs = (row["logs"] as? [[String: Any]] ?? []).map { (dayKey: $0["dayKey"] as? String ?? "", count: $0["count"] as? Int ?? 0) }
            let expect = try XCTUnwrap(row["expect"] as? [String: Any])
            let metrics = Rewards.metrics(tasks: tasks, logs: logs)
            XCTAssertEqual(metrics.completions, expect["completions"] as? Int, name)
            XCTAssertEqual(metrics.activeDays, expect["activeDays"] as? Int, name)
            let earned = Rewards.earned(metrics)
            XCTAssertEqual(earned, expect["earned"] as? [String], name)
            XCTAssertEqual(Rewards.accents(earned: earned), expect["accents"] as? [String], name)
        }
        XCTAssertEqual(Rewards.eveningText(habitsLeft: 1, tasksLeft: 2), "1 habit and 2 tasks left today. Even one small one counts.")
        XCTAssertNil(Rewards.eveningText(habitsLeft: 0, tasksLeft: 0))
        for accent in Rewards.allAccents { XCTAssertNotNil(DesignTokens.accentFill[accent], accent) }
        // Nine accents: three to start with, six to earn; retired ones still have colours.
        XCTAssertEqual(RewardsData.freeAccents.count, 3)
        XCTAssertEqual(Rewards.allAccents.count, 9)
        for accent in RewardsData.retiredAccents { XCTAssertNotNil(DesignTokens.accentFill[accent], accent) }
    }

    func testLearnedProgressMatchesSharedCases() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../shared/test-cases/progress-learning.json").standardizedFileURL
        let table = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        for row in try XCTUnwrap(table["cases"] as? [[String: Any]]) {
            let history = (row["history"] as? [[String: Any]] ?? []).map { (title: $0["title"] as? String ?? "", tracking: $0["tracking"] as? Bool ?? false) }
            let learned = TaskProgress.learned(row["title"] as? String ?? "", history: history, ruleWords: row["rules"] as? [String] ?? [])
            XCTAssertEqual(learned?.rawValue, row["expect"] as? String, row["name"] as? String ?? "")
        }
    }
}
