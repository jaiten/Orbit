# Orbit for Mac

Orbit for Mac uses the same Electron app and local SQLite store as Orbit for
Windows. Sign in under **Settings → Account** with your existing Orbit account
to sync tasks, notes, habits, and calendar snapshots with iPhone and Windows.
Apple calendar edits are applied when Orbit syncs on the iPhone that shared the
calendar. Google and Outlook connections use the same provider configuration
as the Windows app.

## Download and update

Choose Apple silicon or Intel on the [Orbit download page](https://orbit-web-inky.vercel.app/download/mac/).
Both links point to the latest tested desktop release. To update, open
**Settings → Updates → Download latest for Mac**, then replace Orbit in Applications.
Your planner and sign-in are kept separately from the app.

## Run and build

Use macOS 13 or later and Node 24. Run these commands from the repository.

```sh
cd windows
npm ci
npm start
npm run pack:mac -- -c.mac.identity=-
```

If npm skips the Electron install script, run
`node node_modules/electron/install.js` after `npm ci`.

The build produces a disk image in `windows/dist`. Open it and drag Orbit to
Applications. Append `--arm64` for Apple silicon or `--x64` for Intel Macs.
The **Mac app** workflow builds and smoke-tests each architecture. The desktop
release publishes both disk images with the Windows installer once all checks pass. These are development builds with ad hoc
signing. Public distribution needs Developer ID signing and notarization.
Install newer Mac builds over the existing app to retain the local planner.
Automatic updates are currently available on Windows.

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
