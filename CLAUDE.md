# Working on Orbit

- After pushing Windows changes to `main`, always release them: bump the patch version in
  `windows/package.json` and its lockfile (`npm version patch --no-git-tag-version` inside
  `windows`) and push to `main`, so Windows CI publishes the new GitHub release.
- Tests must stay out of the way on the developer's own Mac/PC: hidden and silent.
  - Desktop (Electron) tests are quiet by default outside CI: no Dock icon, no focus stealing,
    see-through windows, muted audio and no notifications (`windows/main.cjs`). Set
    `ORBIT_TEST_QUIET=0` only when you need to watch a run.
  - iPhone UI tests (`--ui-testing`) play no sounds. Run them with `xcodebuild` or
    `scripts/run_ios_tests.sh`; don't open Simulator.app for routine checks.
  - Don't stop a test run or other work the user already has going without asking first.
