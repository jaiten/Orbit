/* global load, newTask, today, rows, OrbitHabits, openSettingsSection */
// Copying a selection, fixing the last item, images in the task editor, the note length setting, streaks on
// Today and long titles, in the real app.
const { _electron: electron } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

(async () => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "orbit-editing-"));
  const packagedApp = process.env.ORBIT_TEST_EXECUTABLE;
  const app = await electron.launch({
    executablePath: packagedApp || require("electron"),
    args: packagedApp ? [] : [path.resolve(__dirname, "..")],
    env: { ...process.env, ORBIT_TEST_DATA: folder },
  });
  try {
    const p = await app.firstWindow();
    const errors = [];
    p.on("pageerror", (error) => errors.push(error.message));
    await p.getByRole("heading", { name: "Today", exact: true, level: 1 }).waitFor();
    // Keep the copied text here instead of replacing what is on this computer's clipboard.
    await app.evaluate(({ clipboard }) => {
      global.copied = [];
      clipboard.writeText = (text) => void global.copied.push({ text, types: ["text/plain"] });
      clipboard.write = async ([item]) =>
        void global.copied.push({ text: await (await item.getType("text/plain")).text(), types: item.types });
    });
    const copied = () => app.evaluate(() => global.copied.splice(0));
    const long =
      "Call the plumber about the kitchen sink because it has been leaking again since Tuesday and the cupboard underneath is getting damp, ask whether the seal or the whole trap needs replacing and what it costs for both options including the visit";
    await p.evaluate(async (long) => {
      localStorage.setItem("eveningOffered", "yes");
      const now = Date.now();
      const preference = "00000000-0000-4000-8000-000000000002";
      const changes = [
        { key: "preferences/" + preference, payload: { id: preference, dayStartMinutes: 0, updatedAt: 1 } },
      ];
      ["Water the plants", "Email Sam", long].forEach((title, i) => {
        const task = { ...newTask(title, today()), createdAt: now - 9000 + i };
        changes.push({ key: "tasks/" + task.id, payload: task });
      });
      const habit = { id: crypto.randomUUID(), title: "Read", frequencyRule: "DAILY", target: 1, color: "sage" };
      changes.push({
        key: "habits/" + habit.id,
        payload: { ...habit, icon: "leaf", createdAt: now - 20 * 864e5, updatedAt: now },
      });
      for (let d = 1; d <= 5; d++) {
        const dayKey = OrbitHabits.addDays(today(), -d);
        changes.push({
          key: `habit_logs/${habit.id}-${dayKey}`,
          payload: { id: crypto.randomUUID(), habitID: habit.id, dayKey, count: 1, updatedAt: now },
        });
      }
      await window.orbit.batch(changes);
      await load(true);
    }, long);

    // The streak shows on Today's habit row, before today's check-in too.
    const habit = p.getByRole("checkbox", { name: "Log Read", exact: true });
    await habit.locator(".tile-streak", { hasText: "5" }).waitFor();

    // A cut-off title opens in place from its chevron, without checking the task off.
    const plumber = p.locator(".task-row", { hasText: "Call the plumber" }).first();
    await plumber.getByRole("button", { name: /^Show all of/ }).click();
    await plumber.getByRole("button", { name: /^Show less of/ }).waitFor();
    assert.equal(await p.evaluate(() => rows("tasks").some((task) => task.completedAt)), false);

    // Copying works with the cursor still in the add field, which selecting rows leaves where it was.
    const field = p.locator("#inline-task-input");
    await field.click();
    await p
      .locator(".task-row", { hasText: "Water the plants" })
      .first()
      .click({ modifiers: ["ControlOrMeta"] });
    await p
      .locator(".task-row", { hasText: "Email Sam" })
      .first()
      .click({ modifiers: ["ControlOrMeta"] });
    assert.equal(await p.evaluate(() => document.activeElement?.id), "inline-task-input");
    await p.keyboard.press("ControlOrMeta+c");
    await p.locator("#selection-count", { hasText: "Copied 2 items" }).waitFor();
    assert.deepEqual(
      (await copied()).map((item) => item.text.split("\n").sort()),
      [["- Email Sam", "- Water the plants"]],
    );
    // Text selected in the field itself is what Copy means there.
    await field.fill("draft");
    await field.selectText();
    assert.equal(
      await field.evaluate((input) => {
        const event = new KeyboardEvent("keydown", {
          key: "c",
          metaKey: true,
          ctrlKey: true,
          bubbles: true,
          cancelable: true,
        });
        return input.dispatchEvent(event);
      }),
      true,
    );
    assert.deepEqual(await copied(), []);
    await field.fill("");
    await p.evaluate(() => document.activeElement.blur());
    await p.keyboard.press("Escape");

    // An image that can't be read never stops the text being copied.
    await p.evaluate(() =>
      window.orbit.copy({ text: "- One\n- Two", photos: ["11111111-1111-4111-8111-111111111111"], list: true }),
    );
    assert.deepEqual(await copied(), [{ text: "- One\n- Two", types: ["text/plain"] }]);

    // Ctrl+E opens what was just added, with the cursor still in the add field.
    await field.fill("Book the vet");
    await field.press("Enter");
    await p.getByRole("checkbox", { name: "Complete Book the vet", exact: true }).waitFor();
    await p.keyboard.press("ControlOrMeta+e");
    const title = p.locator("#task-form textarea[name=title]");
    await title.waitFor();
    assert.equal(await title.inputValue(), "Book the vet");

    // An image pasted into the editor is saved with the task.
    await title.evaluate(async (input) => {
      const canvas = document.createElement("canvas");
      canvas.width = canvas.height = 40;
      canvas.getContext("2d").fillRect(0, 0, 40, 40);
      const blob = await new Promise((done) => canvas.toBlob(done, "image/png"));
      const clipboardData = new DataTransfer();
      clipboardData.items.add(new File([blob], "shot.png", { type: "image/png" }));
      input.dispatchEvent(new ClipboardEvent("paste", { clipboardData, bubbles: true, cancelable: true }));
    });
    await p.locator("#task-photos img").waitFor();
    await p.locator("#task-form").getByRole("button", { name: "Save", exact: true }).click();
    await p.waitForFunction(() => rows("tasks").find((task) => task.title === "Book the vet")?.photos?.length === 1);
    // Several tasks copied with an image stay a list: no lone image for apps to paste instead.
    await p
      .locator(".task-row", { hasText: "Book the vet" })
      .first()
      .click({ modifiers: ["ControlOrMeta"] });
    await p
      .locator(".task-row", { hasText: "Email Sam" })
      .first()
      .click({ modifiers: ["ControlOrMeta"] });
    await p.keyboard.press("ControlOrMeta+c");
    await p.locator("#selection-count", { hasText: "Copied 2 items" }).waitFor();
    const [list] = await copied();
    assert.deepEqual([...list.types].sort(), ["text/html", "text/plain"]);
    await p.evaluate(() => document.activeElement.blur());
    await p.keyboard.press("Escape");

    // The length at which a capture becomes a note is the person's choice.
    const twelve = "ask the landlord about painting the hallway and fixing that broken window latch";
    await field.fill(twelve);
    await p.locator("#inline-add-form.note-form").waitFor();
    await field.fill("");
    await p.evaluate(() => openSettingsSection("quick-add-settings"));
    await p.locator("[data-page=settings]").first().click();
    await p.getByRole("combobox", { name: "Long text becomes a note" }).click();
    await p.getByRole("option", { name: "After 25 words", exact: true }).click();
    await p.waitForFunction(() => rows("preferences").some((record) => record.noteWords === 25));
    await p.locator('[data-page="today"]').click();
    await field.fill(twelve);
    assert.equal(await p.locator("#inline-add-form.note-form").count(), 0);
    await field.fill("");

    // Searching tasks keeps every letter and the cursor while the list catches up.
    await p.locator('[data-page="tasks"]').click();
    await p.locator("#task-search").click();
    await p.keyboard.type("email", { delay: 60 });
    await p.locator(".task-row", { hasText: "Water the plants" }).waitFor({ state: "detached" });
    assert.equal(await p.locator(".task-row", { hasText: "Email Sam" }).count(), 1);
    await p.keyboard.type(" sam");
    assert.equal(await p.locator("#task-search").inputValue(), "email sam");
    assert.deepEqual(errors, []);
    console.log("PASS: copy a selection, edit the last item, editor images, note length, streaks and long titles");
  } finally {
    await app.close();
    fs.rmSync(folder, { recursive: true, force: true });
  }
})().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
