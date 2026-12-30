// Task, habit, password and review dialogs. Their markup lives in index.html.
let afterCaptureSave = () => {};
let taskDraft = null;
/** Opens the task editor for an existing task, or a new one prefilled from `draft`. */
// The task's images: thumbnails with Copy (to paste anywhere) and Remove.
let taskPhotoDraft = [],
  taskOpening = 0;
function renderTaskPhotos() {
  const holder = $("#task-photos");
  holder.hidden = !taskPhotoDraft.length;
  holder.innerHTML = taskPhotoDraft
    .map(
      (photo) =>
        `<figure class="task-photo"><img src="orbit://app/photos/${esc(photo.id)}.jpg" alt="Task image" draggable="false" /><figcaption><button type="button" data-task-photo-copy="${esc(photo.id)}">Copy</button><button type="button" class="danger" data-task-photo-remove="${esc(photo.id)}">Remove</button></figcaption></figure>`,
    )
    .join("");
}
$("#task-photos").onclick = (event) => {
  const copy = event.target.closest("[data-task-photo-copy]");
  if (copy)
    void api
      .copyNotePhoto(copy.dataset.taskPhotoCopy)
      .then(() => showNotice("Image copied.", { dismissAfter: 2000 }))
      .catch((error) => showNotice(error.message));
  const remove = event.target.closest("[data-task-photo-remove]");
  if (remove) {
    taskPhotoDraft = taskPhotoDraft.filter((photo) => photo.id !== remove.dataset.taskPhotoRemove);
    renderTaskPhotos();
  }
};
/** Images pasted into, dropped on or chosen in the editor join the task when it is saved. */
async function addTaskPhotos(files) {
  // Saving waits for them, so a quick Save never leaves one behind.
  const save = $("#task-form button.primary");
  const opening = taskOpening;
  save.disabled = true;
  await storeImages(
    files,
    () => taskPhotoDraft.length,
    (photo) => opening === taskOpening && taskPhotoDraft.push({ id: photo.id, contentType: "image/jpeg" }),
  );
  save.disabled = false;
  renderTaskPhotos();
}
$("#task-form").addEventListener("paste", (event) => {
  const files = imageFiles(event.clipboardData?.files);
  if (!files.length) return;
  event.preventDefault();
  void addTaskPhotos(files);
});
$("#task-form").addEventListener("dragover", (event) => {
  if ([...(event.dataTransfer?.items || [])].some((item) => item.kind === "file")) event.preventDefault();
});
$("#task-form").addEventListener("drop", (event) => {
  const files = imageFiles(event.dataTransfer?.files);
  if (!event.dataTransfer?.files.length) return;
  event.preventDefault();
  void addTaskPhotos(files);
});
$("#add-task-photo").onclick = () => $("#task-photo-file").click();
$("#task-photo-file").onchange = (event) => {
  void addTaskPhotos(imageFiles(event.target.files));
  event.target.value = "";
};
function openTask(id, date, draft = null, { expanded = false } = {}) {
  afterCaptureSave = () => {};
  $("#overlap-confirm").hidden = true;
  $("#task-form").dataset.allowOverlap = "";
  editing = rows("tasks").find((t) => t.id === id) || null;
  taskDraft = editing ? null : draft;
  const source = editing || draft;
  const f = $("#task-form");
  f.reset();
  f.elements.listID.innerHTML =
    `<option value="">No category</option><option value="${SOMEDAY}">Someday</option>` +
    taskCategories()
      .map((l) => `<option value="${esc(l.id)}">${esc(l.name)}</option>`)
      .join("");
  f.elements.listID.value = source?.listID || selectedList || "";
  const text = editing ? OrbitNotes.withoutRepeat(source.title, source.notes) : source || {};
  f.elements.title.value = text.title || "";
  requestAnimationFrame(() => fitTitleField(f.elements.title));
  f.elements.notes.value = text.notes || "";
  f.elements.date.value = editing ? taskDate(editing) || "" : (date ?? (page === "today" ? today() : ""));
  f.elements.time.value = source?.hasTime && source.dueDate ? new Date(source.dueDate).toTimeString().slice(0, 5) : "";
  f.elements.progressTracking.checked = source?.progressTracking === true;
  f.elements.duration.value = (editing ?? source)?.durationMinutes || 60;
  f.elements.priority.value = editing?.priority || 0;
  f.elements.tags.value = (source?.tags || []).join(", ");
  $("#task-steps").replaceChildren();
  $("#task-reminders").replaceChildren();
  (source?.subtasks || []).forEach(appendTaskStep);
  (source?.reminders || []).forEach(appendTaskReminder);
  taskOpening++;
  taskPhotoDraft = [...(source?.photos || [])];
  renderTaskPhotos();
  f.elements.deadline.value = source?.deadline || "";
  f.elements.remindDue.checked = source?.remindDue === true;
  // The day-before reminder only makes sense with a due date.
  const syncRemindDue = () => ($(".remind-due-field").hidden = !f.elements.deadline.value);
  f.elements.deadline.onchange = syncRemindDue;
  syncRemindDue();
  f.elements.repeat.innerHTML = OrbitRepeats.CHOICES.map(
    ([value, label]) => `<option value="${value}">${label}</option>`,
  ).join("");
  // A rule this editor doesn't offer (every 3 months, from another device) stays listed as it is.
  const repeatChoice = OrbitRepeats.choice(editing);
  if (repeatChoice && !OrbitRepeats.CHOICES.some(([value]) => value === repeatChoice))
    f.elements.repeat.insertAdjacentHTML(
      "beforeend",
      `<option value="${repeatChoice}">${esc(OrbitRepeats.label(editing))}</option>`,
    );
  f.elements.repeat.value = repeatChoice;
  $("#editor-title").textContent = editing ? "Edit Task" : "New Task";
  $("#delete-task").hidden = !editing;
  $("#move-task").hidden = !editing;
  $("#task-to-calendar").hidden = !editing || !(editing.localDate || (editing.hasTime && editing.dueDate));
  f.querySelectorAll("details.capture-options").forEach((section, index) => {
    section.open =
      expanded || (index === 0 && ((!editing && page === "calendar") || !!source?.deadline || !!repeatChoice));
  });
  openDialog($("#editor"));
  rememberForm($("#editor"));
  focusTitle($("#editor"));
}

function appendTaskStep(step) {
  const row = document.createElement("div");
  row.className = "task-detail-row";
  row.dataset.step = step?.id || crypto.randomUUID();
  row.innerHTML = `<input type="checkbox" aria-label="Step complete" ${step?.completed ? "checked" : ""} />
    <input type="text" aria-label="Step title" placeholder="Step" maxlength="500" value="${esc(step?.title || "")}" />
    <button type="button" aria-label="Remove step">Remove</button>`;
  row.querySelector("button").onclick = () => row.remove();
  $("#task-steps").append(row);
  return row.querySelector('input[type="text"]');
}

function appendTaskReminder(at) {
  const row = document.createElement("div");
  row.className = "task-detail-row";
  const date = new Date(at);
  const time = date.toTimeString().slice(0, 5);
  row.innerHTML = `<label>Remind at<input type="datetime-local" required /></label>
    <button type="button" aria-label="Remove reminder">Remove</button>`;
  const input = row.querySelector("input");
  input.value = `${dayKey(date)}T${time}`;
  input.dataset.original = String(at);
  input.dataset.originalValue = input.value;
  row.querySelector("button").onclick = () => row.remove();
  $("#task-reminders").append(row);
  return input;
}

$("#add-task-step").onclick = () => appendTaskStep().focus();
$("#add-task-reminder").onclick = () => appendTaskReminder(Date.now() + 3600000).focus();

const minutesToTime = (minutes) =>
  Number.isInteger(minutes)
    ? `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`
    : "";
function timeToMinutes(value) {
  if (!value) return null;
  const [hours, minutes] = value.split(":").map(Number);
  return hours * 60 + minutes;
}

function updateTargetLabel() {
  const unit = { WEEKLY: "week", MONTHLY: "month" }[$("#habit-form").elements.frequency.value] || "day";
  $("#habit-target-label").textContent = `Times a ${unit}`;
}
$("#habit-form").elements.frequency.onchange = updateTargetLabel;

/** A habit repeats towards a target; a counter just adds up, so it has no schedule or target to set. */
function updateHabitKind() {
  const form = $("#habit-form");
  const kind = form.elements.kind.value;
  const counter = kind === "counter",
    avoid = kind === "avoid";
  $("#habit-schedule-fields").hidden = counter || avoid;
  $("#habit-reminder-fields").hidden = counter || avoid;
  form.elements.target.disabled = counter || avoid;
  $("#habit-kind-hint").hidden = !counter;
  $("#habit-avoid-hint").hidden = !avoid;
  $("#habit-goal-fields").hidden = !counter;
  $("#habit-editor-title").textContent =
    `${editingHabit ? "Edit" : "New"} ${counter ? "Counter" : avoid ? "Habit to Avoid" : "Habit"}`;
  $("#move-habit").hidden = !editingHabit || counter || avoid;
}
function habitPickers() {
  const form = $("#habit-form");
  $("#habit-kind-picker").innerHTML = macPicker(
    "habit-kind",
    "Type",
    [
      ["habit", "Habit"],
      ["counter", "Counter"],
      ["avoid", "Avoid (no alcohol, no snacking…)"],
    ],
    form.elements.kind.value,
  );
  $("#habit-goal-kind-picker").innerHTML = macPicker(
    "habit-goal-kind",
    "Goal is",
    [
      ["atLeast", "At least this many"],
      ["atMost", "No more than this"],
    ],
    form.elements.goalKind.value,
  );
  // Repeats: Daily, Weekly or Monthly, with how many times in the box beside it. A daily habit can
  // keep to weekdays or weekends (iPhone: How often in the habit editor).
  const rule = form.elements.frequency.value;
  const daily = !["WEEKLY", "MONTHLY"].includes(rule);
  $("#habit-frequency-picker").innerHTML = macPicker(
    "habit-frequency",
    "Repeats",
    [
      ["DAILY", "Daily"],
      ["WEEKLY", "Weekly"],
      ["MONTHLY", "Monthly"],
    ],
    daily ? "DAILY" : rule,
  );
  $("#habit-days-field").hidden = !daily;
  $("#habit-days-picker").innerHTML = daily
    ? macPicker(
        "habit-days",
        "On",
        [
          ["DAILY", "Every day"],
          ["WEEKDAYS", "Weekdays"],
          ["WEEKENDS", "Weekends"],
        ],
        rule,
      )
    : "";
  $("#habit-colour-picker").innerHTML = macPicker(
    "habit-colour",
    "Colour",
    [
      ["sage", "Sage"],
      ["lavender", "Lavender"],
      ["clay", "Coral"],
      ["honey", "Honey"],
      ["teal", "Teal"],
      ["rose", "Rose"],
      ["blue", "Blue"],
      ["plum", "Plum"],
    ],
    form.elements.color.value,
    { swatches: true },
  );
  bindPickers(
    {
      "habit-kind": (value) => {
        form.elements.kind.value = value;
        updateHabitKind();
        habitPickers();
      },
      "habit-frequency": (value) => {
        // Back to Daily keeps weekdays or weekends if the habit had them.
        const current = form.elements.frequency.value;
        form.elements.frequency.value =
          value === "DAILY" && ["WEEKDAYS", "WEEKENDS"].includes(current) ? current : value;
        updateTargetLabel();
        habitPickers();
      },
      "habit-goal-kind": (value) => {
        form.elements.goalKind.value = value;
        habitPickers();
      },
      "habit-days": (value) => {
        form.elements.frequency.value = value;
        habitPickers();
      },
      "habit-colour": (value) => {
        form.elements.color.value = value;
        habitPickers();
      },
    },
    form,
  );
}

function openHabit(id, draft = null) {
  afterCaptureSave = () => {};
  editingHabit = rows("habits").find((h) => h.id === id) || null;
  const source = editingHabit || draft;
  const f = $("#habit-form");
  f.reset();
  f.elements.title.value = source?.title || "";
  f.elements.target.value = source?.target || 1;
  f.elements.frequency.value = OrbitHabits.schedule(source || {});
  f.elements.kind.value =
    source && OrbitHabits.isCounter(source) ? "counter" : source && OrbitHabits.isAvoid(source) ? "avoid" : "habit";
  f.elements.goal.value = source?.goal || "";
  f.elements.goalKind.value = source?.goalKind === "atMost" ? "atMost" : "atLeast";
  f.elements.color.value = editingHabit?.color || draft?.color || nextHabitColor();
  // Keep the iPhone's icon choice when editing; Windows uses text-only rows.
  f.elements.icon.value = source?.icon || "automatic";
  f.elements.reminderTime.value = minutesToTime(source?.reminderMinutes);
  f.elements.nudgeTime.value = minutesToTime(source?.nudgeMinutes);
  updateTargetLabel();
  habitPickers();
  $("#delete-habit").hidden = !editingHabit;
  updateHabitKind();
  openDialog($("#habit-editor"));
  rememberForm($("#habit-editor"));
  focusTitle($("#habit-editor"));
}

async function moveItem(entity, source) {
  await api.batch(OrbitConversions.convert(entity, source, rows("habit_logs"), today()));
  $("#editor").close();
  $("#habit-editor").close();
}

// Closing an editor with Esc, × or a click outside asks first when something in it was changed.
/** Everything filled in on an editor's form, as one comparable text. */
const formContents = (dialog) =>
  JSON.stringify([
    [...dialog.querySelector("form").elements]
      .filter((field) => field.matches("input:not([type=file]), textarea, select"))
      .map((field) => (field.type === "checkbox" ? field.checked : field.value)),
    dialog.id === "editor" ? taskPhotoDraft.map((photo) => photo.id) : [],
  ]);
function rememberForm(dialog) {
  dialog.dataset.contents = formContents(dialog);
}
function closeEditor(dialog) {
  if (!["editor", "habit-editor"].includes(dialog.id) || formContents(dialog) === dialog.dataset.contents)
    return dialog.close();
  const ask = $("#unsaved-dialog");
  $("#save-changes").onclick = () => {
    ask.close();
    dialog.querySelector("form").requestSubmit();
  };
  $("#discard-changes").onclick = () => {
    ask.close();
    dialog.close();
  };
  ask.showModal();
  $("#save-changes").focus();
}
document.querySelectorAll("[data-close]").forEach((b) => (b.onclick = () => closeEditor(b.closest("dialog"))));
for (const id of ["editor", "habit-editor"])
  $("#" + id).addEventListener("keydown", (event) => {
    // An open picker, calendar or menu inside the editor takes Esc first.
    if (event.key !== "Escape" || event.defaultPrevented || event.isComposing) return;
    if (event.currentTarget.querySelector(".mac-picker[open], #row-menu:not([hidden]), :popover-open")) return;
    event.preventDefault();
    closeEditor(event.currentTarget);
  });

/** What the task editor's form says, over task `t`; `day` and `due` are its planned day and time. */
function taskFromForm(t, day, due) {
  const f = $("#task-form");
  const saved = {
    ...t,
    title: f.elements.title.value.trim(),
    notes: f.elements.notes.value,
    listID: f.elements.listID.value || null,
    localDate: day || null,
    hasTime: due !== null,
    dueDate: due,
    progressTracking: f.elements.progressTracking.checked
      ? true
      : t.progressTracking === true
        ? false
        : t.progressTracking,
    startedAt: f.elements.progressTracking.checked ? t.startedAt : null,
    durationMinutes: Number(f.elements.duration.value) || 30,
    priority: Number(f.elements.priority.value),
    tags:
      f.elements.tags.value === (t.tags || []).join(", ")
        ? t.tags || []
        : [
            ...new Set(
              f.elements.tags.value
                .split(",")
                .map((tag) => tag.trim())
                .filter(Boolean),
            ),
          ].sort(),
    subtasks: [...f.querySelectorAll("[data-step]")]
      .map((row) => ({
        id: row.dataset.step,
        title: row.querySelector('input[type="text"]').value.trim(),
        completed: row.querySelector('input[type="checkbox"]').checked,
      }))
      .filter((step) => step.title),
    reminders: [...$("#task-reminders").querySelectorAll("input")].map((input) =>
      // Untouched reminders keep their distance from the time when the task moves.
      input.value === input.dataset.originalValue
        ? Number(input.dataset.original) + (due && t.dueDate ? due - t.dueDate : 0)
        : new Date(input.value).getTime(),
    ),
    updatedAt: Date.now(),
  };
  // Pasted images: whatever is left in the strip (Remove takes one out).
  if (taskPhotoDraft.length) saved.photos = taskPhotoDraft;
  else delete saved.photos;
  // A due date is optional and separate from the day the task is planned for.
  if (f.elements.deadline.value) saved.deadline = f.elements.deadline.value;
  else delete saved.deadline;
  if (f.elements.deadline.value && f.elements.remindDue.checked) saved.remindDue = true;
  else delete saved.remindDue;
  // Repeat: "weekly:2" → repeat "weekly", every 2. Never removes both.
  const [repeat, every] = f.elements.repeat.value.split(":");
  if (OrbitRepeats.valid(repeat)) {
    saved.repeat = repeat;
    saved.repeatEvery = Number(every) || 1;
  } else {
    delete saved.repeat;
    delete saved.repeatEvery;
  }
  return saved;
}
/** The form's planned day and, with a time, the moment it starts. */
function plannedInForm() {
  const f = $("#task-form");
  const someday = f.elements.listID.value === SOMEDAY;
  // A time without a day means today.
  const day = f.elements.date.value || (f.elements.time.value && !someday ? today() : "");
  const due = !someday && day && f.elements.time.value ? new Date(`${day}T${f.elements.time.value}`).getTime() : null;
  return { day, due };
}
/** The task being edited with whatever is in the form, saved or not. */
function editedTask() {
  const { day, due } = plannedInForm();
  const edited = taskFromForm(editing, day, due);
  return { ...edited, title: edited.title || editing.title };
}

$("#task-form").onsubmit = (e) => {
  e.preventDefault();
  const f = e.target;
  if (!f.elements.title.value.trim()) return;
  action(async () => {
    const t = editing || taskDraft || newTask("", null);
    const { day, due } = plannedInForm();
    if (due !== null) {
      const end = due + (Number(f.elements.duration.value) || 30) * 60000;
      const overlaps = rows("tasks").filter(
        (other) =>
          other.id !== t.id &&
          other.hasTime &&
          other.dueDate &&
          !other.completedAt &&
          due < other.dueDate + other.durationMinutes * 60000 &&
          other.dueDate < end,
      );
      if (overlaps.length && f.dataset.allowOverlap !== "yes") {
        $("#overlap-confirm").hidden = false;
        $("#overlap-description").textContent = "Overlaps: " + overlaps.map((t) => t.title).join(", ");
        return;
      }
    }
    f.dataset.allowOverlap = "";
    const saved = taskFromForm(t, day, due);
    // Someday items have no date and never remind.
    await saveTasks([saved.listID === SOMEDAY ? OrbitPlanner.moveToSomeday(saved) : saved]);
    afterCaptureSave();
    $("#editor").close();
  });
};
$("#save-overlap").onclick = () => {
  $("#task-form").dataset.allowOverlap = "yes";
  $("#task-form").requestSubmit();
};
$("#delete-task").onclick = () =>
  action(async () => {
    await put("tasks", editing, true);
    $("#editor").close();
  });
// What is in the form goes to the calendar, saved or not.
$("#task-to-calendar").onclick = (event) => {
  event.stopPropagation();
  const box = event.currentTarget.getBoundingClientRect();
  showMenu(calendarEntry(editedTask())[2], box.left, box.bottom + 6);
};
$("#move-task").onclick = () => action(() => moveItem("tasks", editedTask()));

/** What the habit editor's form says, over the habit being edited (or a new one). */
function habitFromForm() {
  const f = $("#habit-form");
  const counter = f.elements.kind.value === "counter",
    avoid = f.elements.kind.value === "avoid";
  const goal = counter && Number(f.elements.goal.value) > 0 ? Math.round(Number(f.elements.goal.value)) : null;
  return {
    ...(editingHabit || {
      id: crypto.randomUUID(),
      createdAt: Date.now(),
      icon: "leaf",
    }),
    title: f.elements.title.value.trim() || editingHabit?.title || "",
    target: counter || avoid ? 1 : Number(f.elements.target.value),
    frequencyRule: counter ? OrbitHabits.COUNTER : avoid ? OrbitHabits.AVOID : f.elements.frequency.value,
    goal,
    reminderMinutes: counter || avoid ? null : timeToMinutes(f.elements.reminderTime.value),
    nudgeMinutes: counter || avoid ? null : timeToMinutes(f.elements.nudgeTime.value),
    goalKind: goal && f.elements.goalKind.value === "atMost" ? "atMost" : null,
    color: f.elements.color.value,
    icon: f.elements.icon.value,
    updatedAt: Date.now(),
  };
}
$("#habit-form").onsubmit = (e) => {
  e.preventDefault();
  const f = e.target;
  if (!f.elements.title.value.trim()) return;
  action(async () => {
    await put("habits", habitFromForm());
    afterCaptureSave();
    $("#habit-editor").close();
  });
};
$("#delete-habit").onclick = () =>
  action(async () => {
    const logs = rows("habit_logs").filter((l) => l.habitID === editingHabit.id);
    await api.batch([
      { key: editingHabit._key, payload: clean(editingHabit), deleted: true },
      ...logs.map((l) => ({ key: l._key, payload: clean(l), deleted: true })),
    ]);
    $("#habit-editor").close();
  });
$("#move-habit").onclick = () => action(() => moveItem("habits", habitFromForm()));

$("#password-form").onsubmit = (e) => {
  e.preventDefault();
  const f = e.target;
  if (f.elements.password.value !== f.elements.confirmation.value) {
    showNotice("Passwords do not match");
    return;
  }
  void action(async () => {
    showNotice(await api.auth("password", "", f.elements.password.value));
    f.reset();
    $("#password-editor").close();
  });
};

/**
 * The task editor's title is a one-line field that grows to show a long title in full (a note made into
 * a task keeps all its words). Enter still saves; pasted line breaks become spaces.
 */
function fitTitleField(field) {
  field.style.height = "auto";
  field.style.height = field.scrollHeight + 2 + "px";
}
document.querySelectorAll("textarea.title-field").forEach((field) => {
  field.addEventListener("input", () => {
    if (/[\r\n]/.test(field.value)) field.value = field.value.replace(/\s*[\r\n]+\s*/g, " ");
    fitTitleField(field);
  });
  field.addEventListener("keydown", (event) => {
    if (event.key === "Enter" && !event.shiftKey && !event.isComposing) {
      event.preventDefault();
      field.form.requestSubmit();
    }
  });
});

// The toast only appears for deletions, moves and imports. It springs up and fades in, and slides
// away the same way; Ctrl+Z undoes too.
let undoTimer, lastUndoCreated;
const UNDO_LABEL = { deleted: "Deleted", moved: "Moved", imported: "Imported" };
function showUndo(visible) {
  const box = $("#undo-toast");
  if (visible === !box.hidden && !box.classList.contains("leaving")) return;
  if (visible) {
    box.classList.remove("leaving");
    box.hidden = false;
    const { easing, duration } = spring("ui");
    box.animate(
      reducedMotion()
        ? [{ opacity: 0 }, { opacity: 1 }]
        : [
            { opacity: 0, transform: "translate(-50%, 24px) scale(0.96)" },
            { opacity: 1, transform: "translate(-50%, 0) scale(1)" },
          ],
      { duration: reducedMotion() ? 200 : duration, easing: reducedMotion() ? "ease-out" : easing },
    );
    return;
  }
  box.classList.add("leaving");
  const out = box.animate(
    reducedMotion()
      ? [{ opacity: 1 }, { opacity: 0 }]
      : [
          { opacity: 1, transform: "translate(-50%, 0)" },
          { opacity: 0, transform: "translate(-50%, 16px)" },
        ],
    { duration: 220, easing: "ease-in", fill: "forwards" },
  );
  out.onfinish = () => {
    if (!box.classList.contains("leaving")) return;
    box.classList.remove("leaving");
    box.hidden = true;
    out.cancel();
  };
}
/**
 * Undo and Redo. On Today they sit in the header beside Edit layout, and on Notes in the note's toolbar
 * between ⋯ and the bin, always there; on other pages they pop up at the top for a few seconds after
 * each change (staying while the pointer is on them).
 * Every [data-history-action] button follows the same state, with what it would do as its tooltip.
 */
let historyState = {},
  historyVersion = null,
  historyPopupTimer;
const historyIcons = {
  undo: '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M9 14 4 9l5-5" /><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11" /></svg>',
  redo: '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m15 14 5-5-5-5" /><path d="M20 9H9.5a5.5 5.5 0 0 0 0 11H13" /></svg>',
};
/** The two buttons for a page header (Today). */
const historyButtonsHTML = () =>
  `<span class="history-inline" role="toolbar" aria-label="Undo and redo">${["undo", "redo"]
    .map((kind) => `<button class="icon-button" data-history-action="${kind}" disabled>${historyIcons[kind]}</button>`)
    .join("")}</span>`;
/** Pages with their own Undo and Redo buttons, where the pop-up never shows. */
const historyDocked = () => ["today", "lists", "note"].includes(page);
function paintHistoryButtons() {
  if (historyDocked() && !$("#history-buttons").hidden) showHistoryPopup(false);
  const history = historyState;
  document.querySelectorAll("[data-history-action]").forEach((button) => {
    const undo = button.dataset.historyAction === "undo";
    const label = (undo ? history.undoLabel : history.redoLabel) || (undo ? "Undo" : "Redo");
    button.disabled = !(undo ? history.canUndo : history.canRedo);
    button.title = `${label} (${shortcutLabel(undo ? "Ctrl+Z" : "Ctrl+Y")})`;
    button.setAttribute("aria-label", label);
  });
}
function showHistoryPopup(visible) {
  const box = $("#history-buttons");
  clearTimeout(historyPopupTimer);
  if (!visible) {
    box.classList.remove("show");
    historyPopupTimer = setTimeout(() => (box.hidden = !box.classList.contains("show")), 220);
    return;
  }
  box.hidden = false;
  requestAnimationFrame(() => box.classList.add("show"));
  const hide = () => {
    if (box.matches(":hover, :focus-within")) historyPopupTimer = setTimeout(hide, 1500);
    else showHistoryPopup(false);
  };
  historyPopupTimer = setTimeout(hide, 5000);
}
function updateHistoryButtons(history = {}) {
  historyState = history;
  paintHistoryButtons();
  const changed = historyVersion !== null && history.version !== historyVersion;
  historyVersion = history.version ?? null;
  if (historyDocked()) showHistoryPopup(false);
  else if (changed && (history.canUndo || history.canRedo)) showHistoryPopup(true);
}
document.addEventListener("click", (event) => {
  const button = event.target.closest?.("[data-history-action]");
  if (!button || button.disabled) return;
  void action(() => (button.dataset.historyAction === "undo" ? api.undo() : api.redo()));
});
function updateUndo(next) {
  updateHistoryButtons(next.history);
  if (!next.undoAvailable) {
    showUndo(false);
    return;
  }
  if (lastUndoCreated === next.undoCreatedAt) return;
  lastUndoCreated = next.undoCreatedAt;
  $("#undo-label").textContent = UNDO_LABEL[next.undoKind] || "Saved";
  showUndo(true);
  clearTimeout(undoTimer);
  undoTimer = setTimeout(() => showUndo(false), 8000);
}
$("#undo-change").onclick = () => action(() => api.undo());
$("#dismiss-undo").onclick = () => showUndo(false);

// Only a press and release on the backdrop dismisses; dragging text out of a field does not.
document.querySelectorAll("dialog").forEach((dialog) => {
  let outside = false;
  const onBackdrop = (event) => {
    const box = dialog.getBoundingClientRect();
    return (
      event.target === dialog &&
      (event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom)
    );
  };
  dialog.addEventListener("pointerdown", (event) => {
    outside = onBackdrop(event);
  });
  dialog.addEventListener("pointerup", (event) => {
    if (outside && onBackdrop(event) && dialog.id !== "onboarding") closeEditor(dialog);
    outside = false;
  });
});
