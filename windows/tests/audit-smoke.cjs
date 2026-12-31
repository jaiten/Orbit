/* global todayWidgetPlan, saveTasks, titleTags, render, load, rows, today, page, OrbitHabits, calendarEvents, refreshCalendarDay, toggle, focusTimer, taskDate */
// Audit fixes (November 2026): Ctrl+Shift+Enter tasks from long captures, Someday @tag rules in Calendar and
// Coming up, quick add abbreviations and event addresses.
const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

(async () => {
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH || (fs.existsSync("/usr/bin/chromium") ? "/usr/bin/chromium" : undefined),
    args: ["--no-sandbox"],
  });
  try {
    const p = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
    const errors = [];
    p.on("pageerror", (error) => errors.push(error.message));
    await p.addInitScript(() => {
      const data = { records: [], onboarded: true, configured: true, email: null, status: "Saved locally" };
      window.mapCalls = [];
      window.orbit = {
        read: async () => structuredClone(data),
        onChange() {},
        onSyncStatus() {},
        onWake() {},
        onQuickAdd() {},
        onUpdateStatus() {},
        reschedule() {},
        updates: async () => ({ status: "idle", currentVersion: "0.3.62" }),
        desktopSettings: async () => ({ notifications: true, shortcut: "", shortcuts: [""] }),
        openMap: async (location) => window.mapCalls.push(location),
        put: async (key, payload, deleted = false) => {
          const i = data.records.findIndex((r) => r.key === key);
          const record = { key, payload, deleted };
          if (i < 0) data.records.push(record);
          else data.records[i] = record;
        },
        batch: async (changes) => {
          for (const { key, payload, deleted } of changes) await window.orbit.put(key, payload, deleted);
        },
      };
    });
    await p.route("http://localhost/**", (route) => {
      const file = path.resolve(__dirname, "../ui", new URL(route.request().url()).pathname.slice(1) || "index.html");
      return route.fulfill({
        body: fs.readFileSync(file),
        contentType: file.endsWith(".js") ? "text/javascript" : file.endsWith(".css") ? "text/css" : "text/html",
      });
    });
    await p.goto("http://localhost/");
    const tasks = () => p.evaluate(() => rows("tasks"));

    // 1. Ctrl+Shift+Enter on a long capture adds one task for today, even with "on monday" and "every day" inside.
    await p.locator('[data-page="today"]').click();
    const long =
      "Email Sam about the budget numbers he sent on monday and ask whether we review every day or only weekly";
    const input = p.locator("#inline-task-input");
    await input.click();
    await input.fill(long);
    await p.waitForFunction(() => document.querySelector("#inline-add-form").classList.contains("note-form"));
    assert.match(await p.locator(".capture-note-hint").innerText(), /Ctrl\+Shift\+Enter for a task \(Today\)/);
    await input.press("Control+Shift+Enter");
    await p.waitForFunction(() => rows("tasks").length === 1);
    const [forced] = await tasks();
    assert.equal(forced.title, long);
    assert.equal(forced.localDate, await p.evaluate(() => today()));
    assert.ok(!forced.isNote);
    await p.locator(".today-main .task-row", { hasText: "Email Sam" }).first().waitFor();
    // Date words that close the text still schedule it, and the bar says where it went.
    await input.fill("Write the long quarterly report for the team with all the numbers tomorrow");
    await input.press("Control+Shift+Enter");
    await p.waitForFunction(() => rows("tasks").length === 2);
    const tomorrow = await p.evaluate(() => OrbitHabits.addDays(today(), 1));
    assert.equal((await tasks()).find((t) => t.title.startsWith("Write")).localDate, tomorrow);
    assert.equal(await p.locator("#inline-receipt").innerText(), "Added to Tomorrow");

    // 2. Abbreviations expand as you type a space, and can carry quick add words.
    await p.evaluate(async () => {
      await window.orbit.put("preferences/00000000-0000-4000-8000-000000000003", {
        id: "00000000-0000-4000-8000-000000000003",
        progressWords: [],
        shortcuts: [{ abbr: "gs", text: "grocery shopping #errands" }],
        updatedAt: Date.now(),
      });
      await load(true);
    });
    await input.click();
    await input.pressSequentially("gs ");
    assert.equal(await input.inputValue(), "grocery shopping #errands ");
    assert.match(await p.locator("#inline-preview").innerText(), /#errands/);
    await input.press("ControlOrMeta+z");
    assert.equal(await input.inputValue(), "gs ");
    await input.fill("");
    await p.locator('[data-page="settings"]').click();
    await p.locator('[data-settings-jump="quick-add-settings"]').click(); // Settings shows one section at a time
    await p.locator("#capture-shortcuts").fill("mtg = meeting with the team\nbad line\nMTG = team meeting");
    await p.locator("#capture-shortcuts").dispatchEvent("change");
    await p.waitForFunction(() =>
      rows("preferences").some((r) => r.shortcuts?.length === 1 && r.shortcuts[0].text === "team meeting"),
    );

    // 3. A Someday @tag rule shows its task on Today, in Calendar and in Coming up on matching days, and
    // offers to hand over tasks that were tagged before the rule existed.
    await p.evaluate(async () => {
      const day = today();
      const later = OrbitHabits.addDays(day, 2);
      await window.orbit.put("tasks/s1", {
        id: "s1",
        title: "Water plants @home",
        listID: "00000000-0000-4000-8000-000000000001",
        localDate: null,
        sortOrder: 1,
        updatedAt: 1,
      });
      await window.orbit.put("tasks/s2", {
        id: "s2",
        title: "Tidy desk @home",
        localDate: day,
        sortOrder: 2,
        updatedAt: 1,
      });
      window.ruleDays = { day, later };
      await load(true);
    });
    await p.locator("#someday-rule-add").click();
    const rule = p.locator("#someday-rule-rows fieldset").first();
    await rule.locator('[name="tag"]').fill("@Home");
    await rule.locator('[name="trigger"]').selectOption("weeks");
    // Dates are chosen in the app's own date picker; set the field it keeps behind the button.
    await rule.locator('[name="start"]').evaluate(
      (input, day) => {
        input.value = day;
        input.dispatchEvent(new Event("input", { bubbles: true }));
        input.dispatchEvent(new Event("change", { bubbles: true }));
      },
      await p.evaluate(() => window.ruleDays.later),
    );
    await rule.locator('[name="interval"]').fill("1");
    await p.locator("#someday-rule-save").click();
    await p.locator("#notice .notice-action").click();
    await p.waitForFunction(
      () => rows("tasks").find((t) => t.id === "s2").listID === "00000000-0000-4000-8000-000000000001",
    );
    await p.locator('[data-page="today"]').click();
    assert.equal(await p.locator(".today-main .task-row", { hasText: "Water plants" }).count(), 0);
    await p.locator(".upcoming-row", { hasText: "Water plants" }).first().waitFor();
    await p.locator('[data-page="calendar"]').click();
    await p.locator('[data-scope="month"]').click();
    const later = await p.evaluate(() => window.ruleDays.later);
    await p.locator(`[data-day="${later}"] .cal-item.ruled`, { hasText: "Water plants" }).waitFor();
    await p.locator(`[data-day="${later}"] .cal-item.ruled`, { hasText: "Tidy desk" }).waitFor();

    // 3b. "No matching event" works for an iPhone calendar on days inside the window it shares.
    await p.evaluate(async () => {
      const day = today();
      await window.orbit.put("calendars/w1", {
        id: "w1",
        title: "Work",
        shown: true,
        eventsFrom: OrbitHabits.addDays(day, -14),
        eventsThrough: OrbitHabits.addDays(day, 106),
      });
      await window.orbit.put("preferences/00000000-0000-4000-8000-000000000004", {
        id: "00000000-0000-4000-8000-000000000004",
        rules: [
          {
            id: "r2",
            tag: "remote",
            trigger: "noEvent",
            calendar: "Work",
            title: "Office day",
            start: "",
            end: "",
            interval: 1,
          },
        ],
        updatedAt: Date.now(),
      });
      await window.orbit.put("tasks/s3", {
        id: "s3",
        title: "Deep work @remote",
        listID: "00000000-0000-4000-8000-000000000001",
        localDate: null,
        sortOrder: 3,
        updatedAt: 1,
      });
      await load(true);
    });
    await p.locator('[data-page="today"]').click();
    await p.locator(".today-main .task-row", { hasText: "Deep work" }).first().waitFor();
    // 3c. A ruled @tag is an accent pill in the row that opens its rule; quick add names the rule as you type.
    const deepRow = p.locator(".today-main .task-row", { hasText: "Deep work" }).first();
    assert.equal(await deepRow.locator(".rule-tag").innerText(), "@remote");
    assert.match(await deepRow.locator(".row-body").getAttribute("aria-label"), /Follows rule @remote$/);
    assert.equal(await p.locator(".today-main .task-row", { hasText: "Water plants" }).count(), 0);
    await input.click();
    await input.fill("Plan sprint @remote");
    await p.waitForFunction(() =>
      document.querySelector("#inline-preview").textContent.includes("Rule @remote · Shows on days without Office day"),
    );
    await input.fill("Plan sprint @nowhere");
    await p.waitForFunction(() => !document.querySelector("#inline-preview").textContent.includes("Rule @"));
    await input.fill("");
    await deepRow.locator(".rule-tag").click();
    await p.locator("#someday-rule-rows .rule-card.rule-focus").waitFor();
    assert.equal(await p.locator("#someday-rule-rows .rule-card.rule-focus [name='tag']").inputValue(), "remote");
    assert.equal(await p.evaluate(() => page), "settings");
    assert.equal(
      await p.locator("[data-settings-jump].selected").getAttribute("data-settings-jump"),
      "quick-add-settings",
    );
    // Right-click offers the same, for keyboard and menu users.
    await p.locator('[data-page="today"]').click();
    await deepRow.click({ button: "right" });
    await p.locator("#row-menu [role=menuitem]", { hasText: "Open @remote rule" }).click();
    await p.locator("#someday-rule-rows .rule-card.rule-focus").waitFor();
    await p.locator('[data-page="today"]').click();
    await p.evaluate(async () => {
      // The same calendar shared again under another name (as Google names a primary calendar by its email):
      // Calendar shows the lower device's copy, and the rule on "Work" still reads its own copy.
      await window.orbit.put("calendars/w2", { id: "w2", device: "a-desk", title: "me@example.com", shown: true });
      await window.orbit.put("events/o2", {
        id: "o2",
        device: "a-desk",
        calendarID: "w2",
        title: "Office day",
        allDay: true,
        startDay: today(),
      });
      await window.orbit.put("events/o1", {
        id: "o1",
        device: "b-phone",
        calendarID: "w1",
        title: "Office day",
        allDay: true,
        startDay: today(),
      });
      await load(true);
    });
    assert.deepEqual(
      await p.evaluate(() =>
        calendarEvents()
          .filter((event) => event.title === "Office day")
          .map((event) => event.id),
      ),
      ["o2"],
    );
    await p.waitForFunction(() => !document.querySelector(".today-main")?.textContent.includes("Deep work"));
    await p.locator('[data-page="calendar"]').click();

    // 4. Event addresses show in the day list and Coming up, and open in maps.
    await p.evaluate(async (later) => {
      await window.orbit.put("calendars/c1", { id: "c1", title: "Personal", writable: true, color: "#3366cc" });
      const start = new Date(later + "T09:00:00").getTime();
      await window.orbit.put("events/e1", {
        id: "e1",
        calendarID: "c1",
        title: "Dentist",
        location: "12 King St\nSpringfield",
        allDay: false,
        start,
        end: start + 3600000,
      });
      await load(true);
    }, later);
    await p.locator(`[data-day="${later}"]`).click();
    assert.equal(await p.locator(".cal-day-events .event-place").innerText(), "12 King St, Springfield");
    await p.locator('[data-page="today"]').click();
    await p.locator(".upcoming-event .event-place", { hasText: "12 King St" }).waitFor();
    await p.locator(".upcoming-event").first().click();
    await p.locator("#event-open-map").click();
    assert.deepEqual(await p.evaluate(() => window.mapCalls), ["12 King St, Springfield"]);
    // Saving without touching the address keeps its original two lines.
    await p.locator("#save-event").click();
    await p.waitForFunction(() => !document.querySelector("#event-editor").open);
    const kept = await p.evaluate(
      async () => (await window.orbit.read()).records.find((r) => r.key === "events/e1").payload.request,
    );
    assert.equal(kept.location, "12 King St\nSpringfield");

    // 5. An event that ends while quick add has focus leaves Coming up at the next minute check.
    await p.evaluate(async () => {
      const now = Date.now();
      await window.orbit.put("events/soon", {
        id: "soon",
        calendarID: "c1",
        title: "Ending soon",
        allDay: false,
        start: now - 60000,
        end: now + 1500,
      });
      await load(true);
    });
    await p.locator(".upcoming-row", { hasText: "Ending soon" }).waitFor();
    await input.click();
    // The minute check, run every half second here (CI clocks are coarse), takes it away once it has ended.
    await p.waitForFunction(
      () => {
        refreshCalendarDay();
        return ![...document.querySelectorAll(".upcoming-row")].some((row) => row.textContent.includes("Ending soon"));
      },
      null,
      { polling: 500, timeout: 10000 },
    );
    assert.equal(await p.evaluate(() => document.activeElement.id), "inline-task-input");

    // 6. Tasks can be sorted By @rule (grouped under each @tag) and Recently added; the choice is kept.
    await p.locator('[data-page="tasks"]').click();
    await p.locator("#task-sort").click();
    await p.locator('[data-picker="task-sort"] [role=option]', { hasText: "By @rule" }).click();
    const remote = p.locator(".section-label", { hasText: "@remote" });
    await remote.waitFor();
    assert.match(await remote.evaluate((label) => label.nextElementSibling.textContent), /Deep work/);
    assert.equal(await p.evaluate(() => localStorage.getItem("taskSort")), "rule");
    await p.evaluate(async () => {
      await window.orbit.put("tasks/newest", {
        id: "newest",
        title: "Just added",
        localDate: null,
        sortOrder: 0,
        createdAt: Date.now() + 1000,
        updatedAt: Date.now(),
      });
      await load(true);
    });
    await p.locator("#task-sort").click();
    await p.locator('[data-picker="task-sort"] [role=option]', { hasText: "Recently added" }).click();
    await p.waitForFunction(() =>
      // An undated task sits in the Someday column (last on the board); the newest leads it.
      document
        .querySelector('#content [data-board-col="someday"] .check-list [data-flip]')
        ?.textContent.includes("Just added"),
    );

    // 7. A timer chosen in Quick add rules starts by itself when a start & finish task is started.
    await p.evaluate(async () => {
      await window.orbit.put("preferences/00000000-0000-4000-8000-000000000003", {
        id: "00000000-0000-4000-8000-000000000003",
        progressWords: ["sheets"],
        shortcuts: [],
        startTimer: 25,
        updatedAt: Date.now(),
      });
      await window.orbit.put("tasks/sheets", {
        id: "sheets",
        title: "Update sheets",
        localDate: today(),
        progressTracking: true,
        sortOrder: 0,
        updatedAt: Date.now(),
      });
      await load(true);
      await toggle("sheets");
    });
    const timer = await p.evaluate(() => focusTimer);
    assert.equal(timer.taskID, "sheets");
    assert.ok(Math.abs(timer.endsAt - timer.startedAt - 25 * 60000) < 1000);
    await p.locator('[data-page="settings"]').click();
    await p.locator('[data-settings-jump="quick-add-settings"]').click(); // Settings shows one section at a time
    assert.match(await p.locator("#start-timer").textContent(), /25 min/);

    // 9. A task with steps, from an older version, becomes a category like any other; nothing is lost.
    await p.locator('[data-page="today"]').click();
    await p.evaluate(async () => {
      await saveTasks([
        {
          id: "22222222-0000-4000-8000-000000000009",
          title: "Gravity",
          localDate: today(),
          sortOrder: 1,
          subtasks: [
            { id: "11111111-0000-4000-8000-000000000001", title: "Mum", completed: true },
            { id: "11111111-0000-4000-8000-000000000002", title: "Dad", completed: false },
          ],
          updatedAt: Date.now(),
        },
      ]);
      await load(true);
    });
    const shopping = p.locator(".today-group[data-merged-group]", { hasText: "Gravity" });
    await shopping.locator("summary", { hasText: "1 of 2 done" }).waitFor();
    await shopping.getByRole("checkbox", { name: "Complete Dad", exact: true }).click();
    await p.waitForFunction(() => !!rows("tasks").find((t) => t.title === "Dad")?.completedAt);
    assert.equal(await p.evaluate(() => rows("tasks").some((t) => t.title === "Gravity")), false);

    // 10. Today's Sort dropdown groups the open tasks; By time brings back the usual cards.
    await p.evaluate(async () => {
      for (const [id, title] of [
        ["sort-a", "Water plants @home"],
        ["sort-b", "Email boss @work"],
      ])
        await window.orbit.put("tasks/" + id, { id, title, localDate: today(), updatedAt: Date.now() });
      await load(true);
    });
    await p.locator('[data-page="today"]').click();
    await p.locator("#today-sort").click();
    await p.getByRole("option", { name: "By @rule", exact: true }).click();
    await p.locator(".today-task-card .today-group-name strong", { hasText: "@home" }).waitFor();
    await p.locator(".today-task-card .today-group-name strong", { hasText: "@work" }).waitFor();
    assert.equal(await p.evaluate(() => localStorage.getItem("todaySort")), "rule");
    await p.locator("#today-sort").click();
    await p.getByRole("option", { name: "By time", exact: true }).click();
    await p.locator(".today-task-card .today-group-name strong", { hasText: "To-dos" }).waitFor();
    // To-dos has a category's header: the same ring (as big as a tick), a +, and it folds.
    const todos = p.locator('[data-today-section="today:time:To-dos"]');
    const width = (selector) =>
      todos
        .locator(selector)
        .first()
        .evaluate((el) => el.getBoundingClientRect().width);
    assert.equal(await width(".group-ring"), await width(".tick"));
    await todos.getByRole("button", { name: "Add to To-dos", exact: true }).click();
    await p.keyboard.type("Loose end");
    await p.keyboard.press("Enter");
    await todos.getByRole("checkbox", { name: /Loose end/ }).waitFor();
    await p.keyboard.type("Spare part");
    await p.keyboard.press("Enter");
    await todos.getByRole("checkbox", { name: /Spare part/ }).waitFor();
    await todos.getByRole("checkbox", { name: /Loose end/ }).click();
    await todos.locator("summary", { hasText: /1 of \d+ done/ }).waitFor();
    await p.keyboard.press("Escape");
    await todos.locator(".group-add-form").waitFor({ state: "detached" });
    await p.waitForTimeout(600); // The ticked row leaves.
    await p.locator("#today-sort").click();
    await p.getByRole("option", { name: "By @rule", exact: true }).click();
    // Finished tasks count here too, timed ones included (they are under On the agenda when sorted by time).
    const untagged = p.locator('[data-today-section="today:rule:No @tag"] > summary small');
    await untagged.waitFor();
    const finishedUntagged = await p.evaluate(
      () => todayWidgetPlan(rows("tasks"), []).complete.filter((t) => !t.listID && !titleTags(t.title).length).length,
    );
    assert.match(await untagged.innerText(), new RegExp(`^${finishedUntagged} of `));
    assert.ok(finishedUntagged >= 1);
    await p.locator("#today-sort").click();
    await p.getByRole("option", { name: "By time", exact: true }).click();
    await todos.locator(".today-group-arrow").click();
    await p.evaluate(() => render());
    assert.equal(await todos.evaluate((section) => section.open), false);
    await todos.locator(".today-group-arrow").click();
    await p.waitForFunction(() => !localStorage.getItem("foldedGroups")?.includes("To-dos"));

    // 11. Settings → Calendar lists every calendar in one dropdown, grouped by account; it stays
    // open after turning a calendar off.
    await p.evaluate(async () => {
      await window.orbit.put("calendars/work", { id: "work", title: "Work", account: "iCloud", color: "#cc6633" });
      await window.orbit.put("calendars/family", {
        id: "family",
        title: "Family",
        account: "iCloud",
        color: "#33aa66",
      });
      await load(true);
    });
    await p.locator('[data-page="settings"]').click();
    await p.locator('[data-settings-jump="calendar-preferences"]').click(); // Settings shows one section at a time
    const calendars = p.locator("#calendar-dropdown");
    assert.equal(await calendars.evaluate((d) => d.open), false);
    await calendars.locator("summary").click();
    const icloud = calendars.locator(".linked-account", { hasText: "iCloud" });
    await icloud.getByText("Family", { exact: true }).waitFor();
    await icloud.getByText("Work", { exact: true }).click();
    await p.waitForFunction(() => rows("calendars").find((c) => c.id === "work")?.shown === false);
    await p.locator("#calendar-dropdown[open] summary", { hasText: /\d+ of \d+ shown/ }).waitFor();

    // 12. Selecting tasks and right-clicking one merges them into a category, asking for its name. Like every
    // category it is a dropdown on Today whose ring shows progress, and it is in the sidebar's task categories.
    await p.locator('[data-page="today"]').click();
    for (const id of ["sort-a", "sort-b"]) {
      await p.locator(`[data-row-menu="task:${id}"]`).click({ button: "right" });
      await p.getByRole("menuitem", { name: "Select item" }).click();
    }
    await p.locator("#selection-count", { hasText: "2 selected" }).waitFor();
    await p.locator('[data-row-menu="task:sort-b"]').click({ button: "right" });
    await p.getByRole("menuitem", { name: "Merge 2 tasks into a category…" }).click();
    await p.locator("#list-editor-title", { hasText: "Merge 2 Tasks into a Category" }).waitFor();
    await p.locator("#list-form [name=name]").fill("Chores");
    await p.locator("#list-form button.primary", { hasText: "Merge" }).click();
    await p.waitForFunction(() => {
      const chores = rows("lists").find((l) => l.name === "Chores" && l.kind === "tasks");
      return chores && ["sort-a", "sort-b"].every((id) => rows("tasks").find((t) => t.id === id)?.listID === chores.id);
    });
    assert.equal(await p.locator("#selection-bar").isHidden(), true);
    await p.locator("#sidebar-lists", { hasText: "Chores" }).waitFor();
    const chores = p.locator(".today-group", { hasText: "Chores" });
    await chores.locator("summary", { hasText: "0 of 2 done" }).waitFor();
    assert.equal(await chores.evaluate((d) => d.open), false);
    assert.equal(await p.locator('[data-today-section] [data-row-menu="task:sort-a"]').count(), 0);
    await chores.locator("summary").click();
    await chores.getByRole("checkbox", { name: /Water plants/ }).click();
    await chores.locator("summary", { hasText: "1 of 2 done" }).waitFor();
    // A task under way shows in the group's ring and status too.
    await p.evaluate(async () => {
      const task = rows("tasks").find((t) => t.id === "sort-b");
      await window.orbit.put("tasks/sort-b", { ...task, progressTracking: true, startedAt: Date.now() });
      await load(true);
    });
    await chores.locator("summary", { hasText: "1 of 2 done, 1 in progress" }).waitFor();
    assert.equal(await chores.locator(".group-ring-fill").getAttribute("stroke-dasharray"), "75 100");
    const remembered = await p.evaluate(() => {
      const id = rows("lists").find((l) => l.name === "Chores").id;
      return JSON.parse(localStorage.getItem("openTaskGroups")).includes(id);
    });
    assert.equal(remembered, true);
    // The Tasks page shows it as a category column, like any other.
    await p.locator('[data-page="tasks"]').click();
    const tasksGroup = p.locator("#content .list-section", { hasText: "Chores" });
    await tasksGroup.locator('[data-row-menu="task:sort-b"]').waitFor();
    await p.locator('[data-page="today"]').click();
    // + on a group adds tasks straight into it; the field stays for the next one and Escape puts it away.
    await chores.getByRole("button", { name: "Add to Chores", exact: true }).click();
    assert.equal(await chores.evaluate((d) => d.open), true);
    const groupField = chores.getByRole("textbox", { name: "Add to Chores" });
    await groupField.fill("Take out bins");
    await groupField.press("Enter");
    await chores.locator("summary", { hasText: "1 of 3 done" }).waitFor();
    await chores.getByRole("checkbox", { name: /Take out bins/ }).waitFor();
    await chores.getByRole("textbox", { name: "Add to Chores" }).waitFor();
    assert.equal(await p.evaluate(() => document.activeElement?.getAttribute("aria-label")), "Add to Chores");
    const added = await p.evaluate(() => {
      const task = rows("tasks").find((t) => t.title === "Take out bins");
      return [task.listID === rows("lists").find((l) => l.name === "Chores").id, taskDate(task) === today()];
    });
    assert.deepEqual(added, [true, true], "filed in the group, for today");
    await p.keyboard.type("Buy stamps tomorrow");
    await p.keyboard.press("Enter");
    await p.locator("#notice", { hasText: "Added to Chores for" }).waitFor();
    await chores.locator("summary", { hasText: "1 of 3 done" }).waitFor();
    await p.keyboard.press("Escape");
    assert.equal(await chores.locator(".group-add-form").count(), 0);
    // Right-click a task in it: Remove from Chores takes it out, and Move to category… puts it back.
    await chores.locator('[data-row-menu="task:sort-b"]').click({ button: "right" });
    await p.getByRole("menuitem", { name: "Remove from Chores" }).click();
    await p.waitForFunction(() => rows("tasks").find((t) => t.id === "sort-b")?.listID == null);
    await p.locator('[data-row-menu="task:sort-b"]').first().click({ button: "right" });
    await p.getByRole("menuitem", { name: "Move to category…" }).hover();
    await p.getByRole("menuitem", { name: "Chores", exact: true }).click();
    await p.waitForFunction(() => rows("tasks").find((t) => t.id === "sort-b")?.listID);
    // Right-click its heading: Ungroup keeps the tasks, out of it, and removes the category.
    await chores.locator(":scope > summary").click({ button: "right" });
    await p.getByRole("menuitem", { name: "Ungroup" }).click();
    await p.waitForFunction(
      () =>
        !rows("lists").some((l) => l.name === "Chores") && rows("tasks").find((t) => t.id === "sort-b")?.listID == null,
    );
    assert.equal(await p.locator(".today-group", { hasText: "Chores" }).count(), 0);
    // Long sidebar names stay on one line, cut off with "…".
    await p.evaluate(async () => {
      await window.orbit.put("lists/long", {
        id: "long",
        name: "Christmas shopping for the whole family",
        kind: "tasks",
        color: "sage",
        sortOrder: 50,
        updatedAt: Date.now(),
      });
      await load(true);
    });
    const longName = p.locator("#sidebar-lists .sidebar-list-name", { hasText: "Christmas shopping" });
    assert.equal(await longName.evaluate((el) => getComputedStyle(el).whiteSpace), "nowrap");
    assert.ok((await longName.boundingBox()).height < 24);
    assert.deepEqual(errors, []);
    console.log(
      "PASS: forced long tasks, abbreviations, Someday rules in Calendar/Coming up, event addresses, ended events, task sorting, start timer, steps become a category, Today sort, calendar dropdown, merge into a category, adding to it with +, remove from it and ungroup, one-line sidebar names",
    );
  } finally {
    await browser.close();
  }
})().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
