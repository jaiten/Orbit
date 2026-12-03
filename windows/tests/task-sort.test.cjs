const test = require("node:test");
const assert = require("node:assert/strict");
const planner = require("../ui/planner.js");
const rules = require("../ui/someday-rules.js");

const day = (task) => task.localDate || null;
const tags = (title) => rules.tagRanges(title).map((range) => range.tag);
const titles = (tasks) => tasks.map((task) => task.title);

test("Recently added puts the newest first, open before finished, unknown ages last", () => {
  const tasks = [
    { title: "old", createdAt: 1_700_000_000_000 },
    { title: "unknown", sortOrder: 3 },
    { title: "desktop", sortOrder: 1_750_000_000_000 },
    { title: "new", createdAt: 1_800_000_000_000 },
    { title: "done", createdAt: 1_900_000_000_000, completedAt: 1 },
  ];
  assert.deepEqual(titles(planner.sortTasks(tasks, "added", day)), ["new", "desktop", "old", "unknown", "done"]);
});

test("By date orders timed tasks by their time within a day, undated last", () => {
  const at = (hour) => new Date(`2026-12-03T${hour}:00:00`).getTime();
  const tasks = [
    { title: "none" },
    { title: "later", localDate: "2026-12-03", hasTime: true, dueDate: at("15") },
    { title: "tomorrow", localDate: "2026-12-04" },
    { title: "morning", localDate: "2026-12-03", hasTime: true, dueDate: at("09") },
  ];
  const timedDay = (task) => (task.hasTime ? "2026-12-03" : day(task));
  assert.deepEqual(titles(planner.sortTasks(tasks, "date", timedDay)), ["morning", "later", "tomorrow", "none"]);
});

test("By title and As arranged", () => {
  const tasks = [
    { title: "b", sortOrder: 1 },
    { title: "a", sortOrder: 2 },
  ];
  assert.deepEqual(titles(planner.sortTasks(tasks, "title", day)), ["a", "b"]);
  assert.deepEqual(titles(planner.sortTasks(tasks, "manual", day)), ["b", "a"]);
});

test("By @rule groups by first tag: ruled tags in rule order, other tags A–Z, then untagged and completed", () => {
  const tasks = [
    { title: "Print @office" },
    { title: "Bins @zeta" },
    { title: "Call mum @mums @office" },
    { title: "Plain" },
    { title: "Shop @alpha" },
    { title: "Done @office", completedAt: 1 },
  ];
  const groups = planner.ruleGroups(tasks, [{ tag: "mums" }, { tag: "office" }, { tag: "mums" }], tags);
  assert.deepEqual(
    groups.map((group) => [group.name, titles(group.items)]),
    [
      ["@mums", ["Call mum @mums @office"]],
      ["@office", ["Print @office"]],
      ["@alpha", ["Shop @alpha"]],
      ["@zeta", ["Bins @zeta"]],
      ["No @tag", ["Plain"]],
      ["Completed", ["Done @office"]],
    ],
  );
  assert.deepEqual(
    groups.map((group) => group.ruled),
    [true, true, false, false, false, false],
  );
});
