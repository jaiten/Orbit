// A permanent home for dated, undated and Someday tasks.
let taskScope = "all",
  // Kept between launches; an unknown stored value falls back to By date.
  taskSort = OrbitPlanner.TASK_SORTS.some(([key]) => key === localStorage.getItem("taskSort"))
    ? localStorage.getItem("taskSort")
    : "date",
  taskSearch = "",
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
        (taskScope === "today" && date === current && task.listID !== SOMEDAY) ||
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
      : OrbitPlanner.taskGroups(entries, [...orderedLists("tasks"), ...taskGroupLists()], current).map((group) => ({
          ...group,
          items: group.items.map((entry) => entry.task),
        }));
  // Merged groups show as on Today: one row with a progress ring that opens to show their tasks.
  const taskGroupsByID = new Map(taskGroupLists().map((group) => [group.id, group]));
  // A board: each group is a column tinted in its category's colour, with a bar for how much of it is done.
  // The bar comes after the list in the markup (CSS shows it under the heading) so the list keeps its heading as
  // its previous sibling, which names it for the row animations (motion.js rowGroup).
  const listsByID = new Map(orderedLists("tasks").map((list) => [list.id, list]));
  const column = (id, name, items) => {
    const list = listsByID.get(id);
    const color = list ? colorName(list.color) : id === "someday" || id === "showing" ? "lavender" : "plain";
    const all = list ? tasks.filter((task) => task.listID === id) : [];
    const done = all.filter((task) => task.completedAt).length;
    const bar = all.length
      ? `<div class="mini-bar board-bar" role="progressbar" aria-label="${esc(name)}: ${done} of ${all.length} done" aria-valuemin="0" aria-valuemax="${all.length}" aria-valuenow="${done}"><i data-fill="${done / all.length}"></i></div>`
      : "";
    // Add opens quick add already set to this category (or Someday, or no category for day groups).
    const target = list ? id : id === "someday" ? SOMEDAY : "";
    const add = `<button class="board-add" data-column-add="${esc(target)}"${id === "today" ? " data-column-today" : ""} aria-label="Add a task to ${esc(name)}"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 5v14M5 12h14"/></svg>Add</button>`;
    // A category counts finished tasks too ("1 of 2 done"); once all are done it stays, saying so.
    const count = all.length ? `${done} of ${all.length} done` : String(items.length);
    const empty = !items.length && all.length ? `<p class="board-done">All done.</p>` : "";
    const fold = "tasks:" + id;
    return `<section class="board-col ${color} ${foldedGroups.has(fold) ? "folded" : ""}" data-board-col="${esc(id)}"><div class="section-label"><h2><span class="list-dot ${color}" aria-hidden="true"></span>${esc(name)}</h2><span>${count}</span>${foldButton(fold, name)}</div>${checklist(items)}${empty}${bar}${add}</section>`;
  };
  // A category whose tasks are all done keeps its column (full bar, "All done."), after the busy ones.
  const finished =
    taskSort === "rule" || taskSearch || taskScope !== "all"
      ? []
      : [...listsByID.values()]
          .filter(
            (list) => (!selectedList || list.id === selectedList) && !grouped.some((group) => group.id === list.id),
          )
          .filter((list) => tasks.some((task) => task.listID === list.id && task.completedAt))
          .map((list) => ({ id: list.id, name: list.name, items: [] }));
  // Days lead the board and Someday closes it: what's due comes before what's parked.
  const columns = [...grouped, ...finished]
    .filter(({ id }) => id !== "completed")
    .sort((a, b) => (a.id === "someday") - (b.id === "someday"))
    .map(({ id, name, items: tasks }) =>
      taskGroupsByID.has(id)
        ? `<section class="board-col board-group">${groupCards([taskGroupsByID.get(id)], sorted)}</section>`
        : column(id, name, tasks),
    )
    .join("");
  const completed = grouped.find(({ id }) => id === "completed");
  const groups =
    (columns ? `<div class="task-board">${columns}</div>` : "") +
    (completed
      ? `<details class="completed-tasks"><summary>Completed (${completed.items.length})</summary>${checklist(completed.items)}</details>`
      : "");
  return `<div class="narrow wide"><header class="page-head"><h1>Tasks</h1><input id="task-search" type="search" aria-label="Search tasks" placeholder="Search tasks" value="${esc(taskSearch)}" /></header>
    <div class="tasks-controls">${macPicker(
      "task-scope",
      "Show tasks",
      [
        ["all", "All tasks"],
        ["today", "Today"],
        ["week", "This week"],
        ["future", "Future"],
        ["someday", "Someday"],
      ],
      taskScope,
    )}
    ${macPicker("task-category", "Task category", [["", "All categories"], ...orderedLists().map((list) => [list.id, list.name]), ...taskGroupLists().map((group) => [group.id, group.name]), [SOMEDAY, "Someday"]], selectedList || "")}
    ${ruleFilter(tasks)}
    ${macPicker(
      "task-sort",
      "Sort tasks",
      OrbitPlanner.TASK_SORTS,
      taskSort,
    )}<button class="quiet-control" data-new-list>New category</button></div>
    ${groups || '<p class="empty">No tasks in this view.</p>'}<div class="capture-dock">${addField()}</div></div>`;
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
  bindPickers({
    "task-scope": (value) => {
      taskScope = value;
      render();
    },
    "task-category": (value) => {
      selectedList = value || null;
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
  $("#task-search").oninput = (e) => {
    taskSearch = e.target.value;
    const start = e.target.selectionStart,
      end = e.target.selectionEnd;
    render();
    $("#task-search").focus();
    $("#task-search").setSelectionRange(start, end);
  };
}
