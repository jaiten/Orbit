import Foundation
import WidgetKit

// Reads one message from the Electron main process and never carries account credentials.
struct Request: Decodable {
    var snapshot: WidgetSnapshot?
    var acknowledged: [UUID]
}

do {
    let decoder = JSONDecoder()
    let request = try decoder.decode(Request.self, from: FileHandle.standardInput.readDataToEndOfFile())
    let folder = try WidgetExchange.folder()
    if let snapshot = request.snapshot {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let encoded = try encoder.encode(snapshot)
        let url = folder.appendingPathComponent(WidgetExchange.snapshotName)
        if (try? Data(contentsOf: url)) != encoded {
            try encoded.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    let actions = try WidgetExchange.actionFolder()
    for id in request.acknowledged {
        try? FileManager.default.removeItem(at: actions.appendingPathComponent(id.uuidString + ".json"))
    }
    let pending = try FileManager.default.contentsOfDirectory(at: actions, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .prefix(100)
        .compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? decoder.decode(WidgetAction.self, from: $0) }
        }
    FileHandle.standardOutput.write(try JSONEncoder().encode(pending))
} catch {
    fputs("Orbit widget data is unavailable.\n", stderr)
    exit(1)
}
