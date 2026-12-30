// Page routing and start-up. Pages live in ui/pages; shared helpers in core.js, motion in motion.js.
let shownView = null;
/** The current page as HTML, from what is in memory now. */
function pageHTML() {
  // Reuse entity snapshots only while building this synchronous page. Every later build,
  // including optimistic edits and sync refreshes, starts from the current records again.
  return withRenderRows(buildPageHTML);
}
function buildPageHTML() {
  // Notes are task records too, but never to-dos: only the Notes page shows them.
  const tasks = rows("tasks")
    .filter((t) => !t.isNote)
    .sort((a, b) => (a.sortOrder || 0) - (b.sortOrder || 0));
  const habits = rows("habits").sort((a, b) => (a.createdAt || 0) - (b.createdAt || 0));
  const pages = {
    today: () => renderToday(tasks, habits),
    tasks: () => renderTasks(tasks),
    lists: () => renderNotes(tasks),
    note: renderNoteEditor,
    calendar: () => renderCalendar(tasks),
    history: () => renderHistoryIndex(habits),
    "habit-history": () => renderHabitHistory(habits),
    habits: () => renderHabits(habits),
    review: renderReview,
  };
  return (pages[page] || renderSettings)();
}
function render() {
  renderRevision++;
  // Account, Quick add rules and Milestones live inside their Settings sections now.
  if (SETTINGS_PAGES[page]) {
    openSettingsSection(SETTINGS_PAGES[page]);
    page = "settings";
  }
  // Keep keyboard focus on the same item across re-renders (Space/Enter toggles it repeatedly).
  const focused = document.activeElement?.closest?.("[data-toggle], [data-habit-toggle]");
  const focusSelector = focused?.dataset.toggle
    ? `[data-toggle="${focused.dataset.toggle}"]`
    : focused?.dataset.habitToggle
      ? `[data-habit-toggle="${focused.dataset.habitToggle}"]`
      : null;
  // A row ticked off from the keyboard may leave the list: focus then goes on to the next one still there.
  const toggles = focused?.dataset.toggle ? [...document.querySelectorAll("#content [data-toggle]")] : [];
  const after = toggles.slice(toggles.findIndex((b) => b.dataset.toggle === focused?.dataset.toggle) + 1);
  const nextToggles = [...new Set(after.map((b) => b.dataset.toggle))];
  // Review is reached from Today, History from Habits; their parent stays highlighted.
  const navPage =
    page === "review"
      ? "settings"
      : ["history", "habit-history"].includes(page)
        ? "habits"
        : page === "note"
          ? "lists"
          : page;
  document.querySelectorAll("[data-page]").forEach((b) => b.classList.toggle("selected", b.dataset.page === navPage));
  // A new page cross-fades in; the same page re-forms with rows springing to their new places.
  const view =
    page +
    "|" +
    (selectedList || "") +
    "|" +
    (page === "habit-history" ? historyHabitID : page === "note" ? noteID || "new" : "") +
    "|" +
    (page === "calendar" ? calendarView : "");
  const changedPage = view !== shownView;
  const before = !changedPage ? captureRows() : null;
  // Redrawing the same page (a tick, a check-in, a sync) keeps the window where it was scrolled to.
  const keptScroll = !changedPage ? { x: scrollX, y: scrollY } : null;
  // The notes list scrolls on its own: opening a page from it, or going back, leaves it where it was.
  const notesNavScroll = $("#content .notes-nav")?.scrollTop || 0;
  shownView = view;
  // Notes fill the window edge to edge, like a document app; other pages keep the reading width.
  document.body.dataset.view = page === "note" ? "lists" : page;
  const fresh = document.createElement("div");
  fresh.innerHTML = pageHTML();
  keepUnchangedPanels(fresh, changedPage);
  $("#content").replaceChildren(...fresh.childNodes);
  keepNotesNavScroll(notesNavScroll);
  renderLists();
  bind();
  if (changedPage) {
    window.scrollTo(0, 0);
    showShortcutHint();
    if (page === "settings") void checkForUpdates();
  }
  applyFills();
  markLongTitles();
  refreshMacWidgets();
  if (keptScroll && (scrollY !== keptScroll.y || scrollX !== keptScroll.x)) window.scrollTo(keptScroll.x, keptScroll.y);
  if (before) settleRows(before);
  else enterPage();
  movePill();
  poppedID = null;
  if (focusSelector) {
    const again =
      document.querySelector(focusSelector) ||
      nextToggles.map((id) => document.querySelector(`[data-toggle="${CSS.escape(id)}"]`)).find(Boolean);
    again?.focus({ preventScroll: true });
  }
  if (state.recoveryReady && !$("#password-editor").open) openDialog($("#password-editor"));
}

/** Puts the redrawn notes list back where it was scrolled, then makes sure the open page's row shows. */
function keepNotesNavScroll(top) {
  const nav = $("#content .notes-nav");
  if (!nav) return;
  nav.scrollTop = top;
  const row = nav.querySelector(".notes-nav-page.selected");
  if (!row) return;
  const box = nav.getBoundingClientRect(),
    rowBox = row.getBoundingClientRect();
  if (rowBox.top < box.top || rowBox.bottom > box.bottom) row.scrollIntoView({ block: "nearest" });
}

/**
 * Today's cards whose content is the same as last time stay on screen as they are, instead of being
 * rebuilt: ticking a task leaves the habits card (its rows, hover and columns) untouched. Compared with
 * the HTML each card was drawn from, since a shown card also carries its column layout.
 */
let panelSources = new Map();
function keepUnchangedPanels(fresh, changedPage) {
  const sources = new Map();
  fresh.querySelectorAll(".today-panel[data-today-panel]").forEach((panel) => {
    const id = panel.dataset.todayPanel,
      source = panel.outerHTML;
    sources.set(id, source);
    if (changedPage || panelSources.get(id) !== source) return;
    const shown = $("#content").querySelector(`.today-panel[data-today-panel="${CSS.escape(id)}"]`);
    if (shown) panel.replaceWith(shown);
  });
  panelSources = sources;
}

function bind() {
  paintHistoryButtons();
  bindTiles();
  bindToday();
  bindTasks();
  bindCalendar();
  bindHabits();
  bindSettings();
  bindUpdates();
  refreshSelection();
  bindPaneLayout();
  flushSyncStatus();
  bindAccount();
  bindReview();
  bindLists();
}

document.querySelectorAll("[data-page]").forEach(
  (b) =>
    (b.onclick = () => {
      void goTo(b.dataset.page);
    }),
);
applyNavOrder();
bindNavDrag();
$("#sidebar-search").onclick = async () => {
  if (page === "note") await saveNote();
  page = "lists";
  selectedList = null;
  render();
  $("#search")?.focus();
};
$("#sync-status").onclick = () => {
  page = "account";
  selectedList = null;
  render();
};

api.onChange(() => void load());
api.onSyncStatus((value) => {
  state.status = value.status;
  state.syncing = value.syncing;
  updateSync(value);
});
void load();

// Keep "today" current when the app stays open across midnight, sleeps, or the time zone changes.
const zoneSignature = () => Intl.DateTimeFormat().resolvedOptions().timeZone + new Date().getTimezoneOffset();
let lastCalendarDay = today(),
  lastZone = zoneSignature(),
  lastEventCheck = Date.now();
/** Whether a timed event ended since the last check: it then leaves Coming up and fades in Calendar. */
function eventEnded() {
  const from = lastEventCheck,
    to = Date.now();
  lastEventCheck = to;
  return calendarEvents().some((event) => !event.allDay && event.end > from && event.end <= to);
}
/** Coming up drawn again on its own, so an event that ends leaves it even while something on the page has focus. */
function refreshUpcoming() {
  const card = document.querySelector(".upcoming-card");
  if (!card) return;
  const holder = document.createElement("div");
  holder.innerHTML = withRenderRows(() => upcomingCard(rows("tasks").filter((task) => !task.isNote)));
  if (holder.firstElementChild) card.replaceWith(holder.firstElementChild);
}
// A redraw the clock asked for while something had focus. It can't wait for sync's pending render, which is
// dropped when no record changed, so the minute timer draws it once nothing has focus.
let clockRenderDue = false;
function refreshCalendarDay() {
  const now = today();
  const zoneChanged = zoneSignature() !== lastZone;
  lastZone = zoneSignature();
  if (zoneChanged) reschedule();
  const ended = eventEnded();
  if (now !== lastCalendarDay || zoneChanged || ended) clockRenderDue = true;
  lastCalendarDay = now;
  if (!clockRenderDue) return;
  if (interacting()) {
    if (ended) refreshUpcoming();
    return;
  }
  clockRenderDue = false;
  render();
}
window.addEventListener("focus", refreshCalendarDay);
api.onWidgetToday?.(() => void goTo("today"));
api.onQuickAdd(() => {
  if (!document.querySelector("dialog[open]")) openQuickAdd();
});
// Reminders are planned in the main process; tell it which zone the page is in.
const reschedule = () => void api.reschedule(Intl.DateTimeFormat().resolvedOptions().timeZone);
reschedule();
api.onWake(refreshCalendarDay);
setInterval(refreshCalendarDay, 60000);
