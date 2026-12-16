const { contextBridge, ipcRenderer, webFrame } = require("electron");
contextBridge.exposeInMainWorld("orbit", {
  isMac: process.platform === "darwin",
  dictate: () => ipcRenderer.invoke("dictate"),
  voice: (command) => ipcRenderer.invoke("voice", command),
  onVoice: (callback) => ipcRenderer.on("voice", (_, message) => callback(message)),
  copy: (value) => ipcRenderer.invoke("copy", value),
  addToCalendar: (service, task) => ipcRenderer.invoke("add-to-calendar", { service, task }),
  openMap: (location) => ipcRenderer.invoke("open-map", { location }),
  openLink: (url) => ipcRenderer.invoke("open-link", url),
  addNotePhoto: (bytes) => ipcRenderer.invoke("add-note-photo", bytes),
  copyNotePhoto: (id) => ipcRenderer.invoke("copy-note-photo", id),
  timerDone: (title) => ipcRenderer.invoke("timer-done", title),
  undo: () => ipcRenderer.invoke("undo"),
  redo: () => ipcRenderer.invoke("redo"),
  backup: (mode, options) => ipcRenderer.invoke("backup", { mode, ...options }),
  devices: () => ipcRenderer.invoke("devices"),
  removeDevice: (id) => ipcRenderer.invoke("remove-device", id),
  batch: (changes) => ipcRenderer.invoke("batch", changes),
  read: (since) => ipcRenderer.invoke("read", since),
  saveTodayLayout: (layout, seed = false) => ipcRenderer.invoke("today-layout", { layout, seed }),
  put: (key, payload, deleted) => ipcRenderer.invoke("put", { key, payload, deleted }),
  auth: async (mode, email, password) => {
    const result = await ipcRenderer.invoke("auth", { mode, email, password });
    if (result.error) throw Error(result.error);
    return result.message;
  },
  sync: () => ipcRenderer.invoke("sync"),
  linkedCalendars: async (request) => {
    const result = await ipcRenderer.invoke("linked-calendars", request).catch(() => {
      throw Error("Couldn’t complete the calendar request. Try again.");
    });
    if (result.error) throw Error(result.error);
    return result.value;
  },
  resolve: (key, choice) => ipcRenderer.invoke("resolve", { key, choice }),
  onSyncStatus: (callback) => ipcRenderer.on("sync-status", (_, value) => callback(value)),
  onChange: (callback) => ipcRenderer.on("changed", () => callback()),
  macWidgets: (snapshot, acknowledged) => ipcRenderer.invoke("mac-widgets", { snapshot, acknowledged }),
  onWidgetToday: (callback) => ipcRenderer.on("widget-today", () => callback()),
  onWake: (callback) => ipcRenderer.on("wake", () => callback()),
  onQuickAdd: (callback) => ipcRenderer.on("quick-add", () => callback()),
  desktopSettings: (changes) => ipcRenderer.invoke("desktop-settings", changes ?? null),
  updates: (command = "status", version) => ipcRenderer.invoke("updates", { command, version }),
  onUpdateStatus: (callback) => ipcRenderer.on("update-status", (_, value) => callback(value)),
  finishOnboarding: () => ipcRenderer.invoke("onboarded"),
  reschedule: (zone) => ipcRenderer.invoke("reschedule", zone),
  mica: process.argv.includes("--orbit-mica"),
  titleOverlay: process.argv.includes("--orbit-title-overlay"),
  titleMac: process.argv.includes("--orbit-title-mac"),
  setTitleBar: (colors) => ipcRenderer.invoke("title-bar", colors),
  setAppearance: (name) => ipcRenderer.invoke("appearance", name),
  // The system spell checker, for autocorrect: is the word misspelled, and what would it suggest.
  spell: (word) => {
    try {
      const misspelled = webFrame.isWordMisspelled(word);
      return { misspelled, suggestions: misspelled ? webFrame.getWordSuggestions(word) : [] };
    } catch {
      return null;
    }
  },
});
