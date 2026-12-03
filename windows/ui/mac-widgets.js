// Share the same Today and habit calculations as the planner. The sandboxed extension only sees
// this projection and a queue of actions. Neither the renderer nor the widget opens the database.
let macWidgetEnabled = isMac && !!api.macWidgets,
  macWidgetBusy = false,
  macWidgetProjection = null,
  macWidgetSent = null,
  macWidgetAcknowledged = [];

function refreshMacWidgets() {
  if (!macWidgetEnabled || !state.generation || state.onboarded === false) return;
  const day = today();
  const hasID = (item) => /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(item.id);
  const tasks = rows("tasks")
    .filter((task) => !task.isNote && hasID(task))
    .sort((a, b) => (a.sortOrder || 0) - (b.sortOrder || 0));
  const allHabits = rows("habits")
    .filter((habit) => !OrbitHabits.isCounter(habit) && hasID(habit))
    .sort((a, b) => (a.createdAt || 0) - (b.createdAt || 0));
  const { open, complete, habits } = todayWidgetPlan(tasks, allHabits);
  const loggable = habits.filter((habit) => !OrbitHabits.isAvoid(habit) && !checked(habit));
  const habitsDone = habits.filter((habit) => checked(habit)).length;
  const includeTasks = localStorage.getItem("progressIncludesTasks") !== "false";
  const days = Array.from({ length: 42 }, (_, index) => OrbitHabits.addDays(day, index - 41));
  const logs = habitLogs();
  const normalized = tasks.map((task) => ({
    day: taskDate(task),
    completedDay: task.completedAt ? plannerDay(task.completedAt) : null,
    isNote: false,
  }));
  const entries = allHabits.map((habit) => ({
    ...habit,
    createdDay: habit.createdAt ? plannerDay(habit.createdAt) : null,
  }));
  const tomorrow = OrbitHabits.addDays(day, 1);
  const midnight = new Date(`${tomorrow}T00:00:00`);
  macWidgetProjection = JSON.stringify({
    generation: state.generation,
    day,
    nextDay: +midnight + dayStart() * 60_000,
    accent: localStorage.getItem("accent") || "coral",
    range: widgetRange(),
    items: [
      ...open.map((task) => ({
        id: task.id,
        title: task.title.slice(0, 240),
        subtitle: task.hasTime && task.dueDate ? calendarTime(task.dueDate) : "",
        habit: false,
        count: 0,
      })),
      ...loggable.map((habit) => ({
        id: habit.id,
        title: habit.title.slice(0, 240),
        subtitle: habitDetail(habit),
        habit: true,
        count: dailyCount(habit) + 1,
      })),
    ].slice(0, 24),
    remaining: open.length + loggable.length,
    done: (includeTasks ? complete.length : 0) + habitsDone,
    total: (includeTasks ? open.length + complete.length : 0) + habits.length,
    habitsDone,
    habitsTotal: habits.length,
    habits: entries.slice(0, 256).map((habit) => ({
      id: habit.id,
      title: habit.title.slice(0, 240),
      color: habit.color || "sage",
      values: days.map((key) => OrbitHabits.consistency([habit], logs, key)),
      scheduled: days.map(
        (key) => (!habit.createdDay || habit.createdDay <= key) && OrbitHabits.scheduledOn(habit, key),
      ),
    })),
    consistency: days.map((key) => OrbitRecentProgress.day(normalized, entries, logs, key, includeTasks).ratio),
    focus: focusTimer
      ? { title: focusTimer.title.slice(0, 240), startedAt: focusTimer.startedAt, endsAt: focusTimer.endsAt }
      : null,
  });
  void exchangeMacWidgets();
}

async function exchangeMacWidgets() {
  if (!macWidgetEnabled || macWidgetBusy || !macWidgetProjection) return;
  macWidgetBusy = true;
  const projection = macWidgetProjection;
  const acknowledged = macWidgetAcknowledged;
  try {
    const pending = await api.macWidgets(projection === macWidgetSent ? null : projection, acknowledged);
    if (pending === null) {
      macWidgetEnabled = false;
      return;
    }
    macWidgetSent = projection;
    macWidgetAcknowledged = [];
    if (!pending.length || actionBusy || interacting()) return;
    actionBusy = true;
    try {
      for (const job of pending) {
        if (job.day === today() && job.generation === state.generation) {
          const row = rows(job.habit ? "habits" : "tasks").find(
            (item) => item.id.toLowerCase() === job.item.toLowerCase(),
          );
          if (row && job.habit && dailyCount(row) < job.count && dueOn(row)) await log(row.id, false);
          if (row && !job.habit && !row.isNote && !row.completedAt) await toggle(row.id, true);
        }
        macWidgetAcknowledged.push(job.id);
      }
      await load(true);
    } finally {
      actionBusy = false;
    }
  } catch {
    // A denied or temporarily unavailable app group must not interrupt the planner.
  } finally {
    macWidgetBusy = false;
  }
}

if (macWidgetEnabled) setInterval(exchangeMacWidgets, 8000);

/** Days of history the Mac widgets show ("Widget history", as on iPhone). Before it was chosen, they followed Overall progress. */
function widgetRange() {
  const chosen = localStorage.getItem("consistencyRange") ?? localStorage.getItem("overallProgressRange");
  return chosen === "7" ? 7 : 30;
}
