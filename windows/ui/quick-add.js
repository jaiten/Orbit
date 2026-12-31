// The single Add entry point: header "+ Add", Ctrl+N and the tray.
// One text field; the chip shows what will be created before saving.
let quickContext = { defaultDate: null, listID: null };

// Images pasted into quick add or the bottom bar wait here, shown as thumbnails, until the item is added.
// They are stored like note photos (one JPEG each, synced with the task), so notes and tasks can both hold them.
let capturePhotos = [];
// Whether the add bar was typed in since the last add (Ctrl+Z then belongs to its text; see shortcuts.js).
let captureEdited = false;
/** What an image added without any words is called. */
const IMAGE_TITLE = "Image";
function capturePhotoStrip() {
  if (!capturePhotos.length) return "";
  const count = capturePhotos.length === 1 ? "1 image" : `${capturePhotos.length} images`;
  return `${capturePhotos
    .map(
      (photo) =>
        `<span class="capture-photo"><img src="orbit://app/photos/${esc(photo.id)}.jpg" alt="Pasted image" draggable="false" /><button type="button" data-capture-photo-remove="${esc(photo.id)}" aria-label="Remove image" title="Remove image">×</button></span>`,
    )
    .join("")}<span class="capture-photo-count secondary">${count} will be added</span>`;
}
function refreshCapturePhotos() {
  document.querySelectorAll("[data-capture-photos]").forEach((holder) => {
    holder.innerHTML = capturePhotoStrip();
    holder.hidden = !capturePhotos.length;
  });
}
const imageFiles = (files) => [...(files || [])].filter((file) => file.type.startsWith("image/"));
/** Stores images and hands each to `add`; `count` says how many the item already has (12 at most). */
async function storeImages(files, count, add) {
  try {
    for (const file of files) {
      if (count() >= 12) throw Error("An item can have up to 12 images.");
      if (file.size > 25000000) throw Error("Choose an image smaller than 25 MB.");
      add(await api.addNotePhoto(new Uint8Array(await file.arrayBuffer())));
    }
  } catch (error) {
    showNotice(error.message);
  }
}
/** Paste handler for the add fields: images join the draft, text pastes as usual. */
async function pasteCapturePhotos(event) {
  const files = imageFiles(event.clipboardData?.files);
  if (!files.length) return;
  event.preventDefault();
  await storeImages(
    files,
    () => capturePhotos.length,
    (photo) => capturePhotos.push(photo),
  );
  refreshCapturePhotos();
}
document.addEventListener("click", (event) => {
  const remove = event.target.closest("[data-capture-photo-remove]");
  if (!remove) return;
  capturePhotos = capturePhotos.filter((photo) => photo.id !== remove.dataset.capturePhotoRemove);
  refreshCapturePhotos();
});
/** Hands the pasted images to the item being saved; a note places them after its text. */
function takeCapturePhotos(position = null) {
  const photos = capturePhotos.map((photo) => ({
    id: photo.id,
    contentType: "image/jpeg",
    ...(position === null ? {} : { position: String(position), wrap: "inline" }),
  }));
  capturePhotos = [];
  refreshCapturePhotos();
  return photos;
}

function quickAddContext() {
  if (page === "tasks")
    return {
      defaultDate: ["week", "today"].includes(taskScope)
        ? today()
        : taskScope === "future"
          ? OrbitHabits.addDays(today(), 1)
          : "undated",
      listID: taskScope === "someday" ? SOMEDAY : selectedList,
    };
  if (page === "lists") return { defaultDate: "undated", listID: selectedList };
  if (page === "calendar" && calendarDay && calendarDay !== today()) return { defaultDate: calendarDay, listID: null };
  return { defaultDate: null, listID: null };
}

function openQuickAdd(context = quickAddContext()) {
  quickContext = context;
  const f = $("#quick-add-form");
  f.reset();
  f.elements.text.value = inlineDraft;
  updateQuickPreview();
  refreshCapturePhotos();
  openDialog($("#quick-add-dialog"));
  if (page === "calendar") f.querySelector("details.capture-options")?.setAttribute("open", "");
  f.elements.text.focus();
}

function parseCapture(text, date) {
  const tags = OrbitSomedayRules.tags(OrbitPlanning.expand(text, captureRules().shortcuts));
  const conditional = tags.size > 0 && somedayRules().some((rule) => tags.has(rule.tag));
  const parsed = OrbitPlanning.parse(text, date, plannerNow(), { ...captureRules(), conditional });
  if (page === "habits" && parsed.kind !== "habit")
    return {
      ...parsed,
      kind: "habit",
      schedule: { weekly: "WEEKLY", monthly: "MONTHLY" }[parsed.repeat] || "DAILY",
    };
  return parsed;
}
/**
 * Ctrl+Shift+Enter: the capture becomes one task, however long. Date and time words count only when they
 * close the text ("… call the bank friday"); words like "on monday" in the middle of a long thought are part
 * of the task, which stays on the day being viewed. It never becomes a habit.
 */
function forcedTaskParse(text, date) {
  const flat = OrbitPlanning.expand(String(text).replace(/\s+/g, " ").trim(), captureRules().shortcuts);
  const parsed = parseCapture(flat, date);
  const lower = flat.toLowerCase();
  const trailing = parsed.kind === "task" && !!parsed.title && lower.startsWith(parsed.title.toLowerCase());
  if (trailing) return parsed;
  // Where an undated "x" would go on this page, keeping the whole text as the title.
  const base = parseCapture("x", date);
  const tags = OrbitSomedayRules.tags(flat);
  const conditional = tags.size > 0 && somedayRules().some((rule) => tags.has(rule.tag));
  return conditional
    ? { ...base, kind: "task", title: flat, date: null, time: null, schedule: null, someday: true, list: null }
    : { ...base, kind: "task", title: flat, time: null, schedule: null, list: null };
}
/** Where a saved capture went, when that is not on the page in front of you: "Added to Fri, Nov 27". */
function captureReceipt(task) {
  if (!task) return "";
  const day = taskDate(task);
  if (task.listID === SOMEDAY && !day) {
    // A tag whose rule is on today brings it straight to Today: say so (on Today itself it just appears).
    const active = activeSomedayTags(today());
    if ([...OrbitSomedayRules.tags(task.title || "")].some((tag) => active.has(tag)))
      return page === "today" ? "" : "Showing on Today";
    // A Someday item needs no note under the bar (it read as if an @rule had gone wrong).
    return "";
  }
  if (!day) return "";
  const visible =
    page === "today" ? OrbitPlanner.onDay(planItem(task), today()) : page === "calendar" ? day === calendarDay : true;
  if (visible) return "";
  const label =
    day === OrbitHabits.addDays(today(), 1)
      ? "Tomorrow"
      : localDay(day).toLocaleDateString([], { weekday: "short", month: "short", day: "numeric" });
  return `Added to ${label}${task.hasTime ? " · " + calendarTime(task.dueDate) : ""}`;
}
/**
 * The chip for a capture: "Someday" becomes "Today" when the task's @tag has a rule that's on today,
 * since the task then shows on Today straight away.
 */
function describeCapture(result) {
  const text = OrbitPlanning.describe(result, plannerNow(), undefined, { hour12: clockHour12() });
  if (!text.startsWith("Someday") || result.kind !== "task") return text;
  const tags = OrbitSomedayRules.tags(result.title || "");
  if (!tags.size) return text;
  const active = activeSomedayTags(today());
  return [...tags].some((tag) => active.has(tag)) ? text.replace(/^Someday/, "Today") : text;
}
/** "Rule @office · Shows on Office day" when a task's @tag has a Someday rule, so it's clear the rule decides. */
function ruleChip(result) {
  return result.kind === "task" ? OrbitSomedayRules.chip(result.title || "", somedayRules()) : "";
}
function quickParse(text = $("#quick-add-form").elements.text.value) {
  return keptWhole(parseCapture(text, quickContext.defaultDate));
}
/** Adding straight into a category, "Shopping: milk, eggs" stays one task: a category can't hold another. */
function keptWhole(result, listID = quickContext.listID) {
  if (!result.steps?.length || !listID || listID === SOMEDAY) return result;
  return { ...result, title: `${result.title}: ${result.steps.join(", ")}`, steps: [] };
}

function contextListName() {
  if (quickContext.listID === SOMEDAY) return "Someday";
  return rows("lists").find((l) => l.id === quickContext.listID)?.name ?? null;
}

function updateQuickPreview() {
  // Long text becomes a note here too; the dialog says so in its heading.
  const asNote = makesNote($("#quick-add-form").elements.text.value);
  const eyebrow = $("#quick-add-form .eyebrow");
  if (eyebrow.textContent !== (asNote ? "New note" : "Quick add")) {
    eyebrow.textContent = asNote ? "New note" : "Quick add";
    if (!reducedMotion()) eyebrow.animate([{ opacity: 0, transform: "translateY(4px)" }, { opacity: 1 }], spring());
  }
  $("#quick-add-form").classList.toggle("note-form", asNote);
  if (asNote) return showChip($("#quick-add-preview"), "Note · Notes");
  const result = quickParse();
  let text = describeCapture(result);
  const listName = contextListName();
  if (text && result.kind === "task" && !result.someday && !result.list && listName) text += " · " + listName;
  if (text && quickContext.listID === SOMEDAY && result.kind === "task" && !result.date) text = "Someday";
  const suggestion = text && suggestedCategory(result);
  if (suggestion) text += " · " + suggestion.name;
  const rule = text && ruleChip(result);
  if (rule) text += " · " + rule;
  if (text && result.kind === "task" && learnedProgress(result.title) === "auto") text += " · Start & finish";
  showChip($("#quick-add-preview"), text);
}

/**
 * The chip says what will be created ("Task · Tomorrow · 6:00 PM"). Its segments fade in and out as
 * you type and its width springs, like the website. textContent stays the plain phrase for tests and
 * screen readers.
 */
function showChip(chip, text) {
  const before = chip.hidden ? 0 : chip.getBoundingClientRect().width;
  const old = [...chip.querySelectorAll(".part")].map((p) => p.dataset.part);
  chip.hidden = !text;
  chip.setAttribute("aria-label", text);
  chip.replaceChildren(
    ...text
      .split(" · ")
      .filter(Boolean)
      .flatMap((part, i) => {
        const span = document.createElement("span");
        span.className = "part";
        span.dataset.part = part;
        span.textContent = part;
        if (!old.includes(part) && !reducedMotion())
          span.animate(
            [
              { opacity: 0, transform: "translateY(6px)" },
              { opacity: 1, transform: "none" },
            ],
            spring("ui"),
          );
        if (i === 0) return [span];
        const dot = document.createElement("span");
        dot.className = "sep";
        dot.textContent = " · ";
        return [dot, span];
      }),
  );
  const after = chip.hidden ? 0 : chip.getBoundingClientRect().width;
  if (before && after && Math.abs(before - after) > 1 && !reducedMotion())
    chip.animate([{ width: before + "px" }, { width: after + "px" }], spring("ui"));
}

/** Finds a list by name (ignoring case) or prepares a new one. */
function listNamed(name) {
  const existing = rows("lists").find(
    (l) => l.id !== SOMEDAY && l.kind !== "notes" && l.name.toLowerCase() === name.toLowerCase(),
  );
  if (existing) return { id: existing.id, change: null };
  const list = {
    id: crypto.randomUUID(),
    name,
    kind: "tasks",
    color: "sage",
    sortOrder: rows("lists").length,
    updatedAt: Date.now(),
  };
  return { id: list.id, change: { key: "lists/" + list.id, payload: list } };
}

/** A category suggested from earlier tasks with similar titles, when nothing else files the task. */
function suggestedCategory(result, listID = quickContext.listID) {
  if (result.kind !== "task" || result.someday || result.list || result.steps?.length || listID || !result.title)
    return null;
  const categories = taskCategories();
  const known = new Set(categories.map((c) => c.id));
  // Tasks with no category count too, so a word they share as often never files the task.
  const history = rows("tasks")
    .filter((t) => !t.isNote && !t.deleted && (!t.listID || known.has(t.listID)))
    .map((t) => ({ title: t.title, category: known.has(t.listID) ? t.listID : null }));
  const id = OrbitPlanner.suggestCategory(result.title, history);
  return categories.find((c) => c.id === id) || null;
}
/** Turns a parse result into records. Returns the created item for "More details…". */
function quickRecords(result) {
  result = keptWhole(result);
  const now = Date.now();
  if (result.kind === "habit") {
    const habit = {
      id: crypto.randomUUID(),
      title: result.title,
      frequencyRule: result.schedule,
      target: 1,
      color: nextHabitColor(),
      icon: "automatic",
      reminderMinutes: result.time,
      nudgeMinutes: null,
      createdAt: now,
      updatedAt: now,
    };
    return { habit, changes: [{ key: "habits/" + habit.id, payload: habit }] };
  }
  const extra = [];
  let listID = quickContext.listID;
  if (result.list) {
    const list = listNamed(result.list);
    listID = list.id;
    if (list.change) extra.push(list.change);
  }
  listID = listID || suggestedCategory(result, listID)?.id || null;
  if (result.someday) listID = SOMEDAY;
  if (listID === SOMEDAY && result.date) listID = null;
  const task = {
    ...newTask(result.title, result.date),
    listID,
    subtasks: (result.steps || []).map((title) => ({ id: crypto.randomUUID(), title, completed: false })),
  };
  if (result.deadline) task.deadline = result.deadline;
  if (result.repeat && listID !== SOMEDAY)
    Object.assign(task, { repeat: result.repeat, repeatEvery: result.every || 1 });
  // Start & finish, learned from similar earlier tasks (or a rule word): on from the second time.
  if (learnedProgress(result.title) === "auto") task.progressTracking = true;
  if (result.time !== null && result.date) {
    const due = new Date(result.date + "T00:00:00");
    due.setHours(Math.floor(result.time / 60), result.time % 60, 0, 0);
    Object.assign(task, { hasTime: true, dueDate: due.getTime() });
    if (result.duration) task.durationMinutes = result.duration;
  }
  // On Today a closed category opens for a task added to it, so what was typed is in view.
  if (page === "today" && listID && listID !== SOMEDAY && taskDate(task) <= today()) openGroups.add(listID);
  return { task, extra };
}

$("#quick-add-form").elements.text.oninput = updateQuickPreview;
$("#quick-add-form").elements.text.addEventListener("paste", (event) => void pasteCapturePhotos(event));
attachShortcuts($("#quick-add-form").elements.text);
$("#quick-add-form").elements.text.addEventListener("keydown", (event) => {
  if (event.key === "Enter" && primaryModifier(event) && event.shiftKey && !event.isComposing) {
    event.preventDefault();
    forceTask = true;
    $("#quick-add-form").requestSubmit();
  }
});
$("#quick-add-form").onsubmit = (e) => {
  e.preventDefault();
  const forced = forceTask;
  forceTask = false;
  const typed = $("#quick-add-form").elements.text.value;
  const text = typed.trim() || !capturePhotos.length ? typed : IMAGE_TITLE;
  if (!forced && makesNote(text)) {
    action(async () => {
      const photos = takeCapturePhotos(text.trim().length);
      await saveTasks([
        { ...newTask("", null), isNote: true, notes: text.trim(), ...(photos.length ? { photos } : {}) },
      ]);
      inlineDraft = "";
      $("#quick-add-dialog").close();
    });
    return;
  }
  const result = forced ? forcedTaskParse(text, quickContext.defaultDate) : quickParse(text);
  if (!result.title) return;
  action(async () => {
    const records = quickRecords(result);
    if (records.task && capturePhotos.length) records.task.photos = takeCapturePhotos();
    if (records.habit) await api.batch(records.changes);
    else await saveTasks([records.task], records.extra);
    inlineDraft = "";
    $("#quick-add-dialog").close();
    const receipt = captureReceipt(records.task);
    if (receipt) showNotice(receipt, { dismissAfter: 4000 });
  });
};
/**
 * The full editor for a capture: a habit, or a task with its date, time and options already open.
 * Used by "More details…" and by the calendar button beside the writing bar.
 */
function openCaptureDetails(text) {
  const result = parseCapture(text, quickContext.defaultDate);
  if (result.kind === "habit") {
    openHabit(null, { title: result.title, frequencyRule: result.schedule, reminderMinutes: result.time });
    afterCaptureSave = () => {
      inlineDraft = "";
    };
    return;
  }
  const { task } = quickRecords(result.title ? result : { ...result, title: "" });
  if (capturePhotos.length) task.photos = takeCapturePhotos();
  openTask(null, task.localDate ?? "", task, { expanded: true });
  afterCaptureSave = () => {
    inlineDraft = "";
  };
}
$("#quick-add-details").onclick = () => {
  const text = $("#quick-add-form").elements.text.value;
  $("#quick-add-dialog").close();
  openCaptureDetails(text);
};

// Preserve the current inline draft across sync renders and page changes.
let inlineDraft = "";
let inlineNoteTitle = "";
/** Outside Notes, a long capture becomes a note (Notes' own bar always writes one). */
const captureBecomesNote = (text) =>
  page !== "lists" && (makesNote(text) || (!!inlineNoteTitle && !!String(text).trim()));
/** The header a capture grows when it becomes a note: where it goes, and an optional title. */
function captureNoteHead(visible) {
  const section = quickAddContext().listID;
  const name =
    section && rows("lists").some((l) => l.id === section && l.kind === "notes") ? sectionName(section) : "Notes";
  return `<div class="capture-note-head" ${visible ? "" : "hidden"}><span class="capture-note-where">${icon(ICONS.compose)}New note · ${esc(name)}</span><input id="inline-note-title" class="capture-note-title" placeholder="Title" aria-label="Note title" maxlength="500" value="${esc(inlineNoteTitle)}" tabindex="${visible ? 0 : -1}" /><span class="capture-note-hint">${shortcutLabel("Ctrl+Enter to save · Ctrl+Shift+Enter for a task")}</span></div>`;
}
/**
 * Switches the capture between a one-line task bar and a note card. The text field is never replaced,
 * so focus, the caret and typing carry straight on; the card unfolds around it with a spring, as if the
 * note page had been waiting underneath.
 */
function captureNoteMode(form, on) {
  if (form.classList.contains("note-form") === on) return;
  const field = form.querySelector(".add-field"),
    head = form.querySelector(".capture-note-head");
  const before = field.getBoundingClientRect().height;
  form.classList.toggle("note-form", on);
  head.hidden = !on;
  form.querySelector("#inline-note-title").tabIndex = on ? 0 : -1;
  form.querySelector("#inline-task-input").setAttribute("aria-label", on ? "Note text" : "New task");
  const after = field.getBoundingClientRect().height;
  if (reducedMotion() || Math.abs(after - before) < 2) return;
  field.animate([{ height: before + "px" }, { height: after + "px" }], {
    ...spring("ui"),
    easing: "cubic-bezier(.2,.9,.25,1.12)",
  });
  field.animate(
    on
      ? [{ boxShadow: "0 0 0 0 transparent", transform: "translateY(4px)" }, { transform: "none" }]
      : [{ transform: "translateY(-2px)" }, { transform: "none" }],
    { duration: 260, easing: "ease-out" },
  );
  if (on)
    head.animate(
      [
        { opacity: 0, transform: "translateY(10px)", filter: "blur(3px)" },
        { opacity: 1, transform: "none", filter: "none" },
      ],
      { duration: 300, delay: 40, easing: "cubic-bezier(.2,.8,.2,1)", fill: "backwards" },
    );
}
let inlineFocusGeneration = 0;
/** Set by Ctrl+Shift+Enter: the next save adds a task even if the text would make a note. */
let forceTask = false;
document.addEventListener(
  "pointerdown",
  (event) => {
    if (!event.target.closest("#inline-add-form")) inlineFocusGeneration++;
  },
  true,
);
/**
 * After an add, the capture bar takes focus back for the next item. With Settings → "Hide quick add until I
 * type" on, an emptied bar lets go instead, so it hides again; typing anywhere brings it back (startTyping).
 */
function refocusCapture(field) {
  if (!field) return;
  if (document.documentElement.dataset.captureHidden !== "true") return field.focus();
  // A draft typed while the save was finishing keeps its focus.
  if (!field.value && document.activeElement === field) field.blur();
}
/** The overlap warning on screen and the text it is about, so a redraw of the page (a sync) keeps it. */
let overlapWarning = null;
function bindInlineCapture() {
  const form = $("#inline-add-form");
  if (!form) return;
  const input = $("#inline-task-input");
  input.addEventListener("paste", (event) => void pasteCapturePhotos(event));
  let allowOverlap = false;
  const preview = () => {
    allowOverlap = false;
    if (overlapWarning?.draft !== input.value) overlapWarning = null;
    $("#inline-overlap").hidden = !overlapWarning;
    $("#inline-overlap-text").textContent = overlapWarning?.text || "";
    inlineDraft = input.value;
    const parsed = parseCapture(inlineDraft, quickAddContext().defaultDate);
    const section = quickAddContext().listID;
    const asNote = captureBecomesNote(inlineDraft);
    captureNoteMode(form, asNote);
    form.classList.toggle("has-text", !!inlineDraft.trim());
    // On Notes, the bottom bar always writes a note; elsewhere the note card says so itself.
    const text =
      !inlineDraft.trim() || asNote
        ? ""
        : page === "lists"
          ? "Note · " + (section ? sectionName(section) : "Notes")
          : [
              describeCapture(parsed),
              suggestedCategory(parsed, quickAddContext().listID)?.name,
              ruleChip(parsed),
              parsed.kind === "task" && learnedProgress(parsed.title) === "auto" ? "Start & finish" : "",
            ]
              .filter(Boolean)
              .join(" · ");
    showChip($("#inline-preview"), text);
    const hint = form.querySelector(".capture-note-hint");
    if (hint && asNote && page !== "lists") {
      const forced = forcedTaskParse(
        [inlineNoteTitle.trim(), inlineDraft].filter(Boolean).join(" "),
        quickAddContext().defaultDate,
      );
      const where = OrbitPlanning.describe(forced, plannerNow(), undefined, { hour12: clockHour12() }).replace(
        /^Task · /,
        "",
      );
      hint.textContent = `${shortcutLabel("Ctrl+Enter to save · Ctrl+Shift+Enter for a task")}${where ? " (" + where + ")" : ""}`;
    }
    if (inlineDraft) captureReceiptNote = { text: "", at: 0 };
    $("#inline-receipt").textContent = recentReceipt();
  };
  input.oninput = () => {
    captureEdited = true;
    preview();
  };
  attachShortcuts(input);
  OrbitAutocorrect.attach(input);
  const title = $("#inline-note-title");
  OrbitAutocorrect.attach(title);
  title.oninput = () => {
    inlineNoteTitle = title.value;
  };
  title.onkeydown = (event) => {
    if (event.key === "Enter" && !event.isComposing) {
      event.preventDefault();
      if (primaryModifier(event)) form.requestSubmit();
      else input.focus();
    } else if (event.key === "ArrowDown") {
      event.preventDefault();
      input.focus();
    }
  };
  // Return adds; Shift+Return starts a new line (which makes a note); Return on an empty field leaves it.
  // Once the capture is a note card, Return is a new line and Ctrl+Return saves.
  // Ctrl+Shift+Return always adds a task, however long the text.
  input.onkeydown = (event) => {
    if (event.key !== "Enter" || event.isComposing) return;
    if (primaryModifier(event) && event.shiftKey) {
      event.preventDefault();
      if (!input.value.trim()) return;
      inlineFocusGeneration++;
      forceTask = true;
      form.requestSubmit();
      return;
    }
    if (form.classList.contains("note-form") && !primaryModifier(event)) return;
    if (event.shiftKey && !primaryModifier(event)) return;
    event.preventDefault();
    inlineFocusGeneration++;
    if (!input.value.trim() && !capturePhotos.length) input.blur();
    else form.requestSubmit();
  };
  preview();
  $("#inline-dictate").onclick = async () => {
    // Tasks and habits: voice capture, which reads each thing said. A note being written: system dictation.
    if (!makesNote(input.value)) return openVoice();
    input.focus();
    if (isMac) {
      showNotice("Press the microphone key or your macOS Dictation shortcut, then review your draft.");
      return;
    }
    try {
      await api.dictate();
      showNotice("Speak into Windows voice typing, then review your draft and press Enter to add it.");
    } catch (error) {
      showNotice(error.message);
    }
  };
  $("#inline-save-overlap").onclick = () => {
    allowOverlap = true;
    form.requestSubmit();
  };
  form.onsubmit = (event) => {
    event.preventDefault();
    const focusRequest = ++inlineFocusGeneration,
      capturePage = page;
    const forced = forceTask,
      typed = input.value;
    forceTask = false;
    captureEdited = false;
    // Pasted images with no words are a task of their own (on Notes, a page).
    const words = input.value.trim() || (capturePhotos.length ? IMAGE_TITLE : "");
    if (!words) return input.blur();
    if (!forced && (page === "lists" || captureBecomesNote(input.value))) {
      const captured = input.value;
      const title = inlineNoteTitle.trim(),
        body = captured.trim();
      const photos = takeCapturePhotos(body.length);
      const note = { ...newTask(title, null), isNote: true, notes: body, ...(photos.length ? { photos } : {}) };
      // A note goes to the open note section, or to General; never into a task category.
      const section = quickAddContext().listID;
      note.listID = section && rows("lists").some((l) => l.id === section && l.kind !== "tasks") ? section : null;
      // Never write into a locked section without its password; the text stays in the field meanwhile.
      if (note.listID && OrbitLocks.sectionSealed(note.listID)) {
        void OrbitLocks.unlock().then((ok) => ok && form.requestSubmit());
        return;
      }
      // Clear immediately, keeping a snapshot until local persistence acknowledges it.
      // A second Return can dismiss capture while the first save is still finishing.
      input.value = "";
      inlineDraft = "";
      inlineNoteTitle = "";
      $("#inline-note-title").value = "";
      preview();
      void (async () => {
        try {
          await saveTasks([note]);
          await load(true);
        } catch (error) {
          const current = $("#inline-task-input");
          inlineNoteTitle ||= title;
          capturePhotos = [...photos, ...capturePhotos];
          refreshCapturePhotos();
          inlineDraft = [captured, current?.value].filter(Boolean).join("\n");
          if (current) {
            current.value = inlineDraft;
            current.dispatchEvent(new Event("input", { bubbles: true }));
          }
          showNotice(error.message);
        } finally {
          if (focusRequest === inlineFocusGeneration && capturePage === page) refocusCapture($("#inline-task-input"));
        }
      })();
      return;
    }
    // A forced task keeps all its words on one line; a note title typed above them leads.
    const result = forced
      ? forcedTaskParse([inlineNoteTitle.trim(), words].filter(Boolean).join(" "), quickAddContext().defaultDate)
      : parseCapture(words, quickAddContext().defaultDate);
    if (!result.title) return;
    quickContext = quickAddContext();
    const records = quickRecords(result);
    if (!allowOverlap && records.task?.hasTime) {
      const start = records.task.dueDate,
        end = start + records.task.durationMinutes * 60000;
      const overlaps = rows("tasks").filter(
        (task) =>
          task.hasTime &&
          task.dueDate &&
          !task.completedAt &&
          start < task.dueDate + task.durationMinutes * 60000 &&
          task.dueDate < end,
      );
      // Return again (with nothing changed) adds it anyway; editing the text hides the warning.
      if (overlaps.length && !overlapWarning) {
        overlapWarning = {
          draft: input.value,
          text: "Overlaps: " + overlaps.map((task) => task.title).join(", ") + ". Press Enter again to add it.",
        };
        $("#inline-overlap").hidden = false;
        $("#inline-overlap-text").textContent = overlapWarning.text;
        return;
      }
    }
    overlapWarning = null;
    form.querySelector('button[type="submit"]').disabled = true;
    if (records.task && capturePhotos.length) records.task.photos = takeCapturePhotos();
    void action(async () => {
      if (records.habit) await api.batch(records.changes);
      else await saveTasks([records.task], records.extra);
      // Anything typed for the next task while this one was saving stays.
      if (inlineDraft === typed) inlineDraft = "";
      if (forced) {
        input.value = "";
        inlineNoteTitle = "";
        $("#inline-note-title").value = "";
        preview();
      }
    }).then(() => {
      const current = $("#inline-task-input");
      if (current) {
        if (focusRequest === inlineFocusGeneration && capturePage === page) refocusCapture(current);
        // No success message: the cleared field is the confirmation. Only failures are reported.
        $("#inline-receipt").textContent = inlineDraft
          ? "Could not add this item. Your draft is still here."
          : captureReceipt(records.task);
        captureReceiptNote = { text: $("#inline-receipt").textContent, at: Date.now() };
      }
      $('#inline-add-form button[type="submit"]')?.removeAttribute("disabled");
    });
  };
}
