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

test("tag ranges find full @tags with their offsets, and the capture chip names each ruled tag's rule", () => {
  assert.deepEqual(rules.tagRanges("Print @Office slides, mail me@home"), [{ start: 6, end: 13, tag: "office" }]);
  const office = { tag: "office", trigger: "event", calendar: "*", title: "Office day" };
  const gym = { tag: "gym", trigger: "noEvent", calendar: "Work", title: "Late shift" };
  assert.equal(rules.chip("Print slides @office", [office]), "Rule @office · Shows on Office day");
  assert.equal(rules.chip("Print slides @home", [office]), "");
  assert.equal(
    rules.chip("Pack @gym bag @office @gym", [office, gym]),
    "Rule @gym · Shows on days without Late shift · Rule @office · Shows on Office day",
  );
  const biweekly = { tag: "office", trigger: "weeks", start: "2026-01-05", interval: 2 };
  assert.equal(rules.chip("x @office", [office, biweekly]), "Rule @office · Shows on Office day or every 2 weeks");
  assert.equal(rules.summary({ tag: "a", trigger: "event", title: "Gym" }), "Shows on days with Gym");
  assert.equal(rules.summary({ tag: "a", trigger: "dates", start: "2026-11-18", end: "" }), "Shows on Nov 18");
  assert.equal(
    rules.summary({ tag: "a", trigger: "dates", start: "2026-11-18", end: "2026-12-02" }),
    "Shows Nov 18 – Dec 2",
  );
  assert.equal(
    rules.summary({ tag: "a", trigger: "dates", start: "2026-12-28", end: "2027-01-03" }),
    "Shows Dec 28, 2026 – Jan 3, 2027",
  );
  assert.equal(rules.summary({ tag: "a", trigger: "weeks", start: "2026-11-18", interval: 1 }), "Shows every week");
  assert.equal(
    rules.summary({ tag: "a", trigger: "months", start: "2026-11-18", interval: 3 }),
    "Shows every 3 months",
  );
});
