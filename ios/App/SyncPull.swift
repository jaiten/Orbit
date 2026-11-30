import Foundation

/// How a sync pass asks the server for other devices' changes. The same rules run on Windows (windows/sync.cjs).
///
/// - Normally a pass asks only for records stamped (`updated_at`) at or after the newest stamp it has seen,
///   less `overlap`, so a write that committed a moment after a later stamp still arrives. Deleted records
///   keep their row as a tombstone and arrive the same way. Records already at that revision are skipped
///   by the receiver, so the overlap costs nothing but a few repeats.
/// - Rarely (first sync, every `fullInterval`, or while the server has no stamps) a full check lists every
///   key and revision and downloads only those newer than this device's copy. Its newest stamp becomes the cursor.
///
/// Everything here runs off the main thread; only applying the returned rows touches the planner.
enum SyncPull {
    static let pageSize = 500
    static let listPageSize = 1000
    static let overlap: TimeInterval = 120
    static let fullInterval: TimeInterval = 6 * 3600

    /// One GET under /rest/v1/ ("orbit_records?select=…"), returning the decoded JSON.
    typealias Get = @Sendable (String) async throws -> Any

    struct Result {
        /// Full records to apply (calendar records included; the caller decides what to do with them).
        var rows: [[String: Any]] = []
        /// Light key/revision rows read by a full check.
        var listed = 0
        /// The newest server stamp seen, nil when the server has none (no stamps yet).
        var cursor: String?
        /// Calendar keys and revisions, filled by a full check only.
        var calendarRevisions: [String: Int] = [:]
        var full = false
        var fetched: Int { rows.count }
    }

    /// A server error, with Postgres' code when PostgREST sent one.
    struct HTTPError: LocalizedError {
        var status: Int, code: String?, message: String
        var errorDescription: String? { message }
    }

    /// The server has no `updated_at` column yet (migration 20261129120000 not applied).
    static func missingStamps(_ error: Error) -> Bool {
        guard let error = error as? HTTPError, error.status == 400 else { return false }
        return error.code == "42703" || error.message.contains("updated_at")
    }

    /// Whether a pass should run the full check instead of asking for changes.
    static func needsFull(cursor: String?, lastFull: Date?, now: Date = .now) -> Bool {
        guard cursor != nil, let lastFull else { return true }
        return now.timeIntervalSince(lastFull) > fullInterval || now < lastFull
    }

    /// Records changed since `cursor`, in stamp order, a page at a time.
    static func changes(since cursor: String, get: Get) async throws -> Result {
        guard let from = date(cursor) else { throw HTTPError(status: 0, code: nil, message: "Bad sync cursor") }
        var result = Result(cursor: cursor)
        var lower = stamp(from.addingTimeInterval(-overlap)), skip = 0
        while true {
            let query = "orbit_records?select=*&updated_at=gte." + escape(lower) + "&order=updated_at.asc,key.asc&limit=\(pageSize)&offset=\(skip)"
            guard let rows = try await get(query) as? [[String: Any]] else { throw HTTPError(status: 0, code: nil, message: "Unexpected sync reply") }
            result.rows += rows
            for row in rows { result.cursor = later(result.cursor, row["updated_at"] as? String) }
            guard rows.count == pageSize, let last = rows.last?["updated_at"] as? String else { break }
            // Next page: from the last stamp, skipping the rows with that exact stamp already read.
            let same = rows.reduce(0) { $0 + (($1["updated_at"] as? String) == last ? 1 : 0) }
            if last == lower { skip += same } else { lower = last; skip = same }
        }
        return result
    }

    /// The full check: every key and revision, then only the records newer than `known` (this device's
    /// revisions). Calendar keys are listed in `calendarRevisions` and never downloaded here.
    static func full(known: [String: Int], isCalendar: @Sendable (String) -> Bool, get: Get) async throws -> Result {
        var result = Result(full: true)
        var stale: [String] = [], offset = 0, stamps = true
        while true {
            let columns = stamps ? "key,revision,updated_at" : "key,revision"
            let rows: [[String: Any]]
            do {
                guard let page = try await get("orbit_records?select=\(columns)&order=key.asc&limit=\(listPageSize)&offset=\(offset)") as? [[String: Any]] else { throw HTTPError(status: 0, code: nil, message: "Unexpected sync reply") }
                rows = page
            } catch where stamps && offset == 0 && missingStamps(error) { stamps = false; continue }
            result.listed += rows.count
            for row in rows {
                guard let key = row["key"] as? String, let revision = row["revision"] as? Int else { continue }
                result.cursor = later(result.cursor, row["updated_at"] as? String)
                if isCalendar(key) { result.calendarRevisions[key] = revision }
                else if revision > (known[key] ?? 0) { stale.append(key) }
            }
            if rows.count < listPageSize { break }; offset += listPageSize
        }
        if stale.count > 400 {
            // Mostly new to this device (a first sync): whole pages are fewer requests than batches of keys.
            let wanted = Set(stale)
            var page = 0
            while true {
                guard let rows = try await get("orbit_records?select=*&order=key.asc&limit=\(pageSize)&offset=\(page)") as? [[String: Any]] else { throw HTTPError(status: 0, code: nil, message: "Unexpected sync reply") }
                result.rows += rows.filter { wanted.contains($0["key"] as? String ?? "") }
                if rows.count < pageSize { break }; page += pageSize
            }
        } else {
            for start in stride(from: 0, to: stale.count, by: 80) {
                let list = stale[start..<min(start + 80, stale.count)].map { "\"" + $0 + "\"" }.joined(separator: ",")
                guard let rows = try await get("orbit_records?select=*&key=in." + escape("(" + list + ")")) as? [[String: Any]] else { throw HTTPError(status: 0, code: nil, message: "Unexpected sync reply") }
                result.rows += rows
            }
        }
        return result
    }

    /// A PostgREST stamp ("2026-11-29T10:15:30.123456+00:00") as a date.
    static func date(_ text: String) -> Date? {
        var text = text.replacingOccurrences(of: " ", with: "T"), fraction = 0.0
        if let dot = text.firstIndex(of: ".") {
            let end = text[text.index(after: dot)...].firstIndex { !$0.isNumber } ?? text.endIndex
            fraction = Double("0" + text[dot..<end]) ?? 0
            text.removeSubrange(dot..<end)
        }
        let format = ISO8601DateFormatter(); format.formatOptions = [.withInternetDateTime]
        return format.date(from: text).map { $0.addingTimeInterval(fraction) }
    }
    /// A date as a stamp the server compares with (UTC, milliseconds, rounded down).
    static func stamp(_ date: Date) -> String {
        let format = ISO8601DateFormatter(); format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        format.timeZone = TimeZone(identifier: "UTC")
        return format.string(from: Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded(.down) / 1000))
    }
    /// The later of two stamps (by time, not text, since offsets may differ).
    static func later(_ a: String?, _ b: String?) -> String? {
        guard let a, let dateA = date(a) else { return b.flatMap { date($0) == nil ? nil : $0 } }
        guard let b, let dateB = date(b) else { return a }
        return dateB > dateA ? b : a
    }
    /// A query value: only unreserved characters stay, so "+" in an offset isn't read as a space.
    static func escape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:")) ?? value
    }
}

/// The pull cursor and when the last full check ran, per account, kept across launches.
struct SyncCursor {
    let user: String
    var defaults: UserDefaults = .standard
    var cursor: String? {
        get { defaults.string(forKey: "sync.cursor." + user) }
        nonmutating set { defaults.set(newValue, forKey: "sync.cursor." + user) }
    }
    var lastFull: Date? {
        get { defaults.object(forKey: "sync.full." + user) as? Date }
        nonmutating set { defaults.set(newValue, forKey: "sync.full." + user) }
    }
    /// Forgets both, so the next pass runs the full check (local data erased, or a new sign-in).
    func reset() { cursor = nil; lastFull = nil }
}

/// GETs for the pull, made and decoded off the main thread.
struct RestTransport: Sendable {
    let base: String, key: String, token: String
    func get(_ path: String) async throws -> Any {
        var request = URLRequest(url: URL(string: base + "/rest/v1/" + path)!); request.timeoutInterval = 20
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let value: Any = data.isEmpty ? [:] : try JSONSerialization.jsonObject(with: data)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let error = value as? [String: Any]
            throw SyncPull.HTTPError(status: (response as? HTTPURLResponse)?.statusCode ?? 0, code: error?["code"] as? String,
                                     message: error?["message"] as? String ?? "Couldn’t reach sync. Your changes are saved locally.")
        }
        return value
    }
}
