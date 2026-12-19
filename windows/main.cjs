const {
  app,
  BrowserWindow,
  ipcMain,
  safeStorage,
  session,
  protocol,
  net,
  dialog,
  powerMonitor,
  clipboard,
  ClipboardItem,
  Notification,
  nativeImage,
  shell,
  nativeTheme,
} = require("electron");
const os = require("node:os");
const isMac = process.platform === "darwin";
const isWindows = process.platform === "win32";
const deviceName = isMac ? "Mac" : "Windows PC";
/**
 * Windows 11 22H2 (build 22621) and later can draw the Mica material behind a transparent page. It is
 * off unless ORBIT_MICA=1: when Windows doesn't draw it (transparency effects off, some GPUs) the window
 * shows the desktop through the sidebar, so the solid sidebar is the default.
 */
const mica = process.env.ORBIT_MICA === "1" && isWindows && Number(os.release().split(".")[2]) >= 22621;
/**
 * No separate title bar: the page runs to the top of the window and Windows draws only the minimise,
 * maximise and close buttons over it, in the page's own colours (set from the page, so they follow
 * light and dark). The top strip of the page drags the window. ORBIT_TITLEBAR=overlay tries it elsewhere.
 */
const overlayTitleBar = !mica && (isWindows || (!isMac && process.env.ORBIT_TITLEBAR === "overlay"));
const TITLE_BAR_HEIGHT = 32;
const calendarExport = require("./calendar-export.cjs");
const { CalendarAccounts, calendarErrorMessage } = require("./calendar-accounts.cjs");
const { correctedZone, parseWindowsZone, WINDOWS_ZONE_SCRIPT } = require("./time-zone.cjs");
// The zone the engine chose from Windows, before Orbit corrects anything.
const engineZone = Intl.DateTimeFormat().resolvedOptions().timeZone;
const { confirmationNotice } = require("./auth-links.cjs");
const { authErrorMessage } = require("./auth-messages.cjs");
const { PlannerTools, encodeBackup, decodeBackup, planImport, encodeTasksCSV } = require("./planner-tools.cjs");
const { SOMEDAY_LIST_ID } = require("./ui/planner.js");
const { createHash, randomBytes, randomUUID } = require("node:crypto");
const calendarShare = require("./calendar-share.cjs");
const path = require("node:path");
const fs = require("node:fs");
const { pathToFileURL } = require("node:url");
const { Store } = require("./store.cjs");
const { VoiceListener } = require("./voice.cjs");
const { Sync } = require("./sync.cjs");
const { TodayLayoutSync } = require("./today-layout.cjs");
const { runMigrations } = require("./migrations.cjs");
const { setupDesktop } = require("./desktop.cjs");
const { UpdateManager, supportsUpdates } = require("./updates.cjs");
const { NotePhotos } = require("./note-photos.cjs");
const { createClient } = require("@supabase/supabase-js");
const config = require("./config.json");
protocol.registerSchemesAsPrivileged([
  { scheme: "orbit", privileges: { standard: true, secure: true, supportFetchAPI: true } },
]);
if (process.env.ORBIT_TEST_DATA) app.setPath("userData", process.env.ORBIT_TEST_DATA);
// Tests on a developer's own computer stay out of the way: hidden and silent (no Dock icon, windows never
// take focus, are see-through and ignore the real mouse; sound is muted and notifications don't show).
// Playwright still drives them directly. On by default outside CI; ORBIT_TEST_QUIET=0 shows them, and
// ORBIT_TEST_QUIET=1 forces it in CI too. See CLAUDE.md.
const quietTests =
  !!process.env.ORBIT_TEST_DATA &&
  (process.env.ORBIT_TEST_QUIET ? process.env.ORBIT_TEST_QUIET !== "0" : !process.env.CI);
if (quietTests) {
  app.whenReady().then(() => app.dock?.hide());
  Notification.prototype.show = function () {};
  app.on("browser-window-created", (_event, win) => {
    win.setOpacity(0);
    win.setIgnoreMouseEvents(true);
    win.setFocusable(false);
    win.webContents.setAudioMuted(true);
    win.show = () => win.showInactive();
    win.focus = () => {};
  });
}
let window,
  store,
  sync,
  client,
  accountNotice,
  plannerTools,
  pendingBackup,
  pendingRecoveryURL,
  realtimeChannel,
  recoveryReady = false,
  desktop,
  calendarAccounts;
let recoveryHandler, showWidgetToday;
let pendingWidgetToday = false;
const handleConfirmation = (raw) => {
  if (isMac && raw === "orbit://today") {
    pendingWidgetToday = true;
    showWidgetToday?.();
    return;
  }
  const notice = confirmationNotice(raw);
  if (!notice) return;
  const candidate = new URL(raw);
  if (candidate.searchParams.has("code")) {
    pendingRecoveryURL = raw;
    if (recoveryHandler) void recoveryHandler();
    return;
  }
  accountNotice = notice;
  if (window) {
    if (window.isMinimized()) window.restore();
    window.show();
    window.focus();
    window.webContents.send("changed");
  }
};
// A second copy (Orbit opened again while it runs in the tray) only hands its arguments to the first
// one, which shows its window. It exits at once, before creating a window that would flash and close.
const primaryInstance = app.requestSingleInstanceLock();
if (!primaryInstance) app.exit(0);
else {
  app.on("second-instance", (_, argv) => {
    for (const arg of argv) handleConfirmation(arg);
    if (window) {
      if (window.isMinimized()) window.restore();
      window.show();
      window.focus();
    }
  });
  app.on("open-url", (event, url) => {
    event.preventDefault();
    handleConfirmation(url);
  });
}
if (primaryInstance) for (const arg of process.argv) handleConfirmation(arg);
app.whenReady().then(async () => {
  if (!primaryInstance) return;
  if (app.isPackaged && !process.env.ORBIT_TEST_DATA) {
    if (isMac) app.setAsDefaultProtocolClient("orbit");
    else if (isWindows)
      app.setAsDefaultProtocolClient("orbit", process.env.PORTABLE_EXECUTABLE_FILE || process.execPath);
  }
  store = new Store(path.join(app.getPath("userData"), "orbit.sqlite"));
  // Lets the desktop smoke test simulate sync conflicts; only set for test data folders.
  if (process.env.ORBIT_TEST_DATA) global.orbitTestStore = store;
  const migrate = () => {
    try {
      return runMigrations(store) > 0;
    } catch (e) {
      console.error("Migration skipped:", e.message);
      return false;
    }
  };
  migrate();
  // People who already have plans skip the first-launch screens. Tests skip them unless ORBIT_ONBOARDING is set.
  if (!store.setting("onboarded") && store.rows().length) store.setting("onboarded", "yes");
  const onboarded = () =>
    store.setting("onboarded") === "yes" || (!!process.env.ORBIT_TEST_DATA && !process.env.ORBIT_ONBOARDING);
  // Set once calendar accounts load (below); runs after every change, so another device's calendars are seen.
  let shareCalendars = () => {};
  const notify = (kind = "data") => {
    if (kind === "status") window?.webContents.send("sync-status", { status: sync.status, syncing: sync.busy });
    else {
      // Records from older devices may still contain repeating tasks.
      if (migrate()) void sync.run();
      shareCalendars();
      desktop?.scheduler.reschedule();
      window?.webContents.send("changed");
    }
  };
  const tokenPath = path.join(app.getPath("userData"), "session.enc");
  const authKey = config.url
    ? "sb-" + new URL(config.url).hostname.split(".")[0] + "-auth-token"
    : "orbit-local-auth-token";
  const storagePath = (key) =>
    key === authKey
      ? tokenPath
      : path.join(app.getPath("userData"), "auth-" + createHash("sha256").update(key).digest("hex") + ".enc");
  const storage = {
    getItem: (key) => {
      const file = storagePath(key);
      return fs.existsSync(file) ? safeStorage.decryptString(fs.readFileSync(file)) : null;
    },
    setItem: (key, v) => {
      if (!safeStorage.isEncryptionAvailable()) throw Error("System credential encryption is unavailable");
      const file = storagePath(key);
      fs.writeFileSync(file + ".tmp", safeStorage.encryptString(v));
      fs.renameSync(file + ".tmp", file);
    },
    removeItem: (key) => {
      const file = storagePath(key);
      if (fs.existsSync(file)) fs.unlinkSync(file);
    },
  };
  if (config.url && config.publishableKey)
    client = createClient(config.url, config.publishableKey, {
      auth: { storage, autoRefreshToken: true, persistSession: true, detectSessionInUrl: false },
    });
  sync = new Sync(store, client, notify);
  const todayLayout = new TodayLayoutSync(store, client?.auth);
  sync.syncTodayLayout = async (uid) => {
    if (await todayLayout.run(uid)) notify();
  };
  // Google and Microsoft calendars linked on this device; the account list (with its refresh tokens) is
  // encrypted like the Orbit session.
  const calendarAccountsPath = path.join(app.getPath("userData"), "calendar-accounts.enc");
  // Calendars connected here are shared with the other devices (calendar-share.cjs) and uploaded by the next sync.
  shareCalendars = () => {
    // Only once this device has synced, so it knows which calendars another device already shares.
    if (!calendarAccounts || !store.setting("sync_full_at")) return;
    try {
      let device = store.setting("calendar_device");
      if (!device) store.setting("calendar_device", (device = randomUUID()));
      const records = store.rowsOf(["calendars", "events"]);
      // Turned off in Settings: this device takes the calendars it shared off the other devices.
      const enabled = store.setting("calendarShare") !== "off";
      const writes = calendarShare.plan({ records, linked: calendarAccounts.snapshot(), device, enabled });
      for (const write of writes) store.put(write.key, write.payload, write.deleted);
      if (writes.length) void sync.run();
    } catch (error) {
      console.warn("Couldn't share calendars", error);
    }
  };
  calendarAccounts = new CalendarAccounts({
    config,
    load: () =>
      fs.existsSync(calendarAccountsPath) ? safeStorage.decryptString(fs.readFileSync(calendarAccountsPath)) : null,
    save: (text) => {
      if (!safeStorage.isEncryptionAvailable()) throw Error("System credential encryption is unavailable");
      fs.writeFileSync(calendarAccountsPath + ".tmp", safeStorage.encryptString(text));
      fs.renameSync(calendarAccountsPath + ".tmp", calendarAccountsPath);
    },
    open: (url) => shell.openExternal(url),
    onChange: () => notify(),
  });
  void calendarAccounts.refresh();
  const notePhotos = new NotePhotos(path.join(app.getPath("userData"), "note-photos"));
  sync.beforeUpload = (uid, all) => notePhotos.uploadPending(all ? store.rows() : store.dirtyRows(), client, uid);
  plannerTools = new PlannerTools(store);
  recoveryHandler = async () => {
    const raw = pendingRecoveryURL;
    pendingRecoveryURL = null;
    if (!raw || !client) return;
    try {
      const pending = JSON.parse(storage.getItem(authKey + "-orbit-recovery") || "null");
      if (!pending) {
        accountNotice = confirmationNotice(raw);
        notify();
        return;
      }
      if (Date.now() - pending.created > 3600000)
        throw Error("Request a new recovery email on this device and open its link here.");
      const url = new URL(raw),
        code = url.searchParams.get("code");
      if (!/^[A-Za-z0-9_-]{16,2048}$/.test(code || "")) throw Error("Invalid recovery link");
      const response = await fetch(config.url + "/auth/v1/token?grant_type=pkce", {
        method: "POST",
        headers: { apikey: config.publishableKey, "Content-Type": "application/json" },
        body: JSON.stringify({ auth_code: code, code_verifier: pending.verifier }),
      });
      const result = await response.json();
      if (!response.ok) throw Error(result.msg || result.error_description || "Recovery link could not be verified");
      if (
        !result.access_token ||
        !result.refresh_token ||
        result.user?.email?.toLowerCase() !== pending.email.toLowerCase()
      )
        throw Error("Recovery email did not match this request.");
      const { data, error } = await client.auth.setSession({
        access_token: result.access_token,
        refresh_token: result.refresh_token,
      });
      if (error) throw error;
      try {
        store.bind(data.user.id);
      } catch (e) {
        await client.auth.signOut({ scope: "local" });
        throw e;
      }
      recoveryReady = true;
      storage.removeItem(authKey + "-orbit-recovery");
      accountNotice = "Choose a new password below.";
    } catch (e) {
      accountNotice = e.message;
    }
    notify();
    if (window) {
      window.show();
      window.focus();
    }
  };
  protocol.handle("orbit", (request) => {
    const url = new URL(request.url);
    if (url.host === "app" && /^\/photos\/[0-9a-f-]+\.jpg$/.test(url.pathname)) {
      return notePhotos
        .read(url.pathname.split("/").pop().slice(0, -4), client)
        .then(
          (data) =>
            new Response(data, { headers: { "Content-Type": "image/jpeg", "Cache-Control": "private, max-age=3600" } }),
        )
        .catch(() => new Response("Photo unavailable", { status: 404 }));
    }
    const ui = path.join(__dirname, "ui");
    const file = path.join(ui, url.pathname === "/" ? "index.html" : decodeURIComponent(url.pathname));
    if (
      url.host !== "app" ||
      !file.startsWith(ui + path.sep) ||
      !/\.(html|js|css|svg)$/.test(file) ||
      !fs.existsSync(file)
    )
      return new Response("Not found", { status: 404 });
    return net.fetch(pathToFileURL(file).href);
  });
  session.defaultSession.setPermissionRequestHandler((_, __, callback) => callback(false));
  window = new BrowserWindow({
    width: 1240,
    height: 860,
    minWidth: 820,
    minHeight: 620,
    title: "Orbit",
    // Shown once the page has painted, on a background that matches the theme, so opening doesn't flash.
    show: false,
    backgroundColor: mica ? "#00000000" : nativeTheme.shouldUseDarkColors ? "#1E1E20" : "#EBEBEE",
    ...(mica ? { backgroundMaterial: "mica" } : {}),
    ...(overlayTitleBar
      ? {
          titleBarStyle: "hidden",
          titleBarOverlay: {
            color: nativeTheme.shouldUseDarkColors ? "#1b1a19" : "#fbf8f2",
            symbolColor: nativeTheme.shouldUseDarkColors ? "#f3eee6" : "#26221d",
            height: TITLE_BAR_HEIGHT,
          },
        }
      : isMac
        ? // No grey title bar on a Mac: the page runs to the top and the traffic lights sit over the sidebar.
          { titleBarStyle: "hiddenInset", trafficLightPosition: { x: 18, y: 18 } }
        : {}),
    icon: path.join(__dirname, "assets", "orbit.png"),
    autoHideMenuBar: true,
    webPreferences: {
      additionalArguments: [
        ...(mica ? ["--orbit-mica"] : []),
        ...(overlayTitleBar || isMac ? ["--orbit-title-overlay"] : []),
        ...(isMac ? ["--orbit-title-mac"] : []),
      ],
      preload: path.join(__dirname, "preload.cjs"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });
  window.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
  window.webContents.on("will-navigate", (e) => e.preventDefault());
  const handle = (name, fn) =>
    ipcMain.handle(name, async (event, arg) => {
      if (event.senderFrame !== window.webContents.mainFrame || !event.senderFrame.url.startsWith("orbit://app/"))
        throw Error("Invalid sender");
      return fn(arg);
    });
  const widgetBridge = path.join(process.resourcesPath, "../Helpers/OrbitWidgetBridge");
  const widgetsEnabled =
    isMac &&
    parseInt(process.getSystemVersion(), 10) >= 14 &&
    !process.env.ORBIT_TEST_DATA &&
    fs.existsSync(widgetBridge);
  handle("mac-widgets", ({ snapshot, acknowledged }) => {
    if (!widgetsEnabled) return null;
    if (
      (snapshot !== null && (typeof snapshot !== "string" || snapshot.length > 1_000_000)) ||
      !Array.isArray(acknowledged) ||
      acknowledged.length > 100
    )
      throw Error("Invalid widget data");
    const request = JSON.stringify({ snapshot: snapshot && JSON.parse(snapshot), acknowledged });
    return new Promise((resolve, reject) => {
      const child = require("node:child_process").execFile(widgetBridge, { timeout: 4000 }, (error, stdout) => {
        if (error) return reject(Error("Widget data is unavailable"));
        try {
          resolve(JSON.parse(stdout));
        } catch {
          reject(Error("Invalid widget response"));
        }
      });
      child.stdin.on("error", () => {});
      child.stdin.end(request);
    });
  });
  const updateOptions = {
    version: app.getVersion(),
    onChange: (value) => {
      if (!window.isDestroyed()) window.webContents.send("update-status", value);
    },
  };
  let updates = new UpdateManager({
    ...updateOptions,
    updater: require("electron-updater").autoUpdater,
    installOnQuit: process.platform === "darwin",
    nativeUpdater: process.platform === "darwin" ? require("electron").autoUpdater : null,
    enabled: supportsUpdates({
      packaged: app.isPackaged,
      platform: process.platform,
      portable: process.env.PORTABLE_EXECUTABLE_FILE,
      testData: process.env.ORBIT_TEST_DATA,
      macRelease: require("./package.json").orbitMacUpdates === true,
    }),
  });
  handle("updates", ({ command, version }) => {
    if (command === "status") return updates.snapshot();
    if (command === "check") return updates.check();
    if (command === "prepare-install") return updates.prepareInstall();
    if (command === "install") return updates.install(version);
    throw Error("Invalid update command");
  });
  app.on("before-quit", () => updates.stop());
  // Test processes never check the public feed; the installer test supplies a local fixture.
  if (process.env.ORBIT_TEST_DATA) {
    global.orbitTestEnableUpdates = (url) => {
      if (new URL(url).hostname !== "127.0.0.1") throw Error("Test updates must use a local fixture");
      updates.stop();
      const updater = require("electron-updater").autoUpdater;
      updater.setFeedURL({ provider: "generic", url });
      // Exercise a genuine download of this build as though an older copy were installed.
      updater.currentVersion = new updater.currentVersion.constructor("0.0.0");
      updater.disableDifferentialDownload = true;
      updates = new UpdateManager({ ...updateOptions, updater, enabled: true });
      updateOptions.onChange(updates.snapshot());
    };
  }
  // Voice capture: one listener for the window, its reports sent straight to the page.
  const voice = new VoiceListener({
    send: (message) => !window.isDestroyed() && window.webContents.send("voice", message),
  });
  window.on("closed", () => voice.stop());
  handle("voice", (command) => (command === "start" ? voice.start() : voice.command(command)));
  handle("dictate", async () => {
    if (!isWindows) throw Error("Use your system dictation shortcut in the task field.");
    if (!window.isFocused()) throw Error("Focus Orbit before starting voice typing.");
    const script = `Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public class OrbitVoiceKeys { [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, System.UIntPtr extra); }'; [OrbitVoiceKeys]::keybd_event(0x5B,0,0,[System.UIntPtr]::Zero); [OrbitVoiceKeys]::keybd_event(0x48,0,0,[System.UIntPtr]::Zero); [OrbitVoiceKeys]::keybd_event(0x48,0,2,[System.UIntPtr]::Zero); [OrbitVoiceKeys]::keybd_event(0x5B,0,2,[System.UIntPtr]::Zero)`;
    await new Promise((resolve, reject) => {
      require("node:child_process").execFile(
        "powershell.exe",
        ["-NoProfile", "-NonInteractive", "-Command", script],
        { windowsHide: true, timeout: 10000 },
        (error) => (error ? reject(Error("Could not start voice typing. Press Win+H in the task field.")) : resolve()),
      );
    });
  });
  // Copy text from a row's menu or a note; plain text only.
  // Adds a task to the user's own calendar. Only these two web addresses are ever opened; an .ics file
  // is written to the temp folder and opened by the default calendar app.
  handle("add-to-calendar", async ({ service, task } = {}) => {
    const event = calendarExport.eventFor(task || {});
    if (!event) throw Error("Give the task a date first, then add it to your calendar.");
    if (service === "google") return shell.openExternal(calendarExport.googleURL(event));
    if (service === "outlook") return shell.openExternal(calendarExport.outlookURL(event));
    if (service !== "ics") throw Error("Unknown calendar.");
    const name = "orbit-" + randomBytes(6).toString("hex") + ".ics";
    const file = path.join(app.getPath("temp"), name);
    fs.writeFileSync(file, calendarExport.ics(event, { uid: String(task.id || name) }), "utf8");
    const problem = await shell.openPath(file);
    if (problem) throw Error("No calendar app opened the event: " + problem);
  });
  // An event's address opens as a map search (or, for an https meeting link, that link).
  handle("open-map", async ({ location } = {}) => {
    const text = String(location || "").trim();
    if (!text || text.length > 2000) throw Error("This event has no address.");
    // A meeting link in the location opens as itself (https only); anything else is searched as a place.
    if (/^https:\/\/\S+$/i.test(text) && URL.canParse(text)) return shell.openExternal(new URL(text).toString());
    return shell.openExternal("https://www.google.com/maps/search/?api=1&query=" + encodeURIComponent(text));
  });
  // Settings → Appearance also sets the window's own theme, so Mica and the title bar match it.
  handle("appearance", async (name) => {
    nativeTheme.themeSource = ["light", "dark"].includes(name) ? name : "system";
  });
  // The window buttons take the page's background and text colours (sent by the page as it themes).
  handle("title-bar", ({ color, symbolColor } = {}) => {
    const hex = (value) => typeof value === "string" && /^#[0-9a-f]{6}$/i.test(value);
    if (!overlayTitleBar || !hex(color) || !hex(symbolColor) || window.isDestroyed()) return;
    window.setTitleBarOverlay({ color, symbolColor, height: TITLE_BAR_HEIGHT });
  });
  // Copies text, or text with a task's images: plain text and the first image for apps that take one,
  // and HTML holding the text and every image for apps that paste rich content (mail, documents).
  handle("copy", async (value) => {
    const { text, photos = [], list = false } = typeof value === "string" ? { text: value } : value || {};
    if (typeof text !== "string" || text.length > 200000) throw Error("Invalid text");
    if (!Array.isArray(photos) || photos.length > 12 || photos.some((id) => typeof id !== "string"))
      throw Error("Invalid images");
    if (!photos.length) return clipboard.writeText(text);
    // An image that can't be read (not downloaded yet, offline) is left out; the text is always copied.
    const images = (await Promise.allSettled(photos.map((id) => notePhotos.read(id, client))))
      .filter((result) => result.status === "fulfilled")
      .map((result) => result.value);
    if (!images.length) return clipboard.writeText(text);
    const escape = (s) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
    const html =
      (text ? `<p>${escape(text).replace(/\n/g, "<br>")}</p>` : "") +
      images.map((bytes) => `<p><img src="data:image/jpeg;base64,${bytes.toString("base64")}"></p>`).join("");
    // Several items are a list first: offered an image too, many apps paste only that and lose the text.
    const png = list ? null : nativeImage.createFromBuffer(images[0]).toPNG();
    await clipboard.write([
      new ClipboardItem({
        "text/plain": new Blob([text], { type: "text/plain" }),
        "text/html": new Blob([html], { type: "text/html" }),
        ...(png ? { "image/png": new Blob([png], { type: "image/png" }) } : {}),
      }),
    ]);
  });
  handle("add-note-photo", (data) => {
    const bytes = Buffer.from(data);
    if (bytes.length > 25000000) throw Error("Choose a photo smaller than 25 MB.");
    let image = nativeImage.createFromBuffer(bytes);
    if (image.isEmpty()) throw Error("Choose a supported image.");
    const size = image.getSize();
    if (Math.max(size.width, size.height) > 1600)
      image = image.resize(size.width >= size.height ? { width: 1600 } : { height: 1600 });
    return notePhotos.save(image.toJPEG(80));
  });
  handle("copy-note-photo", async (id) => {
    const png = nativeImage.createFromBuffer(await notePhotos.read(id, client)).toPNG();
    await clipboard.write([new ClipboardItem({ "image/png": new Blob([png], { type: "image/png" }) })]);
  });
  // A focus timer finished: a Windows notification, like reminders.
  handle("timer-done", async (title) => {
    if (typeof title !== "string") throw Error("Invalid timer");
    if (Notification.isSupported())
      new Notification({ title: "Timer finished", body: title.slice(0, 200), silent: false }).show();
  });
  handle("devices", async () => {
    if (!client) throw Error("Sign in first");
    const { data, error } = await client.rpc("orbit_devices_list", { p_name: deviceName });
    if (error) throw error;
    return data;
  });
  handle("remove-device", async (id) => {
    if (!client || typeof id !== "string") throw Error("Invalid request");
    const { data, error } = await client.rpc("orbit_device_remove", { p_session: id });
    if (error) throw error;
    return data;
  });
  // With `since` (the change number of the window's last read, and the same generation) only the records
  // written after it come back; otherwise all of them.
  handle("today-layout", ({ layout, seed }) => {
    todayLayout.save(layout, seed === true);
    void sync.run();
  });
  handle("read", async ({ since, generation } = {}) => {
    const notice = accountNotice;
    accountNotice = null;
    const current = store.generation();
    const incremental = Number.isInteger(since) && since >= 0 && generation === current;
    return {
      records: incremental ? store.changedSince(since) : store.rows(),
      incremental,
      seq: store.seq(),
      generation: current,
      undoAvailable: plannerTools.available,
      undoCreatedAt: plannerTools.last?.created,
      undoKind: plannerTools.last?.kind,
      history: {
        canUndo: plannerTools.canUndo,
        canRedo: plannerTools.canRedo,
        undoLabel: plannerTools.undoLabel,
        redoLabel: plannerTools.redoLabel,
        version: plannerTools.version,
      },
      recoveryReady,
      accountNotice: notice,
      todayLayout: todayLayout.read()?.values ?? null,
      status: sync.status,
      syncing: sync.busy,
      configured: !!client,
      onboarded: onboarded(),
      version: app.getVersion(),
      email: (await client?.auth.getSession())?.data?.session?.user?.email ?? null,
      linkedCalendars: calendarAccounts.snapshot(),
    };
  });
  // Links in notes and tasks: only web and email addresses open, in the default browser or mail app.
  handle("open-link", (url) => {
    if (typeof url !== "string" || url.length > 4000 || !URL.canParse(url)) throw Error("Invalid link");
    const parsed = new URL(url);
    if (!["http:", "https:", "mailto:"].includes(parsed.protocol)) throw Error("Invalid link");
    return shell.openExternal(parsed.toString());
  });
  handle("put", ({ key, payload, deleted }) => {
    plannerTools.change([{ key, payload, deleted: deleted === true }]);
    notify();
    void sync.run();
  });
  handle("batch", (changes) => {
    plannerTools.change(changes);
    notify();
    void sync.run();
  });
  handle("sync", () => sync.run());
  handle("linked-calendars", async ({ command, provider, account, calendar, event, shown, changes } = {}) => {
    try {
      switch (command) {
        case "connect":
          return { value: await calendarAccounts.connect(provider) };
        case "disconnect":
          return { value: await calendarAccounts.disconnect(account) };
        case "show":
          return { value: await calendarAccounts.setShown(calendar, shown === true) };
        case "update":
          return { value: await calendarAccounts.update(event, changes || {}) };
        case "delete":
          return { value: await calendarAccounts.remove(event) };
        case "refresh":
          return { value: await calendarAccounts.refresh() };
        default:
          throw Error("Invalid calendar command");
      }
    } catch (error) {
      return { error: calendarErrorMessage(error, command) };
    } finally {
      // Sign-in ends in the browser. Bring Orbit back in front either way.
      if (command === "connect" && !window.isDestroyed()) {
        if (window.isMinimized()) window.restore();
        window.show();
        window.focus();
      }
    }
  });
  handle("onboarded", () => void store.setting("onboarded", "yes"));
  handle("resolve", ({ key, choice }) => {
    store.resolve(key, choice);
    return sync.run();
  });
  handle("undo", () => {
    plannerTools.undo();
    notify();
    void sync.run();
  });
  handle("redo", () => {
    plannerTools.redo();
    notify();
    void sync.run();
  });
  const saveFile = async (defaultPath, name, extension, text) => {
    const { canceled, filePath } = await dialog.showSaveDialog(window, {
      defaultPath,
      filters: [{ name, extensions: [extension] }],
    });
    if (canceled || !filePath) return false;
    const temporary = filePath + "." + randomBytes(8).toString("hex") + ".tmp";
    try {
      fs.writeFileSync(temporary, text, { encoding: "utf8", flag: "wx" });
      fs.renameSync(temporary, filePath);
    } finally {
      if (fs.existsSync(temporary)) fs.unlinkSync(temporary);
    }
    return true;
  };
  handle("backup", async (request) => {
    const { mode, replaceChanged } = typeof request === "string" ? { mode: request } : request || {};
    const day = new Date().toLocaleDateString("en-CA");
    if (mode === "export") {
      for (const record of store.rows().filter((r) => !r.deleted))
        for (const photo of record.payload.photos || []) await notePhotos.read(photo.id, client);
      const backup = JSON.parse(encodeBackup(store.rows()));
      const photos = notePhotos.backupFiles(store.rows());
      if (Object.keys(photos).length) backup.photoFiles = photos;
      const text = JSON.stringify(backup, null, 2);
      if (Buffer.byteLength(text) > 50000000) throw Error("This backup exceeds the 50 MB import limit.");
      return (await saveFile(`Orbit-${day}.json`, "Orbit export", "json", text)) ? "Exported" : null;
    }
    if (mode === "export-csv")
      // The byte-order mark lets Excel read accented characters correctly.
      return (await saveFile(
        `Orbit-tasks-${day}.csv`,
        "CSV",
        "csv",
        "\uFEFF" + encodeTasksCSV(store.rows(), SOMEDAY_LIST_ID),
      ))
        ? "Tasks exported"
        : null;
    if (mode === "choose") {
      const { canceled, filePaths } = await dialog.showOpenDialog(window, {
        properties: ["openFile"],
        filters: [{ name: "Orbit export", extensions: ["json"] }],
      });
      if (canceled) return null;
      if (fs.statSync(filePaths[0]).size > 50000000) throw Error("This file is too large");
      const text = fs.readFileSync(filePaths[0], "utf8");
      pendingBackup = planImport(store.rows(), decodeBackup(text));
      pendingBackup.photoFiles = JSON.parse(text).photoFiles || {};
      const title = (r) => r.payload.title || r.payload.name || r.payload.dayKey || "Item";
      return {
        added: pendingBackup.added.length,
        same: pendingBackup.same.length,
        changed: pendingBackup.changed.map((r) => ({ key: r.key, title: title(r) })),
      };
    }
    if (mode === "restore" && pendingBackup) {
      const chosen = [...pendingBackup.added, ...(replaceChanged === true ? pendingBackup.changed : [])];
      notePhotos.restoreFiles(pendingBackup.photoFiles, chosen);
      plannerTools.change(
        chosen.map((r) => ({ ...r, payload: { ...r.payload, updatedAt: Date.now() } })),
        "imported",
      );
      pendingBackup = null;
      notify();
      void sync.run();
      return chosen.length
        ? `Imported ${chosen.length} ${chosen.length === 1 ? "item" : "items"}`
        : "Nothing new to import";
    }
    throw Error("Choose a file first");
  });
  const authenticate = async ({ mode, email, password }) => {
    if (!client) throw Error("Sync backend is not configured yet");
    if (mode === "recover") {
      if (typeof email !== "string" || !email.trim()) throw Error("Email required");
      const verifier = randomBytes(32).toString("base64url"),
        challenge = createHash("sha256").update(verifier).digest("base64url");
      storage.setItem(
        authKey + "-orbit-recovery",
        JSON.stringify({ email: email.trim(), verifier, created: Date.now() }),
      );
      const response = await fetch(config.url + "/auth/v1/recover?redirect_to=orbit%3A%2F%2Fauth", {
        method: "POST",
        headers: { apikey: config.publishableKey, "Content-Type": "application/json" },
        body: JSON.stringify({ email: email.trim(), code_challenge: challenge, code_challenge_method: "s256" }),
      });
      if (!response.ok) {
        const body = await response.json();
        throw Object.assign(Error("Recovery email could not be requested"), {
          code: body.error_code || body.code,
          status: response.status,
        });
      }
      return "If this account exists, a recovery email is on its way. Open it on this device.";
    }
    if (mode === "password") {
      if (typeof password !== "string" || password.length < 8) throw Error("Use at least 8 characters");
      const { error } = await client.auth.updateUser({ password });
      if (error) throw error;
      recoveryReady = false;
      notify();
      return "Password changed";
    }
    if (mode === "out") {
      await client.auth.signOut({ scope: "local" });
      sync.status = "Saved on this device";
      notify();
      return;
    }
    if (mode === "delete") {
      if (sync.busy) throw Error("Sync is finishing. Please try again.");
      sync.busy = true;
      try {
        await notePhotos.eraseRemote(client);
        const { error } = await client.rpc("orbit_delete_account");
        if (error) throw error;
        try {
          await client.auth.signOut({ scope: "local" });
        } catch {
          /* The account is already gone; local cleanup still continues. */
        }
        storage.removeItem(authKey);
        store.clearPlanner();
        todayLayout.reset();
        notePhotos.eraseLocal();
        sync.status = "Account and synced data deleted";
        notify();
        return "Your account and synced data were deleted.";
      } finally {
        sync.busy = false;
        sync.again = false;
      }
    }
    if (mode === "email-code") {
      if (typeof email !== "string" || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim()))
        throw Error("Enter your email address");
      const { error } = await client.auth.signInWithOtp({
        email: email.trim(),
        options: { shouldCreateUser: false },
      });
      if (error) throw error;
      return;
    }
    if (
      !["in", "up", "resend", "verify"].includes(mode) ||
      typeof email !== "string" ||
      (mode !== "resend" && typeof password !== "string")
    )
      throw Error("Invalid sign-in request");
    email = email.trim();
    if (mode === "resend") {
      const { error } = await client.auth.resend({
        type: "signup",
        email,
        options: { emailRedirectTo: "orbit://auth" },
      });
      if (error) throw error;
      return "If this account needs confirmation, a fresh confirmation email is on its way.";
    }
    const result = await (mode === "verify"
      ? client.auth.verifyOtp({ email, token: password.trim(), type: "email" })
      : mode === "up"
        ? client.auth.signUp({ email, password, options: { emailRedirectTo: "orbit://auth" } })
        : client.auth.signInWithPassword({ email, password }));
    if (result.error) throw result.error;
    if (result.data.session) {
      accountNotice = null;
      try {
        store.bind(result.data.user.id);
      } catch (e) {
        await client.auth.signOut({ scope: "local" });
        throw e;
      }
      await client.rpc("orbit_devices_list", { p_name: deviceName });
      await sync.run();
    }
    return result.data.session ? "Signed in" : "Open the newest confirmation email, tap its link, then sign in here.";
  };
  handle("auth", async (request) => {
    try {
      return { message: await authenticate(request) };
    } catch (error) {
      return { error: authErrorMessage(error, request?.mode) };
    }
  });
  const registerDevice = async () => {
    try {
      if ((await client?.auth.getSession())?.data?.session)
        await client.rpc("orbit_devices_list", { p_name: deviceName });
    } catch {
      /* Offline access remains available. */
    }
  };
  void registerDevice();
  setInterval(() => void registerDevice(), 300000).unref();
  handle("desktop-settings", (changes) => {
    if (!changes) return desktop.settings();
    const result = desktop.update(changes);
    if (typeof changes.shareCalendars === "boolean") shareCalendars();
    return result;
  });
  // The page reports its time zone (it notices changes reliably); reminders are re-planned in that zone.
  handle("reschedule", (zone) => {
    if (typeof zone === "string" && /^[A-Za-z0-9_+\-/]{1,64}$/.test(zone) && zone !== process.env.TZ)
      process.env.TZ = zone;
    desktop.scheduler.reschedule();
  });
  if (isWindows) app.setAppUserModelId("com.orbit.planner");
  desktop = setupDesktop({ window, store, iconPath: path.join(__dirname, "assets", "orbit.png") });
  if (process.env.ORBIT_TEST_DATA) global.orbitTestDesktop = desktop;
  // When Windows knows the time zone better than the engine (British Columbia's UTC−7 all year), the
  // page uses Windows' zone. The last answer applies at once; Windows is asked again on every start.
  // The engine only takes the override once the page has loaded; earlier it stalls.
  let pageLoaded;
  const loaded = new Promise((resolve) => (pageLoaded = resolve));
  const useZone = async (zone) => {
    await loaded;
    try {
      if (!window.webContents.debugger.isAttached()) window.webContents.debugger.attach("1.3");
      await window.webContents.debugger.sendCommand("Emulation.setTimezoneOverride", { timezoneId: zone || "" });
      process.env.TZ = zone || process.env.TZ;
      if (!window.isDestroyed()) window.webContents.send("changed");
    } catch (error) {
      console.warn("orbit.timezone", error.message);
    }
  };
  const savedZone = store.setting("timeZoneOverride");
  if (savedZone) void useZone(savedZone);
  if (isWindows)
    require("node:child_process").execFile(
      "powershell.exe",
      ["-NoProfile", "-NonInteractive", "-Command", WINDOWS_ZONE_SCRIPT],
      { windowsHide: true, timeout: 15000 },
      async (error, stdout) => {
        if (error) return;
        const zone = correctedZone(parseWindowsZone(stdout), engineZone);
        if ((zone || "") === (savedZone || "")) return;
        store.setting("timeZoneOverride", zone || "");
        await useZone(zone);
      },
    );
  window.once("ready-to-show", () => window.show());
  setTimeout(() => !window.isDestroyed() && !window.isVisible() && window.show(), 3000).unref?.();
  await window.loadURL("orbit://app");
  pageLoaded();
  showWidgetToday = () => {
    if (!pendingWidgetToday || window.isDestroyed()) return;
    pendingWidgetToday = false;
    if (window.isMinimized()) window.restore();
    window.show();
    window.focus();
    window.webContents.send("widget-today");
  };
  showWidgetToday();
  updates.start();
  if (pendingRecoveryURL) void recoveryHandler();
  window.on("focus", () => {
    void sync.run();
    // Coming back to Orbit checks for updates too, at most every 5 minutes.
    void updates.checkIfDue(5 * 60000);
    void calendarAccounts.refreshIfStale(60000);
  });
  // Orbit lives in the tray, so opening or closing the window is when an update check is most useful.
  for (const event of ["show", "hide"]) window.on(event, () => void updates.checkIfDue());
  // A sleeping PC can miss midnight; tell the page to re-check the day.
  for (const event of ["resume", "unlock-screen"])
    powerMonitor.on(event, () => {
      window?.webContents.send("wake");
      desktop?.scheduler.reschedule();
    });
  // Realtime is the normal wake-up path. This slower poll repairs missed socket
  // events and reconnect gaps without downloading every record every 20 seconds.
  setInterval(() => void sync.run(), 120000).unref();
  setInterval(() => void calendarAccounts.refresh(), 300000).unref();
  if (client) {
    const subscribeRealtime = async () => {
      const { data } = await client.auth.getSession();
      if (realtimeChannel) await client.removeChannel(realtimeChannel);
      realtimeChannel = null;
      const uid = data.session?.user?.id;
      if (!uid) return;
      realtimeChannel = client
        .channel("planner:" + uid)
        .on(
          "postgres_changes",
          { event: "*", schema: "public", table: "orbit_records", filter: "user_id=eq." + uid },
          () => void sync.run(),
        )
        .subscribe((status) => {
          if (status === "SUBSCRIBED") void sync.run();
        });
    };
    // The Windows release workflow announces each new release on this public channel, so running
    // copies check right away instead of at the next hourly check (scripts/announce-release.cjs).
    client
      .channel("orbit-releases")
      .on("broadcast", { event: "release" }, () => void updates.announced())
      .subscribe();
    client.auth.onAuthStateChange((event) => {
      if (event !== "USER_UPDATED") setTimeout(() => void subscribeRealtime(), 0);
    });
    void subscribeRealtime();
    void sync.run();
  }
});
app.on("window-all-closed", () => app.quit());
app.on("before-quit", () => store?.close());
