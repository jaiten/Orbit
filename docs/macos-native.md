# Orbit Native for Mac

Orbit Native is a SwiftUI preview with a separate app bundle, SwiftData store,
photo cache, and Keychain session. You can keep it and the Electron app open
independently. The universal preview requires macOS 14 or later.

## Try the preview

Generate the project with XcodeGen, then build and open it with sample data.

```sh
xcodegen generate --spec macos/project.yml
xcodebuild -project macos/OrbitNative.xcodeproj -scheme OrbitNative \
  -configuration Release -destination 'generic/platform=macOS' \
  'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO -derivedDataPath macos/.build build
open -n 'macos/.build/Build/Products/Release/Orbit Native.app' --args --demo
```

Sample mode uses an in-memory planner and skips network sync. Open the app
normally and use **Settings → Account** to connect your existing Orbit account.
The Mac uses the same iPhone SwiftData models, local outbox, record conflict
handling, and Supabase sync service. It reads the desktop Today layout and
Apple calendar events shared by iPhone. The record round-trip test covers a
Someday task with a deadline, tags and steps, a note, and a habit check-in.
Live sync with a personal iPhone account still needs a device test.

## Comparison

| Apple silicon test Mac, universal builds | SwiftUI preview | Electron desktop |
| --- | ---: | ---: |
| App bundle, uncompressed | 4.9 MiB | 518.0 MiB |
| Median idle RSS across app processes | 90 MiB | 478 MiB |
| App processes observed | 1 | 4 |

These observations used small sample planners, three readings after a
seven-second settling period, and no signed-in account. Summed RSS can count
shared pages more than once. The prototype has fewer features, so the numbers
measure the current builds with a small planner.

The preview covers Today, task capture and editing, Someday, habits, counters,
note editing and viewing synced note photos, calendar snapshots, and sync
conflict choices. Electron still has the broader desktop toolset, including
drag-to-customize Today, calendar editing and provider connections, backup
controls, note photo editing, and focus timers. Layout changes made in Electron
follow the account between Mac and Windows. The native preview displays that layout.

For repeatable record verification:

```sh
xcodebuild -project macos/OrbitNative.xcodeproj -scheme OrbitNative \
  -destination 'platform=macOS,arch=arm64' test
```
