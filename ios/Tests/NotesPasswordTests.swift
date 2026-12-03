import XCTest
import SwiftData
@testable import Orbit

/// The synced notes password: the same verifier as Windows (shared/test-cases/notes-password.json), synced
/// as a preferences record that never holds the password itself.
@MainActor final class NotesPasswordTests: XCTestCase {
    private let keys = ["notesPassword", "notesPasswordUpdatedAt", "notesPasswordTrusted"]
    private var saved: [String: Any] = [:]
    private var key: String { "preferences/" + NotesPassword.recordID.uuidString.lowercased() }

    override func setUp() {
        super.setUp()
        for name in keys { saved[name] = NotesPassword.defaults.object(forKey: name); NotesPassword.defaults.removeObject(forKey: name) }
    }
    override func tearDown() {
        for name in keys { NotesPassword.defaults.set(saved[name], forKey: name) }
        super.tearDown()
    }
    private func table() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../shared/test-cases/notes-password.json").standardizedFileURL
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testVerifierMatchesWindows() throws {
        let table = try table()
        XCTAssertEqual(NotesPassword.recordID.uuidString.lowercased(), table["recordID"] as? String)
        for row in try XCTUnwrap(table["cases"] as? [[String: Any]]) {
            let password = row["password"] as! String, salt = row["salt"] as! String, iterations = row["iterations"] as! Int
            XCTAssertEqual(NotesPassword.derive(password, salt: salt, iterations: iterations), row["hash"] as? String, password)
            let verifier = try XCTUnwrap(NotesPassword.Verifier(["salt": salt, "iterations": iterations, "hash": row["hash"]!]))
            XCTAssertTrue(NotesPassword.check(password, against: verifier))
            XCTAssertFalse(NotesPassword.check(password + " ", against: verifier))
        }
        for row in try XCTUnwrap(table["invalid"] as? [[String: Any]]) { XCTAssertNil(NotesPassword.Verifier(row), "\(row)") }
    }

    func testSettingAPasswordSyncsOnlyASaltedVerifier() throws {
        let container = try Persistence.makeContainer(inMemory: true)
        XCTAssertNil(try SyncRecords.preferenceSnapshots()[key], "nothing syncs until a password is set")
        let first = NotesPassword.create("orbit"), second = NotesPassword.create("orbit")
        XCTAssertNotEqual(first.salt, second.salt, "each password gets its own salt")
        XCTAssertEqual(first.iterations, NotesPassword.iterations)
        NotesPassword.save(first)
        try Mutations.save(container.mainContext, undoable: false)
        let payload = try XCTUnwrap(try SyncRecords.preferenceSnapshots()[key])
        XCTAssertFalse(payload.contains("orbit"))
        let entry = try XCTUnwrap(SyncRecords.entries([key], context: container.mainContext)[key])
        XCTAssertTrue(entry.dirty, "the verifier waits in the outbox to upload")
        let object = try SyncRecords.object(entry.payload)
        XCTAssertEqual(Set(object.keys), ["id", "password", "updatedAt"])
        XCTAssertTrue(NotesPassword.check("orbit", against: NotesPassword.Verifier(object["password"])))
        XCTAssertTrue(NotesPassword.trusted, "typed here, so Face ID may stand in for it")
    }

    func testPasswordFromAnotherDeviceOpensNotesHere() throws {
        let container = try Persistence.makeContainer(inMemory: true)
        NotesPassword.save(NotesPassword.create("old"))
        XCTAssertTrue(NotesPassword.trusted)
        let windows = try XCTUnwrap(table()["cases"] as? [[String: Any]])[0]
        let record: [String: Any] = ["key": key, "payload": ["id": NotesPassword.recordID.uuidString.lowercased(), "password": ["salt": windows["salt"]!, "iterations": windows["iterations"]!, "hash": windows["hash"]!], "updatedAt": 99_000.0]]
        try SyncRecords.apply(record, context: container.mainContext)
        XCTAssertTrue(NotesPassword.check(windows["password"] as! String, against: NotesPassword.current))
        XCTAssertFalse(NotesPassword.check("old", against: NotesPassword.current))
        XCTAssertFalse(NotesPassword.trusted, "a changed password must be typed once before Face ID opens notes")
        XCTAssertEqual(NotesPassword.updatedAt, 99_000)
        // A record carrying anything but a verifier is ignored; a removed password is honoured.
        try SyncRecords.apply(["key": key, "payload": ["id": NotesPassword.recordID.uuidString.lowercased(), "password": ["password": "orbit"], "updatedAt": 100_000.0]], context: container.mainContext)
        XCTAssertTrue(NotesPassword.check(windows["password"] as! String, against: NotesPassword.current))
        try SyncRecords.apply(["key": key, "payload": ["id": NotesPassword.recordID.uuidString.lowercased(), "password": NSNull(), "updatedAt": 101_000.0]], context: container.mainContext)
        XCTAssertNil(NotesPassword.current)
        XCTAssertTrue(try SyncRecords.preferenceSnapshots()[key]?.contains("\"password\":null") == true)
    }

    func testConcurrentChangesAskWhichToKeep() {
        func payload(_ password: String, _ time: Double) -> [String: Any] {
            ["id": NotesPassword.recordID.uuidString.lowercased(), "password": NotesPassword.create(password).json, "updatedAt": time]
        }
        let base = payload("first", 1), phone = payload("phone", 2), mac = payload("mac", 3)
        XCTAssertNil(SyncMerge.merge(local: phone, remote: mac, base: base), "never mixes one salt with another hash")
        XCTAssertEqual(SyncMerge.merge(local: phone, remote: base, base: base)?["password"] as? [String: AnyHashable], phone["password"] as? [String: AnyHashable])
        XCTAssertTrue(SyncMerge.summary(phone).hasPrefix("Notes password"))
    }

    func testBackupsCarryOnlyAValidVerifier() throws {
        NotesPassword.save(NotesPassword.create("orbit"))
        let data = try PlannerBackup.encode([key: try SyncRecords.json(NotesPassword.record())])
        XCTAssertEqual(try PlannerBackup.decode(data).count, 1)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var records = try XCTUnwrap(object["records"] as? [[String: Any]])
        var payload = try XCTUnwrap(records[0]["payload"] as? [String: Any])
        payload["password"] = ["password": "orbit"]; records[0]["payload"] = payload; object["records"] = records
        XCTAssertThrowsError(try PlannerBackup.decode(JSONSerialization.data(withJSONObject: object)))
    }
}
