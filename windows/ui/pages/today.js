/** Days for a 12-week grid: whole weeks in the locale's order, ending with the current week. Future days are null. */
function gridDays(weeks = 12) {
  const first = OrbitHabits.addDays(OrbitHabits.weekStartKey(today(), weekStart), -7 * (weeks - 1));
  return Array.from({ length: weeks * 7 }, (_, i) => OrbitHabits.addDays(first, i));
}
/** Share of the day's habits checked, for each day of the grid. */
function consistencyLevels(habits, days = gridDays()) {
  const logs = habitLogs();
  const entries = habits.map((h) => ({ ...h, createdDay: h.createdAt ? plannerDay(h.createdAt) : null }));
  return days.map((key) => (key > today() ? -1 : OrbitHabits.consistency(entries, logs, key)));
}

const checklist = (items, row = taskRow) => `<div class="check-list">${items.map((i) => row(i)).join("")}</div>`;

// Calendar's views: the month grid, or every task this week or overall (renderAgenda).
let todayScope = "week",
  calendarView = "month";
const SCOPES = [
  ["day", "Day"],
  ["week", "Week"],
  ["month", "Month"],
];
function scopeTabs() {
  return `<div class="scope-tabs" role="tablist" aria-label="Show">${SCOPES.map(
    ([id, label]) =>
      `<button role="tab" data-scope="${id}" aria-selected="${calendarView === id}" class="${calendarView === id ? "selected" : ""}">${label}</button>`,
  ).join("")}</div>`;
}

let editingTodayLayout = false;
const todayPanelNames = {
  tasks: "Your day",
  upcoming: "Coming up",
  recent: "Recent progress",
  plan: "Your plan",
  habits: "Habits",
  "habits-weekly": "Weekly habits",
  "habits-monthly": "Monthly habits",
  "habits-avoid": "Avoiding",
  counters: "Counters",
  heatmap: "Overall progress",
};
/** Habits split into Daily, Weekly and Monthly cards that move on their own (Edit layout → Split). */
const habitsSplit = () => localStorage.getItem("todayHabitsSplit") === "on";
function todayPanel(id, content, defaultColumn = "side", tools = "") {
  const stored = JSON.parse(localStorage.getItem("todayPanelLayout") || "null") || {};
  const column = stored[id]?.column || defaultColumn;
  const visibility = { heatmap: false, ...JSON.parse(localStorage.getItem("todayPanelVisibility") || "{}") };
  // Split weekly and monthly cards show and hide with Habits.
  const visible = id === "tasks" || visibility[id.startsWith("habits-") ? "habits" : id] !== false;
  return `<section class="today-panel" data-today-panel="${id}" data-panel-column="${column}" ${!visible ? "hidden" : ""} ${editingTodayLayout ? 'draggable="true"' : ""}>${editingTodayLayout ? `<div class="panel-tools"><button class="panel-grip" data-move-panel="${id}" aria-label="Move ${todayPanelNames[id]}" title="Drag to move; arrow keys also move panels">⠿ <span>${todayPanelNames[id]}</span></button>${tools}</div>` : ""}${content}</section>`;
}
/** One compact habit card: a title with how many are done, and the habits in fitted columns. */
function todayHabitCard(title, habits, captions = true) {
  const done = habits.filter((h) => finished(h)).length;
  return `<section class="card habits-compact-card">${sectionLabel(title, `${done} of ${habits.length}`)}<div class="check-list compact-habits">${captions ? compactHabitGroups(habits) : habits.map(compactHabit).join("")}</div></section>`;
}
/**
 * Today's habit panels. Together: one Habits card (daily, then weekly and monthly under small captions).
 * Split: Daily, Weekly, Monthly and Avoiding cards, each placed on its own. Counters always have their own card.
 * In Edit layout the Habits card carries the Split / Join button.
 */
function habitPanels(habits, counters) {
  const split = habitsSplit();
  const daily = habits.filter((h) => !OrbitHabits.period(h) && !OrbitHabits.isAvoid(h)),
    weekly = habits.filter((h) => OrbitHabits.period(h) === "week"),
    monthly = habits.filter((h) => OrbitHabits.period(h) === "month"),
    avoid = habits.filter((h) => OrbitHabits.isAvoid(h));
  const splitButton = `<button type="button" class="panel-action" data-split-habits="${split ? "off" : "on"}" title="${split ? "Put daily, weekly, monthly and avoid habits back in one card" : "Give daily, weekly, monthly and avoid habits their own cards, to place separately"}">${split ? "Join" : "Split"}</button>`;
  const panels = [];
  if (!split) {
    if (habits.length || !counters.length)
      panels.push(
        todayPanel("habits", todayHabitCard("Habits", habits), habits.length > 6 ? "main" : "side", splitButton),
      );
  } else {
    // The Habits panel holds the daily ones (and the Join button, so it is never lost).
    if (daily.length || editingTodayLayout || (!weekly.length && !monthly.length && !avoid.length && !counters.length))
      panels.push(
        todayPanel(
          "habits",
          todayHabitCard("Daily habits", daily, false),
          daily.length > 6 ? "main" : "side",
          splitButton,
        ),
      );
    if (weekly.length) panels.push(todayPanel("habits-weekly", todayHabitCard("Weekly habits", weekly, false)));
    if (monthly.length) panels.push(todayPanel("habits-monthly", todayHabitCard("Monthly habits", monthly, false)));
    if (avoid.length) panels.push(todayPanel("habits-avoid", todayHabitCard("Avoiding", avoid, false)));
  }
  if (counters.length)
    panels.push(
      todayPanel(
        "counters",
        `<section class="card habits-compact-card">${sectionLabel("Counters")}<div class="check-list compact-habits compact-counters">${counters.map((h) => counterCard(h, { compact: true })).join("")}</div></section>`,
      ),
    );
  return panels.join("");
}
/** Edit layout: which panels show, with Overall progress's range beside its own toggle. */
function todayLayoutOptions() {
  const visibility = { heatmap: false, ...JSON.parse(localStorage.getItem("todayPanelVisibility") || "{}") };
  const range = localStorage.getItem("overallProgressRange") === "7" ? "7" : "30";
  const toggle = (id) => {
    const on = visibility[id] !== false;
    return `<label class="layout-toggle ${on ? "on" : ""}"><input type="checkbox" data-panel-visible="${id}" ${on ? "checked" : ""} /><span class="layout-check" aria-hidden="true"></span>${todayPanelNames[id]}</label>`;
  };
  const rangeControl =
    visibility.heatmap !== false
      ? `<span class="scope-tabs layout-range" role="group" aria-label="Overall progress covers">${[
          ["7", "Week"],
          ["30", "Month"],
        ]
          .map(
            ([value, label]) =>
              `<button type="button" data-overall-range="${value}" class="${range === value ? "selected" : ""}" aria-pressed="${range === value}">${label}</button>`,
          )
          .join("")}</span>`
      : "";
  const ahead = upcomingDays();
  const upcomingControl =
    visibility.upcoming !== false
      ? `<span class="scope-tabs layout-range" role="group" aria-label="Coming up covers">${UPCOMING_CHOICES.map(
          (days) =>
            `<button type="button" data-upcoming-days="${days}" class="${ahead === days ? "selected" : ""}" aria-pressed="${ahead === days}">${days} ${days === 1 ? "day" : "days"}</button>`,
        ).join("")}</span>`
      : "";
  return `<div class="today-layout-options" role="group" aria-label="Visible panels">
    <span class="layout-heading">Show on Today</span>
    <span class="layout-group">${toggle("upcoming")}${upcomingControl}</span>
    ${["recent", "plan"].map(toggle).join("")}
    <span class="layout-group">${toggle("habits")}${visibility.habits !== false ? `<label class="layout-toggle ${habitsSplit() ? "on" : ""}"><input type="checkbox" data-split-habits-toggle ${habitsSplit() ? "checked" : ""} /><span class="layout-check" aria-hidden="true"></span>Separate daily, weekly, monthly</label>` : ""}</span>
    ${toggle("counters")}
    <span class="layout-group">${toggle("heatmap")}${rangeControl}</span>
  </div>`;
}
/**
 * Coming up: the rest of today's calendar, then the chosen number of days of tasks and calendar events, in time
 * order. (Today's tasks are already in Your day, so only today's events are listed here.)
 */
const UPCOMING_CHOICES = [1, 3, 7, 14];
/** How many days after today Coming up covers (chosen while editing Today's layout). */
const upcomingDays = () => {
  const days = Number(localStorage.getItem("upcomingDays"));
  return UPCOMING_CHOICES.includes(days) ? days : 7;
};
function upcomingCard(tasks) {
  const t = today();
  const ahead = upcomingDays();
  const tomorrowKey = OrbitHabits.addDays(t, 1),
    end = OrbitHabits.addDays(t, ahead);
  const now = Date.now();
  const taskItems = tasks
    .filter((task) => !task.isNote && !task.completedAt && taskDate(task) > t && taskDate(task) <= end)
    .map((task) => ({ key: taskDate(task), at: task.hasTime ? task.dueDate : null, task }));
  // Someday tasks a rule brings back on a coming day (today's are already in Your day).
  const ruled = somedayMatcher(tasks);
  for (let offset = 1; offset <= ahead; offset++) {
    const key = OrbitHabits.addDays(t, offset);
    for (const task of ruled(key)) taskItems.push({ key, at: null, task, ruled: true });
  }
  const shared = calendarEvents();
  const eventItems = [];
  for (let offset = 0; offset <= ahead; offset++) {
    const key = OrbitHabits.addDays(t, offset);
    for (const event of OrbitCalendarEvents.allDayOn(shared, key))
      if (offset > 0 && event.startDay === key) eventItems.push({ key, at: null, event });
    // An event that has ended leaves, whichever day it is listed under: before "Day starts at", today's
    // events are listed under tomorrow.
    for (const { event } of OrbitCalendarEvents.timedOn(shared, key))
      if (event.start >= dayStartOf(key) && event.end > now) eventItems.push({ key, at: event.start, event });
  }
  const items = [...eventItems, ...taskItems].sort(
    (a, b) => a.key.localeCompare(b.key) || (a.at ?? -Infinity) - (b.at ?? -Infinity),
  );
  const shown = items.slice(0, 10);
  let lastDay = "";
  const rows = shown
    .map(({ key, at, task, event, ruled: fromRule }) => {
      const label =
        key === t
          ? "Later today"
          : key === tomorrowKey
            ? "Tomorrow"
            : localDay(key).toLocaleDateString([], { weekday: "long", month: "short", day: "numeric" });
      const head = key !== lastDay ? `<div class="upcoming-day">${esc(label)}</div>` : "";
      lastDay = key;
      const time = `<span class="upcoming-time">${at != null ? esc(calendarTime(at)) : event ? "All day" : fromRule ? "Someday" : ""}</span>`;
      return event
        ? `${head}<button class="upcoming-row upcoming-event" data-event-color="${calendarColor(event)}" data-edit-event="${esc(event.id)}" aria-label="${esc(eventTooltip(event))}" title="${esc(eventTooltip(event))}">${time}<span class="upcoming-title"><i></i><span class="upcoming-event-text">${esc(event.title || "Event")}${eventPlace(event) ? `<small class="event-place">${pinIcon}${esc(eventPlace(event))}</small>` : ""}</span></span></button>`
        : `${head}<button class="upcoming-row" data-edit="${esc(task.id)}" aria-label="Edit ${esc(task.title)}">${time}<span class="upcoming-title">${esc(task.title)}</span></button>`;
    })
    .join("");
  const more = items.length - shown.length;
  return `<section class="card upcoming-card"><div class="recent-progress-head"><h2>Coming up</h2><span class="secondary">${ahead === 1 ? "Today and tomorrow" : `Today and the next ${ahead} days`}</span></div>${
    rows ||
    `<p class="upcoming-empty">Nothing else ${ahead === 1 ? "today or tomorrow" : `in the next ${ahead} days`}.</p>`
  }${more > 0 ? `<button class="upcoming-more" data-open-calendar>${more} more in Calendar</button>` : ""}</section>`;
}
const dayStartOf = (key) => new Date(`${key}T00:00:00`).getTime();
function overallProgressCard(tasks, habits) {
  const normalized = tasks.map((task) => ({
    day: taskDate(task),
    completedDay: task.completedAt ? plannerDay(task.completedAt) : null,
    isNote: task.isNote,
  }));
  const entries = habits.map((habit) => ({
    ...habit,
    createdDay: habit.createdAt ? plannerDay(habit.createdAt) : null,
  }));
  const count = localStorage.getItem("overallProgressRange") === "7" ? 7 : 30;
  const days = Array.from({ length: count }, (_, index) => OrbitHabits.addDays(today(), index - count + 1));
  const cells = days
    .map((key) => {
      const result = OrbitRecentProgress.day(
        normalized,
        entries,
        habitLogs(),
        key,
        localStorage.getItem("progressIncludesTasks") !== "false",
      );
      return `<div class="overall-day" data-o="${result.ratio ? (0.25 + result.ratio * 0.75).toFixed(2) : "0"}" role="img" aria-label="${key}: ${Math.round(result.ratio * 100)}% complete" title="${key}: ${Math.round(result.ratio * 100)}% complete"></div>`;
    })
    .join("");
  return `<section class="card overall-progress"><div class="recent-progress-head"><h2>Overall progress</h2><span class="secondary">${count === 7 ? "Past week" : "Past month"}</span></div><div class="overall-days ${count === 7 ? "week" : "month"}" role="group" aria-label="Daily progress, oldest first">${cells}</div></section>`;
}
/**
 * A habit on Today: the whole row logs one check-in (and undoes a completed one), so there are no
 * hover actions to get in the way. Right-click or E edits it.
 */
function compactHabit(h) {
  if (OrbitHabits.slipped(h, habitLogs(), today())) return avoidCard(h, { compact: true });
  const done = checked(h),
    id = esc(h.id),
    title = esc(h.title);
  const met = finished(h);
  return `<div class="row habit-row habit-${colorName(h.color)} check-tile ${met ? "complete" : ""}" data-flip="habit-${id}" data-row-menu="habit:${id}">
    <button class="row-line habit-log" role="checkbox" aria-label="${done ? "Undo" : "Log"} ${title}" aria-checked="${done}" data-habit-toggle="${id}" data-habit-day="${today()}" data-habit-menu="${id}">${tick(done, poppedID === h.id)}<span class="row-title">${title}</span>${OrbitHabits.isAvoid(h) ? "" : tileStreak(h, today())}<span class="row-detail ${met ? "met" : ""}">${OrbitHabits.isAvoid(h) ? habitDetail(h) : `${progress(h)} of ${h.target}`}</span></button>${avoidSlipButton(h)}${habitMinusButton(h)}
  </div>`;
}
/**
 * Today's habits, daily first, then weekly and monthly ones under a small caption ("This week"), so they
 * read as groups without taking a heading's room. With only one kind there are no captions.
 */
function compactHabitGroups(habits) {
  const groups = [
    ["", habits.filter((h) => !OrbitHabits.period(h) && !OrbitHabits.isAvoid(h))],
    ["This week", habits.filter((h) => OrbitHabits.period(h) === "week")],
    ["This month", habits.filter((h) => OrbitHabits.period(h) === "month")],
    ["Avoiding", habits.filter((h) => OrbitHabits.isAvoid(h))],
  ].filter(([, items]) => items.length);
  const captions = groups.length > 1;
  return groups
    .map(
      ([caption, items]) =>
        (captions && caption ? `<div class="habit-period-caption" aria-hidden="true">${caption}</div>` : "") +
        items.map(compactHabit).join(""),
    )
    .join("");
}
function todayWidgetPlan(tasks, allHabits) {
  // Today: dated today or earlier and still open, or finished today. Undated and Someday items stay in Notes.
  // Today is always the current day; past days are reviewed in Calendar.
  const day = today();
  const activeTags = activeSomedayTags(day);
  const ruled = new Set(somedayRules().map((rule) => rule.tag));
  const relevant = tasks.filter((t) => {
    // A task with a ruled @tag follows its rule, wherever it is filed (made before the rule, or tagged
    // later in the editor): open, it shows only on a matching day or when it's due.
    const governed =
      !t.completedAt && ruled.size && [...OrbitSomedayRules.tags(t.title || "")].some((tag) => ruled.has(tag));
    if (governed) {
      const item = planItem(t);
      const due = !!item.deadline && item.deadline <= day;
      return due || OrbitSomedayRules.onToday(t, day, activeTags, plannerDay);
    }
    return (
      OrbitPlanner.onDay(planItem(t), day, day) ||
      (t.listID === SOMEDAY && OrbitSomedayRules.onToday(t, day, activeTags, plannerDay))
    );
  });
  const habits = allHabits.filter((h) => (!h.createdAt || plannerDay(h.createdAt) <= day) && dueOn(h));
  const open = relevant.filter((t) => !t.completedAt),
    complete = relevant.filter((t) => t.completedAt);
  // Timed tasks first, in time order; then the rest as arranged.
  open.sort((a, b) => (a.hasTime ? a.dueDate : Infinity) - (b.hasTime ? b.dueDate : Infinity));
  return { relevant, habits, open, complete };
}

/** Which task groups are open on Today, by id; kept between launches. */
const openGroups = new Set(JSON.parse(localStorage.getItem("openTaskGroups") || "[]"));
/** The group whose + was clicked: it shows a field at the bottom for adding tasks straight into it. */
let addingGroup = null,
  groupDraft = "";
/** A ring that fills as a group's tasks are done, where a task has its tick; a tick once they all are. */
/** "5 tasks and 3 habits": what the plan count adds up. */
function planParts(tasks, habits) {
  const words = [
    tasks && `${tasks} ${tasks === 1 ? "task" : "tasks"}`,
    habits && `${habits} ${habits === 1 ? "habit" : "habits"}`,
  ].filter(Boolean);
  return words.length > 1 ? words.join(" and ") : "";
}
function groupRing(done, total, color, started = 0) {
  // Each task under way fills half its share, so a group shows it has begun.
  const pct = total ? Math.round(((done + started / 2) / total) * 100) : 0;
  return `<span class="group-ring ${color}" aria-hidden="true"><svg viewBox="0 0 24 24"><circle class="group-ring-track" cx="12" cy="12" r="10" /><circle class="group-ring-fill" cx="12" cy="12" r="10" pathLength="100" stroke-dasharray="${pct} 100"${pct ? "" : ' stroke-opacity="0"'} />${done && done === total ? '<path class="group-ring-tick" d="m7.5 12.5 3 3 6-6.5" />' : ""}</svg>${total && done < total ? `<span class="group-ring-count">${total - done}</span>` : ""}</span>`;
}
/** Stands for the tasks in no category (To-dos) where a category's id is expected. */
const LOOSE = "loose";
/**
 * One section of Today's to-do card: a ring with the number left, its name, how much is done, + and an arrow.
 * To-dos, @rule sections and categories all look like this. `add` is what + adds to ("" for no +); `tools`
 * go before the +.
 */
function sectionCard({ name, members, color, open, attributes, add = "", tools = "" }) {
  const left = members.filter((t) => !t.completedAt),
    done = members.length - left.length;
  // Finished for today: it leaves, and its tasks are under Completed.
  if (!left.length && (!add || addingGroup !== add)) return "";
  const started = left.filter((t) => t.startedAt).length;
  const status = !members.length
    ? "No tasks yet"
    : (done === members.length ? "All done" : `${done} of ${members.length} done`) +
      (started && done < members.length ? `, ${started} in progress` : "");
  const ring = groupRing(done, members.length, color, started);
  const addLabel = add === LOOSE && name !== "To-dos" ? "Add a task" : `Add to ${esc(name)}`;
  return `<details class="card today-group" ${attributes} ${open ? "open" : ""}>
        <summary aria-label="${esc(name)}, ${status}">${left.length ? `<button class="check-all ring ${color}" ${checkAllAttributes(left, name)}>${ring}${CHECK_ALL_TICK}</button>` : ring}<span class="today-group-name"><strong>${esc(name)}</strong><small>${status}</small></span>${tools}${add ? `<button type="button" class="group-add-button ${color}" data-group-add="${esc(add)}" aria-label="${addLabel}" title="${addLabel}"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 5v14M5 12h14"/></svg></button>` : ""}<svg class="ui-icon today-group-arrow" viewBox="0 0 24 24" aria-hidden="true"><path d="m8 10 4 4 4-4"/></svg></summary>
        ${left.length ? checklist(left) : ""}
        ${add && addingGroup === add ? `<form class="group-add-form ${color}" data-group-add-form="${esc(add)}"><span class="group-add-dot" aria-hidden="true"></span><input name="text" autocomplete="off" aria-label="${addLabel}" placeholder="${addLabel}" value="${esc(groupDraft)}" /></form>` : ""}
      </details>`;
}
/** Each category that has open tasks on Today. */
function groupCards(groups, relevant) {
  return groups
    .map((group) =>
      sectionCard({
        name: group.name,
        members: relevant.filter((t) => t.listID === group.id),
        color: colorName(group.color),
        open: openGroups.has(group.id),
        attributes: `data-merged-group="${esc(group.id)}"`,
        add: group.id,
      }),
    )
    .join("");
}

/**
 * Adds a task straight into a group from its field. Date words still count ("tomorrow 6pm"); with none it is
 * for today on Today and undated on Tasks. It is always a task in this group: never a habit, Someday or
 * another #list. The field stays open for the next one; Escape, or leaving it empty, puts it away.
 */
async function addToGroup(id, text) {
  const listID = id === LOOSE ? null : id;
  const group = listID ? rows("lists").find((l) => l.id === listID) : { name: "To-dos" };
  if (!group || !text.trim()) return;
  const defaultDate = page === "today" ? today() : null;
  const parsed = { ...parseCapture(text, defaultDate), kind: "task", someday: false, list: null };
  if (!parsed.title) return;
  const saved = quickContext;
  quickContext = { defaultDate, listID };
  const { task, extra } = quickRecords(parsed);
  quickContext = saved;
  task.listID = listID;
  await saveTasks([task], extra);
  const day = taskDate(task);
  if (page === "today" && day !== today()) {
    const when = day
      ? "for " +
        new Date(day + "T00:00:00").toLocaleDateString(undefined, { weekday: "long", month: "short", day: "numeric" })
      : "with no date (it's on the Tasks page)";
    showNotice(`Added to ${group.name} ${when}`, { dismissAfter: 3000 });
  }
}
/** Remembers which group cards are open, on Today and Tasks alike. */
function bindGroupCards() {
  // The field keeps the caret through the re-render that follows each add.
  const field = addingGroup && document.querySelector(`[data-group-add-form="${CSS.escape(addingGroup)}"] input`);
  if (field && document.activeElement !== field) field.focus();
  document.querySelectorAll("[data-group-add]").forEach(
    (button) =>
      (button.onclick = (event) => {
        // A button inside the summary: add, without folding the group.
        event.preventDefault();
        event.stopPropagation();
        if (addingGroup !== button.dataset.groupAdd) groupDraft = "";
        addingGroup = button.dataset.groupAdd;
        const section = button.closest("[data-today-section]");
        if (section) {
          foldedGroups.delete(section.dataset.todaySection);
          localStorage.setItem("foldedGroups", JSON.stringify([...foldedGroups]));
        } else {
          openGroups.add(addingGroup);
          localStorage.setItem("openTaskGroups", JSON.stringify([...openGroups]));
        }
        render();
        document.querySelector(`[data-group-add-form="${CSS.escape(addingGroup)}"] input`)?.focus();
      }),
  );
  document.querySelectorAll("[data-group-add-form]").forEach((form) => {
    const input = form.elements.text,
      id = form.dataset.groupAddForm;
    const close = () => {
      if (addingGroup !== id) return;
      addingGroup = null;
      groupDraft = "";
      render();
    };
    form.onsubmit = (event) => {
      event.preventDefault();
      const text = input.value;
      if (!text.trim()) return close();
      input.value = groupDraft = "";
      // action() saves, reloads and reports a failure; the draft comes back if nothing was added.
      const before = rows("tasks").length;
      void action(() => addToGroup(id, text)).then(() => {
        if (rows("tasks").length === before) groupDraft = text;
        const field = document.querySelector(`[data-group-add-form="${CSS.escape(id)}"] input`);
        if (field) {
          if (groupDraft) field.value = groupDraft;
          field.focus();
        }
      });
    };
    input.oninput = () => (groupDraft = input.value);
    input.onkeydown = (event) => {
      if (event.key === "Escape") {
        event.preventDefault();
        event.stopPropagation();
        close();
      }
    };
    input.onblur = () =>
      setTimeout(() => {
        const field = document.querySelector(`[data-group-add-form="${CSS.escape(id)}"] input`);
        if (field && document.activeElement !== field && !field.value.trim()) close();
      }, 150);
  });
  // Right-click a category's dropdown: rename it, or ungroup it (its tasks stay, out of it).
  document.querySelectorAll("[data-merged-group] > summary").forEach(
    (summary) =>
      (summary.oncontextmenu = (e) => {
        e.preventDefault();
        e.stopPropagation();
        const id = summary.parentElement.dataset.mergedGroup;
        showMenu(
          [
            ["Add a task", () => summary.querySelector("[data-group-add]")?.click()],
            ["Ungroup", () => ungroupCategory(id)],
          ],
          e.clientX,
          e.clientY,
        );
      }),
  );
  // To-dos and @rule sections start open, so what is remembered is which are closed.
  document.querySelectorAll("[data-today-section]").forEach((section) => {
    section.ontoggle = () => {
      if (section.open) foldedGroups.delete(section.dataset.todaySection);
      else foldedGroups.add(section.dataset.todaySection);
      localStorage.setItem("foldedGroups", JSON.stringify([...foldedGroups]));
    };
  });
  document.querySelectorAll("[data-merged-group]").forEach(
    (group) =>
      (group.ontoggle = () => {
        if (group.open) openGroups.add(group.dataset.mergedGroup);
        else openGroups.delete(group.dataset.mergedGroup);
        localStorage.setItem("openTaskGroups", JSON.stringify([...openGroups]));
      }),
  );
}

/** How Today lists its open tasks (OrbitPlanner.TODAY_SORTS); kept between launches. */
let todaySort = OrbitPlanner.TODAY_SORTS.some(([key]) => key === localStorage.getItem("todaySort"))
  ? localStorage.getItem("todaySort")
  : "time";
function renderToday(tasks, allHabits) {
  const day = today();
  const { relevant, habits, open, complete } = todayWidgetPlan(tasks, allHabits);
  // Tasks from earlier days simply stay on Today with the rest; the user moves them when they like.
  // Tasks merged into a group sit in its dropdown below; the sort orders the rest.
  const groups = taskGroupLists();
  const grouped = new Set(groups.map((g) => g.id));
  const loose = open.filter((t) => !grouped.has(t.listID)),
    looseDone = complete.filter((t) => !grouped.has(t.listID));
  const habitsDone = habits.filter((h) => checked(h)).length;
  // Counters have no target, so they sit below the habits and stay out of the day's progress.
  const counters = allHabits.filter(OrbitHabits.isCounter);
  const includeTasks = localStorage.getItem("progressIncludesTasks") !== "false";
  const done = (includeTasks ? complete.length : 0) + habitsDone,
    total = (includeTasks ? relevant.length : 0) + habits.length;
  const eyebrow = longDate(day);
  // One card: To-dos (or a section per @rule), then the categories, all with the same header.
  const sectionsOf = (items) =>
    todaySort === "time"
      ? [
          { name: "On the agenda", items: items.filter((t) => t.hasTime) },
          { name: "To-dos", items: items.filter((t) => !t.hasTime) },
        ]
      : OrbitPlanner.todayGroups(items, todaySort, {
          categories: orderedLists("tasks"),
          rules: somedayRules(),
          tags: (title) => [...OrbitSomedayRules.tagRanges(title)].map((range) => range.tag),
        }).map(({ name, items }) => ({ name: name || "To-dos", items }));
  // Sorted as if still open: "By @rule" sets finished tasks apart.
  const doneByID = new Map(looseDone.map((t) => [t.id, t]));
  const finished = new Map(
    sectionsOf(looseDone.map((t) => ({ ...t, completedAt: null }))).map(({ name, items }) => [
      name,
      items.map((t) => doneByID.get(t.id)),
    ]),
  );
  const sections = sectionsOf(loose).filter((section) => section.items.length);
  // Where a task with no category goes: it has the +, and stays while its field is open.
  const isHome = ({ name }) => ["To-dos", "No @tag", "No category"].includes(name);
  if (addingGroup === LOOSE && !sections.some(isHome)) sections.push({ name: "To-dos", items: [] });
  const sort = `<div class="today-sort">${macPicker("today-sort", "Sort Today", OrbitPlanner.TODAY_SORTS, todaySort)}</div>`;
  const cardHTML =
    sections
      .map((section, index) => {
        const key = `today:${todaySort}:${section.name}`;
        return sectionCard({
          name: section.name,
          members: [...section.items, ...(finished.get(section.name) || [])],
          color: "plain",
          open: !foldedGroups.has(key),
          attributes: `data-today-section="${esc(key)}"`,
          add: isHome(section) ? LOOSE : "",
          tools: index ? "" : sort,
        });
      })
      .join("") + groupCards(groups, relevant);
  const taskCards = cardHTML && `<section class="card today-task-card">${cardHTML}</section>`;
  const agenda = `      ${focusBanner()}
      ${conflictBanner()}
      ${taskCards}
      ${
        open.length
          ? ""
          : complete.length
            ? `<div class="empty-state today-empty done"><span class="today-empty-mark" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="m6 12.5 4 4 8-9"/></svg></span><p><strong>All done for today</strong><br />${complete.length} ${complete.length === 1 ? "task" : "tasks"} finished. Enjoy the rest of your day.</p></div>`
            : `<div class="empty-state today-empty"><span class="today-empty-mark" aria-hidden="true"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg></span><p><strong>Nothing planned yet</strong><br />Start typing to add a task, or press ${shortcutLabel("Ctrl+N")}.</p></div>`
      }
`;
  // Completed belongs to the task panel and follows it when the layout changes.
  const completedBlock = complete.length
    ? `<details class="completed-items today-completed" ${completedOpen ? "open" : ""}>
              <summary class="section-label" aria-label="${complete.length} completed"><h2>${complete.length} completed</h2><svg class="ui-icon completed-arrow" viewBox="0 0 24 24" aria-hidden="true"><path d="m8 10 4 4 4-4"/></svg></summary>
              ${checklist(complete)}
            </details>`
    : "";
  return `<div class="today-layout">
    <header class="page-head"><div><div class="eyebrow">${eyebrow}</div><h1>Today</h1></div><div class="head-tools">
      ${historyButtonsHTML()}
      <button id="home-update" class="icon-button home-update" hidden aria-label="Update available" title="Update available"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3v12m-5-5 5 5 5-5M4 17v4h16v-4"/></svg><i aria-hidden="true"></i></button>
      <button id="edit-today-layout" class="icon-button" aria-label="${editingTodayLayout ? "Finish editing layout" : "Edit layout"}" title="${editingTodayLayout ? "Finish editing layout" : "Edit layout"}" aria-pressed="${editingTodayLayout}"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="${editingTodayLayout ? "m5 12 4 4L19 6" : "M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z"}"/></svg></button>
    </div></header>
    ${editingTodayLayout ? todayLayoutOptions() : ""}
    <div class="today-board ${editingTodayLayout ? "editing" : ""}">
      ${editingTodayLayout ? `<div id="today-column-resizer" role="separator" tabindex="0" aria-label="Today column widths" aria-orientation="vertical" aria-valuemin="35" aria-valuemax="75" title="Drag to resize columns; arrow keys also adjust"></div>` : ""}
      <section class="today-main today-panel-column" data-panel-drop="main">${todayPanel("tasks", agenda + completedBlock, "main")}</section>
      <aside class="today-side today-panel-column" data-panel-drop="side" aria-label="Plan and progress">
        ${todayPanel("upcoming", upcomingCard(tasks))}
        ${todayPanel("recent", recentProgressCard(tasks, allHabits))}
        ${todayPanel("plan", planCard(done, total, planParts(includeTasks ? relevant.length : 0, habits.length)))}
        ${habitPanels(habits, counters)}
        ${todayPanel("heatmap", overallProgressCard(tasks, allHabits))}
      </aside>
    </div>
    <div class="capture-dock">${addField()}</div>
  </div>`;
}

/** The local days of this week or month, in order. */
function scopeDays() {
  const t = today();
  if (todayScope === "week") {
    const start = OrbitHabits.weekStartKey(t, weekStart);
    return Array.from({ length: 7 }, (_, i) => OrbitHabits.addDays(start, i));
  }
  const d = localDay(t);
  const first = dayKey(new Date(d.getFullYear(), d.getMonth(), 1));
  const length = new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate();
  return Array.from({ length }, (_, i) => OrbitHabits.addDays(first, i));
}
/** Scheduled days so far in the period (not before the habit existed), and how many were checked. */
function habitSummary(h, days) {
  const created = h.createdAt ? plannerDay(h.createdAt) : null;
  let keys = days;
  if (todayScope === "all") {
    keys = [];
    for (let key = created || today(); key <= today() && keys.length < 3660; key = OrbitHabits.addDays(key, 1))
      keys.push(key);
  }
  const due = keys.filter((key) => key <= today() && (!created || key >= created) && OrbitHabits.scheduledOn(h, key));
  return { done: due.filter((key) => checked(h, key)).length, due: due.length };
}
function habitSummaryRow(h, days) {
  const { done, due } = habitSummary(h, days);
  return `<button class="row habit-summary" data-habit-edit="${esc(h.id)}" aria-label="${esc(h.title)}, ${done} of ${due} scheduled days checked">
    <span class="row-title">${esc(h.title)}</span>
    <span class="row-detail">${due ? `${done} of ${due} days` : "Not due yet"}</span>
    <span class="mini-bar fill-${colorName(h.color)}" aria-hidden="true"><i data-fill="${due ? done / due : 0}"></i></span>
  </button>`;
}

/** Week, month and everything: tasks by day (or by when) and how each habit is going. */
function renderAgenda(tasks, allHabits, head = "") {
  const regularHabits = allHabits.filter((h) => !OrbitHabits.isCounter(h));
  const t = today();
  const days = todayScope === "all" ? [] : scopeDays();
  const inRange = todayScope === "all" ? tasks : tasks.filter((task) => days.includes(taskDate(task)));
  const order = (a, b) =>
    !!a.completedAt - !!b.completedAt || (a.hasTime ? a.dueDate : Infinity) - (b.hasTime ? b.dueDate : Infinity);
  let body = "";
  if (todayScope === "all") {
    body = ["Today", "Upcoming", "Someday", "Completed"]
      .map((group) => {
        const items = tasks.filter((task) => OrbitPlanner.dateGroup(planItem(task), t) === group).sort(order);
        if (!items.length) return "";
        return group === "Completed"
          ? `<details class="completed-items"><summary class="section-label"><h2>${items.length} completed</h2><span>Done</span></summary>${checklist(items)}</details>`
          : sectionLabel(group, String(items.length)) + checklist(items);
      })
      .join("");
  } else {
    // Open tasks from earlier days are shown on today, like Today does.
    const earlier = (task) => !task.completedAt && taskDate(task) && taskDate(task) < t && task.listID !== SOMEDAY;
    body = days
      .map((key) => {
        const items = tasks.filter((task) => (earlier(task) ? key === t : taskDate(task) === key)).sort(order);
        if (!items.length) return "";
        const label = localDay(key).toLocaleDateString([], { weekday: "long", month: "short", day: "numeric" });
        const note = key === t ? "Today" : `${items.filter((i) => i.completedAt).length} of ${items.length} done`;
        return sectionLabel(esc(label), note) + checklist(items);
      })
      .join("");
  }
  const title = { week: "This week", month: "This month", all: "Everything" }[todayScope];
  const empty = { week: "Nothing planned this week.", month: "Nothing planned this month.", all: "No tasks yet." }[
    todayScope
  ];
  return `<div class="today-layout agenda">
    ${head}
    <section class="today-main">
      ${body || `<p class="empty">${empty}</p>`}
    </section>
    <aside class="today-side" aria-label="Plan and habits">
      ${planCard(inRange.filter((task) => task.completedAt).length, inRange.length)}
      ${regularHabits.length ? sectionLabel("Habits", todayScope === "all" ? "Since added" : title) + `<div class="check-list">${regularHabits.map((h) => habitSummaryRow(h, days)).join("")}</div>` : ""}
    </aside>
  </div>`;
}

/**
 * Today's habit card lays its habits out in as many columns as fit without cutting any title short:
 * each list measures its widest habit (title, colour dot and count at their real width), fits that many
 * columns of that width into the card, then evens them out (7 habits that fit 3 across become 3 + 2 + 2
 * rows, not 3 + 3 + 1). It runs again whenever the card changes width (window, panel resize, moving the card).
 */
const HABIT_COLUMN_GAP = 18;
// Counts and tick marks change much more often than a list's width or its membership.
const habitColumnLayouts = new Map();
/** The width of an element's text itself (the title stretches to fill its row, so its box won't do). */
function textWidth(element) {
  if (!element) return 0;
  const range = document.createRange();
  range.selectNodeContents(element);
  return range.getBoundingClientRect().width;
}
function layoutHabitColumns(list) {
  const rows = [...list.querySelectorAll(":scope > .habit-row, :scope > .counter-row")];
  const panel = list.closest("[data-today-panel]")?.dataset.todayPanel;
  const width = list.clientWidth;
  if (!width) return;
  const signature = JSON.stringify(
    rows.map((row) => [
      row.dataset.flip,
      row.querySelector(".row-title")?.textContent,
      row.querySelector(".tile-streak")?.textContent,
      sideButtons(row),
    ]),
  );
  const previous = habitColumnLayouts.get(panel);
  const columns =
    previous?.width === width && previous.signature === signature
      ? previous.columns
      : measureHabitColumns(list, rows, width);
  habitColumnLayouts.set(panel, { width, signature, columns });
  list.classList.toggle("columns", columns > 1);
  if (columns > 1) list.style.setProperty("grid-template-columns", `repeat(${columns}, minmax(0, 1fr))`);
  else list.style.removeProperty("grid-template-columns");
}
/** The slip and take-one-off buttons beside a habit's row (32px wide, 6px apart). */
const sideButtons = (row) => row.querySelectorAll(".avoid-slip-action, .habit-minus-action").length;
function measureHabitColumns(list, rows, width) {
  if (rows.length < 2) return 1;
  list.classList.remove("columns");
  list.style.removeProperty("grid-template-columns");
  // A row's natural width: the line's padding and gaps around its title (at full length) and count.
  const need = Math.max(
    ...rows.map((row) => {
      const line = row.querySelector(".habit-log, .counter-add") || row;
      const title = row.querySelector(".row-title");
      const detail = row.querySelector(".row-detail");
      const streak = row.querySelector(".tile-streak");
      const style = getComputedStyle(line);
      const chrome =
        parseFloat(style.paddingLeft) + parseFloat(style.paddingRight) + 10 + 2 * (parseFloat(style.columnGap) || 10);
      return Math.ceil(
        chrome +
          textWidth(title) +
          textWidth(detail) +
          4 +
          (streak ? streak.offsetWidth + 16 : 0) +
          sideButtons(row) * 38,
      );
    }),
  );
  const fit = Math.max(1, Math.floor((width + HABIT_COLUMN_GAP) / (need + HABIT_COLUMN_GAP)));
  // Balanced: the fewest rows that fit, then the fewest columns that still need only that many rows.
  const perColumn = Math.ceil(rows.length / fit);
  return Math.ceil(rows.length / perColumn);
}
let habitColumnsObserver = null;
function bindHabitColumns() {
  habitColumnsObserver?.disconnect();
  const lists = [...document.querySelectorAll(".habits-compact-card .compact-habits")];
  if (!lists.length) return;
  const lastWidths = new Map();
  habitColumnsObserver = new ResizeObserver(() => {
    for (const list of lists) {
      if (lastWidths.get(list) === list.clientWidth) continue;
      lastWidths.set(list, list.clientWidth);
      layoutHabitColumns(list);
    }
  });
  lists.forEach((list) => {
    // Apply the final grid before the row animation measures the replacement card.
    lastWidths.set(list, list.clientWidth);
    layoutHabitColumns(list);
    habitColumnsObserver.observe(list);
  });
}
function bindToday() {
  applyCalendarStyles();
  if ($("#today-sort")) {
    // It sits in a section's header: a click on its menu's edge doesn't fold the section.
    $(".today-sort").onclick = (event) => event.preventDefault();
    bindPickers(
      {
        "today-sort": (value) => {
          todaySort = value;
          localStorage.setItem("todaySort", value);
          render();
        },
      },
      $(".today-sort"),
    );
  }

  document.querySelectorAll(".upcoming-card [data-edit-event]").forEach((button) => {
    button.onclick = () => openEvent(button.dataset.editEvent);
    button.oncontextmenu = openEventMenu;
  });
  const setSplit = (on) => {
    localStorage.setItem("todayHabitsSplit", on ? "on" : "off");
    publishTodayLayout();
    render();
  };
  document.querySelectorAll("[data-split-habits]").forEach((button) => {
    button.onclick = (event) => {
      event.stopPropagation();
      setSplit(button.dataset.splitHabits === "on");
    };
  });
  const splitToggle = $("[data-split-habits-toggle]");
  if (splitToggle) splitToggle.onchange = () => setSplit(splitToggle.checked);
  document.querySelectorAll("[data-panel-visible]").forEach((toggle) => {
    toggle.onchange = () => {
      const visibility = { heatmap: false, ...JSON.parse(localStorage.getItem("todayPanelVisibility") || "{}") };
      visibility[toggle.dataset.panelVisible] = toggle.checked;
      localStorage.setItem("todayPanelVisibility", JSON.stringify(visibility));
      publishTodayLayout();
      render();
    };
  });
  if ($("#edit-today-layout"))
    $("#edit-today-layout").onclick = () => {
      editingTodayLayout = !editingTodayLayout;
      render();
      $("#edit-today-layout")?.focus();
    };
  bindTodayBoard();
  bindHabitColumns();
  document.querySelectorAll(".overall-day[data-o]").forEach((cell) => cell.style.setProperty("--o", cell.dataset.o));
  document.querySelectorAll("[data-upcoming-days]").forEach(
    (button) =>
      (button.onclick = () => {
        localStorage.setItem("upcomingDays", button.dataset.upcomingDays);
        publishTodayLayout();
        render();
      }),
  );
  document.querySelectorAll("[data-overall-range]").forEach(
    (button) =>
      (button.onclick = () => {
        localStorage.setItem("overallProgressRange", button.dataset.overallRange);
        publishTodayLayout();
        render();
      }),
  );
  document.querySelectorAll("[data-open-calendar]").forEach((button) => (button.onclick = () => goTo("calendar")));
  // The whole Recent progress card opens habit history (the heading is its button for the keyboard).
  document.querySelectorAll("[data-open-history-card]").forEach((card) => (card.onclick = () => goTo("history")));
  bindGroupCards();
  if ($(".completed-items"))
    $(".completed-items").ontoggle = (e) => {
      completedOpen = e.target.open;
      localStorage.setItem("todayCompletedExpanded", String(completedOpen));
    };
}

const progressRange = 7;
function recentProgressCard(tasks, habits) {
  const normalized = tasks.map((task) => ({
    day: taskDate(task),
    completedDay: task.completedAt ? plannerDay(task.completedAt) : null,
    isNote: task.isNote,
  }));
  const entries = habits.map((habit) => ({
    ...habit,
    createdDay: habit.createdAt ? plannerDay(habit.createdAt) : null,
  }));
  // In someone's first week the card starts on their first day; the days still ahead show as to come.
  const logs = habitLogs();
  const first = OrbitRecentProgress.firstDay(normalized, entries, logs, today());
  const days = OrbitRecentProgress.days(first, today(), progressRange);
  const starting = days[0] === first && days[progressRange - 1] > today();
  return `<section class="card recent-progress" data-open-history-card title="Open habit history"><div class="recent-progress-head"><h2><button type="button" class="recent-progress-link" data-open-history>Recent progress<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m9 6 6 6-6 6"/></svg></button></h2><span class="secondary">${starting ? "Your first week" : "Past week"}</span></div><div class="progress-days week">${days
    .map((key) => {
      const progress = OrbitRecentProgress.day(
        normalized,
        entries,
        logs,
        key,
        localStorage.getItem("progressIncludesTasks") !== "false",
      );
      const date = localDay(key),
        ahead = key > today(),
        ratio = ahead ? 0 : progress.ratio;
      const label = `${date.toLocaleDateString([], { month: "short", day: "numeric" })}: ${ahead ? "Still to come" : progress.total ? `${Math.round(ratio * 100)}% complete, ${progress.taskCount} tasks and ${progress.habitCount} habits` : "No scheduled items"}`;
      return `<div class="progress-day${ahead ? " ahead" : ""}${key === today() ? " today" : ""}" data-progress-day="${key}" role="img" aria-label="${esc(label)}" title="${esc(label)}"><svg viewBox="0 0 32 32" aria-hidden="true"><circle cx="16" cy="16" r="12" class="progress-track"/>${ratio > 0 ? `<circle cx="16" cy="16" r="12" pathLength="100" stroke-dasharray="${ratio >= 1 ? "none" : `${ratio * 100} 100`}" class="progress-value"/>` : ""}</svg><small>${progressRange === 7 ? date.toLocaleDateString([], { weekday: "narrow" }) : date.getDate()}</small></div>`;
    })
    .join("")}</div></section>`;
}

// Editing Today's layout: changes save as they're made, so Return (or Escape) just finishes editing.
document.addEventListener("keydown", (event) => {
  if (!editingTodayLayout || page !== "today" || !["Enter", "Escape"].includes(event.key) || event.isComposing) return;
  if (event.target.closest?.("input:not([type=checkbox]), textarea, select, [contenteditable=true], dialog[open]"))
    return;
  event.preventDefault();
  event.stopPropagation();
  editingTodayLayout = false;
  render();
  $("#edit-today-layout")?.focus();
});
