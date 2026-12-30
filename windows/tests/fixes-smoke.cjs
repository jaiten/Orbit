/* global load, newTask, today, rows, OrbitHabits, selectedRows, openTask, openNote */
// Things that used to go wrong: closing an editor lost changes, undo and Delete did nothing after adding,
// search missed tasks, Week hid tasks without a time, late tasks were missing from Tasks → Today.
const { _electron: electron } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

(async () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "orbit-fixes-"));
  const packagedApp = process.env.ORBIT_TEST_EXECUTABLE;
  const app = await electron.launch({
    executablePath: packagedApp || require("electron"),
    args: packagedApp ? [] : [path.resolve(__dirname, "..")],
    env: { ...process.env, ORBIT_TEST_DATA: folder },
  });
  const mod = process.platform === "darwin" ? "Meta" : "Control";
  try {
    const p = await app.firstWindow();
    p.setDefaultTimeout(8000);
    const errors = [];
    p.on("pageerror", (error) => errors.push(error.message));
    await p.getByRole("heading", { name: "Today", exact: true, level: 1 }).waitFor();
    await p.evaluate(async () => {
      localStorage.setItem("eveningOffered", "yes");
      const preference = "00000000-0000-4000-8000-000000000002";
      const category = crypto.randomUUID();
      const changes = [
        { key: "preferences/" + preference, payload: { id: preference, dayStartMinutes: 0, updatedAt: 1 } },
        {
          key: "lists/" + category,
          payload: { id: category, name: "Errands", kind: "tasks", color: "sage", sortOrder: 0 },
        },
      ];
      const add = (title, day, extra) => {
        const task = { ...newTask(title, day), ...extra };
        changes.push({ key: "tasks/" + task.id, payload: task });
      };
      add("Late library book", OrbitHabits.addDays(today(), -3));
      for (const title of ["One", "Two", "Three"]) add(title, today());
      const habit = {
        id: crypto.randomUUID(),
        title: "Read library books",
        frequencyRule: "DAILY",
        target: 1,
        color: "sage",
      };
      changes.push({
        key: "habits/" + habit.id,
        payload: { ...habit, icon: "leaf", createdAt: Date.now(), updatedAt: 1 },
      });
      await window.orbit.batch(changes);
      await load(true);
    });
    const open = (title) =>
      p.evaluate((title) => rows("tasks").some((t) => t.title === title && !t.completedAt), title);
    const until = (test, arg) => p.waitForFunction(test, arg);
    const field = p.locator("#inline-task-input");

    // Undo straight after adding, from the waiting add bar. Typed text keeps its own undo.
    await field.fill("Added by mistake");
    await field.press("Enter");
    await until(() => rows("tasks").some((t) => t.title === "Added by mistake"));
    await field.focus();
    await p.keyboard.press(mod + "+z");
    await until(() => !rows("tasks").some((t) => t.title === "Added by mistake"));
    await field.fill("take bins out every friday");
    await field.press("Enter");
    await until(() => rows("tasks").some((t) => t.title === "take bins out" && t.repeat === "weekly" && t.localDate));

    // Select all, then Delete and one undo; finishing several is one undo too.
    await field.focus();
    await p.keyboard.press(mod + "+a");
    const chosen = await p.evaluate(() => selectedRows.size);
    assert.ok(chosen >= 4, `Select all took ${chosen}`);
    await p.keyboard.press("Delete");
    await until(() => !rows("tasks").some((t) => t.title === "One"));
    assert.equal(await p.evaluate(() => rows("habits").length), 1, "Delete leaves habits");
    await p.keyboard.press(mod + "+z");
    await until(() => ["One", "Two", "Three"].every((title) => rows("tasks").some((t) => t.title === title)));
    for (const title of ["One", "Two", "Three"])
      await p
        .locator(".task-row", { hasText: title })
        .first()
        .click({ modifiers: [mod] });
    await p.locator(".task-row", { hasText: "Two" }).first().click({ button: "right" });
    await p.getByRole("menuitem", { name: "Complete 3 tasks", exact: true }).click();
    await until(() =>
      ["One", "Two", "Three"].every((title) => rows("tasks").some((t) => t.title === title && t.completedAt)),
    );
    await p.evaluate(() => window.orbit.undo());
    await until(() =>
      ["One", "Two", "Three"].every((title) => rows("tasks").some((t) => t.title === title && !t.completedAt)),
    );
    await p.keyboard.press("Escape");

    // Closing the editor with a change asks; without one it just closes.
    const edit = () => p.evaluate(() => openTask(rows("tasks").find((t) => t.title.startsWith("One")).id));
    await edit();
    await p.keyboard.press("Escape");
    await p.locator("#editor").waitFor({ state: "hidden" });
    await edit();
    await p.evaluate(() => document.querySelectorAll("#task-form details").forEach((part) => (part.open = true)));
    await p.locator("#task-form [name=notes]").fill("bring the form");
    await p.keyboard.press("Escape");
    await p.locator("#unsaved-dialog").getByRole("button", { name: "Keep editing" }).click();
    assert.equal(await p.locator("#editor").isVisible(), true);
    await p.locator("#editor [data-close]").click();
    await p.locator("#save-changes").click();
    await until(() => rows("tasks").some((t) => t.title === "One" && t.notes === "bring the form"));
    await p.locator("#editor").waitFor({ state: "hidden" });
    await edit();
    await p.locator("#task-form [name=title]").fill("One, changed");
    await p.keyboard.press("Escape");
    await p.locator("#discard-changes").click();
    await p.locator("#editor").waitFor({ state: "hidden" });
    assert.equal(await open("One"), true);

    // Late tasks belong to Today on Tasks as well.
    await p.locator('[data-page="tasks"]').click();
    await p.locator('[data-task-scope="today"]').click();
    await p.locator(".task-row", { hasText: "Late library book" }).waitFor();
    await p.locator('[data-task-scope="all"]').click();

    // One category per name, whatever the case.
    await p.locator("#content [data-new-list]").click();
    await p.locator("#list-form [name=name]").fill("errands");
    await p.locator("#list-form button.primary").click();
    await p.locator("#notice", { hasText: "already a category called Errands" }).waitFor();
    assert.equal(await p.evaluate(() => rows("lists").filter((l) => l.name.toLowerCase() === "errands").length), 1);
    await p.locator("#list-editor [data-close]").click();

    // Search finds tasks and habits, and says when there is nothing.
    await p.keyboard.press(mod + "+f");
    await p.keyboard.type("library", { delay: 30 });
    await p.locator(".notes-pane .task-row", { hasText: "Late library book" }).waitFor();
    await p.locator(".notes-pane .habit-row", { hasText: "Read library books" }).waitFor();
    await p.keyboard.type("zzz");
    await p.locator(".notes-pane", { hasText: "Nothing matches “libraryzzz”" }).waitFor();
    assert.equal(await p.locator("#search").inputValue(), "libraryzzz");
    await p.locator("#search").fill("");

    // A new page stops saying it isn't saved, and shows in the list.
    await p.evaluate(() => openNote(null));
    await p.locator("#note-body").click();
    await p.keyboard.type("A fresh page");
    await until(() => !/Not saved/.test(document.querySelector("#note-edited").textContent));
    await p.locator(".notes-nav-page", { hasText: "A fresh page" }).waitFor();
    await p.keyboard.type(" and more");
    assert.match(await p.locator("#note-body").innerText(), /A fresh page and more/);
    // A very long one saves as well.
    await p.evaluate(() =>
      window.orbit.batch([
        { key: "tasks/long", payload: { id: "long", title: "Long", isNote: true, notes: "word ".repeat(40000) } },
      ]),
    );

    // Week shows tasks without a time, counting the rest on a busy day; only today has the solid circle.
    await p.locator('[data-page="calendar"]').click();
    await p.locator('[data-scope="week"]').click();
    await p.locator(".anytime-task", { hasText: "One" }).waitFor();
    await p.evaluate(async () => {
      for (let i = 0; i < 6; i++)
        await window.orbit.put("tasks/busy" + i, { ...newTask("Busy " + i, today()), id: "busy" + i });
      await load(true);
    });
    await p.locator(".schedule-header .today").waitFor();
    await p.locator('[data-month="1"]').click();
    await p.locator(".schedule-header .today").waitFor({ state: "detached" });
    await p.locator('[data-month="0"]').first().click();
    await p.locator(".anytime-more").click();
    await p.locator(".day-view .anytime-task", { hasText: "Busy 5" }).waitFor();

    // Settings is the highlighted page, with nothing left lit in the sidebar's list.
    await p.locator('[data-page="settings"]').click();
    assert.equal(await p.locator(".nav-pill").isVisible(), false);
    await p.locator('[data-settings-jump="desktop-settings"]').click();
    await p.getByRole("combobox", { name: "Remind me of tasks with a time" }).click();
    await p.getByRole("option", { name: "10 minutes before", exact: true }).click();
    await until(() => rows("preferences").some((record) => record.taskReminder === 10));

    // A section's count finishes the section: the number turns into a tick under the pointer, Undo reopens
    // them, and a finished category leaves the page until it gets another task.
    await p.evaluate(async () => {
      const list = rows("lists").find((l) => l.name === "Errands").id;
      for (const id of ["ea", "eb"])
        await window.orbit.put("tasks/" + id, { ...newTask("Errand " + id, today()), id, listID: list });
      await load(true);
    });
    const errandsOpen = (count) =>
      until(
        (count) => rows("tasks").filter((t) => /^Errand e/.test(t.title) && !t.completedAt).length === count,
        count,
      );
    await p.locator('[data-page="tasks"]').click();
    const errands = p.locator(".list-section", { hasText: "Errands" });
    const all = errands.getByRole("button", { name: "Complete all 2 tasks in Errands", exact: true });
    await all.hover();
    await until(() => {
      const button = [...document.querySelectorAll(".check-all")].find((b) => b.matches(":hover"));
      return button && getComputedStyle(button.querySelector(".check-all-number")).opacity === "0";
    });
    await all.click();
    await errandsOpen(0);
    await errands.waitFor({ state: "detached" });
    // The second click of a double-click lands on whatever slid under the pointer: it finishes nothing.
    const stillOpen = await p.evaluate(() => rows("tasks").filter((t) => !t.completedAt).length);
    await p.locator(".check-all").first().dispatchEvent("click", { detail: 2 });
    await p.waitForTimeout(300);
    assert.equal(await p.evaluate(() => rows("tasks").filter((t) => !t.completedAt).length), stillOpen);
    await p.locator("#notice", { hasText: "Completed 2 tasks" }).getByRole("button", { name: "Undo" }).click();
    await errandsOpen(2);
    await errands.waitFor();
    assert.equal(await errands.evaluate((section) => section.classList.contains("folded")), false);
    await p.locator('[data-page="today"]').click();
    const group = p.locator(".today-group", { hasText: "Errands" });
    await group.getByRole("button", { name: "Complete all 2 tasks in Errands", exact: true }).click();
    await errandsOpen(0);
    await group.waitFor({ state: "detached" });

    // An image with no words is a task of its own.
    await p.locator('[data-page="today"]').click();
    await p.evaluate(async () => {
      const canvas = Object.assign(document.createElement("canvas"), { width: 8, height: 8 });
      canvas.getContext("2d").fillRect(0, 0, 8, 8);
      const blob = await new Promise((done) => canvas.toBlob(done, "image/png"));
      const data = new DataTransfer();
      data.items.add(new File([blob], "a.png", { type: "image/png" }));
      document
        .querySelector("#inline-task-input")
        .dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true }));
    });
    await p.locator("#inline-add-form .capture-photo").waitFor();
    await field.press("Enter");
    await until(() => rows("tasks").some((t) => t.title === "Image" && t.photos?.length === 1));

    assert.deepEqual(errors, []);
    console.log(
      "PASS: unsaved changes, undo after adding, Delete and select all, search, Week, late tasks, long notes",
    );
  } finally {
    await app.close();
    fs.rmSync(folder, { recursive: true, force: true });
  }
})().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
