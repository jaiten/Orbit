import Foundation
import CommonCrypto

/// The notes password, synced as one preferences record so a note locked on one device opens with the
/// same password on iPhone, Mac and Windows (windows/ui/notes-password.js; cases in
/// shared/test-cases/notes-password.json).
///
/// The password itself never leaves the device it was typed on: the record holds only a PBKDF2-SHA256
/// verifier — a random hex salt (its UTF-8 bytes are the PBKDF2 salt), the iteration count and the
/// derived 32 bytes as hex. `password` is null in the record once the password has been removed.
/// Until someone sets a password, locked notes open with Face ID or the passcode alone (NoteLock).
enum NotesPassword {
    static let recordID = UUID(uuidString: "00000000-0000-4000-8000-000000000005")!
    static let iterations = 210_000

    struct Verifier: Equatable, Codable {
        var salt: String
        var iterations: Int
        var hash: String
        var json: [String: Any] { ["salt": salt, "iterations": iterations, "hash": hash] }
        /// A hex salt and a 64-digit hex hash with a sane iteration count, and nothing else (no password).
        init?(_ value: Any?) {
            guard let value = value as? [String: Any], Set(value.keys).isSubset(of: ["salt", "iterations", "hash"]),
                  let salt = value["salt"] as? String, let iterations = value["iterations"] as? Int, let hash = value["hash"] as? String else { return nil }
            self.init(salt: salt, iterations: iterations, hash: hash)
            guard valid else { return nil }
        }
        init(salt: String, iterations: Int, hash: String) { self.salt = salt; self.iterations = iterations; self.hash = hash }
        var valid: Bool {
            func hex(_ text: String) -> Bool { !text.isEmpty && text.allSatisfy { "0123456789abcdef".contains($0) } }
            return (16...128).contains(salt.count) && hex(salt) && hash.count == 64 && hex(hash) && (10_000...10_000_000).contains(iterations)
        }
    }

    /// PBKDF2-HMAC-SHA256 of the UTF-8 password, salted with the salt string's UTF-8 bytes, as lowercase hex.
    static func derive(_ password: String, salt: String, iterations: Int = iterations) -> String {
        let saltBytes = Array(salt.utf8)
        var output = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, saltBytes, saltBytes.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &output, output.count)
        guard status == kCCSuccess else { return "" }
        return output.map { String(format: "%02x", $0) }.joined()
    }
    /// A new verifier for `password`, with a fresh random salt.
    static func create(_ password: String) -> Verifier {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess { bytes = (0..<16).map { _ in UInt8.random(in: 0...255) } }
        let salt = bytes.map { String(format: "%02x", $0) }.joined()
        return Verifier(salt: salt, iterations: iterations, hash: derive(password, salt: salt))
    }
    /// Whether `password` matches. Compares every digit, so timing says nothing.
    static func check(_ password: String, against verifier: Verifier?) -> Bool {
        guard let verifier, verifier.valid else { return false }
        let hash = Array(derive(password, salt: verifier.salt, iterations: verifier.iterations).utf8), expected = Array(verifier.hash.utf8)
        guard hash.count == expected.count else { return false }
        return zip(hash, expected).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    // Kept in the app's own defaults: only the app opens notes (widgets never show locked text).
    static var defaults: UserDefaults { .standard }
    private static let storageKey = "notesPassword", updatedKey = "notesPasswordUpdatedAt", trustedKey = "notesPasswordTrusted"
    /// The current verifier, nil when no password is set.
    static var current: Verifier? { Verifier(defaults.dictionary(forKey: storageKey)) }
    /// Milliseconds since 1970 when the password last changed; 0 if it never has (nothing to sync yet).
    static var updatedAt: Double { defaults.double(forKey: updatedKey) }

    /// Set (or, with nil, removed) on this device.
    static func save(_ verifier: Verifier?) {
        if let verifier { defaults.set(verifier.json, forKey: storageKey) } else { defaults.removeObject(forKey: storageKey) }
        defaults.set(max((Date.now.timeIntervalSince1970 * 1000).rounded(), updatedAt + 1), forKey: updatedKey)
        trust(verifier)
    }
    /// The synced record, as Windows writes it.
    static func record() -> [String: Any] {
        ["id": recordID.uuidString.lowercased(), "password": current?.json ?? NSNull(), "updatedAt": updatedAt]
    }
    /// A record a backup or another device may hold: a verifier, or null once removed.
    static func validRecord(_ payload: [String: Any]) -> Bool {
        (payload["id"] as? String)?.lowercased() == recordID.uuidString.lowercased() && (payload["password"] is NSNull || payload["password"] == nil || Verifier(payload["password"]) != nil)
    }
    /// Received from another device. An invalid verifier is ignored rather than locking notes for good.
    static func receive(_ payload: [String: Any]) {
        guard validRecord(payload) else { return }
        if let verifier = Verifier(payload["password"]) { defaults.set(verifier.json, forKey: storageKey) } else { defaults.removeObject(forKey: storageKey) }
        defaults.set(payload["updatedAt"] as? Double ?? 0, forKey: updatedKey)
    }

    /// Once the password has been typed on this iPhone, Face ID or the passcode may stand in for it until
    /// it changes (the verifier this device accepted is remembered, not the password).
    static var trusted: Bool { current.map { defaults.string(forKey: trustedKey) == $0.hash } ?? false }
    static func trust(_ verifier: Verifier?) {
        if let verifier { defaults.set(verifier.hash, forKey: trustedKey) } else { defaults.removeObject(forKey: trustedKey) }
    }
}
