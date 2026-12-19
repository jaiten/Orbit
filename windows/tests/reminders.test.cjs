const test = require("node:test");
const assert = require("node:assert/strict");
const { upcoming, ReminderScheduler, MAX_WAIT } = require("../reminders.cjs");

const at = (s) => new Date(s).getTime();
const task = (id, extra) => ({
  key: "tasks/" + id,
  deleted: false,
  payload: { id, title: id, reminders: [], completedAt: null, listID: null, ...extra },
});
const habit = (id, extra) => ({
  key: "habits/" + id,
  deleted: false,
  payload: { id, title: id, frequencyRule: "DAILY", target: 1, reminderMinutes: null, nudgeMinutes: null, ...extra },
});

test("tasks remind at their instants; completed and Someday tasks never remind", () => {
  const now = at("2026-10-20T09:00:00");
  const list = upcoming(
    [
      task("call", { reminders: [at("2026-10-20T14:50:00")] }),
      task("done", { reminders: [at("2026-10-20T10:00:00")], completedAt: now }),
      task("idea", { reminders: [at("2026-10-20T11:00:00")], listID: "00000000-0000-4000-8000-000000000001" }),
    ],
    now,
  );
  assert.deepEqual(
    list.map((r) => r.title),
    ["call"],
  );
});

test("habit reminders follow local time, only on due days, and stop once checked", () => {
  const now = at("2026-10-23T06:00:00"); // Friday
  const records = [
    habit("stretch", { frequencyRule: "WEEKDAYS", reminderMinutes: 420 }),
    habit("walk", { frequencyRule: "WEEKENDS", reminderMinutes: 480 }),
    habit("read", { reminderMinutes: 1260 }),
    { key: "habit_logs/read-2026-10-23", deleted: false, payload: { habitID: "read", dayKey: "2026-10-23", count: 1 } },
  ];
  const list = upcoming(records, now).map((r) => [r.title, new Date(r.at).getDay(), new Date(r.at).getHours()]);
  assert.deepEqual(list, [
    ["stretch", 5, 7],
    ["walk", 6, 8],
    ["read", 6, 21],
  ]);
});

test("one timer for the next reminder; late reminders after sleep are skipped", () => {
  let now = at("2026-10-20T09:00:00");
  const timers = [];
  const shown = [];
  const records = [
    task("early", { reminders: [at("2026-10-20T07:00:00")] }),
    task("soon", { reminders: [at("2026-10-20T09:05:00")] }),
    task("later", { reminders: [at("2026-10-20T16:00:00")] }),
  ];
  const scheduler = new ReminderScheduler({
    read: () => records,
    show: (r) => shown.push(r.title),
    clock: { now: () => now, setTimeout: (fn, ms) => timers.push({ fn, ms }) && timers.length, clearTimeout() {} },
  });
  assert.equal(scheduler.reschedule().title, "soon");
  assert.equal(timers.at(-1).ms, 5 * 60000);
  now = at("2026-10-20T09:05:00");
  timers.at(-1).fn();
  assert.deepEqual(shown, ["soon"], "the 7:00 reminder was already two hours late");
  assert.equal(scheduler.next.title, "later");
  assert.equal(timers.at(-1).ms, MAX_WAIT, "re-checks at least hourly for midnight and zone changes");
  scheduler.reschedule();
  assert.deepEqual(shown, ["soon"], "never shown twice");
});

test("turning reminders off clears the timer", () => {
  const scheduler = new ReminderScheduler({
    read: () => [task("call", { reminders: [Date.now() + 60000] })],
    show() {},
    enabled: () => false,
  });
  assert.equal(scheduler.reschedule(), null);
  assert.equal(scheduler.timer, null);
});

test("the evening check-in comes only on days with something left, and says what", () => {
  const { eveningText } = require("../reminders.cjs");
  const now = at("2026-10-20T09:00:00");
  const log = (habitID, dayKey) => ({
    key: `habit_logs/${habitID}-${dayKey}`,
    deleted: false,
    payload: { id: habitID + dayKey, habitID, dayKey, count: 1 },
  });
  const records = [
    habit("read"),
    habit("walk"),
    log("walk", "2026-10-20"),
    task("call", { localDate: "2026-10-19" }),
    task("note", { localDate: "2026-10-20", isNote: true }),
    task("someday", { localDate: "2026-10-20", listID: "00000000-0000-4000-8000-000000000001" }),
  ];
  const evening = upcoming(records, now, 2, { eveningMinutes: 20 * 60 }).filter((r) => r.id.startsWith("evening:"));
  assert.deepEqual(
    evening.map((r) => [r.id, new Date(r.at).getHours(), r.body]),
    [
      ["evening:2026-10-20", 20, "1 habit and 1 task left today. Even one small one counts."],
      ["evening:2026-10-21", 20, "2 habits left today. Even one small one counts."],
    ],
  );
  // Nothing left: no check-in. Off: none at all.
  const done = [habit("read"), log("read", "2026-10-20"), log("read", "2026-10-21")];
  assert.equal(upcoming(done, now, 2, { eveningMinutes: 1200 }).filter((r) => r.id.startsWith("evening:")).length, 0);
  assert.equal(upcoming(records, now, 2).filter((r) => r.id.startsWith("evening:")).length, 0);
  assert.equal(eveningText(0, 0), null);
  assert.equal(eveningText(1, 2), "1 habit and 2 tasks left today. Even one small one counts.");
});

test("a task with Remind me the day before gets a 9 AM reminder the day before it is due", () => {
  const { upcoming: plan } = require("../reminders.cjs");
  const now = new Date(2026, 10, 26, 8, 0).getTime();
  const task = (id, extra) => ({
    key: `tasks/${id}`,
    payload: { id, title: "Essay " + id, deadline: "2026-11-27", reminders: [], ...extra },
  });
  const result = plan(
    [task("a", { remindDue: true }), task("b", {}), task("c", { remindDue: true, completedAt: 1 })],
    now,
    2,
  );
  const due = result.filter((r) => r.id.startsWith("due:"));
  assert.deepEqual(
    due.map((r) => [r.id, r.title, r.body, r.at]),
    [["due:a:2026-11-27", "Essay a", "Due tomorrow", new Date(2026, 10, 26, 9, 0).getTime()]],
  );
});

test("a task at a time reminds then, unless it has its own reminders or the setting is off", () => {
  const now = at("2026-10-20T09:00:00");
  const timed = (id, when, extra) => task(id, { hasTime: true, dueDate: at(when), updatedAt: now - 60000, ...extra });
  const records = [
    timed("dentist", "2026-10-20T14:00:00"),
    timed("own", "2026-10-20T15:00:00", { reminders: [at("2026-10-20T12:00:00")] }),
    timed("done", "2026-10-20T16:00:00", { completedAt: now }),
    timed("typed late", "2026-10-20T08:55:00", { updatedAt: now }),
    task("untimed", { localDate: "2026-10-20" }),
  ];
  const rules = (taskReminder) => ({
    key: "preferences/00000000-0000-4000-8000-000000000003",
    deleted: false,
    payload: { taskReminder },
  });
  const list = (more = []) =>
    upcoming([...records, ...more], now).map((r) => [r.title, new Date(r.at).toTimeString().slice(0, 5)]);
  assert.deepEqual(list(), [
    ["own", "12:00"],
    ["dentist", "14:00"],
  ]);
  assert.deepEqual(list([rules(30)])[1], ["dentist", "13:30"]);
  assert.deepEqual(list([rules(-1)]), [["own", "12:00"]]);
});
