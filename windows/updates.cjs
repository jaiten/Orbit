// Own the update lifecycle in the main process. The renderer never chooses a feed or installer path.
// Checks happen at launch, hourly, whenever the window is opened or closed to the tray (at most every
// 15 minutes), within seconds of a new release being announced (at most every 2 minutes; see
// announce-release.cjs), and again 10 minutes after a failed check (for example, offline at sign-in).
const HOUR = 60 * 60 * 1000;
const MIN_GAP = 15 * 60 * 1000;
const RETRY = 10 * 60 * 1000;
const ANNOUNCED_GAP = 2 * 60 * 1000;
class UpdateManager {
  constructor({ updater, version, enabled, installOnQuit = false, onChange = () => {}, now = Date.now }) {
    this.updater = updater;
    this.onChange = onChange;
    this.now = now;
    this.lastCheck = 0;
    this.retry = null;
    this.state = { status: enabled ? "idle" : "unsupported", currentVersion: version, version: null, percent: 0 };
    this.timers = [];
    if (!enabled) return;
    updater.autoDownload = true;
    updater.autoInstallOnAppQuit = installOnQuit;
    updater.autoRunAppAfterInstall = true;
    updater.allowPrerelease = false;
    updater.allowDowngrade = false;
    updater.on("checking-for-update", () => this.set({ status: "checking" }));
    updater.on("update-not-available", () => this.set({ status: "current", version: null, percent: 0 }));
    updater.on("update-available", (info) => this.set({ status: "downloading", version: info.version, percent: 0 }));
    updater.on("download-progress", ({ percent }) => {
      if (this.state.status !== "downloading") return;
      this.set({ percent: Math.floor(Math.max(0, Math.min(100, Number(percent) || 0))) });
    });
    updater.on("update-downloaded", (info) => this.set({ status: "downloaded", version: info.version, percent: 100 }));
    // Keep network errors in Settings, without disrupting planning or exposing download URLs.
    updater.on("error", () => this.set({ status: "error", percent: 0 }));
  }

  snapshot() {
    return { ...this.state };
  }

  set(change) {
    this.state = { ...this.state, ...change };
    this.onChange(this.snapshot());
  }

  async check() {
    if (["unsupported", "checking", "downloading", "downloaded", "installing"].includes(this.state.status))
      return this.snapshot();
    this.lastCheck = this.now();
    clearTimeout(this.retry);
    this.set({ status: "checking", version: null, percent: 0 });
    try {
      const result = await this.updater.checkForUpdates();
      // Automatic downloads can reject after the check succeeds (offline, disk full,
      // checksum failure). Consume that promise as well as the updater's error event.
      if (result?.downloadPromise) await result.downloadPromise;
    } catch {
      this.set({ status: "error" });
    }
    if (this.state.status === "error" && this.timers.length) {
      this.retry = setTimeout(() => void this.check(), RETRY);
      this.retry.unref?.();
    }
    return this.snapshot();
  }

  /** Opening or hiding the window checks too, unless a check ran in the last 15 minutes. */
  checkIfDue(gap = MIN_GAP) {
    if (this.now() - this.lastCheck < gap) return Promise.resolve(this.snapshot());
    return this.check();
  }

  /** A release was announced: check now, unless a check ran in the last 2 minutes. */
  announced() {
    return this.checkIfDue(ANNOUNCED_GAP);
  }

  install() {
    if (this.state.status !== "downloaded") throw Error("The update is not ready yet.");
    this.set({ status: "installing" });
    try {
      this.updater.quitAndInstall(true, true);
    } catch {
      this.set({ status: "error" });
      throw Error("Orbit could not restart to update. Please try again from Settings.");
    }
    return this.snapshot();
  }

  start() {
    if (this.state.status === "unsupported" || this.timers.length) return;
    const repeat = setInterval(() => void this.check(), HOUR);
    this.timers = [repeat];
    this.timers.forEach((timer) => timer.unref());
    void this.check();
  }

  stop() {
    this.timers.forEach((timer) => clearTimeout(timer));
    clearTimeout(this.retry);
    this.timers = [];
  }
}

function supportsUpdates({ packaged, platform, portable, testData, macRelease }) {
  return (
    packaged && !testData && ((platform === "win32" && !portable) || (platform === "darwin" && macRelease === true))
  );
}

module.exports = { UpdateManager, supportsUpdates };
