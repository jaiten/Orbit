// Shared renderer state and helpers. Loaded first; page scripts build on these globals.
// Accent colours live in tokens.css, generated from shared/design-tokens.json.
// The three free accents, then the six unlocked by milestone badges (shared/rewards.json).
const accents = [
  ...OrbitRewardsData.freeAccents,
  ...OrbitRewardsData.badges.filter((b) => b.unlocks).map((b) => b.unlocks),
];
function applyAccent(name) {
  // A retired accent picked before stays until another is chosen; it is just no longer offered.
  if (!accents.includes(name) && !OrbitRewardsData.retiredAccents?.includes(name)) name = "coral";
  document.documentElement.dataset.accent = name;
  localStorage.setItem("accent", name);
}
applyAccent(localStorage.getItem("accent") || "coral");

const visitDate = new Date().toLocaleDateString("en-CA");
if (localStorage.getItem("lastVisit") !== visitDate) {
  localStorage.setItem("lastVisit", visitDate);
  localStorage.setItem("visitDays", String(Number(localStorage.getItem("visitDays") || 0) + 1));
}

const api = window.orbit;
const isMac = api.isMac === true;
const shortcutLabel = (keys) => (isMac ? keys.replaceAll("Ctrl+Y", "⌘+Shift+Z").replaceAll("Ctrl", "⌘") : keys);
const primaryModifier = (event) => (isMac ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey);
if (isMac) {
  document.querySelectorAll("kbd").forEach((label) => (label.textContent = shortcutLabel(label.textContent)));
  document.querySelectorAll('[title*="Ctrl+"]').forEach((element) => (element.title = shortcutLabel(element.title)));
  document.querySelectorAll('[aria-keyshortcuts^="Control+"]').forEach((element) => {
    element.setAttribute("aria-keyshortcuts", element.getAttribute("aria-keyshortcuts").replace("Control+", "Meta+"));
  });
}
const $ = (s) => document.querySelector(s);
let state = { records: [] },
  page = "today",
  editing = null,
  editingHabit = null,
  editingList = null,
  selectedList = null,
  accountEmail = "",
  resendAfter = 0,
  completedOpen = localStorage.getItem("todayCompletedExpanded") !== "false",
  historyHabitID = null;

/** The 12/24-hour clock chosen in Settings → Calendar (12-hour unless 24 is chosen). */
const clockHour12 = () => localStorage.getItem("calendarClock") !== "24";
function dayKey(d) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}
function localDay(key) {
  return new Date(key + "T12:00:00");
}
function esc(s) {
  return String(s ?? "").replace(
    /[&<>"']/g,
    (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c],
  );
}
let renderRows = null;
function withRenderRows(build) {
  const previous = renderRows;
  renderRows = new Map();
  try {
    return build();
  } finally {
    renderRows = previous;
  }
}
/**
 * Records grouped by entity ("tasks", "habit_logs"…), rebuilt only when the records change (a load
 * replaces `state`, a local edit bumps `localEdits`). Without it every `rows()` call scanned every
 * record, and helpers such as `dayStart()` run once per task, so large plans took seconds to redraw.
 */
let entityIndex = null,
  entityIndexRecords = null,
  entityIndexEdits = -1;
function recordsOf(entity) {
  if (entityIndexRecords !== state.records || entityIndexEdits !== localEdits) {
    entityIndex = new Map();
    for (const record of state.records) {
      if (record.deleted) continue;
      const slash = record.key.indexOf("/");
      const name = slash < 0 ? record.key : record.key.slice(0, slash);
      if (!entityIndex.has(name)) entityIndex.set(name, []);
      entityIndex.get(name).push(record);
    }
    entityIndexRecords = state.records;
    entityIndexEdits = localEdits;
  }
  return entityIndex.get(entity) || [];
}
const rows = (entity) => {
  if (renderRows?.has(entity)) return renderRows.get(entity).slice();
  // Fresh objects each time: callers may change what they get back before saving it.
  const result = recordsOf(entity).map((r) => ({ ...r.payload, _key: r.key }));
  renderRows?.set(entity, result);
  return result.slice();
};
function taskDate(t) {
  return t.hasTime && t.dueDate ? dayKey(new Date(t.dueDate)) : t.localDate;
}
const SOMEDAY = OrbitPlanner.SOMEDAY_LIST_ID;
// The planner day starts at the synced day start (2 AM by default), not at midnight: "today",
// completions, check-ins and new habits use the planner day; scheduled dates and times do not move.
const dayStart = () =>
  OrbitPlanner.dayStartMinutes(rows("preferences").find((p) => p.id === OrbitPlanner.PREFERENCES_ID)?.dayStartMinutes);
const plannerNow = () => OrbitPlanner.plannerDate(Date.now(), dayStart());
const plannerDay = (time) => OrbitPlanner.plannerDayKey(time, dayStart());
const today = () => dayKey(plannerNow());
const tomorrow = () => OrbitHabits.addDays(today(), 1);
/** "Monday, November 2nd", as on iPhone (DateText.long). */
function longDate(key) {
  const date = localDay(key),
    day = date.getDate();
  const suffix = day % 100 >= 11 && day % 100 <= 13 ? "th" : ["th", "st", "nd", "rd"][day % 10] || "th";
  return date.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric" }) + suffix;
}
function planItem(t) {
  return {
    day: taskDate(t) || null,
    completedDay: t.completedAt ? plannerDay(t.completedAt) : null,
    someday: t.listID === SOMEDAY,
    deadline: t.deadline || null,
  };
}
/** Saves tasks, creating the built-in Someday list the first time something moves there. */
function saveTasks(tasks, extra = []) {
  const changes = tasks.map((t) => ({ key: t._key || "tasks/" + t.id, payload: clean(t) }));
  const needsSomeday = tasks.some((t) => t.listID === SOMEDAY);
  const hasSomeday = state.records.some((r) => r.key === "lists/" + SOMEDAY && !r.deleted);
  if (needsSomeday && !hasSomeday) changes.unshift({ key: "lists/" + SOMEDAY, payload: OrbitPlanner.somedayList() });
  return api.batch([...changes, ...extra]);
}
/** A small notice on Today when sync kept two versions of something; links to the review screen. */
function conflictBanner() {
  const count = state.records.filter((r) => r.conflict).length;
  if (!count) return "";
  const what = count === 1 ? "1 item has" : `${count} items have`;
  return `<button class="banner" data-review-conflicts>${what} two versions to review</button>`;
}
function clean({ _key, ...payload }) {
  return payload;
}
function put(entity, data, deleted = false) {
  const { _key, ...payload } = data;
  return api.put(_key || `${entity}/${payload.id}`, payload, deleted);
}

let noticeTimer = null;
/** A message at the top of the window; with dismissAfter (ms) it goes away by itself. */
function showNotice(message, { dismissAfter = 0, action: choice = null } = {}) {
  clearTimeout(noticeTimer);
  // Errors from the app's main process arrive wrapped in words meant for programmers.
  message = String(message).replace(/^Error invoking remote method '[^']*': (?:\w*Error: )?/, "");
  // Messages float over the page, so ones without a button leave by themselves after a while.
  if (!dismissAfter && !choice) dismissAfter = 8000;
  if (dismissAfter) noticeTimer = setTimeout(() => ($("#notice").hidden = true), dismissAfter);
  const notice = $("#notice"),
    text = document.createElement("span"),
    close = document.createElement("button");
  text.textContent = message;
  close.textContent = "×";
  close.setAttribute("aria-label", "Dismiss message");
  close.onclick = () => {
    notice.hidden = true;
  };
  const extra = [];
  if (choice) {
    const button = document.createElement("button");
    button.className = "notice-action";
    button.textContent = choice.label;
    button.onclick = () => {
      notice.hidden = true;
      choice.run();
    };
    extra.push(button);
  }
  notice.replaceChildren(text, ...extra, close);
  // Inside the open window, when there is one: behind it the message couldn't be seen or clicked.
  const host = [...document.querySelectorAll("dialog:modal")].at(-1) || $("main");
  if (notice.parentElement !== host) host.prepend(notice);
  notice.hidden = false;
}

// A message shown in a window outlives it: when the window closes, it goes back to the page.
document.addEventListener(
  "close",
  (event) => {
    const notice = $("#notice");
    if (event.target.contains?.(notice)) $("main").prepend(notice);
  },
  true,
);

function openDialog(dialog) {
  document.querySelectorAll("dialog[open]").forEach((open) => {
    if (open !== dialog) open.close();
  });
  if (!dialog.open) dialog.showModal();
}
/** Editors open with the cursor at the end of the title, ready to type (not on the × button). */
function focusTitle(dialog) {
  requestAnimationFrame(() => {
    const field = dialog.querySelector('[name="title"]');
    if (!field || field.disabled || !dialog.open) return;
    field.focus({ preventScroll: true });
    const end = field.value.length;
    field.setSelectionRange?.(end, end);
  });
}
let actionBusy = false;
async function action(fn) {
  if (actionBusy) return;
  actionBusy = true;
  try {
    await fn();
    await load(true);
  } catch (e) {
    showNotice(e.message);
  } finally {
    actionBusy = false;
  }
}

// Sync can deliver new records while a dialog or field is in use; defer the render until it is safe.
let onboardingShown = false,
  contentSignature = "",
  pendingRender = false,
  loadSequence = 0,
  renderRevision = 0;
let pointerBusy = false;
document.addEventListener(
  "pointerdown",
  () => {
    pointerBusy = true;
  },
  true,
);
const endPointer = () =>
  setTimeout(() => {
    pointerBusy = false;
    flushPending();
  }, 0);
document.addEventListener("pointerup", endPointer, true);
document.addEventListener("pointercancel", endPointer, true);
window.addEventListener("blur", endPointer);
function interacting() {
  return (
    pointerBusy ||
    !!document.querySelector("dialog[open], details.mac-picker[open], #row-menu:not([hidden])") ||
    document.activeElement?.closest?.("[contenteditable=true]") ||
    ["INPUT", "TEXTAREA", "SELECT"].includes(document.activeElement?.tagName)
  );
}
// A tick shows at once. The lists then wait a moment before they re-form, so the tick is seen landing
// and the row folds away instead of flying across the page; ticking several in a row keeps them all
// in place until there is a pause. Reduced motion skips the wait.
const TICK_PAUSE = 380;
let tickHoldUntil = 0,
  tickTimer = null,
  localEdits = 0;
const tickedRows = new Set();
const holdingTicks = () => performance.now() < tickHoldUntil;
function holdForTick(flipID) {
  if (reducedMotion()) return;
  tickedRows.add(flipID);
  // Long enough to cover the fade that follows the pause.
  tickHoldUntil = performance.now() + TICK_PAUSE + 400;
  clearTimeout(tickTimer);
  tickTimer = setTimeout(foldTicked, TICK_PAUSE);
}
/** The pause is over: ticked rows that are about to leave their list fade, then everything re-forms. */
async function foldTicked() {
  const mine = tickTimer;
  let leaving = [];
  try {
    // Where each row will be after the re-render, to see which ones change lists.
    const next = document.createElement("div");
    next.innerHTML = pageHTML();
    const after = new Map();
    next.querySelectorAll("[data-flip]").forEach((row) => after.set(row.dataset.flip, rowGroup(row)?.key ?? null));
    leaving = [...document.querySelectorAll("#content [data-flip]")].filter(
      (row) => tickedRows.has(row.dataset.flip) && after.get(row.dataset.flip) !== (rowGroup(row)?.key ?? null),
    );
    // A finished task also leaves Calendar's time grid.
    document.querySelectorAll("#content .schedule-event[data-drag-task]").forEach((block) => {
      const id = block.dataset.dragTask;
      if (tickedRows.has("task-" + id) && !next.querySelector(`.schedule-event[data-drag-task="${CSS.escape(id)}"]`))
        leaving.push(block);
    });
  } catch (error) {
    console.warn("orbit.fold", error);
  }
  if (leaving.length) await fadeRows(leaving);
  // Another tick restarted the pause while these faded; they all fold together when it ends.
  if (mine !== tickTimer) return;
  tickedRows.clear();
  tickHoldUntil = 0;
  void load(true);
}
/** Puts a change on screen before it is saved: the record in memory, so the next click sees it. */
function applyLocally(key, payload) {
  localEdits++;
  const index = state.records.findIndex((r) => r.key === key);
  const record = { ...(index < 0 ? {} : state.records[index]), key, payload, deleted: false };
  if (index < 0) state.records.push(record);
  else state.records[index] = record;
}
/**
 * Draws (or takes back) the tick on every row for an item, with the words a screen reader hears.
 * Returns how many rows it found.
 */
function showTick(selector, done, label, detail, complete = done) {
  const buttons = document.querySelectorAll(selector);
  buttons.forEach((button) => {
    const mark = button.querySelector(".tick, .progress-tick");
    if (mark) mark.outerHTML = tick(done, done);
    button.setAttribute("aria-checked", String(done));
    button.setAttribute("aria-label", label);
    const row = button.closest(".check-tile");
    if (!row) return;
    row.classList.toggle("complete", complete);
    row.classList.remove("in-progress");
    row.querySelectorAll(".row-body, .habit-log").forEach((body) => {
      if (body.getAttribute("aria-label")) body.setAttribute("aria-label", label + (body.dataset.ruleLabel || ""));
    });
    if (detail) {
      const text = row.querySelector(".row-detail");
      if (text) {
        text.textContent = detail(row);
        text.classList.toggle("met", complete);
      }
    }
  });
  return buttons.length;
}
/** Ticks are never dropped or made to wait for one another: each shows at once and they save in order. */
let tickSaves = Promise.resolve();
function tickAction(fn) {
  const saved = fn();
  tickSaves = tickSaves
    .then(() => saved)
    .then(
      () => load(true),
      (error) => {
        showNotice(error.message);
        return load(true);
      },
    );
  return tickSaves;
}

let pendingSyncStatus = null;
let syncStatusTimer;
function updateSync(value) {
  pendingSyncStatus = value;
  clearTimeout(syncStatusTimer);
  // Let a short sync cycle finish before changing the visible status. Keep typing quiet.
  syncStatusTimer = setTimeout(flushSyncStatus, value.syncing ? 1200 : 350);
}
function flushSyncStatus() {
  if (!pendingSyncStatus) return;
  if (
    page === "note" ||
    document.querySelector("dialog[open]") ||
    ["INPUT", "TEXTAREA"].includes(document.activeElement?.tagName)
  )
    return;
  const value = pendingSyncStatus;
  pendingSyncStatus = null;
  const icon = $("#sync-status");
  const status = value.status || "Saved on this device";
  icon.dataset.state = value.syncing
    ? "syncing"
    : /Saved locally|review|too long/.test(status)
      ? "attention"
      : state.email
        ? "synced"
        : "local";
  if ($("#sync-details")) $("#sync-details").textContent = status;
  $("#sync-text").textContent = value.syncing
    ? "Syncing…"
    : status === "All changes synced"
      ? "Synced"
      : status.split(" · ")[0];
  icon.title = status;
  icon.setAttribute("aria-label", "Sync: " + status);
}
document.addEventListener("focusout", () => setTimeout(flushSyncStatus, 400));
document.addEventListener("close", () => setTimeout(flushSyncStatus, 400), true);
/**
 * The records as of the last read, by key, with the store's change number and generation. A load then
 * asks only for what changed since (`api.read({ since, generation })`) and merges it in, instead of
 * reading and comparing every record after every save. A full read comes back when the store can't
 * answer that way (first load, after the planner is cleared, or a store without change numbers).
 */
let readRecords = null,
  readEdits = -1,
  readSeq = null,
  readGeneration = null;
async function load(force = false) {
  const sequence = ++loadSequence;
  const revision = renderRevision;
  const edits = localEdits;
  const next = await api.read(
    readRecords && readSeq !== null ? { since: readSeq, generation: readGeneration } : undefined,
  );
  if (sequence !== loadSequence) return;
  // Something was ticked while this was being read, so it is already out of date; the load that
  // follows that tick's save brings everything in.
  if (edits !== localEdits) return;
  const changed = next.incremental && readRecords ? next.records.length : null;
  if (changed === null) readRecords = new Map(next.records.map((r) => [r.key, r]));
  else for (const record of next.records) readRecords.set(record.key, record);
  readSeq = Number.isInteger(next.seq) ? next.seq : null;
  readGeneration = next.generation ?? null;
  // Unchanged records keep the same array, so everything worked out from them stays cached.
  // (Not if a local edit has added to that array since it was read.)
  next.records = changed === 0 && readEdits === localEdits ? state.records : [...readRecords.values()];
  readEdits = localEdits;
  const signature =
    readSeq !== null
      ? JSON.stringify([readGeneration, readSeq, next.email, next.configured, next.recoveryReady, next.todayLayout])
      : JSON.stringify({
          records: next.records.map((r) => ({
            key: r.key,
            payload: r.payload,
            deleted: r.deleted,
            conflict: r.conflict,
          })),
          email: next.email,
          configured: next.configured,
          recoveryReady: next.recoveryReady,
          todayLayout: next.todayLayout,
        });
  const notice = next.accountNotice;
  state = next;
  updateSync(next);
  updateUndo(next);
  // A notes password kept only on this device (before it synced) is uploaded once.
  void OrbitLocks.migrate();
  try {
    checkRewards();
  } catch (error) {
    console.warn("orbit.rewards", error);
  }
  if (next.onboarded === false && !onboardingShown) {
    onboardingShown = true;
    showOnboarding();
  }
  if (notice) {
    page = "account";
    showNotice(notice);
    force = true;
  }
  if (!force && signature === contentSignature) {
    pendingRender = false;
    return;
  }
  if (
    document.querySelector("dialog[open]") ||
    revision !== renderRevision ||
    holdingTicks() ||
    ((!force || page === "note") && interacting())
  ) {
    pendingRender = true;
    setTimeout(flushPending, 0);
    return;
  }
  receiveTodayLayout(next.todayLayout);
  contentSignature = signature;
  pendingRender = false;
  render();
}
function flushPending() {
  if (pendingRender && !interacting() && !holdingTicks()) void load();
}
document.addEventListener("toggle", flushPending, true);
document.addEventListener("close", flushPending, true);
document.addEventListener("focusout", () => setTimeout(flushPending, 0));

// Week start follows the system locale (Sunday or Monday), like iOS.
const weekStart = (() => {
  try {
    const locale = new Intl.Locale(navigator.language);
    const info = locale.getWeekInfo?.() ?? locale.weekInfo;
    return (info?.firstDay ?? 7) % 7;
  } catch {
    return 0;
  }
})();
/** The day Calendar's weeks and the date picker start on: Settings → Calendar, else the system's. Like iPhone. */
let calendarWeekStart = (() => {
  try {
    const saved = localStorage.getItem("calendarWeekStart");
    return saved === "0" || saved === "1" ? Number(saved) : weekStart;
  } catch {
    return weekStart;
  }
})();
/**
 * All check-ins, one shared list until the records change, so OrbitHabits can index it once (see
 * logIndex) instead of scanning it for every day of every habit. Read it; don't change it.
 */
let habitLogsCache = null,
  habitLogsSource = null;
const habitLogs = () => {
  const source = recordsOf("habit_logs");
  if (source !== habitLogsSource) {
    habitLogsCache = source.map((r) => ({ ...r.payload, _key: r.key }));
    habitLogsSource = source;
  }
  return habitLogsCache;
};
function dailyCount(h, date = today()) {
  return OrbitHabits.dayCount(h, habitLogs(), date);
}
function checked(h, date = today()) {
  return OrbitHabits.checkedOn(h, habitLogs(), date);
}
/**
 * A habit whose goal is met: today's check-ins for a daily habit, the week's or month's for a weekly or
 * monthly one. Only then is its row struck through; a weekly habit ticked today (1 of 3 this week) shows
 * its tick but stays open.
 */
function finished(h, date = today()) {
  return OrbitHabits.period(h) ? progress(h, date) >= (h.target || 1) : checked(h, date);
}
function progress(h, date = today()) {
  return OrbitHabits.periodProgress(h, habitLogs(), date, weekStart);
}
function dueOn(h, date = today()) {
  return OrbitHabits.dueOn(h, habitLogs(), date, weekStart);
}
function habitDetail(h, date = today()) {
  if (OrbitHabits.isAvoid(h)) {
    if (OrbitHabits.slipped(h, habitLogs(), date)) return "Slipped today";
    const ticked = checked(h, date);
    const run = OrbitHabits.streak(h, habitLogs(), ticked ? date : OrbitHabits.addDays(date, -1), weekStart);
    return OrbitHabits.avoidDetail(ticked, run);
  }
  const schedule = OrbitHabits.schedule(h);
  const unit = OrbitHabits.period(h);
  // A weekdays habit on Saturday (or weekends on a weekday) isn't due: say so, as on iPhone.
  if (!unit && !OrbitHabits.isCounter(h) && !OrbitHabits.scheduledOn(h, date))
    return `${OrbitHabits.label(h)}, not today`;
  const count = `${progress(h, date)} of ${h.target} ${unit ? `this ${unit}` : "today"}`;
  return schedule === "DAILY" || unit ? count : `${OrbitHabits.label(h)}, ${count}`;
}

const pencil =
  '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="m15 5 4 4M4 20l4-1L20 7a2.8 2.8 0 0 0-4-4L4 15z"/></svg>';
const plus = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 5v14M5 12h14"/></svg>';
const HABIT_COLORS = ["sage", "lavender", "honey", "clay", "teal", "rose", "blue", "plum"];
const colorName = (c) => (HABIT_COLORS.includes(c) ? c : "sage");
/** Default colour for a new habit, so habits mix (OrbitHabits.nextColor); `extra` are colours about to be added. */
const nextHabitColor = (extra = []) =>
  OrbitHabits.nextColor([
    ...rows("habits")
      .sort((a, b) => (a.createdAt || 0) - (b.createdAt || 0))
      .map((h) => h.color),
    ...extra,
  ]);

// The item just completed or checked: its tick plays the completion animation once, on the next render.
let poppedID = null;
/** Round checkbox: a coral ring; done fills it and draws a white tick. */
function tick(done, pop = false) {
  return `<span class="tick ${done ? "done" : ""} ${pop && done ? "pop" : ""}" aria-hidden="true"><i></i><svg viewBox="0 0 24 24"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg></span>`;
}
/** Section heading with a tiny uppercase note on the right ("7 days"). */
/**
 * Folded sections: a board column, or a Today section sorted by @rule or category, can be folded down to its
 * heading (the chevron beside its count) and opened again when you get to it. Remembered on this device.
 */
/**
 * Long task titles cut off at two lines get a chevron at the row's end that shows the whole title in place,
 * without opening the editor; again folds it. Kept until the app closes. Like iPhone.
 */
const expandedTasks = new Set();
function labelMore(more, open, title) {
  more.setAttribute("aria-expanded", String(open));
  more.setAttribute("aria-label", (open ? "Show less of " : "Show all of ") + title);
  more.title = open ? "Show less" : "Show all";
}
function markLongTitles() {
  // Every title is measured before any row changes: alternating the two lays the page out once per row.
  const long = [...document.querySelectorAll("#content .task-row")].flatMap((row) => {
    const id = row.dataset.rowMenu?.replace("task:", "");
    const title = row.querySelector(".row-title");
    if (!id || !title || row.querySelector(".row-more")) return [];
    const open = expandedTasks.has(id);
    return open || title.scrollHeight > title.clientHeight + 2 ? [{ row, id, title, open }] : [];
  });
  for (const { row, id, title, open } of long) {
    row.classList.toggle("expanded", open);
    const more = document.createElement("button");
    more.type = "button";
    more.className = "row-more";
    more.dataset.expandTask = id;
    more.innerHTML = '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m6 9 6 6 6-6"/></svg>';
    labelMore(more, open, title.textContent);
    row.querySelector(".row-body")?.after(more);
  }
}
document.addEventListener("click", (event) => {
  const button = event.target.closest("[data-expand-task]");
  if (!button) return;
  event.stopPropagation();
  const id = button.dataset.expandTask;
  if (!expandedTasks.delete(id)) expandedTasks.add(id);
  const row = button.closest(".task-row");
  const open = expandedTasks.has(id);
  row.classList.toggle("expanded", open);
  labelMore(button, open, row.querySelector(".row-title").textContent);
});
const foldedGroups = new Set(JSON.parse(localStorage.getItem("foldedGroups") || "[]"));
function foldButton(key, name) {
  const folded = foldedGroups.has(key);
  return `<button type="button" class="fold-button" data-fold="${esc(key)}" aria-expanded="${!folded}" aria-label="${folded ? "Show" : "Hide"} ${esc(name)}" title="${folded ? "Show" : "Hide"} ${esc(name)}"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m8 10 4 4 4-4"/></svg></button>`;
}
document.addEventListener("click", (event) => {
  const button = event.target.closest("[data-fold]");
  if (!button) return;
  const key = button.dataset.fold;
  if (!foldedGroups.delete(key)) foldedGroups.add(key);
  localStorage.setItem("foldedGroups", JSON.stringify([...foldedGroups]));
  render();
});
/**
 * How many tasks a section has open. Under the pointer the number turns into a tick, and a click finishes
 * them all in one change, with Undo.
 */
const checkAllLabel = (tasks, name) =>
  `Complete ${tasks.length === 1 ? "1 task" : `all ${tasks.length} tasks`} in ${esc(name)}`;
const checkAllAttributes = (tasks, name) =>
  `type="button" data-check-all="${esc(tasks.map((task) => task.id).join(" "))}" aria-label="${checkAllLabel(tasks, name)}" title="${checkAllLabel(tasks, name)}"`;
const CHECK_ALL_TICK =
  '<svg class="check-all-tick" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="10"/><path pathLength="1" d="m7.5 12.5 3 3 6-6.5"/></svg>';
function checkAllCount(items, name) {
  const open = items.filter((task) => !task.completedAt);
  if (!open.length) return `<span>${items.length}</span>`;
  return `<button class="check-all" ${checkAllAttributes(open, name)}><span class="check-all-number">${open.length}</span>${CHECK_ALL_TICK}</button>`;
}
async function checkAll(ids) {
  const chosen = () => rows("tasks").filter((task) => ids.includes(task.id));
  const open = chosen().filter((task) => !task.completedAt);
  if (!open.length) return;
  await completeTasks(open);
  const done = open.map((task) => task.id);
  // Reopens exactly these, so it is right even if something else has changed since.
  showNotice(`Completed ${open.length} ${open.length === 1 ? "task" : "tasks"}`, {
    dismissAfter: 8000,
    action: {
      label: "Undo",
      run: () =>
        void action(() => completeTasks(chosen().filter((task) => done.includes(task.id) && task.completedAt))),
    },
  });
}
// Ahead of the header's own click, which folds the section (or opens the category on Today).
document.addEventListener(
  "click",
  (event) => {
    const button = event.target.closest?.("[data-check-all]");
    if (!button) return;
    event.preventDefault();
    event.stopPropagation();
    // The next section slides under the pointer, so the second half of a double-click must not finish it too.
    if (event.detail > 1) return;
    void action(() => checkAll(button.dataset.checkAll.split(" ")));
  },
  true,
);
function sectionLabel(title, note = "") {
  return `<div class="section-label"><h2>${title}</h2>${note ? `<span>${note}</span>` : ""}</div>`;
}
/**
 * Inline task entry: Return saves, then the field is ready for the next item; Return on an empty field
 * leaves it. The field grows as you type, and long text (OrbitNotes) becomes a note.
 */
function addField(placeholder = "Add a task, like gym tomorrow 6pm") {
  // Long captures outside Notes turn into a note card in place (see captureNoteMode in quick-add.js).
  const asNote = captureBecomesNote(inlineDraft);
  return `<form id="inline-add-form" class="inline-capture ${asNote ? "note-form" : ""}">
    <div class="add-field">${captureNoteHead(asNote)}<textarea id="inline-task-input" aria-label="New task" placeholder="${esc(placeholder)}" maxlength="5000" autocomplete="off" spellcheck="true" rows="1">${esc(inlineDraft)}</textarea>
      <span class="capture-tools">
        <button type="button" class="icon-button" id="inline-dictate" aria-label="Speak tasks" title="Speak tasks"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg></button
        ><button type="button" class="icon-button" data-quick-add aria-label="Task options" title="Date, time and section"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="3"/><path d="M7 3v4m10-4v4M3 10h18"/></svg></button
        ><button type="submit" class="icon-button capture-submit" aria-label="Add a task" title="Add (Enter)"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 19V5M5 12l7-7 7 7"/></svg></button>
      </span><div class="capture-photos" data-capture-photos ${capturePhotos.length ? "" : "hidden"}>${capturePhotoStrip()}</div>
    </div><div class="chip-row inline-chip" aria-live="polite"><p id="inline-preview" class="chip" hidden></p></div>
    <div id="inline-overlap" hidden><p id="inline-overlap-text"></p><button type="button" id="inline-save-overlap">Add anyway</button></div>
    <p id="inline-receipt" class="secondary" role="status">${esc(recentReceipt())}</p>
  </form>`;
}
/** The last capture's "Added to …" line survives the re-render that follows saving, for a few seconds. */
let captureReceiptNote = { text: "", at: 0 };
const recentReceipt = () => (Date.now() - captureReceiptNote.at < 6000 ? captureReceiptNote.text : "");
/** "Your plan": the day's count and a bar that fills with a spring. */
function planCard(done, total, parts = "") {
  // parts says what the count is made of ("5 tasks and 3 habits"), so it matches what the page shows.
  return `<div class="card plan-card">
    <div class="eyebrow">Your plan</div>
    <div class="plan-count">${total ? `${done} of ${total} done` : "A clear day"}</div>${total && parts ? `<div class="plan-parts secondary">${esc(parts)}</div>` : ""}
    <div class="plan-bar" role="progressbar" aria-label="Daily progress" aria-valuemin="0" aria-valuemax="${total}" aria-valuenow="${done}"><i data-fill="${total ? done / total : 0}"></i></div>
  </div>`;
}
/**
 * Habit boxes, oldest first. History pages arrange these in calendar order; compact Today grids
 * keep the wider layout so they do not become excessively tall.
 * Opacity is set from data-o after render (the page's CSP blocks inline styles).
 */
function boxGrid(levels, color, label, weeks = 12, dayLabels = []) {
  const done = levels.filter((l) => l >= 1).length;
  const cells = levels
    .map((level, index) =>
      level < 0
        ? '<i class="future"></i>'
        : `<i data-o="${level <= 0 ? 0 : (0.3 + 0.7 * Math.min(1, level)).toFixed(2)}"${dayLabels[index] ? ` title="${esc(dayLabels[index])}"` : ""}></i>`,
    )
    .join("");
  return `<div class="box-grid fill-${color}" role="img" aria-label="${esc(label)}: ${done} of ${levels.length} days over the last ${weeks} weeks">${cells}</div>`;
}

/**
 * Task categories: one kind, whether made in the sidebar, with #name in quick add or by merging tasks. Each
 * is a dropdown on Today and a column on Tasks (Someday is separate).
 */
const taskGroupLists = () => orderedLists("tasks");
const taskCategories = () => rows("lists").filter((l) => l.id !== SOMEDAY && l.kind !== "notes");
const categoryOptions = () => taskCategories().map((l) => [l.id, l.name]);
function rowActions(id, title, habit = false) {
  return `<span class="row-actions"><button class="icon-button" ${habit ? "data-habit-edit" : "data-edit"}="${id}" aria-label="Edit ${habit ? "habit" : "task"}: ${title}" title="Edit (E)"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m16 3 5 5-12 12-6 1 1-6zM14 5l5 5"/></svg></button><button class="icon-button danger" data-delete-row="${id}" aria-label="Delete ${title}" title="Delete"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M3 6h18M8 6V3h8v3M5 6l1 15h12l1-15M10 10v7M14 10v7"/></svg></button></span>`;
}
/**
 * A task title as HTML: links open in the browser, and an @tag that has a Someday rule is an accent pill that
 * opens that rule in Settings → Quick add rules. Other tags look like the rest of the title.
 */
function taskTitleHTML(title, ruled = ruledTags()) {
  const text = String(title ?? "");
  const links = OrbitLinks.find(text);
  const tags = ruled.size
    ? OrbitSomedayRules.tagRanges(text).filter(
        (r) => ruled.has(r.tag) && !links.some((link) => r.start < link.end && r.end > link.start),
      )
    : [];
  let out = "",
    at = 0;
  for (const r of tags) {
    out += OrbitLinks.html(text.slice(at, r.start));
    out += `<span class="rule-tag" data-open-rule="${esc(r.tag)}" title="Rule @${esc(r.tag)}, opens rule settings">${esc(text.slice(r.start, r.end))}</span>`;
    at = r.end;
  }
  return out + OrbitLinks.html(text.slice(at));
}
/** Tags that have a Someday rule. */
const ruledTags = () => new Set(somedayRules().map((rule) => rule.tag));
/** The ruled tags in a title, in order: what the row's label and menu offer to open. */
const titleRuleTags = (title, ruled = ruledTags()) => [
  ...new Set(
    OrbitSomedayRules.tagRanges(title || "")
      .map((r) => r.tag)
      .filter((tag) => ruled.has(tag)),
  ),
];
/** "8:00 – 8:30 AM". Past midnight the two times stand alone: a formatted range would add both dates. */
function timeRange(start, minutes) {
  const from = new Date(start),
    to = new Date(from.getTime() + minutes * 60000);
  if (from.toDateString() !== to.toDateString())
    return `${calendarTime(from.getTime())} – ${calendarTime(to.getTime())}`;
  return new Intl.DateTimeFormat([], { hour: "numeric", minute: "2-digit" }).formatRange(from, to);
}
function taskRow(t) {
  // A timed task with a length reads as a range ("8:00 – 8:30 AM"), not a dot-joined "8:00 AM · 30 min".
  const time =
    t.hasTime && t.dueDate
      ? t.durationMinutes
        ? timeRange(t.dueDate, t.durationMinutes)
        : calendarTime(t.dueDate)
      : "";
  const timing = focusTimer?.taskID === t.id;
  // Progress shows in the ring and the row tint, so the title keeps the room (no "In progress" text).
  const repeats = OrbitRepeats.valid(t.repeat) && !t.nextOccurrenceID ? OrbitRepeats.label(t) : "";
  // On the Tasks board a category's column can hold today's tasks too; "Today" says so, matching the Today page.
  const dueToday =
    page === "tasks" && !t.completedAt && t.listID && t.listID !== SOMEDAY && OrbitPlanner.onDay(planItem(t), today());
  // A task with pasted images says so; opening it shows them, ready to copy.
  const images = !t.isNote && t.photos?.length ? (t.photos.length === 1 ? "1 image" : `${t.photos.length} images`) : "";
  const detail = [dueToday && (time ? `Today ${time}` : "Today"), !dueToday && time, repeats && `↻ ${repeats}`, images]
    .filter(Boolean)
    .join(", ");
  // An open task with a due date says when it is due ("Due Fri"), in red once it has passed.
  const due = !t.completedAt && !t.isNote ? OrbitPlanner.deadlineLabel(t.deadline, today()) : null;
  const dueChip = due ? `<span class="due-chip due-${due.state}">${esc(due.text)}</span>` : "";
  const id = esc(t.id),
    title = esc(t.title);
  const tracking = !t.completedAt && t.progressTracking === true;
  const started = tracking && !!t.startedAt;
  const controlLabel = t.completedAt ? "Reopen" : tracking ? (started ? "Finish" : "Start") : "Complete";
  const control = tracking
    ? `<span class="progress-tick ${started ? "started" : ""} ${started && poppedID === t.id ? "pop" : ""}" aria-hidden="true"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/><circle class="progress-arc" cx="12" cy="12" r="10"/>${started ? '<path d="M7 12l3 3 7-7"/>' : '<path class="play" d="M10 7l7 5-7 5z"/>'}</svg></span>`
    : tick(!!t.completedAt, poppedID === t.id);
  const options =
    !t.completedAt &&
    (tracking ||
      (t.progressTracking == null &&
        (OrbitPlanner.suggestsProgress(t.title) || learnedProgress(t.title, t.id) === "suggest")))
      ? `<details class="progress-options"><summary aria-label="Progress options for ${title}" title="Progress options">${tracking ? "⋯" : "✦"}</summary><div>${
          tracking
            ? `${started ? `<button data-progress="${id}" data-progress-action="reset">Reset progress</button>` : ""}<button data-progress="${id}" data-progress-action="dismiss">Turn off start &amp; finish</button>`
            : `<button data-progress="${id}" data-progress-action="enable">Track start &amp; finish</button><button data-progress="${id}" data-progress-action="dismiss">No thanks</button>`
        }</div></details>`
      : "";
  // In progress: a timer is one click away (on hover, and suggested right after starting).
  const timer =
    started && !timing
      ? macPicker(`timer-${id}`, `Start a timer for ${t.title}`, timerOptions(t), "", {
          placeholder: "Timer",
          className: `timer-action ${poppedID === t.id ? "suggested" : ""}`,
          attributes: `data-timer-task="${id}"`,
        })
      : "";
  const search = [t.title, t.notes, ...(t.tags || [])].join(" ").toLowerCase();
  const rules = titleRuleTags(t.title);
  const rulesLabel = rules.length ? esc(`. Follows ${rules.map((tag) => "rule @" + tag).join(", ")}`) : "";
  return `<div class="row task-row check-tile ${t.completedAt ? "complete" : ""} ${started ? "in-progress" : ""}" data-flip="task-${id}" data-search="${esc(search)}" data-row-menu="task:${id}">
    <div class="row-line">
      <button class="row-tick" role="checkbox" aria-label="${controlLabel} ${title}" aria-checked="${!!t.completedAt}" data-toggle="${id}">${control}</button
      ><div class="row-main"><button class="row-body" aria-label="Edit ${title}${rulesLabel}" data-rule-label="${rulesLabel}" data-edit="${id}"><span class="row-title">${taskTitleHTML(t.title)}</span>${dueChip}${detail ? `<span class="row-detail">${detail}</span>` : ""}</button
      >${rowActions(id, title)}</div>${timer}${options}
    </div>${stepRows(t)}
  </div>`;
}
/**
 * An open task's steps, each with a tick of its own under the task ("Christmas shopping": Mum, Dad, …).
 * Ticking the last open step finishes the task too.
 */
function stepRows(t) {
  const steps = (t.subtasks || []).filter((step) => step?.id && String(step.title || "").trim());
  if (t.completedAt || t.isNote || !steps.length) return "";
  const id = esc(t.id);
  return `<div class="task-steps">${steps
    .map((step) => {
      const title = esc(step.title);
      return `<button class="step-row ${step.completed ? "done" : ""}" role="checkbox" aria-checked="${!!step.completed}" aria-label="${step.completed ? "Reopen" : "Complete"} step ${title}" data-step-task="${id}" data-step="${esc(step.id)}">${tick(!!step.completed)}<span class="step-title">${title}</span></button>`;
    })
    .join("")}</div>`;
}
/** Ticks one step of a task; the last open step finishes the task as well (with its usual tick). */
async function toggleStep(id, stepID) {
  const t = rows("tasks").find((task) => task.id === id);
  const step = t?.subtasks?.find((s) => s.id === stepID);
  if (!t || !step) return;
  const completed = !step.completed;
  const next = {
    ...t,
    subtasks: t.subtasks.map((s) => (s.id === stepID ? { ...s, completed } : s)),
    updatedAt: Date.now(),
  };
  applyLocally(t._key || "tasks/" + t.id, clean(next));
  document
    .querySelectorAll(`[data-step-task="${CSS.escape(id)}"][data-step="${CSS.escape(stepID)}"]`)
    .forEach((button) => {
      button.querySelector(".tick").outerHTML = tick(completed, completed);
      button.classList.toggle("done", completed);
      button.setAttribute("aria-checked", String(completed));
      button.setAttribute("aria-label", `${completed ? "Reopen" : "Complete"} step ${step.title}`);
    });
  if (completed && !t.completedAt && next.subtasks.every((s) => s.completed)) return toggle(id, true);
  if (completed) OrbitSounds.play("tick");
  await put("tasks", next);
}
/** A habit on the Habits page: tick, title, colour dot and count. A click logs a check-in (as on Today);
    the pencil that appears on hover, right-click or E edits it. */
function habitCard(h, { fullWidth = false } = {}) {
  if (OrbitHabits.slipped(h, habitLogs(), today())) return avoidCard(h, { fullWidth });
  const date = today();
  const done = checked(h, date);
  const id = esc(h.id),
    title = esc(h.title);
  return `<div class="row habit-row habit-${colorName(h.color)} check-tile ${finished(h, date) ? "complete" : ""} ${fullWidth ? "wide-habit" : ""}" data-flip="habit-${id}" data-row-menu="habit:${id}">
    <div class="row-line">
      <button class="row-tick" role="checkbox" aria-label="${done ? "Undo" : "Log"} ${title}" aria-checked="${done}" data-habit-toggle="${id}" data-habit-day="${date}" data-habit-menu="${id}">${tick(done, poppedID === h.id)}</button>
      <div class="row-main"><button class="row-body" aria-label="${done ? "Undo" : "Log"} ${title}" data-habit-toggle="${id}" data-habit-day="${date}"><span class="row-title">${title}</span><span class="dot ${colorName(h.color)}" aria-hidden="true"></span><span class="row-detail ${finished(h, date) ? "met" : ""}">${habitDetail(h, date)}</span></button>
      ${avoidSlipButton(h)}${habitMinusButton(h, date)}${rowActions(id, title, true)}</div>
    </div>
  </div>`;
}
/**
 * A counter: a habit with no target that goes up by one each time it is clicked ("3 today").
 * Right-click for Take one off and Edit; the pencil and bin appear on hover outside Today.
 */
function counterCard(h, { compact = false } = {}) {
  const date = today();
  const id = esc(h.id),
    title = esc(h.title);
  const count = dailyCount(h, date);
  const week = OrbitHabits.countOver(h, habitLogs(), date, 7);
  // With a goal: "3 / 8 today" (at least) or "2 / 3 max" (at most), tinted once met or passed.
  const goal = OrbitHabits.goalState(h, count);
  const goalText = goal ? ` / ${h.goal}${h.goalKind === "atMost" ? " max" : ""}` : "";
  const detail = compact ? "today" : `today, ${week} in 7 days`;
  const goalLabel = goal ? `, goal ${h.goalKind === "atMost" ? "at most" : "at least"} ${h.goal}` : "";
  return `<div class="row counter-row habit-${colorName(h.color)} check-tile ${goal ? "goal-" + goal : ""}" data-flip="habit-${id}" data-row-menu="habit:${id}">
    <div class="row-line">
      <button class="counter-add" aria-label="Add one to ${title}: ${count} today${goalLabel}" title="Add one" data-counter="${id}" data-habit-menu="${id}"><span class="counter-plus ${poppedID === h.id ? "pop" : ""}" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M12 6.5v11M6.5 12h11"/></svg></span><span class="row-title">${title}</span><span class="row-detail counter-count"><b class="${poppedID === h.id ? "pop" : ""}">${count}</b>${goalText} ${detail}</span></button>
      ${compact ? "" : rowActions(id, title, true)}
    </div>
  </div>`;
}
/**
 * An avoid habit ("no alcohol") ticks off like any habit, usually at night. Marked as slipped (right-click,
 * "I slipped today") it shows this instead: a cross and "Slipped today", and a click offers to take it back.
 */
const avoidMark = () =>
  '<span class="avoid-mark slipped" aria-hidden="true"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="m9 9 6 6m0-6-6 6"/></svg></span>';
function avoidCard(h, { compact = false, fullWidth = false } = {}) {
  const id = esc(h.id),
    title = esc(h.title);
  const label = `${title}: slipped today. Take back the slip`;
  if (compact)
    return `<div class="row habit-row avoid-row habit-${colorName(h.color)} check-tile slipped" data-flip="habit-${id}" data-row-menu="habit:${id}">
    <button class="row-line habit-log" data-avoid="${id}" aria-label="${label}" title="Slipped today">${avoidMark()}<span class="row-title">${title}</span><span class="row-detail">Slipped today</span></button>
  </div>`;
  return `<div class="row habit-row avoid-row habit-${colorName(h.color)} check-tile slipped ${fullWidth ? "wide-habit" : ""}" data-flip="habit-${id}" data-row-menu="habit:${id}">
    <div class="row-line">
      <button class="row-tick" data-avoid="${id}" aria-label="${label}">${avoidMark()}</button>
      <div class="row-main"><button class="row-body" data-avoid="${id}" aria-label="${label}"><span class="row-title">${title}</span><span class="dot ${colorName(h.color)}" aria-hidden="true"></span><span class="row-detail">Slipped today</span></button>
      ${rowActions(id, title, true)}</div>
    </div>
  </div>`;
}
/** A separate action so marking a slip never also logs a successful day. */
function avoidSlipButton(h) {
  if (!OrbitHabits.isAvoid(h)) return "";
  return `<button class="avoid-slip-action" data-mark-slip="${esc(h.id)}" aria-label="Mark ${esc(h.title)} as slipped today" title="I slipped today"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m7 7 10 10M7 17 17 7"/></svg></button>`;
}
/**
 * A habit with several check-ins (3 a day) that is partway there shows a minus beside its count, so a
 * check-in clicked by mistake comes straight off. Once done, clicking the row takes one off as before.
 */
function habitMinusButton(h, date = today()) {
  if (OrbitHabits.isCounter(h) || OrbitHabits.isAvoid(h) || dailyCount(h, date) <= 0 || checked(h, date)) return "";
  return `<button class="habit-minus-action" data-habit-minus="${esc(h.id)}" aria-label="Take one check-in off ${esc(h.title)}" title="Take one off"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M6.5 12h11"/></svg></button>`;
}
/** An avoid habit's menu entry: mark today as a slip, or take it back. */
function avoidEntries(h) {
  return OrbitHabits.slipped(h, habitLogs(), today())
    ? [["Take back today's slip", () => tickAction(() => markSlip(h.id, false))]]
    : [["I slipped today", () => tickAction(() => markSlip(h.id, true))]];
}
/** Today's count for an avoid habit becomes a slip (OrbitHabits.SLIP), or back to not yet ticked. */
async function markSlip(id, on) {
  const date = today();
  const old = rows("habit_logs").find((l) => l.habitID === id && l.dayKey === date);
  if (!old && !on) return;
  const data = old || { id: crypto.randomUUID(), habitID: id, dayKey: date, count: 0 };
  data.count = on ? OrbitHabits.SLIP : 0;
  data.updatedAt = Date.now();
  data._key = `habit_logs/${id}-${date}`;
  applyLocally(data._key, clean(data));
  await put("habit_logs", data);
}
/** Two short habits share a row; longer titles take the full width. */
function habitCards(habits) {
  const compact = (habit) => habit.title.length <= 22 && habit.title.split(/\s+/).length <= 4;
  let result = "";
  for (let index = 0; index < habits.length; ) {
    if (compact(habits[index]) && habits[index + 1] && compact(habits[index + 1])) {
      result += habitCard(habits[index]) + habitCard(habits[index + 1]);
      index += 2;
    } else {
      result += habitCard(habits[index], { fullWidth: true });
      index++;
    }
  }
  return result;
}

function newTask(title, date) {
  return {
    id: crypto.randomUUID(),
    title,
    notes: "",
    listID: page === "lists" ? selectedList : null,
    dueDate: null,
    localDate: date,
    hasTime: false,
    // A task at a time takes an hour unless changed.
    durationMinutes: 60,
    reminders: [],
    recurrenceRule: "",
    priority: 0,
    tags: [],
    subtasks: [],
    completedAt: null,
    nextOccurrenceID: null,
    sortOrder: Date.now(),
    // When the task was added ("Recently added" on Tasks). Synced; iPhone keeps it too.
    createdAt: Date.now(),
    updatedAt: Date.now(),
  };
}
async function toggle(id, completeNow = false) {
  const change = await toggleChange(id, completeNow);
  if (!change) return;
  if (change.extra.length) await saveTasks([change.next], change.extra);
  else await put("tasks", change.next);
}
/** Draws the tick and returns what to save: the task, and its next copy when it repeats. */
async function toggleChange(id, completeNow = false) {
  const t = rows("tasks").find((t) => t.id === id);
  if (!t) return;
  if (!completeNow && !t.completedAt && t.progressTracking === true && !t.startedAt) {
    poppedID = t.id;
    await put("tasks", OrbitPlanner.setProgress(t, true, true));
    // Settings → Quick add rules can start a focus timer as the task starts.
    const minutes = captureRules().startTimer;
    if (minutes) startTimer(t.id, minutes);
    return;
  }
  const done = !t.completedAt;
  // The tick is drawn straight away (showTick), so the re-render that follows has nothing to pop.
  poppedID = done && reducedMotion() ? t.id : null;
  if (done && focusTimer?.taskID === t.id) stopTimer();
  if (done) noteCompletion();
  const now = Date.now();
  const next = {
    ...t,
    startedAt: done ? t.startedAt : null,
    completedAt: done ? now : null,
    updatedAt: now,
  };
  // A repeating task makes its next copy when it is ticked off; reopening it takes back an untouched copy.
  const extra = [];
  if (done && OrbitRepeats.valid(t.repeat) && !t.nextOccurrenceID) {
    const copy = nextOccurrence(t, plannerDay(now), now);
    if (copy) {
      next.nextOccurrenceID = copy.id;
      if (!rows("tasks").some((task) => task.id === copy.id)) extra.push({ key: "tasks/" + copy.id, payload: copy });
    }
  } else if (!done && t.nextOccurrenceID) {
    const copy = rows("tasks").find((task) => task.id === t.nextOccurrenceID);
    if (!copy || (!copy.completedAt && copy.updatedAt === t.completedAt)) {
      if (copy) extra.push({ key: copy._key || "tasks/" + copy.id, payload: clean(copy), deleted: true });
      next.nextOccurrenceID = null;
    }
  }
  applyLocally(t._key || "tasks/" + t.id, clean(next));
  if (showTick(`[data-toggle="${CSS.escape(t.id)}"]`, done, `${done ? "Reopen" : "Complete"} ${t.title}`))
    holdForTick("task-" + t.id);
  return { next, extra };
}
/**
 * The next copy of repeating task `t`, finished on `completedDay` (OrbitRepeats.nextDays): same title,
 * notes, category, length and rule; its planned day, time, due date and reminders move forward; steps
 * start unticked. Its `updatedAt` is the moment the original was finished, so reopening the original
 * can tell the copy hasn't been touched since.
 */
function nextOccurrence(t, completedDay, now) {
  const day = taskDate(t);
  const days = OrbitRepeats.nextDays(
    { day, deadline: t.deadline || null, repeat: t.repeat, every: OrbitRepeats.every(t) },
    completedDay,
  );
  if (!days) return null;
  const id = OrbitRepeats.occurrenceID(t.id, days.day || days.deadline);
  // Times keep their clock time on the new day; reminders keep their distance from it.
  const moved = (stamp) => {
    if (!Number.isFinite(stamp) || !day || !days.day) return null;
    const result = new Date(stamp);
    result.setDate(result.getDate() + Math.round((localDay(days.day) - localDay(day)) / 86400000));
    return result.getTime();
  };
  const copy = {
    ...newTask(t.title, days.day),
    notes: t.notes || "",
    listID: t.listID ?? null,
    hasTime: !!(t.hasTime && days.day && t.dueDate),
    durationMinutes: t.durationMinutes || 60,
    priority: t.priority || 0,
    tags: [...(t.tags || [])],
    subtasks: (t.subtasks || []).map((step) => ({ ...step, completed: false })),
    reminders: (t.reminders || []).map(moved).filter(Number.isFinite),
    repeat: t.repeat,
    repeatEvery: OrbitRepeats.every(t),
    sortOrder: t.sortOrder || now,
    // When it was first typed, so a copy is never "the last thing added".
    createdAt: t.createdAt ?? null,
    updatedAt: now,
    id,
  };
  if (t.photos?.length) copy.photos = t.photos.map((photo) => ({ ...photo }));
  copy.dueDate = copy.hasTime ? moved(t.dueDate) : null;
  if (days.deadline) copy.deadline = days.deadline;
  if (days.deadline && t.remindDue === true) copy.remindDue = true;
  if (t.progressTracking === true) copy.progressTracking = true;
  return copy;
}
async function log(id, undo, date = today()) {
  const h = rows("habits").find((h) => h.id === id);
  const current = today();
  if (date > current || date < OrbitHabits.addDays(current, -6) || !h) return;
  if (date !== current && !["history", "habit-history"].includes(page)) return;
  const old = rows("habit_logs").find((l) => l.habitID === id && l.dayKey === date);
  if (!undo && checked(h, date)) return;
  // A slipped day (an avoid habit's count below zero) is changed only by taking the slip back.
  if (old && old.count < 0) return;
  const data = old || { id: crypto.randomUUID(), habitID: id, dayKey: date, count: 0 };
  data.count = Math.max(0, data.count + (undo ? -1 : 1));
  data.updatedAt = Date.now();
  data._key = `habit_logs/${id}-${date}`;
  if (!undo) noteCompletion();
  applyLocally(data._key, clean(data));
  // A habit with several check-ins a day is only ticked by the one that meets its target.
  const done = checked(h, date);
  poppedID = done && reducedMotion() ? id : null;
  const shown = showTick(
    `[data-habit-toggle="${CSS.escape(id)}"][data-habit-day="${date}"]`,
    done,
    `${done ? "Undo" : "Log"} ${h.title}`,
    (row) =>
      row.querySelector(".habit-log") && !OrbitHabits.isAvoid(h)
        ? `${progress(h, date)} of ${h.target}`
        : habitDetail(h, date),
    finished(h, date),
  );
  if (shown) holdForTick("habit-" + id);
  await put("habit_logs", data);
  if (!undo && date === current) celebrateStreak(h, [...habitLogs().filter((l) => l.id !== data.id), data]);
}
/** A counter goes up by one for today (or down, from its menu). The number changes at once. */
async function countUp(id, delta = 1) {
  const h = rows("habits").find((habit) => habit.id === id);
  if (!h) return;
  const date = today();
  const old = rows("habit_logs").find((l) => l.habitID === id && l.dayKey === date);
  const data = old || { id: crypto.randomUUID(), habitID: id, dayKey: date, count: 0 };
  data.count = Math.max(0, data.count + delta);
  data.updatedAt = Date.now();
  data._key = `habit_logs/${id}-${date}`;
  applyLocally(data._key, clean(data));
  if (delta > 0) OrbitSounds.play("tick");
  // The re-render that follows the save gives the number its small bump.
  poppedID = delta > 0 ? id : null;
  document.querySelectorAll(`[data-counter="${CSS.escape(id)}"] .counter-count b`).forEach((number) => {
    number.textContent = data.count;
  });
  await put("habit_logs", data);
}
// A link in a task title (or anywhere else drawn by OrbitLinks.html) opens in the browser, not the row.
document.addEventListener(
  "click",
  (event) => {
    const link = event.target.closest?.("[data-open-link]");
    if (!link || event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    void api.openLink(link.dataset.openLink);
  },
  true,
);
// A ruled @tag in a task title opens its rule, not the task.
document.addEventListener(
  "click",
  (event) => {
    const tag = event.target.closest?.("[data-open-rule]");
    if (!tag || event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    openSomedayRule(tag.dataset.openRule);
  },
  true,
);
/** A gentle note when a check-in lands a streak on a milestone (7 days, 4 weeks…), with a bigger burst. */
let celebrationTimer;
function celebrateStreak(habit, logs) {
  if (!OrbitHabits.checkedOn(habit, logs, today())) return;
  const text = OrbitHabits.milestone(habit, OrbitHabits.streak(habit, logs, today(), weekStart));
  const box = $("#celebration");
  if (!text || !box) return;
  box.innerHTML = `<span class="celebration-burst fill-${colorName(habit.color)}" aria-hidden="true"></span><strong>${esc(habit.title)}</strong><span>${text}</span>`;
  box.hidden = false;
  box.classList.remove("show");
  void box.offsetWidth;
  box.classList.add("show");
  clearTimeout(celebrationTimer);
  celebrationTimer = setTimeout(() => (box.hidden = true), 4000);
}
async function backfillYesterday(id) {
  const h = rows("habits").find((habit) => habit.id === id);
  if (!h) return;
  const date = OrbitHabits.addDays(today(), -1);
  const old = rows("habit_logs").find((item) => item.habitID === id && item.dayKey === date);
  const data = old || { id: crypto.randomUUID(), habitID: id, dayKey: date, count: 0 };
  data.count = Math.max(data.count, OrbitHabits.dailyTarget(h));
  data.updatedAt = Date.now();
  data._key = `habit_logs/${id}-${date}`;
  await put("habit_logs", data);
}

// Shared tile handlers, used by every page that shows tasks or habits.
function bindTiles() {
  document.querySelectorAll("[data-delete-row]").forEach((button) => {
    // The row fades before its neighbours close the gap.
    button.onclick = () =>
      void action(async () => {
        const row = button.closest(".check-tile");
        if (!reducedMotion()) await fadeRows([row]);
        await deleteItem(row);
      });
  });
  document.querySelectorAll(".progress-options").forEach((menu) => {
    menu.onkeydown = (event) => {
      if (event.key === "Escape") {
        event.stopPropagation();
        menu.open = false;
        menu.querySelector("summary").focus();
      }
    };
    menu.onfocusout = (event) => {
      if (!menu.contains(event.relatedTarget)) menu.open = false;
    };
  });
  document.querySelectorAll("[data-progress]").forEach(
    (b) =>
      (b.onclick = () =>
        action(async () => {
          const t = rows("tasks").find((item) => item.id === b.dataset.progress);
          if (!t || t.completedAt) return;
          const kind = b.dataset.progressAction;
          if (kind === "finish") await toggle(t.id);
          else await put("tasks", OrbitPlanner.setProgress(t, kind !== "dismiss", kind === "start"));
        })),
  );
  // On Today and Tasks a click anywhere on a task row checks it off, as it does for habits; the pencil,
  // right-click or E edits it. Elsewhere (Calendar) the title opens the editor.
  const clickChecks = page === "today" || page === "tasks";
  document.querySelectorAll("[data-edit]").forEach((b) => {
    const checks = clickChecks && b.classList.contains("row-body");
    // Same words as the tick beside it: Complete, Reopen, Start or Finish.
    if (checks)
      b.setAttribute(
        "aria-label",
        (b.closest(".row-line")?.querySelector("[data-toggle]")?.getAttribute("aria-label") || "") +
          (b.dataset.ruleLabel || ""),
      );
    b.onclick = () => (checks ? tickAction(() => toggle(b.dataset.edit)) : openTask(b.dataset.edit));
  });
  if (clickChecks)
    document.querySelectorAll(".task-row[data-row-menu]").forEach((row) => {
      row.onclick = (event) => {
        // The row's own controls (tick, title, pencil, delete, timer) handle themselves.
        // (Read from the click's own path: the tick it landed on may have been redrawn since.)
        const own = "button, a, input, select, label, summary, [data-picker], .mac-picker";
        if (event.composedPath().some((el) => el instanceof Element && el.matches(own))) return;
        const id = row.dataset.rowMenu.split(":")[1];
        void tickAction(() => toggle(id));
      };
    });
  document
    .querySelectorAll("[data-toggle]")
    .forEach((b) => (b.onclick = () => tickAction(() => toggle(b.dataset.toggle))));
  document
    .querySelectorAll("[data-step]")
    .forEach((b) => (b.onclick = () => tickAction(() => toggleStep(b.dataset.stepTask, b.dataset.step))));
  document.querySelectorAll("[data-habit-toggle]").forEach(
    (b) =>
      (b.onclick = () =>
        tickAction(() =>
          log(
            b.dataset.habitToggle,
            checked(
              rows("habits").find((h) => h.id === b.dataset.habitToggle),
              b.dataset.habitDay,
            ),
            b.dataset.habitDay,
          ),
        )),
  );
  document
    .querySelectorAll("[data-counter]")
    .forEach((b) => (b.onclick = () => tickAction(() => countUp(b.dataset.counter))));
  document.querySelectorAll("[data-habit-edit]").forEach((b) => (b.onclick = () => openHabit(b.dataset.habitEdit)));
  document.querySelectorAll("[data-habit-minus]").forEach((button) => {
    button.onclick = (event) => {
      event.stopPropagation();
      void tickAction(() => log(button.dataset.habitMinus, true));
    };
  });
  document.querySelectorAll("[data-mark-slip]").forEach((button) => {
    button.onclick = (event) => {
      event.stopPropagation();
      void tickAction(() => markSlip(button.dataset.markSlip, true));
    };
  });
  document.querySelectorAll("[data-avoid]").forEach(
    (b) =>
      (b.onclick = (event) => {
        // The page closes menus on clicks elsewhere; this click opens one.
        event.stopPropagation();
        const h = rows("habits").find((habit) => habit.id === b.dataset.avoid);
        if (!h) return;
        const box = b.getBoundingClientRect();
        showMenu(avoidEntries(h), box.left + 24, box.bottom);
      }),
  );
  document.querySelectorAll("[data-new-habit]").forEach((b) => (b.onclick = () => openHabit(null)));
  bindPickers(
    Object.fromEntries(
      [...document.querySelectorAll("[data-timer-task]")].map((picker) => [
        picker.dataset.picker,
        (minutes) => startTimer(picker.dataset.timerTask, Number(minutes)),
      ]),
    ),
  );
  if ($("[data-stop-timer]")) $("[data-stop-timer]").onclick = () => stopTimer();
  document.querySelectorAll("[data-row-menu], [data-note-menu]").forEach((row) => (row.oncontextmenu = openRowMenu));
  document.querySelectorAll("[data-quick-add]").forEach(
    (b) =>
      (b.onclick = () => {
        quickContext = quickAddContext();
        openCaptureDetails(inlineDraft);
      }),
  );
  bindInlineCapture();
  // Choosing Today, Later or Someday springs the row away before the list re-forms.
  const move = (attribute, change) =>
    document.querySelectorAll(`[data-${attribute}]`).forEach(
      (b) =>
        (b.onclick = () =>
          action(async () => {
            const row = b.closest(".row");
            if (row && attribute !== "today") await leave(row);
            await saveTasks([change(rows("tasks").find((t) => t.id === b.getAttribute("data-" + attribute)))]);
          })),
    );
  move("today", (t) => OrbitPlanner.moveToDay(t, today()));
  move("someday", (t) => OrbitPlanner.moveToSomeday(t));
  move("tomorrow", (t) => OrbitPlanner.moveToDay(t, tomorrow()));
}

// Focus timer: one at a time, kept across restarts. Finishing shows a system notification.
let focusTimer = JSON.parse(localStorage.getItem("focusTimer") || "null");
function saveTimer() {
  if (focusTimer) localStorage.setItem("focusTimer", JSON.stringify(focusTimer));
  else localStorage.removeItem("focusTimer");
}
/** Timer lengths offered for a task: these, plus the task's own duration (iOS: FocusSession.choices). */
const TIMER_CHOICES = [15, 30, 60, 120];
const timerLabel = (minutes) =>
  minutes < 60 ? `${minutes} min` : `${+(minutes / 60).toFixed(1)} hour${minutes === 60 ? "" : "s"}`;
const taskMinutes = (t) => Math.min(240, Math.max(5, t.durationMinutes || 30));
function timerOptions(t) {
  const choices = [...new Set([...TIMER_CHOICES, taskMinutes(t)])].sort((a, b) => a - b);
  return choices.map((minutes) => [String(minutes), timerLabel(minutes)]);
}
function startTimer(id, minutes) {
  const t = rows("tasks").find((task) => task.id === id);
  if (!t) return;
  minutes = minutes || taskMinutes(t);
  // A timer means the task is under way.
  if (!t.completedAt && !t.startedAt) void action(() => put("tasks", OrbitPlanner.setProgress(t, true, true)));
  focusTimer = { taskID: t.id, title: t.title, startedAt: Date.now(), endsAt: Date.now() + minutes * 60000 };
  saveTimer();
  render();
}
function stopTimer() {
  focusTimer = null;
  saveTimer();
  render();
}
const timeLeft = (ms) => {
  const total = Math.max(0, Math.ceil(ms / 1000));
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
};
function focusBanner() {
  if (!focusTimer) return "";
  const left = focusTimer.endsAt - Date.now();
  return `<div class="focus-banner" role="timer" aria-label="Focus timer for ${esc(focusTimer.title)}">
    <svg class="ui-icon focus-glyph" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="14" r="8"/><path d="M9 2h6M12 6V2M12 10v4l2 2"/></svg><span class="focus-title">${esc(focusTimer.title)}</span>
    <span id="focus-left" class="focus-left">${left > 0 ? timeLeft(left) : "Finished"}</span>
    <button class="pill" data-stop-timer>${left > 0 ? "Stop" : "Done"}</button>
  </div>`;
}
setInterval(() => {
  if (!focusTimer) return;
  const left = focusTimer.endsAt - Date.now();
  if (left <= 0 && !focusTimer.notified) {
    focusTimer.notified = true;
    saveTimer();
    void api.timerDone?.(focusTimer.title).catch(() => {});
    if (!interacting()) render();
  }
  if ($("#focus-left")) $("#focus-left").textContent = left > 0 ? timeLeft(left) : "Finished";
}, 1000);

/** Whether `listID` names a list that still exists and is not only for `otherKind` items. */
function keepsList(listID, otherKind) {
  if (!listID) return true;
  const list = rows("lists").find((l) => l.id === listID);
  return !!list && list.kind !== otherKind;
}
/** Note → task: it lands on Today, so it is easy to find, and leaves a note-only section (iOS: NoteRules). */
function noteToTask(note) {
  const listID = keepsList(note.listID, "notes") ? note.listID : null;
  let { title, notes } = note;
  // An untitled note keeps all its words: its first line becomes the whole title (the row shortens it
  // only when there is no room, and the editor shows it in full); any further lines stay as its notes.
  if (!title?.trim()) {
    const text = String(notes || "")
      .replace(/\r\n?/g, "\n")
      .trim();
    const [first = "", ...rest] = text.split("\n");
    if (first.length <= 500) {
      title = first.trim();
      notes = rest.join("\n").trim();
    } else title = OrbitNotes.split(text).title;
  }
  return OrbitPlanner.moveToDay(
    { ...note, title: title || "Photo note", notes, listID, isNote: false, locked: null },
    today(),
  );
}
/** Task → note: no date, reminders or progress, and out of a task-only category. */
function taskToNote(task) {
  return {
    ...OrbitPlanner.moveToList(task, keepsList(task.listID, "tasks") ? task.listID : null),
    isNote: true,
    progressTracking: null,
    startedAt: null,
  };
}
/** "Add to calendar" for a dated task: Google Calendar, Outlook, or the default calendar app (.ics). */
function calendarEntry(task) {
  const send = (service) => () => api.addToCalendar(service, clean(task));
  return [
    "Add to calendar",
    null,
    [
      ["Google Calendar", send("google")],
      ["Outlook", send("outlook")],
      ["Calendar app (.ics)", send("ics")],
    ],
  ];
}
let rowMenuScrollPosition = null;
/** Right-click (or the Menu key) on a row: copy its text and other quick actions. */
function openRowMenu(e) {
  e.preventDefault();
  const [kind, id] = (e.currentTarget.dataset.rowMenu || "note:" + e.currentTarget.dataset.noteMenu).split(":");
  const item = rows(kind === "habit" ? "habits" : "tasks").find((r) => r.id === id);
  if (!item) return;
  const shown = kind === "task" ? OrbitNotes.withoutRepeat(item.title, item.notes) : item;
  const text = [shown.title, shown.notes?.trim()].filter(Boolean).join("\n\n");
  // Right-clicking one of several selected rows acts on the whole selection.
  if (selectedRows.size > 1 && selectedRows.has(`${kind}:${id}`)) {
    const box = e.currentTarget.getBoundingClientRect();
    // Only plain tasks can be gathered into a category (not notes or habits).
    const tasks = [...selectedRows].filter((key) => key.startsWith("task:")).map(selectionItem);
    const allTasks = tasks.length === selectedRows.size && tasks.every((t) => t && !t.isNote);
    showMenu(
      [
        [`Copy ${selectedRows.size} items`, () => copySelected()],
        ...selectionTaskEntries(tasks.filter((t) => t && !t.isNote)),
        ...(allTasks ? [[`Merge ${tasks.length} tasks into a category…`, () => openList(null, "tasks", tasks)]] : []),
        ...selectionDeleteEntry(),
        ["Clear selection", () => (selectedRows.clear(), refreshSelection())],
      ],
      e.clientX || box.left + 24,
      e.clientY || box.bottom,
    );
    return;
  }
  // A task's pasted images go to the clipboard with its text.
  const photoIDs = kind === "task" ? (item.photos || []).map((photo) => photo.id) : [];
  const entries = [
    [
      photoIDs.length ? `Copy text and ${photoIDs.length === 1 ? "image" : "images"}` : "Copy text",
      async () =>
        (kind !== "note" || !OrbitLocks.isSealed(item) || (await OrbitLocks.unlock())) &&
        (await api
          .copy(photoIDs.length ? { text, photos: photoIDs } : text)
          .catch((error) => showNotice(error.message))),
    ],
  ];
  entries.push([selectedRows.has(`${kind}:${id}`) ? "Deselect item" : "Select item", () => selectRow(kind, id)]);
  if (kind === "habit" && OrbitHabits.isAvoid(item)) entries.push(...avoidEntries(item));
  if (kind === "habit" && OrbitHabits.isCounter(item) && dailyCount(item) > 0)
    entries.push(["Take one off", () => tickAction(() => countUp(id, -1))]);
  // A habit's check-ins come off one at a time too (2 of 3 back to 1 of 3).
  else if (kind === "habit" && !OrbitHabits.isAvoid(item) && dailyCount(item) > 0)
    entries.push(["Take one off", () => tickAction(() => log(id, true))]);
  if (kind === "habit") entries.push(["Edit…", () => openHabit(id)]);
  if (kind === "note") {
    entries.push(["Open", () => openNote(id)]);
    entries.push(noteMoveEntry(item));
    entries.push(["Make it a task", () => noteMenuToTask(item)]);
    entries.push(...lockEntries(item));
  }
  if (kind === "task") {
    entries.push(["Edit…", () => openTask(id)]);
    if (!item.completedAt && !item.startedAt)
      entries.push(["Mark in progress", () => action(() => put("tasks", OrbitPlanner.setProgress(item, true, true)))]);
    if (focusTimer?.taskID === id) entries.push(["Stop timer", () => stopTimer()]);
    else if (!item.completedAt)
      entries.push([
        "Start a timer",
        null,
        timerOptions(item).map(([minutes, label]) => [label, () => startTimer(id, Number(minutes))]),
      ]);
    // Do on…: Today, another day this week, or file the task in Someday.
    if (!item.completedAt) {
      const days = [0, 1, 2, 3, 4, 5, 6]
        .map((n) => OrbitHabits.addDays(today(), n))
        .filter((day) => day !== taskDate(item))
        .map((day) => [
          day === today()
            ? "Today"
            : day === tomorrow()
              ? "Tomorrow"
              : new Date(day + "T12:00:00").toLocaleDateString(undefined, { weekday: "long" }),
          () => action(() => saveTasks([OrbitPlanner.moveToDay(item, day)])),
        ]);
      if (item.listID !== SOMEDAY)
        days.push(["Someday", () => action(() => saveTasks([OrbitPlanner.moveToSomeday(item)]))]);
      entries.push(["Do on…", null, days]);
    }
    if (item.localDate || (item.hasTime && item.dueDate)) entries.push(calendarEntry(item));
    entries.push(...categoryEntries([item]));
    for (const tag of titleRuleTags(item.title)) entries.push([`Open @${tag} rule`, () => openSomedayRule(tag)]);
    entries.push(["Make it a habit", () => action(() => moveItem("tasks", item))]);
    entries.push(["Make it a Note", () => action(() => put("tasks", taskToNote(item)))]);
  }
  if (kind === "task" || kind === "note") entries.push(["Delete", () => action(() => put("tasks", item, true))]);
  const box = e.currentTarget.getBoundingClientRect();
  showMenu(entries, e.clientX || box.left + 24, e.clientY || box.bottom);
}
/**
 * Move to category… (any category but the one they are all in) and, for tasks in one, Remove from category,
 * which leaves them where they were otherwise (day, Someday). One undo step either way.
 */
function categoryEntries(tasks) {
  const now = Date.now();
  const save = (listID) => () =>
    action(() =>
      saveTasks(
        tasks.map((t) => ({ ...t, listID: listID ?? (t.listID === SOMEDAY ? SOMEDAY : null), updatedAt: now })),
      ),
    );
  const filed = tasks.filter((t) => t.listID && t.listID !== SOMEDAY);
  const same =
    filed.length === tasks.length && filed.every((t) => t.listID === filed[0].listID) ? filed[0].listID : null;
  const targets = orderedLists("tasks").filter((list) => list.id !== same);
  const entries = [];
  if (targets.length) entries.push(["Move to category…", null, targets.map((list) => [list.name, save(list.id)])]);
  if (filed.length) {
    const name = same ? rows("lists").find((l) => l.id === same)?.name : "";
    entries.push([name ? `Remove from ${name}` : "Remove from category", save(null)]);
  }
  return entries;
}
/** Ungroup: the category's tasks stay where they are, out of it, and the category goes. One undo step. */
async function ungroupCategory(id) {
  const list = rows("lists").find((l) => l.id === id);
  if (!list) return;
  const now = Date.now();
  const members = rows("tasks").filter((t) => t.listID === id);
  await action(async () => {
    await api.batch([
      ...members.map((t) => ({ key: "tasks/" + t.id, payload: { ...t, listID: null, updatedAt: now } })),
      { key: "lists/" + id, payload: { ...list, updatedAt: now }, deleted: true },
    ]);
    showNotice(`Ungrouped ${list.name}`, { dismissAfter: 2500 });
  });
}
/**
 * Right-click on a selection of several tasks: finish or reopen them, give them a day, file them in a
 * category, or start them, all at once.
 */
function selectionTaskEntries(tasks) {
  if (!tasks.length) return [];
  const count = (n) => `${n} ${n === 1 ? "task" : "tasks"}`;
  const open = tasks.filter((t) => !t.completedAt);
  const entries = [];
  if (open.length) entries.push([`Complete ${count(open.length)}`, () => action(() => completeTasks(open))]);
  else entries.push([`Reopen ${count(tasks.length)}`, () => action(() => completeTasks(tasks))]);
  if (open.length) {
    const days = [0, 1, 2, 3, 4, 5, 6]
      .map((n) => OrbitHabits.addDays(today(), n))
      .map((day) => [
        day === today()
          ? "Today"
          : day === tomorrow()
            ? "Tomorrow"
            : new Date(day + "T12:00:00").toLocaleDateString(undefined, { weekday: "long" }),
        () => action(() => saveTasks(open.map((t) => OrbitPlanner.moveToDay(t, day)))),
      ]);
    days.push(["Someday", () => action(() => saveTasks(open.map((t) => OrbitPlanner.moveToSomeday(t))))]);
    entries.push(["Do on…", null, days]);
    entries.push(...categoryEntries(open));
    const unstarted = open.filter((t) => !t.startedAt);
    if (unstarted.length)
      entries.push([
        "Mark in progress",
        () => action(() => saveTasks(unstarted.map((t) => OrbitPlanner.setProgress(t, true, true)))),
      ]);
  }
  return entries;
}
/** Ticks (or reopens) several tasks, as clicking each would, in one change: one Undo takes it all back. */
async function completeTasks(tasks) {
  const changes = [];
  for (const t of tasks) changes.push(await toggleChange(t.id, true));
  const made = changes.filter(Boolean);
  if (!made.length) return;
  await saveTasks(
    made.map((change) => change.next),
    made.flatMap((change) => change.extra),
  );
}
/** The selected tasks and notes: what Delete removes (habits stay: they keep their history). */
const selectedDeletable = () =>
  [...selectedRows]
    .filter((key) => !key.startsWith("habit:"))
    .map(selectionItem)
    .filter(Boolean);
/** Deletes them in one change, so one Undo brings them all back. */
async function deleteSelected() {
  const items = selectedDeletable();
  if (!items.length) return;
  await api.batch(items.map((item) => ({ key: item._key || "tasks/" + item.id, payload: clean(item), deleted: true })));
  selectedRows.clear();
  refreshSelection();
}
function selectionDeleteEntry() {
  const count = selectedDeletable().length;
  return count ? [[`Delete ${count} ${count === 1 ? "item" : "items"}`, () => action(deleteSelected)]] : [];
}
/**
 * A small menu at (x, y). An entry is [label, run] or [label, null, children]: a submenu that opens on
 * hover or →. Used by right-click on rows and notes, and by the note page's ⋯ button.
 */
function showMenu(entries, x, y) {
  let menu = $("#row-menu");
  if (!menu) {
    menu = document.createElement("div");
    menu.id = "row-menu";
    menu.className = "row-menu";
    menu.setAttribute("role", "menu");
  }
  // Inside an open dialog the menu must live in the dialog, or the dialog's top layer covers it.
  const host = document.querySelector("dialog[open]") || document.body;
  if (menu.parentElement !== host) host.append(menu);
  // An entry is [label, run] or [label, null, children]: a submenu that opens on hover or →.
  const menuButton = (label, run) => {
    const button = document.createElement("button");
    button.setAttribute("role", "menuitem");
    button.textContent = label;
    if (/^Delete/.test(label)) button.classList.add("danger");
    button.onclick = () => {
      closeRowMenu();
      void Promise.resolve(run()).catch((error) => showNotice(error.message));
    };
    return button;
  };
  menu.replaceChildren(
    ...entries.map(([label, run, children]) => {
      if (!children) return menuButton(label, run);
      const group = document.createElement("div");
      group.className = "row-menu-group";
      const parent = document.createElement("button");
      parent.setAttribute("role", "menuitem");
      parent.setAttribute("aria-haspopup", "menu");
      parent.className = "row-menu-parent";
      parent.textContent = label;
      parent.setAttribute("aria-label", label);
      const submenu = document.createElement("div");
      submenu.className = "row-submenu";
      submenu.setAttribute("role", "menu");
      submenu.setAttribute("aria-label", label);
      submenu.replaceChildren(...children.map(([childLabel, childRun]) => menuButton(childLabel, childRun)));
      const openSubmenu = () => submenu.querySelector("button")?.focus({ preventScroll: true });
      parent.onclick = openSubmenu;
      parent.onkeydown = (event) => {
        if (event.key === "ArrowRight") {
          event.preventDefault();
          openSubmenu();
        }
      };
      submenu.onkeydown = (event) => {
        if (event.key === "ArrowLeft") {
          event.preventDefault();
          parent.focus();
        }
      };
      // Hover intent: the submenu stays open for a moment after the pointer leaves, so a diagonal
      // path to it (across the gap or a neighbouring item) does not close it on the way.
      let closing;
      const show = () => {
        clearTimeout(closing);
        menu
          .querySelectorAll(".row-menu-group.open")
          .forEach((other) => other !== group && other.classList.remove("open"));
        group.classList.add("open");
        fitSubmenu();
      };
      // A submenu near the bottom of the window opens upward far enough to stay on screen.
      const fitSubmenu = () => {
        submenu.style.top = "";
        const overflow = submenu.getBoundingClientRect().bottom - (window.innerHeight - 8);
        if (overflow > 0) submenu.style.top = `${-4 - overflow}px`;
      };
      group.addEventListener("focusin", fitSubmenu);
      group.onpointerenter = show;
      group.onpointerleave = () => {
        clearTimeout(closing);
        closing = setTimeout(() => group.classList.remove("open"), 400);
      };
      group.append(parent, submenu);
      return group;
    }),
  );
  menu.hidden = false;
  menu.style.left = Math.min(x, window.innerWidth - menu.offsetWidth - 8) + "px";
  menu.style.top = Math.min(y, window.innerHeight - menu.offsetHeight - 8) + "px";
  menu.classList.toggle("submenu-left", menu.getBoundingClientRect().right + 160 > window.innerWidth);
  menu.querySelector("button").focus({ preventScroll: true });
  rowMenuScrollPosition = { x: scrollX, y: scrollY };
  return menu;
}
function closeRowMenu() {
  if ($("#row-menu")) $("#row-menu").hidden = true;
}
document.addEventListener("click", (e) => {
  if (!e.target.closest?.("#row-menu")) closeRowMenu();
});
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && $("#row-menu") && !$("#row-menu").hidden) {
    e.stopPropagation();
    closeRowMenu();
  }
});
window.addEventListener("blur", closeRowMenu);
document.addEventListener(
  "scroll",
  (event) => {
    // A layout change can queue a scroll event before the menu opens. Dismiss only
    // when the document actually moves from its position at opening.
    if (event.target === document && rowMenuScrollPosition?.x === scrollX && rowMenuScrollPosition?.y === scrollY)
      return;
    closeRowMenu();
  },
  true,
);
