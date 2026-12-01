# Orbit for Mac

Orbit for Mac uses the same Electron app and local SQLite store as Orbit for
Windows. Sign in under **Settings → Account** with your existing Orbit account
to sync tasks, notes, habits, and calendar snapshots with iPhone and Windows.
Apple calendar edits are applied when Orbit syncs on the iPhone that shared the
calendar. Google and Outlook connections use the same provider configuration
as the Windows app.

## Download and update

Get the universal installer from the [Orbit download page](https://getorbitplanner.com/download/mac/).
It runs on both Apple silicon and Intel Macs and follows the latest desktop release.
For ad hoc preview builds, open **Settings → Updates → Download latest for Mac** and replace Orbit
in Applications. Install the first Developer ID release this way as well. After that, Orbit downloads
updates in the background and applies them when you quit with **⌘Q**. You can also choose
**Restart to update** in Orbit. Your planner and sign-in are kept separately from the app.

## Run and build

Use macOS 13 or later and Node 24. Run these commands from the repository.

```sh
cd windows
npm ci
npm start
npm run pack:mac -- --universal -c.mac.identity=-
```

If npm skips the Electron install script, run
`node node_modules/electron/install.js` after `npm ci`.

The build produces an ad hoc signed disk image in `windows/dist`. Open it and drag Orbit to
Applications. The **Mac app** workflow tests the universal build on both architectures.

To enable signed releases, the Apple developer account holder exports a **Developer ID Application**
certificate with its private key as a password-protected P12. Set GitHub Actions secrets
`MAC_DEVELOPER_ID_CERTIFICATE_BASE64` and `MAC_DEVELOPER_ID_CERTIFICATE_PASSWORD`.
The workflow uses the existing App Store Connect team key for notarization, verifies the notarized
app, and publishes the universal ZIP, its blockmap, and `latest-mac.yml` in the same GitHub release
as the installers. The website continues to serve the universal disk image.

## Mac controls

- **⌘N** opens quick add, or starts a new note in Notes. **⌘/** shows all shortcuts.
- **⌘⇧Space** opens quick add system-wide. Change it in **Settings → Notifications & Keyboard**
  if another app uses it.
- Closing the window keeps sync and reminders running. Reopen from the Dock or
  the Orbit menu-bar icon. **⌘Q** quits.
- Use the microphone key or your macOS Dictation shortcut in a task or note.

## Mac and iPhone

- **Universal Clipboard** works with standard copy and paste. Copy task text or
  a photo on iPhone, then paste into Orbit on Mac. [Apple Support](https://support.apple.com/en-ie/guide/iphone/iph220ea8dca/27/ios/27)
- **iPhone widgets on Mac** can provide an Orbit glance view without a native Mac
  widget extension. Enable **Use iPhone widgets** in Desktop & Dock, then check
  the widget gallery. [Apple Support](https://support.apple.com/en-ie/guide/mac-help/mchl52be5da5/27/mac/27)
- **Handoff** is a follow-up for opening the same note or task on the other
  device. Both apps would use the same activity type and Apple signing team.
  Orbit sync can supply the content using its existing record ID. [Apple Developer](https://developer.apple.com/documentation/foundation/implementing-handoff-in-your-app)
- **Continuity Camera** is a follow-up for taking a photo or scanning a document
  on iPhone from the Mac note editor. Photos can reuse Orbit's existing image
  attachment flow. Scans would also need PDF attachments. [Apple Developer](https://developer.apple.com/documentation/appkit/supporting-continuity-camera-in-your-mac-app)
- **EventKit on Mac** could let Orbit read or update the calendars configured in
  macOS with permission, removing the need for iPhone to relay those events.
  [Apple Developer](https://developer.apple.com/documentation/eventkit/accessing-the-event-store)

## Native widgets

The macOS 14+ widget extension includes **Today** (Progress, Checklist, or
Grid), **Habit consistency** (week, month, or follow Today), and **Focus timer**.
Use **Edit Widgets** on the desktop or in Notification Center. Click a tile to
open Today. A checklist tick queues a task completion or a habit check-in.
Orbit applies queued ticks when the desktop app is running and can safely
refresh the planner. It then syncs the changes as usual.

The Focus timer is a Mac widget with a live countdown. ActivityKit cannot
start an iPhone-style Live Activity from a macOS app. The compact iPhone Lock
Screen families are presented in Mac desktop sizes.

The extension and its helper are built in both Mac architectures. They exchange
a small planner snapshot and checklist actions through the restricted
`5T6K789X4T.orbit.widgets` App Group. The widget never receives authentication
tokens, note contents, or direct access to the planner database.

A public widget-enabled download requires a Developer ID Application signing
certificate and Apple notarization so both processes can use the App Group.
The release workflow uses `MAC_DEVELOPER_ID_CERTIFICATE_BASE64`,
`MAC_DEVELOPER_ID_CERTIFICATE_PASSWORD`, and the existing App Store Connect
team key. For a developer build of the extension and helper, run
`bash macos/build-widgets.sh` with Xcode and XcodeGen installed. Use
`npm --prefix windows run pack:mac:widgets` with the signing and notarization
credentials available to package it with the desktop app.
