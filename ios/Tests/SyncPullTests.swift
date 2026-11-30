import XCTest
import SwiftData
@testable import Orbit

/// A stand-in for the orbit_records REST endpoint: just the filters SyncPull sends, with counts of what it served.
final class FakeRecordServer: @unchecked Sendable {
    var rows: [[String: Any]] = []
    /// False: the server predates the updated_at column (migration not applied).
    var stamps = true
    private(set) var served = 0, requests = 0
    private var clock = Date(timeIntervalSince1970: 1_790_000_000)

    static func stamp(_ date: Date) -> String {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let micros = Int((date.timeIntervalSince1970 - floor(date.timeIntervalSince1970)) * 1_000_000)
        return format.string(from: date) + String(format: ".%06d+00:00", micros)
    }
    /// Writes a record as orbit_put would: next revision, stamped `at` (default: five minutes after the last write).
    @discardableResult func put(_ key: String, title: String = "Task", deleted: Bool = false, at date: Date? = nil) -> String {
        clock = date ?? clock.addingTimeInterval(300)
        let id = String(key.split(separator: "/").last!)
        let revision = ((rows.first { $0["key"] as? String == key })?["revision"] as? Int ?? 0) + 1
        rows.removeAll { $0["key"] as? String == key }
        let stamp = Self.stamp(clock)
        rows.append(["key": key, "revision": revision, "deleted": deleted, "mutation": UUID().uuidString.lowercased(),
                     "payload": ["id": id, "title": title], "updated_at": stamp])
        return stamp
    }
    func advance(_ seconds: TimeInterval) { clock = clock.addingTimeInterval(seconds) }
    func resetCounts() { served = 0; requests = 0 }

    func get(_ path: String) throws -> Any {
        requests += 1
        let items = URLComponents(string: "https://example.invalid/rest/v1/" + path)!.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let select = value("select") ?? "*", order = value("order") ?? ""
        if !stamps && (select.contains("updated_at") || order.contains("updated_at") || value("updated_at") != nil) {
            throw SyncPull.HTTPError(status: 400, code: "42703", message: "column orbit_records.updated_at does not exist")
        }
        var result = rows
        if let filter = value("updated_at") {
            XCTAssertTrue(filter.hasPrefix("gte."))
            let from = try XCTUnwrap(SyncPull.date(String(filter.dropFirst(4))))
            result = result.filter { SyncPull.date($0["updated_at"] as! String)! >= from }
        }
        if let filter = value("key") {
            XCTAssertTrue(filter.hasPrefix("in.("))
            let keys = Set(filter.dropFirst(4).dropLast().split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) })
            result = result.filter { keys.contains($0["key"] as! String) }
        }
        if order.hasPrefix("updated_at") {
            result.sort { a, b in
                let x = SyncPull.date(a["updated_at"] as! String)!, y = SyncPull.date(b["updated_at"] as! String)!
                return x != y ? x < y : (a["key"] as! String) < (b["key"] as! String)
            }
        } else if order.hasPrefix("key") { result.sort { ($0["key"] as! String) < ($1["key"] as! String) } }
        let offset = Int(value("offset") ?? "0")!, limit = Int(value("limit") ?? "100000")!
        result = Array(result.dropFirst(offset).prefix(limit))
        if select != "*" {
            let columns = select.split(separator: ",").map(String.init)
            result = result.map { row in row.filter { columns.contains($0.key) } }
        }
        served += result.count
        return result
    }
    var getter: SyncPull.Get { { [self] path in try self.get(path) } }
}

final class SyncPullTests: XCTestCase {
    private func keys(_ rows: [[String: Any]]) -> [String] { rows.map { $0["key"] as! String } }
    private func revisions(_ server: FakeRecordServer) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: server.rows.map { ($0["key"] as! String, $0["revision"] as! Int) })
    }

    /// Before/after: with 2,000 records and 3 changed elsewhere, the old pass (the full check, which every
    /// pass used to run) reads 2,003 rows; the incremental pass reads just the 3.
    func testIncrementalPullReadsOnlyChangedRecords() async throws {
        let server = FakeRecordServer()
        for index in 0..<2000 { server.put("tasks/" + String(format: "%08d-0000-4000-8000-000000000000", index)) }
        let first = try await SyncPull.full(known: [:], isCalendar: { _ in false }, get: server.getter)
        XCTAssertEqual(first.listed, 2000); XCTAssertEqual(first.fetched, 2000)
        XCTAssertEqual(first.cursor, server.rows.last?["updated_at"] as? String)
        var known = revisions(server)

        server.advance(600)
        server.put("tasks/00000005-0000-4000-8000-000000000000", title: "Edited")
        server.put("tasks/00000007-0000-4000-8000-000000000000", deleted: true)
        server.put("habits/aaaaaaaa-0000-4000-8000-000000000000", title: "New habit")

        server.resetCounts()
        let before = try await SyncPull.full(known: known, isCalendar: { _ in false }, get: server.getter)
        let readBefore = server.served
        XCTAssertEqual(before.fetched, 3); XCTAssertEqual(readBefore, 2001 + 3)

        server.resetCounts()
        let after = try await SyncPull.changes(since: try XCTUnwrap(first.cursor), get: server.getter)
        let readAfter = server.served
        let newer = after.rows.filter { ($0["revision"] as! Int) > (known[$0["key"] as! String] ?? 0) }
        XCTAssertEqual(Set(keys(newer)), ["tasks/00000005-0000-4000-8000-000000000000", "tasks/00000007-0000-4000-8000-000000000000", "habits/aaaaaaaa-0000-4000-8000-000000000000"])
        // The three changes, plus the previous cursor's own record inside the overlap (skipped when applied).
        XCTAssertEqual(after.listed, 0); XCTAssertEqual(readAfter, 4); XCTAssertEqual(server.requests, 1)
        XCTAssertEqual(after.rows.first { $0["key"] as? String == "tasks/00000007-0000-4000-8000-000000000000" }?["deleted"] as? Bool, true, "tombstones arrive like any change")
        XCTAssertEqual(after.cursor, server.rows.last?["updated_at"] as? String)
        print("SyncPull records read per pass: before=\(readBefore) after=\(readAfter)")

        // Nothing new: the next pass reads only the record inside the overlap window, which is already here.
        known = revisions(server)
        server.resetCounts()
        let idle = try await SyncPull.changes(since: try XCTUnwrap(after.cursor), get: server.getter)
        XCTAssertEqual(server.served, 1); XCTAssertEqual(idle.cursor, after.cursor)
        XCTAssertTrue(idle.rows.allSatisfy { ($0["revision"] as! Int) <= (known[$0["key"] as! String] ?? 0) })
    }

    /// A write that commits a moment after a later one carries the earlier stamp; the overlap still finds it.
    func testOverlapPicksUpLateCommits() async throws {
        let server = FakeRecordServer()
        let cursor = server.put("tasks/11111111-0000-4000-8000-000000000000")
        let late = SyncPull.date(cursor)!.addingTimeInterval(-3)
        server.put("tasks/22222222-0000-4000-8000-000000000000", at: late)
        let result = try await SyncPull.changes(since: cursor, get: server.getter)
        XCTAssertTrue(keys(result.rows).contains("tasks/22222222-0000-4000-8000-000000000000"))
        XCTAssertEqual(result.cursor, cursor, "an older stamp never moves the cursor back")
    }

    /// Pages continue from the last stamp, even when a whole page shares one stamp, and read every row once.
    func testPagesThroughManyChangesAndSharedStamps() async throws {
        let server = FakeRecordServer()
        let cursor = server.put("lists/00000000-0000-4000-8000-000000000000")
        server.advance(300)
        let shared = Date(timeIntervalSince1970: SyncPull.date(cursor)!.timeIntervalSince1970 + 400)
        for index in 0..<700 { server.put("tasks/" + String(format: "%08d-0000-4000-8000-000000000000", index), at: shared) }
        server.advance(1)
        for index in 0..<600 { server.put("habits/" + String(format: "%08d-0000-4000-8000-000000000000", index)) }
        let result = try await SyncPull.changes(since: cursor, get: server.getter)
        XCTAssertEqual(result.fetched, 1300 + 1, "every changed row, plus the cursor's own row inside the overlap")
        XCTAssertEqual(Set(keys(result.rows)).count, result.fetched)
        XCTAssertEqual(result.cursor, server.rows.last?["updated_at"] as? String)
    }

    /// Before the migration the server has no stamps: the pull keeps to the full check, as before.
    func testWithoutServerStampsFallsBackToFullCheck() async throws {
        let server = FakeRecordServer(); server.stamps = false
        server.put("tasks/11111111-0000-4000-8000-000000000000")
        server.put("calendars/33333333-0000-4000-8000-000000000000")
        do { _ = try await SyncPull.changes(since: "2026-11-29T10:00:00+00:00", get: server.getter); XCTFail("expected an error") }
        catch { XCTAssertTrue(SyncPull.missingStamps(error)) }
        let full = try await SyncPull.full(known: [:], isCalendar: { CalendarShare.owns($0) }, get: server.getter)
        XCTAssertEqual(keys(full.rows), ["tasks/11111111-0000-4000-8000-000000000000"], "calendar records are left to CalendarShare")
        XCTAssertEqual(full.calendarRevisions, ["calendars/33333333-0000-4000-8000-000000000000": 1])
        XCTAssertNil(full.cursor)
        XCTAssertTrue(SyncPull.needsFull(cursor: full.cursor, lastFull: .now))
        XCTAssertFalse(SyncPull.missingStamps(SyncPull.HTTPError(status: 500, code: nil, message: "down")))
    }

    func testFullCheckRunsFirstThenRarely() {
        let now = Date()
        XCTAssertTrue(SyncPull.needsFull(cursor: nil, lastFull: nil, now: now))
        XCTAssertTrue(SyncPull.needsFull(cursor: "2026-11-29T10:00:00+00:00", lastFull: nil, now: now))
        XCTAssertFalse(SyncPull.needsFull(cursor: "2026-11-29T10:00:00+00:00", lastFull: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(SyncPull.needsFull(cursor: "2026-11-29T10:00:00+00:00", lastFull: now.addingTimeInterval(-7 * 3600), now: now))
        XCTAssertTrue(SyncPull.needsFull(cursor: "2026-11-29T10:00:00+00:00", lastFull: now.addingTimeInterval(60), now: now), "a clock moved back")
        let defaults = UserDefaults(suiteName: "SyncPullTests")!
        let cursor = SyncCursor(user: "alice", defaults: defaults)
        cursor.cursor = "2026-11-29T10:00:00+00:00"; cursor.lastFull = now
        XCTAssertEqual(SyncCursor(user: "alice", defaults: defaults).cursor, "2026-11-29T10:00:00+00:00")
        XCTAssertNil(SyncCursor(user: "bob", defaults: defaults).cursor, "each account keeps its own cursor")
        cursor.reset(); XCTAssertNil(cursor.cursor); XCTAssertNil(cursor.lastFull)
    }

    func testStampsParseCompareAndEscape() throws {
        let micro = try XCTUnwrap(SyncPull.date("2026-11-29T10:15:30.123456+00:00"))
        XCTAssertEqual(micro.timeIntervalSince1970, try XCTUnwrap(SyncPull.date("2026-11-29T10:15:30Z")).timeIntervalSince1970 + 0.123456, accuracy: 0.000001)
        XCTAssertEqual(SyncPull.date("2026-11-29 12:15:30.5+02:00"), SyncPull.date("2026-11-29T10:15:30.5Z"))
        XCTAssertEqual(SyncPull.stamp(micro), "2026-11-29T10:15:30.123Z")
        XCTAssertEqual(SyncPull.later("2026-11-29T10:15:30.1+00:00", "2026-11-29T11:15:30+02:00"), "2026-11-29T10:15:30.1+00:00")
        XCTAssertEqual(SyncPull.later(nil, "2026-11-29T10:15:30+00:00"), "2026-11-29T10:15:30+00:00")
        XCTAssertEqual(SyncPull.escape("2026-11-29T10:15:30+00:00"), "2026-11-29T10:15:30%2B00:00")
    }
}

/// The local full check reads off the main thread and records only what differs.
@MainActor final class SyncLocalCheckTests: XCTestCase {
    func testLocalCheckFindsOnlyUnrecordedChanges() async throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let context = container.mainContext
        let kept = PlannerTask(title: "Recorded"), gone = PlannerTask(title: "Deleted quietly")
        context.insert(kept); context.insert(gone); context.insert(Habit(title: "Read")); try Mutations.save(context)
        for entry in try context.fetch(FetchDescriptor<SyncEntry>()) { entry.dirty = false }
        try context.save()

        var found = try await SyncRecords.candidates(in: container)
        XCTAssertTrue(found.changed.isEmpty && found.removed.isEmpty, "everything recorded: nothing to do")
        XCTAssertEqual(try SyncRecords.captureCandidates(context, changed: found.changed, removed: found.removed), 0)

        // Edits that skipped Mutations.save (the safety net's job).
        kept.title = "Renamed"; let added = PlannerTask(title: "Added"); context.insert(added); context.delete(gone)
        try context.save()
        found = try await SyncRecords.candidates(in: container)
        let key = { (task: PlannerTask) in "tasks/" + task.id.uuidString.lowercased() }
        XCTAssertEqual(found.changed, [key(kept), key(added)])
        XCTAssertEqual(found.removed, [key(gone)])

        // An edit between the read and the write wins: the key is re-read on the main context.
        kept.title = "Renamed again"
        XCTAssertEqual(try SyncRecords.captureCandidates(context, changed: found.changed, removed: found.removed), 3)
        let entries = try SyncRecords.entries([key(kept), key(added), key(gone)], context: context)
        XCTAssertTrue(try XCTUnwrap(entries[key(kept)]).payload.contains("Renamed again"))
        XCTAssertTrue(try XCTUnwrap(entries[key(added)]).dirty)
        XCTAssertTrue(try XCTUnwrap(entries[key(gone)]).tombstone)
        try context.save()
        found = try await SyncRecords.candidates(in: container)
        XCTAssertTrue(found.changed.isEmpty && found.removed.isEmpty)
    }
}
