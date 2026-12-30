// A permanent home for dated, undated and Someday tasks.
let taskScope = "all",
  // Kept between launches; an unknown stored value falls back to By date.
  taskSort = OrbitPlanner.TASK_SORTS.some(([key]) => key === localStorage.getItem("taskSort"))
    ? localStorage.getItem("taskSort")
    : "date",
  taskSearch = "",
  // The Completed list stays open (or closed) through every redraw.
  tasksCompletedOpen = false,
  // Only tasks with this @tag (empty: every task). Kept between launches.
  taskRule = localStorage.getItem("taskRule") || "";
const titleTags = (title) => [...OrbitSomedayRules.tagRanges(title || "")].map((range) => range.tag);
function renderTasks(tasks) {
  const current = today(),
    week = OrbitHabits.weekStartKey(current, weekStart),
    end = OrbitHabits.addDays(week, 7);
  const filtered = tasks.filter((task) => {
    const date = taskDate(task);
    return (
      (!selectedList || task.listID === selectedList) &&
      (!taskRule || titleTags(task.title).includes(taskRule)) &&
      `${task.title} ${task.notes || ""}`.toLowerCase().includes(taskSearch.toLowerCase()) &&
      (taskScope === "all" ||
        // Today includes what is still open from earlier days, as the Today page does.
        (taskScope === "today" &&
          (date === current || (date && date < current && !task.completedAt)) &&
          task.listID !== SOMEDAY) ||
        (taskScope === "week" && date >= week && date < end && task.listID !== SOMEDAY) ||
        (taskScope === "future" && date > current && task.listID !== SOMEDAY && !task.completedAt) ||
        (taskScope === "someday" && (!date || task.listID === SOMEDAY)))
    );
  });
  const sorted = OrbitPlanner.sortTasks(filtered, taskSort, taskDate);
  // Grouped as on iPhone: Someday, tasks with no category by day, then each category.
  const active = activeSomedayTags(current);
  const entries = sorted.map((task) => ({
    ...planItem(task),
    listID: task.listID,
    task,
    showing: task.listID === SOMEDAY && [...OrbitSomedayRules.tags(task.title || "")].some((tag) => active.has(tag)),
  }));
  // "By @rule" lists tasks under their first @tag instead of by day and category.
  const grouped =
    taskSort === "rule"
      ? OrbitPlanner.ruleGroups(sorted, somedayRules(), (title) =>
          [...OrbitSomedayRules.tagRanges(title)].map((range) => range.tag),
        )
      : OrbitPlanner.taskGroups(entries, orderedLists("tasks"), current).map((group) => ({
          ...group,
          items: group.items.map((entry) => entry.task),
        }));
  // A list: each group is a plain section, its header a dot in the category's colour, its name and how many
  // are open. Clicking the header folds it. The heading stays the list's previous sibling, which names it for
  // the row animations (motion.js rowGroup).
  const listsByID = new Map(orderedLists("tasks").map((list) => [list.id, list]));
  const column = (id, name, items) => {
    const list = listsByID.get(id);
    const color = list ? colorName(list.color) : id === "someday" || id === "showing" ? "lavender" : "plain";
    // Add opens quick add already set to this category (or Someday, or no category for day groups).
    const target = list ? id : id === "someday" ? SOMEDAY : "";
    const add = `<button class="board-add" data-column-add="${esc(target)}"${id === "today" ? " data-column-today" : ""} aria-label="Add a task to ${esc(name)}"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 5v14M5 12h14"/></svg>Add</button>`;
    const fold = "tasks:" + id;
    return `<section class="list-section ${color} ${foldedGroups.has(fold) ? "folded" : ""}" data-board-col="${esc(id)}"><div class="section-label" data-fold="${esc(fold)}"><h2><span class="list-dot ${color}" aria-hidden="true"></span>${esc(name)}</h2>${checkAllCount(items, name)}${foldButton(fold, name)}</div>${checklist(items)}${add}</section>`;
  };
  // A category whose tasks are all done leaves the page (they are under Completed) until it gets another.
  // Days lead the board and Someday closes it: what's due comes before what's parked.
  const columns = grouped
    .filter(({ id }) => id !== "completed")
    .sort((a, b) => (a.id === "someday") - (b.id === "someday"))
    .map(({ id, name, items: tasks }) => column(id, name, tasks))
    .join("");
  const completed = grouped.find(({ id }) => id === "completed");
  // One category picked: its section shows even with nothing open, so there is a place to add to it.
  const picked = !columns && !taskSearch && taskScope === "all" && listsByID.get(selectedList);
  // A search opens it: what you are looking for may be done. Closed, its rows aren't drawn at all.
  const showCompleted = tasksCompletedOpen || !!taskSearch;
  const groups =
    (columns || picked ? `<div class="task-list">${columns || column(picked.id, picked.name, [])}</div>` : "") +
    (completed
      ? `<details class="completed-tasks" ${showCompleted ? "open" : ""}><summary>Completed (${completed.items.length})</summary>${showCompleted ? checklist(completed.items) : ""}</details>`
      : "");
  return `<div class="narrow wide"><header class="page-head"><h1>Tasks</h1><input id="task-search" type="search" aria-label="Search tasks" placeholder="Search tasks" value="${esc(taskSearch)}" /></header>
    ${taskScopeTabs()}
    <div class="tasks-controls">${macPicker("task-category", "Task category", [["", "All categories"], ...orderedLists().map((list) => [list.id, list.name]), [SOMEDAY, "Someday"]], selectedList || "")}
    ${ruleFilter(tasks)}
    ${macPicker(
      "task-sort",
      "Sort tasks",
      OrbitPlanner.TASK_SORTS,
      taskSort,
    )}<button class="quiet-control" data-new-list>New category</button></div>
    ${groups || '<p class="empty">No tasks in this view.</p>'}<div class="capture-dock">${addField()}</div></div>`;
}
/** Tabs on top: which tasks the page shows. */
function taskScopeTabs() {
  const tabs = [
    ["all", "All"],
    ["today", "Today"],
    ["future", "Upcoming"],
    ["someday", "Someday"],
  ];
  return `<div id="task-scope" class="scope-tabs" role="tablist" aria-label="Show tasks">${tabs
    .map(
      ([value, label]) =>
        `<button type="button" role="tab" data-task-scope="${value}" aria-selected="${taskScope === value}">${label}</button>`,
    )
    .join("")}</div>`;
}
/** Filter by @rule: every @tag in your tasks (ruled tags first), shown once there is one. */
function ruleFilter(tasks) {
  const ruled = [...new Set(somedayRules().map((rule) => rule.tag))];
  const found = new Set(tasks.filter((task) => !task.isNote).flatMap((task) => titleTags(task.title)));
  const tags = [...ruled.filter((tag) => found.has(tag)), ...[...found].filter((tag) => !ruled.includes(tag)).sort()];
  if (taskRule && !tags.includes(taskRule)) tags.push(taskRule);
  if (!tags.length) return "";
  return macPicker(
    "task-rule",
    "Filter by @rule",
    [["", "All @rules"], ...tags.map((tag) => [tag, "@" + tag])],
    taskRule,
  );
}
function bindTasks() {
  if (!$("#task-scope")) return;
  bindGroupCards();
  document.querySelectorAll("[data-column-add]").forEach(
    (button) =>
      (button.onclick = () => {
        const context = quickAddContext();
        openQuickAdd({
          ...context,
          defaultDate: button.hasAttribute("data-column-today") ? today() : context.defaultDate,
          listID: button.dataset.columnAdd || null,
        });
      }),
  );
  const completed = $(".completed-tasks > summary");
  if (completed)
    completed.onclick = (event) => {
      event.preventDefault();
      if (taskSearch) return;
      tasksCompletedOpen = !tasksCompletedOpen;
      render();
      $(".completed-tasks > summary")?.focus();
    };
  document.querySelectorAll("[data-task-scope]").forEach(
    (tab) =>
      (tab.onclick = () => {
        taskScope = tab.dataset.taskScope;
        render();
      }),
  );
  bindPickers({
    "task-category": (value) => {
      // Someday here is the Someday tab: the same tasks, undated ones too.
      selectedList = value === SOMEDAY ? null : value || null;
      if (value === SOMEDAY) taskScope = "someday";
      render();
    },
    "task-rule": (value) => {
      taskRule = value;
      localStorage.setItem("taskRule", value);
      render();
    },
    "task-sort": (value) => {
      taskSort = value;
      localStorage.setItem("taskSort", value);
      render();
    },
  });
  // The list re-forms at a pause in typing, not on every letter: with hundreds of tasks each one was felt.
  $("#task-search").oninput = (e) => {
    taskSearch = e.target.value;
    clearTimeout(taskSearchTimer);
    if (!e.isComposing) taskSearchTimer = setTimeout(() => showTaskSearch(), 120);
  };
  $("#task-search").addEventListener("compositionend", (e) => {
    taskSearch = e.target.value;
    taskSearchTimer = setTimeout(() => showTaskSearch(), 120);
  });
}
let taskSearchTimer = 0;
/** Draws the page again with the search field's cursor where it was. */
function showTaskSearch(selector = "#task-search") {
  const field = $(selector);
  if (!field) return;
  const focused = document.activeElement === field,
    start = field.selectionStart,
    end = field.selectionEnd;
  render();
  if (!focused) return;
  $(selector).focus();
  $(selector).setSelectionRange(start, end);
}
