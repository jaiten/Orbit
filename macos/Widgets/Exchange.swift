import Foundation
import WidgetKit

struct WidgetSnapshot: Codable {
    struct Item: Codable, Identifiable {
        var id: UUID
        var title: String
        var subtitle: String
        var habit: Bool
        var count: Int
    }

    struct Habit: Codable, Identifiable {
        var id: UUID
        var title: String
        var color: String
        var values: [Double]
        var scheduled: [Bool]
    }

    struct Focus: Codable {
        var title: String
        var startedAt: Double
        var endsAt: Double

        var start: Date { Date(timeIntervalSince1970: startedAt / 1_000) }
        var end: Date { Date(timeIntervalSince1970: endsAt / 1_000) }
    }

    var generation: String
    var day: String
    var nextDay: Double
    var accent: String
    var range: Int
    var items: [Item]
    var remaining: Int
    var done: Int
    var total: Int
    var habitsDone: Int
    var habitsTotal: Int
    var habits: [Habit]
    var consistency: [Double]
    var focus: Focus?

    var isCurrent: Bool { Date.now.timeIntervalSince1970 * 1_000 < nextDay }

    func progress(for selected: [Habit]) -> [Double] {
        consistency.indices.map { index in
            let due = selected.filter { $0.scheduled.indices.contains(index) && $0.scheduled[index] }
            guard !due.isEmpty else { return 0 }
            return due.reduce(0) { $0 + ($1.values.indices.contains(index) ? $1.values[index] : 0) } / Double(due.count)
        }
    }
}

struct WidgetAction: Codable, Identifiable {
    var id: UUID
    var generation: String
    var day: String
    var item: UUID
    var habit: Bool
    var count: Int
}

enum WidgetExchange {
    static let group = "5T6K789X4T.orbit.widgets"
    static let snapshotName = "WidgetSnapshot.json"

    static func folder() throws -> URL {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }

    static func snapshot() -> WidgetSnapshot? {
        guard let folder = try? folder(),
              let data = try? Data(contentsOf: folder.appendingPathComponent(snapshotName)) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    static func actionFolder() throws -> URL {
        let url = try folder().appendingPathComponent("WidgetActions", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return url
    }

    static func enqueue(_ action: WidgetAction) throws {
        let url = try actionFolder().appendingPathComponent(action.id.uuidString + ".json")
        try JSONEncoder().encode(action).write(to: url, options: .atomic)
    }
}
