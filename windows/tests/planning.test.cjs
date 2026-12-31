const { test } = require("node:test");
const assert = require("node:assert/strict");
const { parse, describe, expand } = require("../ui/planning.js");
const shortcutTable = require("../../shared/test-cases/shortcuts.json");
const table = require("../../shared/test-cases/quick-add.json");

const now = new Date(table.now);
for (const c of table.cases) {
  test(`quick add: ${c.input}${c.defaultDate ? ` (viewing ${c.defaultDate})` : ""}`, () => {
    // A case may set its own "now" (bare hours depend on the time of day).
    const result = parse(c.input, c.defaultDate ?? null, c.now ? new Date(c.now) : now, {});
    const expected = { someday: false, list: null, schedule: null, ...c.expect };
    if (expected.kind === "habit") delete expected.date;
    assert.equal(result.repeat ?? null, c.expect.repeat ?? null, "repeat");
    delete expected.repeat;
    if (expected.kind === "task" && !expected.someday) {
      assert.equal(result.duration ?? null, c.expect.duration ?? null, "duration");
      assert.equal(result.every ?? 1, c.expect.every ?? 1, "every");
    }
    delete expected.duration;
    delete expected.every;
    for (const [name, value] of Object.entries(expected)) assert.deepEqual(result[name], value, name);
  });
}

test("the preview chip says what will be created", () => {
  assert.equal(describe(parse("stretch weekdays 7am", null, now), now, "en-US"), "Habit · Weekdays · 7:00 AM");
  assert.equal(
    describe(parse("gym tomorrow 6pm #health", null, now), now, "en-US"),
    "Task · Tomorrow · 6:00 PM · #health",
  );
  assert.equal(describe(parse("learn piano someday", null, now), now, "en-US"), "Someday");
  assert.equal(describe(parse("Buy milk", null, now), now, "en-US"), "Task · Today");
  assert.equal(describe(parse("Gifts: mum, dad, sis", null, now), now, "en-US"), "Category · Today · 3 tasks");
  assert.equal(describe(parse("", null, now), now, "en-US"), "");
});

for (const c of shortcutTable.expand)
  test(`abbreviations: ${c.input}`, () => assert.equal(expand(c.input, shortcutTable.shortcuts), c.expect));
for (const c of shortcutTable.cases)
  test(`abbreviations in quick add: ${c.input}`, () => {
    const result = parse(c.input, null, new Date(shortcutTable.now), { shortcuts: shortcutTable.shortcuts });
    const expected = { someday: false, list: null, schedule: null, ...c.expect };
    for (const [name, value] of Object.entries(expected)) assert.deepEqual(result[name], value, name);
  });
