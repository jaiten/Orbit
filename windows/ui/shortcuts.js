// Keyboard shortcuts. Ctrl+/ shows this list in the app.
/** Ctrl+1… follow the sidebar's order (see nav-order.js); Ctrl+6 is always Settings. */
const shortcutPages = () => [...navOrder(), "settings"];
const SHORTCUT_HELP = [
  ["Ctrl+N", "New note in Notes; quick add elsewhere"],
  ["Ctrl+Shift+D / W / M", "Calendar: day, week or month"],
  ["Ctrl+Shift+T", "Calendar: back to today"],
  ["Ctrl+B / Ctrl+Shift+B", "Show or hide the sidebar / the note list (or drag its edge closed)"],
  ["Ctrl+Shift+V", "Switch Calendar between week and month"],
  ["Ctrl+1 … Ctrl+5", "Pages in sidebar order (drag to rearrange)"],
  ["Ctrl+6", "Settings"],
  ["Ctrl+F", "Search notes, tasks and habits"],
  ["Ctrl+L", "Lock notes again"],
  ["Space or Enter", "Complete or check the focused item"],
  ["Shift+F10 or right-click", "Item menu: copy text, timer and more"],
  ["E", "Edit the focused item"],
  ["Ctrl+E", "Edit the last item you added"],
  ["Delete", "Delete the focused item, or everything selected (Undo appears)"],
  ["Ctrl+A", "Select every item on the page"],
  ["Esc", "Close a dialog"],
  ["Ctrl+Z", "Undo the last change"],
  ["Ctrl+Y", "Redo"],
  ["Ctrl+/", "Show these shortcuts"],
  ["Just start typing", "Add a task (on Notes: start a new page)"],
  ["Ctrl+Shift+Enter", "Add as a task, even when long text would make a note"],
  ["Ctrl+click / Shift+click", "Select items, or a run of items; Ctrl+C copies them as a list"],
];

function openShortcuts() {
  $("#shortcuts-list").innerHTML = SHORTCUT_HELP.map(
    ([keys, text]) => `<dt><kbd>${shortcutLabel(keys)}</kbd></dt><dd>${text}</dd>`,
  ).join("");
  openDialog($("#shortcuts-dialog"));
}

async function goTo(name) {
  if (page === "note") await saveNote();
  if (name === "lists") {
    resumeNote();
    return;
  }
  closeRowMenu();
  if (name !== page) taskSearch = "";
  page = name;
  selectedList = null;
  render();
}

/** Ctrl+E: opens the newest task, note or habit, to fix what was just typed. A draft being written stays. */
async function editLastAdded() {
  const added = (item) => item.createdAt || 0;
  const [last] = [
    ...rows("tasks").map((item) => ({ item, open: () => (item.isNote ? openNote(item.id) : openTask(item.id)) })),
    ...rows("habits").map((item) => ({ item, open: () => openHabit(item.id) })),
  ].sort((a, b) => added(b.item) - added(a.item));
  if (!last || !added(last.item)) return showNotice("Nothing added yet.", { dismissAfter: 2500 });
  if (page === "note") await saveNote();
  last.open();
}

async function deleteItem(tile) {
  const taskID = tile.querySelector("[data-toggle]")?.dataset.toggle;
  const habitID =
    tile.querySelector("[data-habit-toggle]")?.dataset.habitToggle ??
    tile.querySelector("[data-counter]")?.dataset.counter;
  const task = rows("tasks").find((t) => t.id === taskID);
  if (task) return put("tasks", task, true);
  const habit = rows("habits").find((h) => h.id === habitID);
  if (!habit) return;
  // A habit's check-ins go with it; Undo brings both back.
  const logs = rows("habit_logs").filter((l) => l.habitID === habit.id);
  return api.batch([
    { key: habit._key, payload: clean(habit), deleted: true },
    ...logs.map((l) => ({ key: l._key, payload: clean(l), deleted: true })),
  ]);
}

/** The add bar with nothing in it: its cursor is only waiting, so page shortcuts still work from there. */
const inEmptyCapture = (field) => field.id === "inline-task-input" && !field.value;

document.addEventListener("keydown", (e) => {
  const dialogOpen = !!document.querySelector("dialog[open]");
  const key = e.key.toLowerCase();
  if (primaryModifier(e) && !e.altKey) {
    if (dialogOpen) return;
    if (key === "n" && !e.shiftKey) {
      if (page === "lists" || page === "note") void createNote(selectedList);
      else openQuickAdd();
    } else if (key === "v" && e.shiftKey && page === "calendar") {
      calendarView = calendarView === "week" ? "month" : "week";
      render();
    } else if (e.shiftKey && ["d", "w", "m"].includes(key)) {
      // Day, week or month, from any page (plain letters stay free for typing a new task).
      e.preventDefault();
      calendarView = { d: "day", w: "week", m: "month" }[key];
      if (page !== "calendar") void goTo("calendar");
      else render();
    } else if (key === "e" && !e.shiftKey && !e.target.closest?.("[contenteditable=true]")) {
      void editLastAdded();
    } else if (key === "b") {
      e.preventDefault();
      if (!e.shiftKey) togglePane("main");
      else if (page === "lists" || page === "note") togglePane("notes");
    } else if (e.shiftKey && key === "t" && page === "calendar") {
      e.preventDefault();
      $('[data-month="0"]')?.click();
    } else if (/^[1-6]$/.test(key)) goTo(shortcutPages()[Number(key) - 1]);
    else if (key === "l" && !e.shiftKey) OrbitLocks.lockNow();
    else if (key === "f") {
      void (async () => {
        if (page === "note") await saveNote();
        page = "lists";
        selectedList = null;
        render();
        $("#search")?.focus();
      })();
    } else if (key === "a" && !e.shiftKey) {
      const typing = ["INPUT", "TEXTAREA", "SELECT"].includes(e.target.tagName) || e.target.isContentEditable;
      if ((typing && !inEmptyCapture(e.target)) || !selectAllRows()) return;
    } else if (key === "/") openShortcuts();
    else if (
      (key === "z" || key === "y") &&
      !e.target.closest?.("[contenteditable=true]") &&
      (!["INPUT", "TEXTAREA"].includes(e.target.tagName) || (inEmptyCapture(e.target) && !captureEdited))
    ) {
      // Ctrl+Z undoes; Ctrl+Y or Ctrl+Shift+Z redoes. Text fields keep their own undo, except the add bar
      // straight after adding: the cursor waits there, and the last change is the item just added.
      const redo = key === "y" || e.shiftKey;
      if (!(redo ? historyState.canRedo : historyState.canUndo)) return;
      void action(() => (redo ? api.redo() : api.undo()));
    } else return;
    e.preventDefault();
    return;
  }
  const typing = ["INPUT", "TEXTAREA", "SELECT"].includes(e.target.tagName) || e.target.isContentEditable;
  if (dialogOpen || e.altKey || e.metaKey || e.ctrlKey) return;
  const deleteKey = e.key === "Delete" || (isMac && e.key === "Backspace");
  // Delete takes the whole selection, which also works while the cursor waits in the empty add bar.
  if (deleteKey && selectedRows.size && (!typing || inEmptyCapture(e.target))) {
    e.preventDefault();
    if (selectedDeletable().length) void action(deleteSelected);
    else showNotice("Delete a habit from its own menu: its history goes with it.");
    return;
  }
  if (typing) return;
  // Space and Enter press the focused tile's button natively; E and Delete act on the focused tile.
  const tile = e.target.closest?.(".check-tile");
  if (!tile || (key !== "e" && !deleteKey)) {
    // Anything else typed while nothing is being edited starts a new item: a page on Notes, a task elsewhere.
    if (e.key.length === 1 && e.key.trim() && !e.isComposing && startTyping(e.key)) e.preventDefault();
    return;
  }
  if (key === "e") {
    e.preventDefault();
    const habit = tile.querySelector("[data-habit-menu]")?.dataset.habitMenu;
    if (habit) openHabit(habit);
    else if (tile.querySelector("[data-edit]")) openTask(tile.querySelector("[data-edit]").dataset.edit);
  } else if (deleteKey) {
    e.preventDefault();
    void action(() => deleteItem(tile));
  }
});

/** Starts capture with the first typed character. Returns false when there is nowhere sensible to type. */
function startTyping(char) {
  if ($("#row-menu") && !$("#row-menu").hidden) return false;
  if (page === "note") {
    const field = $("#note-body");
    if (!field) return false;
    field.focus();
    document.execCommand("insertText", false, char);
    field.dispatchEvent(new Event("input", { bubbles: true }));
    return true;
  }
  if (page === "lists") {
    openNote(null, selectedList || null, char);
    return true;
  }
  const field = $("#inline-task-input");
  if (field) {
    field.focus();
    field.value += char;
    field.setSelectionRange(field.value.length, field.value.length);
    field.dispatchEvent(new Event("input", { bubbles: true }));
    return true;
  }
  if (["account", "review", "settings", "milestones"].includes(page)) return false;
  openQuickAdd();
  const input = $("#quick-add-form").elements.text;
  input.value = char;
  updateQuickPreview();
  return true;
}
