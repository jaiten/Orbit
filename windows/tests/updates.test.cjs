const { test } = require("node:test");
const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const { UpdateManager, supportsUpdates } = require("../updates.cjs");

function fixture(enabled = true, installOnQuit = false) {
  const updater = new EventEmitter();
  let checks = 0;
  let installs = [];
  updater.checkForUpdates = async () => {
    checks++;
    updater.emit("update-not-available");
  };
  updater.quitAndInstall = (...args) => installs.push(args);
  const manager = new UpdateManager({ updater, enabled, installOnQuit, version: "0.3.4" });
  return { updater, manager, checks: () => checks, installs: () => installs };
}

test("only installed Windows and signed Mac releases update", async () => {
  const config = { packaged: true, platform: "win32", portable: false, testData: false };
  assert.equal(supportsUpdates(config), true);
  const mac = { ...config, platform: "darwin", macRelease: true };
  assert.equal(supportsUpdates(mac), true);
  assert.equal(supportsUpdates({ ...mac, testData: "data" }), false);
  assert.equal(fixture(true, true).updater.autoInstallOnAppQuit, true);
  for (const changes of [{ packaged: false }, { platform: "darwin" }, { portable: "Orbit.exe" }, { testData: "data" }])
    assert.equal(supportsUpdates({ ...config, ...changes }), false);
  const f = fixture(false);
  f.manager.start();
  await f.manager.check();
  assert.equal(f.checks(), 0);
  assert.equal(f.manager.snapshot().status, "unsupported");
  assert.equal(f.manager.install().status, "unsupported");
});

test("checking is deduplicated and a failed check can be retried without quitting", async () => {
  const f = fixture();
  let finish;
  f.updater.checkForUpdates = () => new Promise((resolve) => (finish = resolve));
  const check = f.manager.check();
  assert.equal(f.manager.check(), check);
  assert.equal(f.manager.snapshot().status, "checking");
  f.updater.emit("update-not-available");
  finish();
  await check;
  assert.equal(f.manager.snapshot().status, "current");
  f.updater.checkForUpdates = async () => {
    throw Error("Offline: private URL that should never reach the UI");
  };
  assert.equal((await f.manager.check()).status, "error");
  assert.equal(JSON.stringify(f.manager.snapshot()).includes("private URL"), false);
  f.updater.checkForUpdates = async () => f.updater.emit("update-not-available");
  assert.equal((await f.manager.check()).status, "current");
  assert.deepEqual(f.installs(), []);
});

test("downloads finish in the background and only an explicit restart installs", async () => {
  const f = fixture();
  assert.equal(f.updater.autoDownload, true);
  assert.equal(f.updater.autoInstallOnAppQuit, false);
  assert.equal(f.updater.allowPrerelease, false);
  assert.equal(f.updater.allowDowngrade, false);
  f.updater.emit("update-available", { version: "0.3.5" });
  f.updater.emit("download-progress", { percent: 42.9 });
  assert.equal(f.manager.snapshot().percent, 42);
  await f.manager.check();
  assert.equal(f.checks(), 0);
  assert.equal(f.manager.install().status, "downloading");
  f.updater.emit("update-downloaded", { version: "0.3.5" });
  assert.deepEqual(f.installs(), []);
  assert.equal(f.manager.snapshot().status, "downloaded");
  f.manager.install("0.3.5");
  assert.deepEqual(f.installs(), [], "A cached installer must be checked before it can run");
  f.updater.checkForUpdates = async () => f.updater.emit("update-downloaded", { version: "0.3.5" });
  const update = await f.manager.prepareInstall();
  f.manager.install(update.version);
  assert.deepEqual(f.installs(), [[true, true]]);
  assert.equal(f.manager.install(update.version).status, "installing");
  assert.equal(f.installs().length, 1);
});

test("restart skips a cached update and any release superseded during its download", async () => {
  const f = fixture();
  const checked = [];
  const releases = ["0.3.5", "0.3.6", "0.3.7", "0.3.7"];
  f.updater.checkForUpdates = async () => {
    const version = releases[checked.length];
    checked.push(version);
    f.updater.emit("update-available", { version });
    return { downloadPromise: Promise.resolve().then(() => f.updater.emit("update-downloaded", { version })) };
  };
  assert.equal((await f.manager.check()).version, "0.3.5");
  const update = await f.manager.prepareInstall();
  assert.deepEqual(checked, releases);
  assert.equal(update.version, "0.3.7");
  assert.equal(f.manager.install("0.3.5").status, "downloaded");
  assert.deepEqual(f.installs(), []);
  assert.equal(f.manager.install(update.version).status, "installing");
  assert.deepEqual(f.installs(), [[true, true]]);
});

test("a fresh check replaces a ready update and a failed restart check never uses the cache", async () => {
  const f = fixture();
  f.updater.emit("update-downloaded", { version: "0.3.5" });
  f.updater.checkForUpdates = async () => f.updater.emit("update-downloaded", { version: "0.3.6" });
  assert.equal((await f.manager.announced()).version, "0.3.6");
  f.updater.checkForUpdates = async () => {
    throw Error("offline");
  };
  assert.equal((await f.manager.prepareInstall()).status, "error");
  assert.equal(f.manager.install("0.3.6").status, "error");
  assert.deepEqual(f.installs(), []);
});

test("download rejections are handled and a failed download cannot be installed", async () => {
  const f = fixture();
  f.updater.checkForUpdates = async () => {
    f.updater.emit("update-available", { version: "0.3.5" });
    return { downloadPromise: Promise.reject(Error("checksum mismatch")) };
  };
  assert.equal((await f.manager.check()).status, "error");
  assert.equal(f.manager.install("0.3.5").status, "error");
  f.updater.emit("error", Error("network error"));
  assert.equal(f.manager.snapshot().status, "error");
});

test("update events emit independent snapshots and installation failures remain recoverable", async () => {
  const f = fixture();
  const snapshots = [];
  f.manager.onChange = (value) => snapshots.push(value);
  f.updater.emit("update-available", { version: "0.3.5" });
  f.updater.emit("download-progress", { percent: 200 });
  assert.equal(snapshots[0].percent, 0);
  assert.equal(snapshots[1].percent, 100);
  f.updater.emit("update-downloaded", { version: "0.3.5" });
  f.updater.quitAndInstall = () => {
    throw Error("missing installer");
  };
  f.updater.checkForUpdates = async () => f.updater.emit("update-downloaded", { version: "0.3.5" });
  const update = await f.manager.prepareInstall();
  assert.throws(() => f.manager.install(update.version), /could not restart/);
  assert.equal(f.manager.snapshot().status, "error");
  f.updater.checkForUpdates = async () => f.updater.emit("update-not-available");
  f.manager.start();
  assert.equal(f.manager.timers.length, 1);
  assert.equal(f.manager.snapshot().status, "current", "App startup checks immediately");
  const checkInFlight = f.manager.checking;
  f.manager.start();
  assert.equal(f.manager.checking, checkInFlight, "Starting twice does not repeat the check");
  f.manager.stop();
  assert.equal(f.manager.timers.length, 0);
});

test("opening or hiding the window checks when the last check is old, and failures retry later", async () => {
  let time = 1_000_000;
  const f = fixture();
  f.manager.now = () => time;
  await f.manager.checkIfDue();
  assert.equal(f.checks(), 1);
  time += 5 * 60 * 1000;
  await f.manager.checkIfDue();
  assert.equal(f.checks(), 1, "a recent check is reused");
  time += 15 * 60 * 1000;
  await f.manager.checkIfDue();
  assert.equal(f.checks(), 2);
  // An announced release checks again sooner, but not more than once every 2 minutes.
  time += 60 * 1000;
  await f.manager.announced();
  assert.equal(f.checks(), 2);
  time += 60 * 1000;
  await f.manager.announced();
  assert.equal(f.checks(), 3);
  f.manager.start();
  await f.manager.check();
  f.updater.checkForUpdates = async () => {
    throw Error("offline");
  };
  assert.equal((await f.manager.check()).status, "error");
  assert.ok(f.manager.retry, "a failed check schedules a retry");
  f.manager.stop();
});

test("a restart that never quits Orbit offers the update again and checks resume", async () => {
  const f = fixture();
  f.manager.installWait = 5;
  f.updater.emit("update-downloaded", { version: "0.3.5" });
  f.updater.checkForUpdates = async () => f.updater.emit("update-downloaded", { version: "0.3.5" });
  const update = await f.manager.prepareInstall();
  assert.equal(f.manager.install(update.version).status, "installing");
  assert.equal(f.installs().length, 1);
  assert.equal((await f.manager.check()).status, "installing", "No checks while the restart may still happen");
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.equal(f.manager.snapshot().status, "downloaded", "A blocked restart must not freeze updates");
  f.updater.checkForUpdates = async () => f.updater.emit("update-downloaded", { version: "0.3.6" });
  assert.equal((await f.manager.check()).version, "0.3.6", "Checks resume and find newer releases");
});

test("Mac waits for Squirrel's copy, then never re-checks it away before the restart", async () => {
  const updater = new EventEmitter();
  const native = new EventEmitter();
  let checks = 0;
  const installs = [];
  updater.checkForUpdates = async () => {
    checks++;
    updater.emit("update-available", { version: "0.3.9" });
    updater.emit("update-downloaded", { version: "0.3.9" });
  };
  updater.quitAndInstall = (...args) => installs.push(args);
  const manager = new UpdateManager({
    updater,
    nativeUpdater: native,
    enabled: true,
    installOnQuit: true,
    version: "0.3.4",
  });
  await manager.check();
  // electron-updater has the file, but Squirrel has not made its copy yet.
  assert.equal(manager.snapshot().status, "downloading");
  assert.equal((await manager.check()).status, "downloading");
  native.emit("update-downloaded");
  assert.equal(manager.snapshot().status, "downloaded");
  // Hourly checks, opening the window, and the Restart button itself leave Squirrel's copy in place.
  await manager.check();
  await manager.checkIfDue(0);
  const prepared = await manager.prepareInstall();
  assert.equal(prepared.version, "0.3.9");
  assert.equal(checks, 1);
  assert.equal(manager.install("0.3.9").status, "installing");
  assert.deepEqual(installs, [[true, true]]);
});
