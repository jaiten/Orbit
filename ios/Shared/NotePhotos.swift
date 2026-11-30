import Foundation
#if os(macOS)
import AppKit
typealias OrbitNoteImage = NSImage
#else
import UIKit
typealias OrbitNoteImage = UIImage
#endif

struct NotePhoto: Codable, Identifiable, Equatable {
    var id: String
    var contentType = "image/jpeg"
    var position: String? = nil
    var wrap: String? = nil
}

extension PlannerTask {
    var photos: [NotePhoto] {
        get { photoData.flatMap { try? JSONDecoder().decode([NotePhoto].self, from: Data($0.utf8)) } ?? [] }
        set { photoData = newValue.isEmpty ? nil : (try? JSONEncoder().encode(newValue)).flatMap { String(data: $0, encoding: .utf8) } }
    }
}

enum NotePhotos {
    /// Keep desktop photo anchors attached to the same surrounding text after an iPhone edit.
    static func reanchor(_ photos: [NotePhoto], from old: String, to new: String) -> [NotePhoto] {
        let before = old as NSString, after = new as NSString
        var start = 0, suffix = 0
        while start < min(before.length, after.length), before.character(at: start) == after.character(at: start) { start += 1 }
        while suffix < min(before.length, after.length) - start,
              before.character(at: before.length - suffix - 1) == after.character(at: after.length - suffix - 1) { suffix += 1 }
        let oldEnd = before.length - suffix, newEnd = after.length - suffix
        return photos.map { photo in
            var result = photo
            if let value = photo.position.flatMap(Int.init) {
                let adjusted = value <= start ? value : value >= oldEnd ? value + after.length - before.length : newEnd
                result.position = String(max(0, min(after.length, adjusted)))
            }
            return result
        }
    }
    static let bucket = "orbit-note-photos"
    static var directory: URL {
        #if os(macOS)
        return Persistence.localDirectory.appendingPathComponent("note-photos", isDirectory: true)
        #else
        let group = Bundle.main.object(forInfoDictionaryKey: "OrbitAppGroup") as? String ?? "group.com.jaiten.orbit.shared"
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("note-photos", isDirectory: true)
        #endif
    }
    static func file(_ id: String) throws -> URL {
        guard UUID(uuidString: id) != nil, id == id.lowercased() else { throw CocoaError(.fileReadInvalidFileName) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(id + ".jpg")
    }
    #if !os(macOS)
    static func save(_ image: UIImage) throws -> NotePhoto {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let scale = min(1, 1600 / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = resized.jpegData(compressionQuality: 0.8), data.count <= 2_097_152 else { throw CocoaError(.fileWriteOutOfSpace) }
        let photo = NotePhoto(id: UUID().uuidString.lowercased())
        try cache(data, id: photo.id)
        return photo
    }
    #endif
    static func cache(_ data: Data, id: String) throws {
        guard data.count <= 2_097_152, data.starts(with: [0xff, 0xd8]), OrbitNoteImage(data: data) != nil else { throw CocoaError(.fileReadCorruptFile) }
        #if os(macOS)
        try data.write(to: file(id), options: .atomic)
        #else
        try data.write(to: file(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #endif
    }
    static func local(_ id: String) -> OrbitNoteImage? {
        guard let file = try? file(id) else { return nil }
        return OrbitNoteImage(contentsOfFile: file.path)
    }
    static func backupFiles(_ records: [[String: Any]]) throws -> [String: String] {
        var result: [String: String] = [:]
        for record in records {
            let payload = record["payload"] as? [String: Any] ?? [:]
            for photo in payload["photos"] as? [[String: String]] ?? [] {
                guard let id = photo["id"] else { throw CocoaError(.coderReadCorrupt) }
                result[id] = try Data(contentsOf: file(id)).base64EncodedString()
            }
        }
        return result
    }
    static func restoreFiles(_ files: [String: String], records: [[String: Any]]) throws {
        for record in records {
            let payload = record["payload"] as? [String: Any] ?? [:]
            for photo in payload["photos"] as? [[String: String]] ?? [] {
                guard let id = photo["id"], let value = files[id] else { continue }
                guard let data = Data(base64Encoded: value) else { throw CocoaError(.fileReadCorruptFile) }
                let location = try file(id)
                if FileManager.default.fileExists(atPath: location.path) {
                    guard try Data(contentsOf: location) == data else { throw CocoaError(.fileWriteFileExists) }
                } else { try cache(data, id: id) }
            }
        }
    }
    static func eraseLocal() { try? FileManager.default.removeItem(at: directory) }
}
