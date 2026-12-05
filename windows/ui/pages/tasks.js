// A permanent home for dated, undated and Someday tasks.
let taskScope = "all",
  // Kept between launches; an unknown stored value falls back to By date.
  taskSort = OrbitPlanner.TASK_SORTS.some(([key]) => key === localStorage.getItem("taskSort"))
    ? localStorage.getItem("taskSort")
    : "date",
  taskSearch = "";
function renderTasks(tasks) {
  const current = today(),
    week = OrbitHabits.weekStartKey(current, weekStart),
    end = OrbitHabits.addDays(week, 7);
  const filtered = tasks.filter((task) => {
    const date = taskDate(task);
    return (
      (!selectedList || task.listID === selectedList) &&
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
  const groups = grouped
    .map(({ id, name, items: tasks }) =>
      id === "completed"
        ? `<details class="completed-tasks"><summary>Completed (${tasks.length})</summary>${checklist(tasks)}</details>`
        : taskGroupsByID.has(id)
          ? groupCards([taskGroupsByID.get(id)], sorted)
          : sectionLabel(esc(name), String(tasks.length)) + checklist(tasks),
    )
    .join("");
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
    ${macPicker(
      "task-sort",
      "Sort tasks",
      OrbitPlanner.TASK_SORTS,
      taskSort,
    )}<button class="quiet-control" data-new-list>New category</button></div>
    ${groups || '<p class="empty">No tasks in this view.</p>'}<div class="capture-dock">${addField()}</div></div>`;
}
function bindTasks() {
  if (!$("#task-scope")) return;
  bindGroupCards();
  bindPickers({
    "task-scope": (value) => {
      taskScope = value;
      render();
    },
    "task-category": (value) => {
      selectedList = value || null;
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
