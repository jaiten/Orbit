const test = require("node:test");
const assert = require("node:assert/strict");
const rules = require("../ui/someday-rules.js");
const planning = require("../ui/planning.js");

test("calendar absence only triggers a no-event rule when calendar data is available", () => {
  const office = { tag: "office", trigger: "event", calendar: "Work", title: "Office day" };
  const home = { ...office, tag: "home", trigger: "noEvent" };
  for (const [titles, expected] of [
    [null, [false, false]],
    [[], [false, true]],
    [["Team office day"], [true, false]],
  ]) {
    assert.deepEqual(
      [office, home].map((rule) => rules.matches(rule, "2026-11-18", titles)),
      expected,
    );
  }
});

test("every few weeks covers whole weeks, every few months whole months, and ranges are inclusive", () => {
  const weekly = { tag: "school", trigger: "weeks", start: "2026-03-01", interval: 2 };
  assert.equal(rules.matches(weekly, "2026-03-15"), true);
  assert.equal(rules.matches(weekly, "2026-03-08"), false);
  const monthly = { ...weekly, trigger: "months", start: "2026-01-31" };
  assert.equal(rules.matches(monthly, "2026-02-28"), false);
  assert.equal(rules.matches(monthly, "2026-03-31"), true);
  // The whole week of an on-week, the whole month of an on-month.
  assert.equal(rules.matches(weekly, "2026-03-18"), true);
  assert.equal(rules.matches(weekly, "2026-03-07"), true);
  assert.equal(rules.matches(weekly, "2026-03-10"), false);
  assert.equal(rules.matches(monthly, "2026-03-02"), true);
  assert.equal(rules.matches(monthly, "2026-01-30"), false);
  assert.equal(rules.matches({ ...weekly, trigger: "dates", end: "2026-03-08" }, "2026-03-08"), true);
});

test("a configured capture keeps the full tag and a completed task stays on its completion day", () => {
  assert.deepEqual([...rules.tags("Email me@home, then pack @OFFICE.")], ["office"]);
  const parsed = planning.parse("Pack laptop @office", null, new Date(2026, 10, 18), { conditional: true });
  assert.deepEqual([parsed.title, parsed.someday, parsed.date], ["Pack laptop @office", true, null]);
  const active = new Set(["office"]);
  const plannerDay = () => "2026-11-18";
  assert.equal(rules.onToday(parsed, "2026-11-19", active, plannerDay), true);
  assert.equal(rules.onToday({ ...parsed, completedAt: 1 }, "2026-11-19", active, plannerDay), false);
});

test("Any calendar looks in every calendar, a named one only in its own", () => {
  const events = [
    { calendarTitle: "Home", title: "Gym session" },
    { calendarTitle: "Home", title: "Office cleanup" },
  ];
  const gym = { tag: "gym", trigger: "event", calendar: rules.anyCalendar, title: "gym" };
  const office = { tag: "office", trigger: "event", calendar: "Work", title: "Office" };
  assert.equal(rules.valid(gym), true);
  assert.deepEqual(
    rules.matchingEvents(gym, events).map((e) => e.title),
    ["Gym session"],
  );
  assert.deepEqual(rules.matchingEvents(office, events), []);
  assert.deepEqual(rules.matchingEvents({ ...gym, title: " " }, events), []);
});
