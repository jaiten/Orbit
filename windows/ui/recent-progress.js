/* global require */
(function (root) {
  const habitsAPI = typeof module === "object" ? require("./habits.js") : root.OrbitHabits;
  function day(tasks, habits, logs, key, includeTasks = true) {
    const active = habits.filter(
      (habit) => (!habit.createdDay || habit.createdDay <= key) && habitsAPI.scheduledOn(habit, key),
    );
    // A moved completion belongs to its completion day, never to two days.
    const items = includeTasks ? tasks.filter((task) => !task.isNote && (task.completedDay || task.day) === key) : [];
    const habitDone = active.reduce(
      (sum, habit) => sum + Math.min(1, habitsAPI.dayCount(habit, logs, key) / habitsAPI.dailyTarget(habit)),
      0,
    );
    const done = habitDone + items.filter((task) => task.completedDay && task.completedDay <= key).length;
    const total = active.length + items.length;
    return { ratio: total ? done / total : 0, total, done, taskCount: items.length, habitCount: active.length };
  }
  /**
   * The first day anything was planned or done: a habit's start, a check-in, or a task's day or completion.
   * Read from the planner itself, so every synced device agrees (iOS PlannerLogic.firstDay). Never after `today`.
   */
  function firstDay(tasks, habits, logs, today) {
    let first = today;
    for (const habit of habits) if (habit.createdDay && habit.createdDay < first) first = habit.createdDay;
    for (const log of logs) if (log.count > 0 && log.dayKey < first) first = log.dayKey;
    for (const task of tasks) {
      if (task.isNote) continue;
      for (const key of [task.completedDay, task.day]) if (key && key < first) first = key;
    }
    return first;
  }
  /** The days Recent progress shows: the last `count`, or in someone's first days a run starting on their first day. */
  function days(first, today, count) {
    const recent = habitsAPI.addDays(today, -(count - 1));
    const start = first > recent ? (first < today ? first : today) : recent;
    return Array.from({ length: count }, (_, index) => habitsAPI.addDays(start, index));
  }
  const api = { day, firstDay, days };
  if (typeof module === "object") module.exports = api;
  else root.OrbitRecentProgress = api;
})(typeof globalThis === "undefined" ? this : globalThis);
