import SwiftData
import XCTest
@testable import OrbitNative

final class SharedRecordTests: XCTestCase {
    @MainActor func testNativePlannerUsesTheSameRecordsAsIOS() async throws {
        let source = try Persistence.makeContainer(inMemory: true)
        let peer = try Persistence.makeContainer(inMemory: true)
        let task = PlannerTask(title: "Plan the week")
        task.tags = ["work"]
        task.subtasks = [Subtask(title: "Pick a day", completed: true)]
        task.deadline = "2026-12-04"
        try TodayRules.moveToSomeday(task, in: source.mainContext)
        source.mainContext.insert(task)
        try QuickAddSaver.saveNote("Bring the list.", title: "Weekend", in: source.mainContext)
        let habit = Habit(title: "Read")
        source.mainContext.insert(habit)
        try Mutations.log(habit, at: PlannerLogic.todayDate, in: source.mainContext)
        let entries = try source.mainContext.fetch(FetchDescriptor<SyncEntry>())
        XCTAssertEqual(entries.count, 5)
        XCTAssertTrue(entries.allSatisfy(\.dirty))

        for entry in entries {
            try SyncRecords.apply(["key": entry.key, "payload": try SyncRecords.object(entry.payload)], context: peer.mainContext)
        }
        try peer.mainContext.save()
        let copiedTasks = try peer.mainContext.fetch(FetchDescriptor<PlannerTask>())
        let copied = try XCTUnwrap(copiedTasks.first { $0.id == task.id })
        XCTAssertEqual(copied.listID, TodayRules.somedayID)
        XCTAssertEqual(copied.deadline, "2026-12-04")
        XCTAssertEqual(copied.subtasks, task.subtasks)
        XCTAssertEqual(copied.tags, ["work"])
        XCTAssertEqual(copiedTasks.first(where: \.note)?.notes, "Bring the list.")
        XCTAssertEqual(try peer.mainContext.fetch(FetchDescriptor<HabitLog>()).first?.count, 1)
    }
}
