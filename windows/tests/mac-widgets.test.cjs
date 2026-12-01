const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

test("Mac widgets apply a queued action once and drop actions from a previous planner or day", async () => {
  const task = { id: "f4abc020-126c-4b78-9e5f-0e4d3588ada8" };
  const habit = { id: "40115cd7-f8a9-460c-a380-7eadc37ae049" };
  const day = "2026-11-30";
  const generation = "current";
  let logs = 0;
  let completions = 0;
  const acknowledged = [];
  const job = { day, generation, count: 1, habit: true, item: habit.id };
  const jobs = [
    { ...job, id: "habit-first" },
    { ...job, id: "habit-replayed" },
    { ...job, id: "task-first", habit: false, item: task.id.toUpperCase() },
    { ...job, id: "task-replayed", habit: false, item: task.id },
    { ...job, id: "previous-planner", generation: "old", count: 2 },
    { ...job, id: "yesterday", day: "2026-11-29", count: 2 },
  ];
  const run = vm.runInNewContext(
    fs.readFileSync(path.join(__dirname, "../ui/mac-widgets.js"), "utf8") +
      '\nmacWidgetProjection = "{}"; exchangeMacWidgets;',
    {
      isMac: true,
      api: {
        async macWidgets(_, ids) {
          acknowledged.push(...ids);
          return jobs.filter(({ id }) => !acknowledged.includes(id));
        },
      },
      state: { generation },
      actionBusy: false,
      interacting: () => false,
      today: () => day,
      rows: (entity) => (entity === "habits" ? [habit] : [task]),
      dailyCount: () => logs,
      dueOn: () => true,
      log: async () => logs++,
      toggle: async (_, completeNow) => {
        assert.equal(completeNow, true);
        completions++;
        task.completedAt = 1;
      },
      load: async () => {},
      setInterval: () => {},
    },
  );
  await run();
  await run();
  assert.equal(logs, 1);
  assert.equal(completions, 1);
  assert.deepEqual(
    acknowledged,
    jobs.map(({ id }) => id),
  );
});
