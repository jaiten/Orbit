function renderHabits(habits) {
  // Counters (no target; every click adds one) have their own list under the habits.
  const counters = habits.filter(OrbitHabits.isCounter);
  const regular = habits.filter((h) => !OrbitHabits.isCounter(h));
  const head = `<header class="page-head"><div><h1>Habits</h1></div><div class="head-tools"><button id="add-habit-menu" class="icon-button" aria-label="Add habit" aria-haspopup="menu" title="Add habit">${plus}</button><button id="habit-history" class="quiet-control" title="Habit history"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>History</button></div></header>`;
  if (!habits.length)
    return `<div class="narrow habits-page">${head}<div class="empty-state"><svg class="doc-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m17 2 4 4-4 4M3 11v-1a4 4 0 0 1 4-4h14M7 22l-4-4 4-4M21 13v1a4 4 0 0 1-4 4H3"/></svg><p><strong>No habits yet</strong><br />Add one, or type “read every day” anywhere.</p></div><div class="capture-dock">${addField("Add a habit")}</div></div>`;
  // One board of tinted tiles: habits in the order Daily, Weekly, Monthly, Avoiding, then counters.
  const ordered = habitPeriods(regular).flatMap((group) => group.items);
  return `<div class="narrow wide habits-page">${head}
    <div class="habit-board">${ordered.map((h) => habitTile(h)).join("")}${counters.map((h) => counterTile(h)).join("")}</div>
    <div class="capture-dock">${addField("Add a habit")}</div>
  </div>`;
}

/** A progress ring in the habit's colour; `value` from 0 to 1. */
function tileRing(value, size = 46, stroke = 4) {
  const r = (size - stroke) / 2,
    length = 2 * Math.PI * r,
    filled = Math.max(0, Math.min(1, value)) * length;
  return `<svg class="tile-ring" viewBox="0 0 ${size} ${size}" width="${size}" height="${size}" aria-hidden="true"><circle class="track" cx="${size / 2}" cy="${size / 2}" r="${r}" stroke-width="${stroke}"/>${filled > 0.5 ? `<circle class="fill" cx="${size / 2}" cy="${size / 2}" r="${r}" stroke-width="${stroke}" stroke-dasharray="${filled.toFixed(2)} ${length.toFixed(2)}" transform="rotate(-90 ${size / 2} ${size / 2})"/>` : ""}</svg>`;
}
/** Seven small bars for the last seven days, taller and stronger on fuller days. */
function tileWeek(levels, label) {
  return `<div class="tile-week" role="img" aria-label="${esc(label)}">${levels
    .map((v) => `<i data-v="${Math.max(0, Math.min(1, v)).toFixed(2)}"></i>`)
    .join("")}</div>`;
}
/**
 * A habit on the Habits board: a tinted tile with a ring (today's or this period's progress), the title, the
 * detail and the last seven days. A click logs a check-in; right-click, the pencil or E edits it.
 */
function habitTile(h) {
  const date = today();
  const id = esc(h.id),
    title = esc(h.title);
  const days = Array.from({ length: 7 }, (_, i) => OrbitHabits.addDays(date, i - 6));
  const target = OrbitHabits.dailyTarget(h);
  const levels = days.map((key) => Math.min(1, dailyCount(h, key) / target));
  const weekLabel = `${OrbitHabits.checkedDays(h, habitLogs(), date, 7)} of the last 7 days`;
  if (OrbitHabits.slipped(h, habitLogs(), date)) {
    const label = `${title}: slipped today. Take back the slip`;
    return `<div class="row habit-row habit-tile avoid-row habit-${colorName(h.color)} check-tile slipped" data-flip="habit-${id}" data-row-menu="habit:${id}">
    <div class="row-line"><button class="row-tick" data-avoid="${id}" aria-label="${label}">${avoidMark()}</button>
      <div class="row-main"><button class="row-body" data-avoid="${id}" aria-label="${label}"><span class="row-title">${title}</span><span class="row-detail">Slipped today</span></button>${rowActions(id, title, true)}</div></div>
    ${tileWeek(levels, weekLabel)}</div>`;
  }
  const done = checked(h, date);
  const met = finished(h, date);
  const value = OrbitHabits.period(h) ? progress(h, date) / (h.target || 1) : Math.min(1, dailyCount(h, date) / target);
  return `<div class="row habit-row habit-tile habit-${colorName(h.color)} check-tile ${met ? "complete" : ""}" data-flip="habit-${id}" data-row-menu="habit:${id}">
    <div class="row-line">
      <button class="row-tick" role="checkbox" aria-label="${done ? "Undo" : "Log"} ${title}" aria-checked="${done}" data-habit-toggle="${id}" data-habit-day="${date}" data-habit-menu="${id}">${tileRing(met ? 1 : value)}${tick(done, poppedID === h.id)}</button>
      <div class="row-main"><button class="row-body" aria-label="${done ? "Undo" : "Log"} ${title}" data-habit-toggle="${id}" data-habit-day="${date}"><span class="row-title">${title}</span><span class="row-detail ${met ? "met" : ""}">${habitDetail(h, date)}</span></button>
      ${avoidSlipButton(h)}${habitMinusButton(h, date)}${rowActions(id, title, true)}</div>
    </div>
    ${tileWeek(levels, weekLabel)}${tileStreak(h, date)}
  </div>`;
}
/** The run so far. It still counts until the day (or week, month) is over: before its check-in it runs to the one before. */
function currentRun(h, date) {
  const unit = OrbitHabits.period(h);
  const before =
    unit === "month"
      ? OrbitHabits.addDays(date.slice(0, 8) + "01", -1)
      : OrbitHabits.addDays(date, unit === "week" ? -7 : -1);
  return Math.max(
    OrbitHabits.streak(h, habitLogs(), date, weekStart),
    OrbitHabits.streak(h, habitLogs(), before, weekStart),
  );
}
/** How full the last 12 weeks were: days kept, or for a weekly or monthly habit how far each week (or month) got. */
function recentRate(h, t) {
  const period = OrbitHabits.period(h);
  const target = period ? Math.max(1, h.target || 1) : OrbitHabits.dailyTarget(h);
  let days = gridDays().filter((key) => key <= t);
  if (period) {
    const start = (key) => (period === "week" ? OrbitHabits.weekStartKey(key, weekStart) : key.slice(0, 8) + "01");
    days = [...new Set(days.map(start))];
  }
  const amount = (key) => (period ? OrbitHabits.periodProgress(h, habitLogs(), key, weekStart) : dailyCount(h, key));
  return days.length
    ? Math.round((days.reduce((sum, key) => sum + Math.min(1, amount(key) / target), 0) / days.length) * 100)
    : 0;
}
/**
 * The streak in the tile's corner: a flame and how many days (or weeks, months) in a row, from 2 up. It still
 * counts until today is over, so before today's check-in it shows the run through yesterday.
 */
function tileStreak(h, date) {
  const run = currentRun(h, date);
  if (run < 2) return "";
  const unit = OrbitHabits.period(h) || "day";
  const label = `${run} ${unit}s in a row`;
  return `<span class="tile-streak" title="${label}" aria-label="${label}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3c1 3.5 5 5.5 5 10a5 5 0 0 1-10 0c0-2.2 1.2-3.7 2.3-4.7.2 1.6 1 2.7 2.2 3.2C11 9 11.5 5.8 12 3z"/></svg>${run}</span>`;
}
/** A counter on the Habits board: the big number for today and a round add button in its colour. */
function counterTile(h) {
  const date = today();
  const id = esc(h.id),
    title = esc(h.title);
  const count = dailyCount(h, date);
  const week = OrbitHabits.countOver(h, habitLogs(), date, 7);
  const goal = OrbitHabits.goalState(h, count);
  const goalText = goal ? ` of ${h.goal}${h.goalKind === "atMost" ? " max" : ""}` : "";
  const goalLabel = goal ? `, goal ${h.goalKind === "atMost" ? "at most" : "at least"} ${h.goal}` : "";
  return `<div class="row counter-row counter-tile habit-${colorName(h.color)} check-tile ${goal ? "goal-" + goal : ""}" data-flip="habit-${id}" data-row-menu="habit:${id}">
    <div class="row-line">
      <button class="counter-add" aria-label="Add one to ${title}: ${count} today${goalLabel}" title="Add one" data-counter="${id}" data-habit-menu="${id}"><span class="row-title">${title}</span><span class="row-detail counter-count"><b class="${poppedID === h.id ? "pop" : ""}">${count}</b><span>${goalText} today, ${week} in 7 days</span></span><span class="counter-plus ${poppedID === h.id ? "pop" : ""}" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M12 6.5v11M6.5 12h11"/></svg></span></button>
      ${rowActions(id, title, true)}
    </div>
  </div>`;
}

/** Habits grouped by how often they repeat: Daily (incl. weekdays and weekends), Weekly, Monthly. Empty groups go. */
function habitPeriods(habits) {
  return [
    {
      name: "Daily",
      note: "Each day",
      items: habits.filter((h) => !OrbitHabits.period(h) && !OrbitHabits.isAvoid(h)),
    },
    { name: "Weekly", note: "Times this week", items: habits.filter((h) => OrbitHabits.period(h) === "week") },
    { name: "Monthly", note: "Times this month", items: habits.filter((h) => OrbitHabits.period(h) === "month") },
    { name: "Avoiding", note: "Kept unless you mark a slip", items: habits.filter((h) => OrbitHabits.isAvoid(h)) },
  ].filter((group) => group.items.length);
}
/** "5 of the last 7 days" as seven rounded segments with weekday letters. Unscheduled days are outlined. */
function weekSegments(h, end = today()) {
  const target = OrbitHabits.dailyTarget(h);
  const cells = Array.from({ length: 7 }, (_, i) => {
    const key = OrbitHabits.addDays(end, i - 6);
    const done = checked(h, key);
    const scheduled = OrbitHabits.scheduledOn(h, key);
    const name = localDay(key).toLocaleDateString([], { weekday: "narrow" });
    const available = !h.createdAt || plannerDay(h.createdAt) <= key;
    const count = dailyCount(h, key);
    const showCount = target > 1 && available && (scheduled || count > 0);
    const status = showCount
      ? `${count} of ${target} check-ins`
      : done
        ? "checked"
        : !available
          ? "before this habit was added"
          : scheduled
            ? "not checked"
            : "not scheduled";
    const label =
      localDay(key).toLocaleDateString([], { weekday: "long", year: "numeric", month: "long", day: "numeric" }) +
      ": " +
      status;
    const classes = `segment ${done ? "done" : ""} ${scheduled && available ? "" : "off"} ${showCount ? "with-count" : ""} ${showCount && count > 0 && !done ? "partial" : ""}`;
    const content = `<i aria-hidden="true">${showCount ? count : ""}</i><span aria-hidden="true">${name}</span>`;
    if (!available || key > today() || key < OrbitHabits.addDays(today(), -6))
      return `<span class="${classes}" role="img" aria-label="${esc(label)}" title="${esc(label)}">${content}</span>`;
    return `<button class="${classes}" data-history-toggle="${esc(h.id)}" data-day="${key}" data-done="${done}" aria-label="${esc(label)}. ${done ? "Remove one check-in" : "Add a check-in"}" title="${esc(label)}">${content}</button>`;
  }).join("");
  return `<div class="week-segments fill-${colorName(h.color)}" role="group" aria-label="Last 7 days">${cells}</div>`;
}
/** The last 7 days and the last 12 weeks for one habit, in its colour, each with a small label. */
function habitHistoryCharts(h) {
  const days = gridDays();
  const end = today();
  const target = OrbitHabits.dailyTarget(h);
  const start = h.createdAt ? plannerDay(h.createdAt) : "";
  const counts = days.map((key) => dailyCount(h, key));
  const levels = days.map((key, i) => (key > end ? -1 : Math.min(1, counts[i] / target)));
  const labels =
    target > 1
      ? days.map((key, i) =>
          key >= start && (counts[i] > 0 || OrbitHabits.scheduledOn(h, key))
            ? `${localDay(key).toLocaleDateString([], { month: "long", day: "numeric" })}: ${counts[i]} of ${target} check-ins`
            : "",
        )
      : [];
  return `<div class="history-charts"><div class="history-chart"><span class="history-label">Last 7 days</span>${weekSegments(h, end)}</div><div class="history-chart"><span class="history-label">Last 12 weeks</span>${boxGrid(levels, colorName(h.color), h.title, 12, labels)}</div></div>`;
}
/** A counter's history: today, the last 7 days and its daily average, then each of the last 7 days and 12 weeks. */
function counterHistory(h, t) {
  const logs = habitLogs();
  const week = Array.from({ length: 7 }, (_, i) => OrbitHabits.addDays(t, i - 6));
  const counts = week.map((key) => dailyCount(h, key));
  const total = counts.reduce((sum, n) => sum + n, 0);
  const most = Math.max(1, ...counts);
  const stat = (value, label) => `<div class="history-stat"><b>${value}</b><span>${label}</span></div>`;
  const stats = `<div class="history-stats">${stat(counts[6], "today")}${stat(total, "last 7 days")}${stat(total ? (total / 7).toFixed(1) : 0, "a day")}</div>`;
  const bars = week
    .map((key, i) => {
      const name = localDay(key).toLocaleDateString([], { weekday: "narrow" });
      const label = `${localDay(key).toLocaleDateString([], { weekday: "long", month: "long", day: "numeric" })}: ${counts[i]}`;
      return `<span class="count-day" role="img" aria-label="${esc(label)}" title="${esc(label)}"><b>${counts[i]}</b><i data-bar="${(counts[i] / most).toFixed(2)}" aria-hidden="true"></i><span aria-hidden="true">${name}</span></span>`;
    })
    .join("");
  const days = gridDays();
  const peak = Math.max(1, ...days.map((key) => (key > t ? 0 : OrbitHabits.dayCount(h, logs, key))));
  const levels = days.map((key) => (key > t ? -1 : OrbitHabits.dayCount(h, logs, key) / peak));
  const charts = `<div class="history-charts"><div class="history-chart"><span class="history-label">Last 7 days</span><div class="count-days fill-${colorName(h.color)}" role="group" aria-label="Last 7 days">${bars}</div></div><div class="history-chart"><span class="history-label">Last 12 weeks</span>${boxGrid(levels, colorName(h.color), h.title)}</div></div>`;
  return { stats, charts };
}
/** Streak, the last 7 days and the 12-week rate, as three quiet figures. */
function habitStats(h, t) {
  const unit = OrbitHabits.period(h) || "day";
  const run = currentRun(h, t);
  const rate = recentRate(h, t);
  const stat = (value, label) => `<div class="history-stat"><b>${value}</b><span>${label}</span></div>`;
  return `<div class="history-stats">${stat(run, run === 1 ? `${unit} streak` : `${unit}s in a row`)}${stat(`${OrbitHabits.checkedDays(h, habitLogs(), t, 7)}/7`, "last 7 days")}${stat(`${rate}%`, "12 weeks")}</div>`;
}

/** Every habit's history on one page, so there is nothing to open one by one. */
function renderHistoryIndex(habits) {
  const t = today();
  return `<div class="narrow wide">
    <header class="page-head"><button class="icon-button" data-history-back="habits" aria-label="Back to Habits"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m15 6-6 6 6 6"/></svg></button><div><div class="eyebrow">Habits</div><h1>History</h1><p class="subtitle">Select any of the last seven days to correct a check-in.</p></div></header>
    <div class="history-list">${habits
      .map((h) => {
        if (!OrbitHabits.isCounter(h)) return null;
        const { stats, charts } = counterHistory(h, t);
        return `<section class="card habit-history" data-flip="history-${esc(h.id)}">
      <div class="history-top"><div><button class="history-head" data-history="${esc(h.id)}" aria-label="${esc(h.title)}, counter"><span class="dot ${colorName(h.color)}" aria-hidden="true"></span><strong>${esc(h.title)}</strong><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m9 6 6 6-6 6"/></svg></button>
      <p class="history-schedule">Counter</p></div>${stats}</div>
      ${charts}
    </section>`;
      })
      .map(
        (card, index) =>
          card ??
          ((h) => `<section class="card habit-history" data-flip="history-${esc(h.id)}">
      <div class="history-top"><div><button class="history-head" data-history="${esc(h.id)}" aria-label="${esc(h.title)} ${OrbitHabits.checkedDays(h, habitLogs(), t, 7)} of the last 7 days"><span class="dot ${colorName(h.color)}" aria-hidden="true"></span><strong>${esc(h.title)}</strong><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m9 6 6 6-6 6"/></svg></button>
      <p class="history-schedule">${OrbitHabits.label(h)}, ${habitDetail(h, t)}</p></div>${habitStats(h, t)}</div>
      ${habitHistoryCharts(h)}
    </section>`)(habits[index]),
      )
      .join("")}</div>
  </div>`;
}

function renderHabitHistory(habits) {
  const h = habits.find((h) => h.id === historyHabitID);
  if (!h) return "<h1>Habit deleted</h1>";
  const t = today();
  const counter = OrbitHabits.isCounter(h);
  const lastSeven = OrbitHabits.checkedDays(h, habitLogs(), t, 7);
  const unit = counter ? "time" : "check-in";
  const recent = habitLogs()
    .filter((l) => l.habitID === h.id && l.count > 0)
    .sort((a, b) => b.dayKey.localeCompare(a.dayKey))
    .slice(0, 90)
    .map((l) => `<li>${esc(l.dayKey)} <span>${l.count} ${unit}${l.count === 1 ? "" : "s"}</span></li>`)
    .join("");
  if (counter) {
    const { stats, charts } = counterHistory(h, t);
    return `<div class="narrow wide">
    <header class="page-head"><button class="icon-button" data-history-back="history" aria-label="Back to History"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m15 6-6 6 6 6"/></svg></button><div><div class="eyebrow">History</div><h1>${esc(h.title)}</h1><p class="subtitle">Counter, ${dailyCount(h, t)} today</p></div></header>
    <section class="card habit-history"><div class="history-top"><div class="history-head static"><span class="dot ${colorName(h.color)}" aria-hidden="true"></span><strong>How often</strong></div>${stats}</div>${charts}</section>
    ${sectionLabel("Recent days")}
    ${recent ? `<ul class="check-ins card">${recent}</ul>` : '<p class="empty">Nothing counted yet.</p>'}
  </div>`;
  }
  return `<div class="narrow wide">
    <header class="page-head"><button class="icon-button" data-history-back="history" aria-label="Back to History"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m15 6-6 6 6 6"/></svg></button><div><div class="eyebrow">History</div><h1>${esc(h.title)}</h1><p class="subtitle">${OrbitHabits.label(h)}, ${habitDetail(h, t)}. Select any of the last seven days to add or remove a check-in.</p></div></header>
    <section class="card habit-history">
      <div class="history-head static"><span class="dot ${colorName(h.color)}" aria-hidden="true"></span><strong>${lastSeven} of the last 7 days</strong></div>
      ${habitHistoryCharts(h)}
    </section>
    ${sectionLabel("Recent days")}
    ${recent ? `<ul class="check-ins card">${recent}</ul>` : '<p class="empty">No check-ins yet.</p>'}
  </div>`;
}

function bindHabits() {
  document.querySelectorAll("[data-history-back]").forEach(
    (button) =>
      (button.onclick = () => {
        page = button.dataset.historyBack;
        render();
      }),
  );
  if ($("#add-habit-menu"))
    $("#add-habit-menu").onclick = (event) => {
      event.stopPropagation();
      const box = event.currentTarget.getBoundingClientRect();
      showMenu(
        [
          ["New habit", () => openHabit(null)],
          ["New counter", () => openHabit(null, { frequencyRule: OrbitHabits.COUNTER })],
          ["New avoid habit", () => openHabit(null, { frequencyRule: OrbitHabits.AVOID })],
        ],
        box.right - 180,
        box.bottom + 6,
      );
    };
  document
    .querySelectorAll(".count-day i[data-bar]")
    .forEach((bar) => (bar.style.height = `${Math.round(4 + Number(bar.dataset.bar) * 30)}px`));
  if ($("#habit-history"))
    $("#habit-history").onclick = () => {
      page = "history";
      render();
    };
  document.querySelectorAll("[data-history]").forEach(
    (b) =>
      (b.onclick = () => {
        historyHabitID = b.dataset.history;
        page = "habit-history";
        render();
      }),
  );
  document
    .querySelectorAll("[data-history-toggle]")
    .forEach(
      (button) =>
        (button.onclick = () =>
          action(() => log(button.dataset.historyToggle, button.dataset.done === "true", button.dataset.day))),
    );
}
