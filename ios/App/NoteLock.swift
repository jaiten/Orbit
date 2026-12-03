import SwiftUI
import SwiftData
import LocalAuthentication
import UIKit

/// Locked notes and locked note sections open with the notes password, which syncs between iPhone, Mac
/// and Windows as a salted verifier (NotesPassword). Once it has been typed on this iPhone, Face ID or the
/// passcode stand in for it until it changes. With no password set anywhere, locks open with Face ID or
/// the passcode alone, as they always have. Unlocking lasts until the app leaves the foreground or Lock
/// Now is chosen. Hidden sections need no unlocking: their pages show without titles or text in lists and search.
@MainActor final class NoteLock: ObservableObject {
    static let shared = NoteLock()
    @Published private(set) var unlocked = false

    /// Asks for the password (or Face ID / the passcode, see above) unless already unlocked. Returns whether
    /// locked content may show.
    @discardableResult func unlock(reason: String = "Unlock your locked notes") async -> Bool {
        if unlocked { return true }
        guard let verifier = NotesPassword.current else { return await deviceOwner(reason: reason, noPasscodeAllows: true) }
        if NotesPassword.trusted, await deviceOwner(reason: reason, noPasscodeAllows: false) { return true }
        var message = reason + "."
        while true {
            guard let typed = await ask(title: "Unlock Notes", message: message, fields: ["Password"], action: "Unlock")?.first else { return false }
            if NotesPassword.check(typed, against: verifier) {
                NotesPassword.trust(verifier)
                withAnimation(.orbit) { unlocked = true }
                return true
            }
            message = "That password isn’t right."
        }
    }
    /// Face ID, Touch ID or the passcode. Without a passcode there is nothing to check against: with no
    /// notes password either, locks then only hide content from lists.
    private func deviceOwner(reason: String, noPasscodeAllows: Bool) async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
            if noPasscodeAllows { unlocked = true }
            return noPasscodeAllows
        }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            withAnimation(.orbit) { unlocked = ok }
            return ok
        } catch { return false }
    }

    /// Before locking something: makes sure a notes password exists, asking to set one when none does,
    /// so the lock opens with the same password on the other devices. True when one exists.
    func ensurePassword(_ context: ModelContext) async -> Bool {
        if NotesPassword.current != nil { return true }
        return await choosePassword(context, message: "One password locks every locked note and section, on all your devices. It can’t be recovered, so choose one you’ll remember.")
    }
    /// Settings → Notes Password: asks for the current password (when there is one), then a new one.
    @discardableResult func changePassword(_ context: ModelContext) async -> Bool {
        if let verifier = NotesPassword.current {
            var message = "Enter your current notes password."
            while true {
                guard let typed = await ask(title: "Change Notes Password", message: message, fields: ["Current password"], action: "Next")?.first else { return false }
                if NotesPassword.check(typed, against: verifier) { break }
                message = "That password isn’t right."
            }
        }
        return await choosePassword(context, message: "Choose a new password. It changes on all your devices.")
    }
    private func choosePassword(_ context: ModelContext, message: String) async -> Bool {
        var note = message
        while true {
            guard let values = await ask(title: "Set Notes Password", message: note, fields: ["New password", "Confirm password"], action: "Set Password"), values.count == 2 else { return false }
            if values[0].count < 4 { note = "Use at least 4 characters."; continue }
            if values[0] != values[1] { note = "The passwords don’t match."; continue }
            NotesPassword.save(NotesPassword.create(values[0]))
            // Saving records the verifier for sync; it is not an Undo step (undoing it would unlock notes).
            do { try Mutations.save(context, undoable: false) } catch { return false }
            withAnimation(.orbit) { unlocked = true }
            return true
        }
    }

    /// A password alert over whatever is on screen (sheets included). Nil when cancelled.
    private func ask(title: String, message: String, fields: [String], action: String) async -> [String]? {
        guard let presenter = Self.topController() else { return nil }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            for (index, name) in fields.enumerated() {
                alert.addTextField { field in
                    field.placeholder = name; field.isSecureTextEntry = true
                    field.textContentType = fields.count > 1 ? .newPassword : .password
                    field.accessibilityIdentifier = "notes-password-\(index)"
                }
            }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in continuation.resume(returning: nil) })
            let confirm = UIAlertAction(title: action, style: .default) { _ in continuation.resume(returning: alert.textFields?.map { $0.text ?? "" } ?? []) }
            alert.addAction(confirm); alert.preferredAction = confirm
            presenter.present(alert, animated: true)
        }
    }
    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
    func lock() { withAnimation(.orbit) { unlocked = false } }

    /// Whether a note sits behind the lock: locked itself, or in a locked section.
    static func isLocked(_ note: PlannerTask, lists: [TaskList]) -> Bool {
        note.locked == true || (note.listID.flatMap { id in lists.first { $0.id == id } }?.locked == true)
    }
    /// A page in a hidden section.
    static func isHidden(_ note: PlannerTask, lists: [TaskList]) -> Bool {
        note.listID.flatMap { id in lists.first { $0.id == id } }?.hidden == true
    }
    func isSealed(_ note: PlannerTask, lists: [TaskList]) -> Bool { !unlocked && Self.isLocked(note, lists: lists) }
    /// Writing into a locked section needs it unlocked first, as opening it does. True when allowed.
    func mayWrite(to section: UUID?, lists: [TaskList]) async -> Bool {
        guard let section, lists.first(where: { $0.id == section })?.locked == true else { return true }
        return await unlock(reason: "Add a note to this locked section")
    }
}

/// The page shown in place of a locked note until it is unlocked.
struct LockedNotePlaceholder: View {
    let title: String
    @ObservedObject private var lock = NoteLock.shared
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 34)).foregroundStyle(.secondary)
            Text(title.isEmpty ? "Locked note" : title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
            Text("This note is locked.").foregroundStyle(.secondary)
            Button("Unlock") { Task { await lock.unlock() } }.buttonStyle(.borderedProminent).accessibilityIdentifier("unlock-note")
        }
        .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await lock.unlock() }
    }
}
