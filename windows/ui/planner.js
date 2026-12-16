// What belongs on Today, and the moves between Today, Later and Someday.
// Shared with iOS (ios/Shared/TodayRules.swift); cases in shared/test-cases/today.json.
(function (root) {
  // The built-in Someday list has the same ID on every device, so creating it twice never conflicts.
  const SOMEDAY_LIST_ID = "00000000-0000-4000-8000-000000000001";

  /**
   * `item` is { day, completedDay, someday, deadline }: local calendar days ("YYYY-MM-DD") or null.
   * Today shows items dated today or earlier that are still open, plus anything finished today.
   * Another day shows open items dated that day and items completed that day.
   * Undated and Someday items never appear.
   */
  function onDay(item, day, today = day) {
    // A task due today or overdue is on Today wherever it is planned (even undated or in Someday).
    if (day === today && !item.completedDay && item.deadline && item.deadline <= today) return true;
    if (item.someday || !item.day) return false;
    if (item.completedDay) return item.completedDay === day;
    return day === today ? item.day <= day : item.day === day;
  }
  function isOverdue(item, today) {
    return !item.someday && !item.completedDay && !!item.day && item.day < today;
  }
  function somedayList(now = Date.now()) {
    return { id: SOMEDAY_LIST_ID, name: "Someday", color: "lavender", sortOrder: -1, updatedAt: now };
  }

  const localKey = (d) =>
    d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");

  // Day start: when a new planner day begins, synced as one preferences record. Minutes after
  // midnight, -60 (11 PM the evening before) to 240 (4 AM) in 30-minute steps; 2 AM by default.
  // Mirrors ios/Shared/DayStart.swift; cases in shared/test-cases/day-start.json.
  const PREFERENCES_ID = "00000000-0000-4000-8000-000000000002";
  const DAY_START_DEFAULT = 120;
  const DAY_START_CHOICES = Array.from({ length: 11 }, (_, i) => -60 + i * 30);
  const dayStartMinutes = (value) => (DAY_START_CHOICES.includes(value) ? value : DAY_START_DEFAULT);
  /** `time` moved back by the day start, so its calendar day is the planner day. */
  const plannerDate = (time, dayStart) => new Date(new Date(time).getTime() - dayStartMinutes(dayStart) * 60000);
  const plannerDayKey = (time, dayStart) => localKey(plannerDate(time, dayStart));
  function dayStartLabel(value) {
    const minutes = dayStartMinutes(value);
    if (minutes === 0) return "Midnight";
    const clock = (minutes + 1440) % 1440,
      hour = Math.floor(clock / 60);
    const text = `${hour % 12 || 12}:${String(clock % 60).padStart(2, "0")} ${hour < 12 ? "AM" : "PM"}`;
    return minutes < 0 ? text + " (the evening before)" : text;
  }
  /** Moves a task to `day`, keeping its time of day and reminder offsets. Someday items leave Someday. */
  function moveToDay(task, day, now = Date.now()) {
    let dueDate = null,
      reminders = task.reminders || [];
    if (task.hasTime && task.dueDate) {
      const old = new Date(task.dueDate),
        next = new Date(day + "T00:00:00");
      next.setHours(old.getHours(), old.getMinutes(), 0, 0);
      dueDate = next.getTime();
      reminders = reminders.map((r) => r + (dueDate - task.dueDate));
    }
    const listID = task.listID === SOMEDAY_LIST_ID ? null : task.listID;
    return { ...task, listID, localDate: day, dueDate, hasTime: !!dueDate, reminders, updatedAt: now };
  }
  /** Files a task in a category (or Someday) with no date or reminders, so it leaves Today. */
  function moveToList(task, listID, now = Date.now()) {
    return { ...task, listID, localDate: null, dueDate: null, hasTime: false, reminders: [], updatedAt: now };
  }
  /** Someday: no date, no reminders, never on Today. */
  function moveToSomeday(task, now = Date.now()) {
    return moveToList(task, SOMEDAY_LIST_ID, now);
  }
  /** "from Tue" within the last week, otherwise "from Oct 12". */
  function overdueLabel(day, today, locale) {
    const date = new Date(day + "T12:00:00"),
      now = new Date(today + "T12:00:00");
    const recent = (now - date) / 86400000 < 7;
    const text = date.toLocaleDateString(locale, recent ? { weekday: "short" } : { month: "short", day: "numeric" });
    return "from " + text;
  }

  function dateGroup(item, today) {
    if (item.completedDay) return "Completed";
    if (item.someday) return "Someday";
    if (!item.day) return "Someday";
    // Past-dated open tasks stay on Today; there is no separate Overdue group.
    return item.day <= today ? "Today" : "Upcoming";
  }
  /**
   * The Tasks page groups, as on iPhone: Someday (the list, plus undated tasks with no category), then
   * dated tasks with no category by Today (including earlier days) / Upcoming, then each category in order, then
   * Completed. Entries are { day, completedDay, listID }; a list that is not a category (a note
   * section, or deleted) counts as no category, so nothing disappears.
   */
  function taskGroups(entries, categories, today) {
    const known = new Set(categories.map((c) => c.id));
    const uncategorized = (e) => !e.listID || (e.listID !== SOMEDAY_LIST_ID && !known.has(e.listID));
    const open = entries.filter((e) => !e.completedDay);
    const someday = (e) => e.listID === SOMEDAY_LIST_ID || (uncategorized(e) && !e.day);
    // Someday tasks whose @rule is on today (`showing`) are listed apart, above Someday.
    return [
      { id: "showing", name: "Showing today", items: open.filter((e) => someday(e) && e.showing) },
      { id: "someday", name: "Someday", items: open.filter((e) => someday(e) && !e.showing) },
      ...["Today", "Upcoming"].map((name) => ({
        id: name.toLowerCase(),
        name,
        items: open.filter((e) => !someday(e) && uncategorized(e) && dateGroup({ day: e.day }, today) === name),
      })),
      ...categories.map((c) => ({ id: c.id, name: c.name, items: open.filter((e) => e.listID === c.id) })),
      { id: "completed", name: "Completed", items: entries.filter((e) => e.completedDay) },
    ].filter((group) => group.items.length);
  }
  /** The Tasks page's sort choices, in menu order. */
  const TASK_SORTS = [
    ["date", "By date"],
    ["added", "Recently added"],
    ["rule", "By @rule"],
    ["title", "By title"],
    ["manual", "As arranged"],
  ];
  /** When a task was added: `createdAt`, else a desktop task's first sortOrder (a timestamp), else unknown (0). */
  const addedAt = (task) => task.createdAt || (task.sortOrder > 1e12 ? task.sortOrder : 0);
  /** A task's place in time for "By date": timed tasks at their time, all-day ones at the start of their day. */
  const dateValue = (task, day) =>
    task.hasTime && task.dueDate
      ? new Date(task.dueDate).getTime()
      : day
        ? new Date(day + "T00:00:00").getTime()
        : Infinity;
  /**
   * Orders tasks for the Tasks page (open before finished). `day(task)` is the task's planned day key.
   * date: soonest first, undated last; added: newest first; title: A–Z; manual and rule: as arranged.
   */
  function sortTasks(tasks, sort, day) {
    const by = {
      date: (a, b) => dateValue(a, day(a)) - dateValue(b, day(b)),
      added: (a, b) => addedAt(b) - addedAt(a),
      title: (a, b) => (a.title || "").localeCompare(b.title || ""),
    }[sort];
    const arranged = (a, b) => (a.sortOrder || 0) - (b.sortOrder || 0);
    return [...tasks].sort((a, b) => !!a.completedAt - !!b.completedAt || (by ? by(a, b) : 0) || arranged(a, b));
  }
  /**
   * Open tasks grouped by their first @tag: tags with a rule first (in rule order), then other tags A–Z,
   * then "No @tag", then Completed. `tags(title)` gives a title's tags in order. Each group keeps the
   * order of `tasks`.
   */
  function ruleGroups(tasks, rules, tags) {
    const ruled = [...new Set(rules.map((rule) => rule.tag))];
    const first = (task) => tags(task.title || "")[0] ?? null;
    const open = tasks.filter((task) => !task.completedAt);
    const found = [...new Set(open.map(first).filter(Boolean))];
    const order = [
      ...ruled.filter((tag) => found.includes(tag)),
      ...found.filter((tag) => !ruled.includes(tag)).sort(),
    ];
    return [
      ...order.map((tag) => ({
        id: "tag:" + tag,
        name: "@" + tag,
        ruled: ruled.includes(tag),
        items: open.filter((task) => first(task) === tag),
      })),
      { id: "untagged", name: "No @tag", ruled: false, items: open.filter((task) => !first(task)) },
      { id: "completed", name: "Completed", ruled: false, items: tasks.filter((task) => task.completedAt) },
    ].filter((group) => group.items.length);
  }
  /** Today's sort choices, in menu order. Mirrors PlannerLogic.todaySorts on iPhone. */
  const TODAY_SORTS = [
    ["time", "By time"],
    ["category", "By category"],
    ["rule", "By @rule"],
    ["added", "Recently added"],
    ["title", "A–Z"],
  ];
  const timeOf = (task) => (task.hasTime && task.dueDate ? new Date(task.dueDate).getTime() : Infinity);
  /** Today's usual order: timed tasks at their time, then the rest as arranged. */
  const byTime = (a, b) => timeOf(a) - timeOf(b) || (a.sortOrder || 0) - (b.sortOrder || 0);
  /**
   * Today's open tasks for a sort, as [{ name, items }]; `name` is null for one plain list.
   * category: each category in `categories` order, then "No category"; rule: under each task's first
   * @tag (ruled tags first), then "No @tag"; both keep time order inside a group. added: newest
   * first; title: A–Z. Mirrors PlannerLogic.todayGroups on iPhone.
   */
  function todayGroups(open, sort, { categories = [], rules = [], tags = () => [] } = {}) {
    const timed = [...open].sort(byTime);
    if (sort === "added")
      return [{ name: null, items: [...open].sort((a, b) => addedAt(b) - addedAt(a) || byTime(a, b)) }];
    if (sort === "title")
      return [
        { name: null, items: [...open].sort((a, b) => (a.title || "").localeCompare(b.title || "") || byTime(a, b)) },
      ];
    if (sort === "rule") return ruleGroups(timed, rules, tags).map(({ name, items }) => ({ name, items }));
    if (sort === "category") {
      const known = new Set(categories.map((c) => c.id));
      return [
        ...categories.map((c) => ({ name: c.name, items: timed.filter((t) => t.listID === c.id) })),
        { name: "No category", items: timed.filter((t) => !known.has(t.listID)) },
      ].filter((group) => group.items.length);
    }
    return [{ name: null, items: timed }];
  }
  // Category suggestions. Mirrors ios/Shared/CategorySuggestion.swift; cases in
  // shared/test-cases/category-suggestions.json.
  const STOP_WORDS = new Set(
    "the and for with from into about this that your our get make some more then than have need new week".split(" "),
  );
  function categoryWords(title) {
    const words = String(title ?? "")
      .toLowerCase()
      .match(/[\p{L}\p{N}]+/gu);
    return new Set(
      (words || [])
        .filter((w) => w.length >= 3 && !STOP_WORDS.has(w))
        .map((w) => (w.length > 3 && w.endsWith("s") ? w.slice(0, -1) : w)),
    );
  }
  /**
   * The category of earlier tasks with similar titles. Each category scores the words its tasks share with
   * `title`; tasks with no category (category null) score too, and only compete. The top category files the
   * task only with a score of 2 or more (two similar tasks, or two shared words) and a clear lead over every
   * other, uncategorised tasks included, so one shared word ("garbage") never files a task on its own.
   * `history` is [{ title, category }].
   */
  function suggestCategory(title, history) {
    const wanted = categoryWords(title);
    if (!wanted.size) return null;
    const scores = new Map();
    for (const item of history) {
      const shared = [...categoryWords(item.title)].filter((w) => wanted.has(w)).length;
      if (shared) scores.set(item.category ?? null, (scores.get(item.category ?? null) || 0) + shared);
    }
    const ranked = [...scores].sort((a, b) => b[1] - a[1]);
    if (!ranked.length || ranked[0][0] === null || ranked[0][1] < 2) return null;
    return ranked.length === 1 || ranked[0][1] > ranked[1][1] ? ranked[0][0] : null;
  }
  /**
   * Learned start & finish: whether earlier tasks with similar titles were tracked. One similar task that
   * was tracked suggests it ("suggest"); two or more turn it on for the new task ("auto"). Similar tasks
   * where it was turned off count against. Rules (words the user listed) always turn it on.
   * `history` is [{ title, tracking: true | false }]. Mirrors TaskProgress.learned on iPhone; cases in
   * shared/test-cases/progress-learning.json.
   */
  function similarTitles(a, b) {
    const one = categoryWords(a),
      two = categoryWords(b);
    if (!one.size || !two.size) return false;
    const shared = [...one].filter((w) => two.has(w)).length;
    return shared === one.size || shared === two.size || shared * 2 > Math.max(one.size, two.size);
  }
  function learnedProgress(title, history, ruleWords = []) {
    const words = categoryWords(title);
    if (ruleWords.some((rule) => [...categoryWords(rule)].some((w) => words.has(w)))) return "auto";
    let tracked = 0,
      declined = 0;
    for (const item of history) if (similarTitles(title, item.title)) item.tracking ? tracked++ : declined++;
    if (tracked <= declined) return null;
    return tracked >= 2 ? "auto" : "suggest";
  }
  function suggestsProgress(title) {
    const text =
      " " +
      title
        .toLowerCase()
        .split(/[^\p{L}\p{N}]+/u)
        .filter(Boolean)
        .join(" ") +
      " ";
    if (
      ["buy", "shop", "fold", "put away", "unload", "empty", "clean", "repair"].some((verb) =>
        text.startsWith(" " + verb + " "),
      )
    )
      return false;
    return [
      "laundry",
      "dishwasher",
      "washing machine",
      "wash clothes",
      "dry clothes",
      "bake",
      "baking",
      "roast",
      "roasting",
      "slow cook",
      "meal prep",
      "defrost",
      "marinate",
      "marinating",
      "charge car",
      "charge battery",
    ].some((phrase) => text.includes(" " + phrase + " "));
  }
  function setProgress(task, enabled, start = false, now = Date.now()) {
    return { ...task, progressTracking: enabled, startedAt: enabled && start ? now : null, updatedAt: now };
  }
  /**
   * A task's optional due date (`deadline`, "YYYY-MM-DD"), apart from the day it is planned for:
   * { text: "Due Fri", state } where state is "overdue", "today", "soon" (within 6 days) or "later".
   * Cases in shared/test-cases/deadlines.json; mirrors ios/Shared/TodayRules.swift.
   */
  const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  function deadlineLabel(deadline, today) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(deadline || "")) return null;
    const utc = (key) => {
      const [y, m, d] = key.split("-").map(Number);
      return Date.UTC(y, m - 1, d);
    };
    const [year, month, day] = deadline.split("-").map(Number);
    const days = Math.round((utc(deadline) - utc(today)) / 86400000);
    const date = `${MONTHS[month - 1]} ${day}${String(year) === today.slice(0, 4) ? "" : `, ${year}`}`;
    if (days < 0) return { text: `Overdue since ${date}`, state: "overdue" };
    if (days === 0) return { text: "Due today", state: "today" };
    if (days === 1) return { text: "Due tomorrow", state: "soon" };
    if (days < 7) return { text: `Due ${WEEKDAYS[new Date(utc(deadline)).getUTCDay()]}`, state: "soon" };
    return { text: `Due ${date}`, state: "later" };
  }
  const api = {
    deadlineLabel,
    suggestsProgress,
    learnedProgress,
    setProgress,
    dateGroup,
    taskGroups,
    TASK_SORTS,
    sortTasks,
    TODAY_SORTS,
    todayGroups,
    ruleGroups,
    suggestCategory,
    SOMEDAY_LIST_ID,
    onDay,
    isOverdue,
    somedayList,
    moveToDay,
    moveToList,
    moveToSomeday,
    overdueLabel,
    localKey,
    PREFERENCES_ID,
    DAY_START_DEFAULT,
    DAY_START_CHOICES,
    dayStartMinutes,
    plannerDate,
    plannerDayKey,
    dayStartLabel,
  };
  if (typeof module === "object") module.exports = api;
  else root.OrbitPlanner = api;
})(typeof window === "object" ? window : globalThis);
