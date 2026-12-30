/* global load, render, newTask, today, rows, OrbitHabits, showNotice, taskDate */
// Interactions the December 2026 audit found broken or clumsy, each done as a person would do it.
const { _electron: electron } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

(async () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "orbit-interactions-"));
  const packagedApp = process.env.ORBIT_TEST_EXECUTABLE;
  const app = await electron.launch({
    executablePath: packagedApp || require("electron"),
    args: packagedApp ? [] : [path.resolve(__dirname, "..")],
    env: { ...process.env, ORBIT_TEST_DATA: folder },
  });
  try {
    const p = await app.firstWindow();
    p.setDefaultTimeout(8000);
    const errors = [];
    p.on("pageerror", (error) => errors.push(error.message));
    await p.getByRole("heading", { name: "Today", exact: true, level: 1 }).waitFor();
    const until = (test, arg) => p.waitForFunction(test, arg);
    const go = (name) => p.locator(`[data-page="${name}"]`).click();
    const field = p.locator("#inline-task-input");
    await p.evaluate(async () => {
      localStorage.setItem("eveningOffered", "yes");
      const preference = "00000000-0000-4000-8000-000000000002";
      const work = crypto.randomUUID();
      const changes = [
        { key: "preferences/" + preference, payload: { id: preference, dayStartMinutes: 0, updatedAt: 1 } },
        { key: "lists/" + work, payload: { id: work, name: "Work", kind: "tasks", color: "sage", sortOrder: 0 } },
      ];
      const add = (title, extra = {}) => {
        const task = { ...newTask(title, today()), ...extra };
        changes.push({ key: "tasks/" + task.id, payload: task });
      };
      const at = (hour) => new Date(`${today()}T${String(hour).padStart(2, "0")}:00:00`).getTime();
      add("Planning call", { hasTime: true, dueDate: at(10), durationMinutes: 120, localDate: null });
      add("Late show", { hasTime: true, dueDate: at(23), durationMinutes: 60, localDate: null });
      add("Water the plants", {
        repeat: "weekly",
        repeatEvery: 1,
        createdAt: Date.now() - 60000,
        photos: [{ id: crypto.randomUUID(), contentType: "image/jpeg" }],
      });
      for (const title of ["Alpha", "Beta", "Gamma"]) add(title);
      add("Finished thing", { completedAt: Date.now() });
      add("Finished too", { completedAt: Date.now() });
      const habit = (title, frequencyRule, target, days) => {
        const id = crypto.randomUUID();
        changes.push({
          key: "habits/" + id,
          payload: { id, title, frequencyRule, target, color: "sage", icon: "leaf", createdAt: 1, updatedAt: 1 },
        });
        for (const dayKey of days)
          changes.push({
            key: `habit_logs/${id}-${dayKey}`,
            payload: { id: crypto.randomUUID(), habitID: id, dayKey, count: 1, updatedAt: 1 },
          });
      };
      const back = (n) => OrbitHabits.addDays(today(), -n);
      habit("Read", "DAILY", 1, [1, 2, 3].map(back));
      habit("Gym", "DAILY", 1, [1, 2].map(back));
      const week = OrbitHabits.weekStartKey(today(), 0);
      habit(
        "Swim",
        "WEEKLY",
        2,
        [-7, -6, -14, -13].map((n) => OrbitHabits.addDays(week, n)),
      );
      await window.orbit.batch(changes);
      await load(true);
    });

    // Habit names keep their room beside a streak, and a weekly streak still shows early in a new week.
    await p.locator(".compact-habits .tile-streak").first().waitFor();
    const names = await p.evaluate(() =>
      [...document.querySelectorAll(".compact-habits .habit-row .row-title")].map((title) => [
        title.textContent,
        title.clientWidth >= title.scrollWidth && title.clientWidth > 0,
      ]),
    );
    assert.deepEqual(names.map(([name]) => name).sort(), ["Gym", "Read", "Swim"]);
    for (const [name, whole] of names) assert.ok(whole, `${name} is readable on Today`);
    await p.locator('.tile-streak[title="2 weeks in a row"]').first().waitFor();

    // A task that ends at midnight reads as two times, without dates.
    const late = await p.locator(".task-row", { hasText: "Late show" }).first().innerText();
    assert.doesNotMatch(late, /\d\/\d/);

    // A repeating task's next copy keeps its images, and is not "the last thing typed" for Cmd/Ctrl+E.
    await field.fill("Newest thing");
    await field.press("Enter");
    await until(() => rows("tasks").some((t) => t.title === "Newest thing"));
    await p.getByRole("checkbox", { name: "Complete Water the plants" }).click();
    await until(() => rows("tasks").filter((t) => t.title === "Water the plants").length === 2);
    const copy = await p.evaluate(() =>
      rows("tasks").find((t) => t.title === "Water the plants" && taskDate(t) !== today()),
    );
    assert.equal(copy.photos.length, 1);
    await p.evaluate(() => document.activeElement?.blur());
    await p.keyboard.press(process.platform === "darwin" ? "Meta+e" : "Control+e");
    const editor = p.locator("#editor");
    await until(() => document.querySelector("#editor [name=title]").value === "Newest thing");

    // A message shown while a window is open appears in it, in plain words, and comes back out with it.
    await p.evaluate(() =>
      showNotice("Error invoking remote method 'add-note-photo': Error: Choose a supported image."),
    );
    const notice = p.locator("#notice");
    await editor.locator("#notice").waitFor();
    assert.match(await notice.innerText(), /^Choose a supported image\./);
    await notice.getByRole("button", { name: "Dismiss message" }).click();

    // Make it a habit takes what is in the form, saved or not.
    await editor.locator("[name=title]").fill("Stretch every morning");
    await p.locator("#move-task").evaluate((button) => button.click());
    await until(() => rows("habits").some((h) => h.title === "Stretch every morning"));
    assert.equal(await p.evaluate(() => rows("tasks").some((t) => t.title === "Newest thing")), false);
    await until(() => document.querySelector("main").contains(document.querySelector("#notice")));

    // A clash warns once; Return again adds the task anyway.
    await field.fill("Clash tonight 11pm");
    await field.press("Enter");
    await p.locator("#inline-overlap").waitFor();
    // The page redrawing (a sync arriving) leaves the warning up.
    await p.evaluate(() => render());
    assert.equal(await p.locator("#inline-overlap").isVisible(), true);
    assert.equal(await p.evaluate(() => rows("tasks").some((t) => t.title === "Clash")), false);
    await field.press("Enter");
    await until(() => rows("tasks").some((t) => t.title === "Clash"));

    // Typing a length sets it; the category it goes into opens, so the new task is in view.
    await field.fill("Review 6am to 7:30am #work");
    await field.press("Enter");
    await until(() => rows("tasks").some((t) => t.title === "Review" && t.durationMinutes === 90));
    await field.fill("Send invoice #work");
    await field.press("Enter");
    await p.locator(".today-group[open] .task-row", { hasText: "Send invoice" }).waitFor();

    // Tasks: Completed stays open through a tick, focus goes on to the next row, a search looks in it too.
    await go("tasks");
    await p.locator(".completed-tasks > summary").click();
    await p.locator(".completed-tasks .task-row", { hasText: "Finished thing" }).waitFor();
    await p.getByRole("checkbox", { name: "Reopen Finished too" }).click();
    await until(() => !rows("tasks").find((t) => t.title === "Finished too").completedAt);
    assert.equal(await p.locator(".completed-tasks").evaluate((d) => d.open), true);
    await p.locator(".completed-tasks > summary").click();
    await until(() => !document.querySelector(".completed-tasks").open);
    await p.getByRole("checkbox", { name: "Complete Alpha" }).focus();
    await p.keyboard.press("Space");
    await until(() => rows("tasks").find((t) => t.title === "Alpha").completedAt);
    await until(() => /^Complete /.test(document.activeElement?.getAttribute("aria-label") || ""));
    await p.locator("#task-search").fill("finished thing");
    await p.locator(".completed-tasks[open] .task-row", { hasText: "Finished thing" }).waitFor();
    // Leaving the page clears the search.
    await go("habits");
    await go("tasks");
    assert.equal(await p.locator("#task-search").inputValue(), "");

    // A new category opens, empty, with a place to add to it.
    await p.locator(".tasks-controls [data-new-list]").click();
    await p.locator("#list-form [name=name]").fill("Garden");
    await p.locator("#list-form button.primary").click();
    await p
      .locator(".list-section", { hasText: "Garden" })
      .getByRole("button", { name: "Add a task to Garden" })
      .waitFor();
    // Someday in the sidebar is the Someday tab, and says it is where you are.
    await p.locator("#sidebar-lists [data-list]", { hasText: "Someday" }).click();
    await p.locator("#sidebar-lists button.selected", { hasText: "Someday" }).waitFor();

    // Calendar: a task dragged an hour down lands an hour later, wherever on it you took hold.
    await go("calendar");
    await p.getByRole("tab", { name: "Day", exact: true }).click();
    const block = p.locator(".schedule-event[data-drag-task]", { hasText: "Planning call" });
    await block.waitFor();
    // 10 AM clear of the "Any time" strip, whatever the time is now.
    await p.locator("#calendar-timeline").evaluate((timeline) => (timeline.scrollTop = 8 * 48));
    const box = await block.boundingBox();
    await p.mouse.move(box.x + 30, box.y + 70);
    await p.mouse.down();
    await p.mouse.move(box.x + 30, box.y + 90, { steps: 4 });
    await p.mouse.move(box.x + 30, box.y + 118, { steps: 6 });
    await p.waitForTimeout(100);
    await p.mouse.up();
    await until(() => new Date(rows("tasks").find((t) => t.title === "Planning call").dueDate).getHours() !== 10);
    const start = await p.evaluate(() => {
      const date = new Date(rows("tasks").find((t) => t.title === "Planning call").dueDate);
      return [date.getHours(), date.getMinutes()];
    });
    assert.deepEqual(start, [11, 0]);

    assert.deepEqual(errors, []);
    console.log(
      "PASS: readable habits, weekly streaks, midnight, repeat copies, messages in windows, unsaved conversions, overlaps, lengths, Completed, categories, calendar drags",
    );
  } finally {
    await app.close();
    fs.rmSync(folder, { recursive: true, force: true });
  }
})().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
