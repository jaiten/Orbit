(function (root) {
  const repeats = typeof module === "object" ? require("./repeats.js") : root.OrbitRepeats;
  // Repeating tasks from earlier versions map onto habit schedules. Anything else becomes a one-off task.
  const SCHEDULE_FOR_RULE = {
    "FREQ=DAILY": "DAILY",
    "FREQ=WEEKLY": "WEEKLY",
    "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR": "WEEKDAYS",
    "FREQ=WEEKLY;BYDAY=SA,SU": "WEEKENDS",
  };
  const localKey = (d) =>
    d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");

  function convert(entity, source, logs, today, now = Date.now(), options = {}) {
    const { _key, conversionData, ...original } = source;
    const backup = conversionData ? JSON.parse(conversionData) : null;
    const target = entity === "tasks" ? "habits" : "tasks";
    let payload;
    if (entity === "tasks") {
      const reminder = source.reminders?.length ? new Date(source.reminders[0]) : null;
      payload = backup?.source || {
        id: source.id,
        title: source.title,
        frequencyRule: SCHEDULE_FOR_RULE[source.recurrenceRule] || "DAILY",
        target: 1,
        color: "sage",
        icon: "automatic",
        reminderMinutes: reminder ? reminder.getHours() * 60 + reminder.getMinutes() : null,
        nudgeMinutes: null,
        createdAt: options.createdAt ?? now,
      };
    } else {
      payload = backup?.source || {
        id: source.id,
        title: source.title,
        notes: "",
        listID: null,
        dueDate: null,
        localDate: today,
        hasTime: false,
        durationMinutes: 30,
        reminders: [],
        recurrenceRule: "",
        priority: 0,
        tags: [],
        subtasks: [],
        completedAt: null,
        nextOccurrenceID: null,
        sortOrder: now,
        createdAt: now,
      };
      // Only habits repeat. A restored task is always one-off.
      payload = { ...payload, recurrenceRule: "", nextOccurrenceID: null };
    }
    const history = logs.filter((l) => l.habitID === source.id).map(({ _key, ...l }) => l);
    const data = { source: original };
    if (entity === "habits") data.logs = history;
    payload = { ...payload, title: source.title, updatedAt: now, conversionData: JSON.stringify(data) };
    const changes = [
      { key: target + "/" + source.id, payload },
      { key: entity + "/" + source.id, payload: original, deleted: true },
    ];
    if (entity === "habits") {
      const start = new Date(today + "T12:00:00");
      if (source.frequencyRule === "WEEKLY") start.setDate(start.getDate() - start.getDay());
      const end = new Date(start);
      end.setDate(end.getDate() + (source.frequencyRule === "WEEKLY" ? 7 : 1));
      const done = history
        .filter((l) => l.dayKey >= localKey(start) && l.dayKey < localKey(end))
        .reduce((s, l) => s + l.count, 0);
      payload.completedAt = done >= source.target ? now : null;
      for (const l of history)
        changes.push({ key: "habit_logs/" + source.id + "-" + l.dayKey, payload: l, deleted: true });
    } else {
      const restored = backup?.logs || [];
      for (const l of restored) changes.push({ key: "habit_logs/" + source.id + "-" + l.dayKey, payload: l });
      // Existing history is restored unchanged; a newly completed task starts one check-in.
      if (!backup && source.completedAt && localKey(new Date(source.completedAt)) === localKey(new Date(now))) {
        const l = { id: source.id, habitID: source.id, dayKey: today, count: 1, updatedAt: now };
        changes.push({ key: "habit_logs/" + source.id + "-" + today, payload: l });
      }
    }
    return changes;
  }

  /**
   * Turns each open repeating task into a habit with the same ID. Earlier completed occurrences
   * become check-ins (their task records stay as they are). The output depends only on the
   * records, so two devices migrating the same data produce matching payloads.
   */
  function migrateRecurring(tasks, logs, now = Date.now()) {
    const changes = [];
    const previous = new Map(tasks.filter((t) => t.nextOccurrenceID).map((t) => [t.nextOccurrenceID, t]));
    const existingLogs = new Set(logs.map((l) => l.habitID + "-" + l.dayKey));
    for (const task of tasks) {
      if (!task.recurrenceRule || task.nextOccurrenceID || task.completedAt) continue;
      if (!SCHEDULE_FOR_RULE[task.recurrenceRule]) {
        // Monthly and custom rules have no habit equivalent; keep the task once, on its date.
        const { _key, ...payload } = task;
        changes.push({ key: _key || "tasks/" + task.id, payload: { ...payload, recurrenceRule: "", updatedAt: now } });
        continue;
      }
      // A habit restored from a backup may already have some of these days.
      const restored = (task.conversionData ? JSON.parse(task.conversionData).logs : null) || [];
      const days = new Set(restored.map((l) => l.dayKey));
      const checkIns = [];
      for (let earlier = previous.get(task.id), guard = 0; earlier && guard < 10000; guard++) {
        if (earlier.completedAt) {
          const day = localKey(new Date(earlier.completedAt));
          if (!days.has(day) && !existingLogs.has(task.id + "-" + day)) {
            days.add(day);
            checkIns.push({ id: earlier.id, habitID: task.id, dayKey: day, count: 1, updatedAt: now });
          }
        }
        earlier = previous.get(earlier.id);
      }
      const firstDay = [...checkIns.map((l) => l.dayKey), task.localDate].filter(Boolean).sort()[0];
      const createdAt = firstDay ? new Date(firstDay + "T00:00:00").getTime() : now;
      changes.push(...convert("tasks", task, [], localKey(new Date(now)), now, { createdAt }));
      for (const l of checkIns) changes.push({ key: "habit_logs/" + task.id + "-" + l.dayKey, payload: l });
    }
    return changes;
  }

  const SOMEDAY = "00000000-0000-4000-8000-000000000001";
  /** Whether an open task still has a step to do, so it is due to become a category (stepsToCategories). */
  const hasOpenStep = (task) =>
    !task.completedAt &&
    !task.isNote &&
    (task.subtasks || []).some((step) => step?.id && !step.completed && String(step.title || "").trim());

  /**
   * Steps are not a second kind of group: an open task with steps becomes a category of the same name, each
   * step a task in it with the same day, due date and repeat. The task itself goes unless it holds something of
   * its own (notes, photos, a time, reminders), when it stays in the category. @tags move from the name to each
   * task, so their rules still apply. New IDs come from the records alone, so two devices doing this to the
   * same task make the same records. Mirrors ios/Shared/StepCategories.swift; cases in
   * shared/test-cases/step-categories.json.
   */
  function stepsToCategories(tasks, { existing = tasks, lists = [], now = Date.now() } = {}) {
    const changes = [];
    const known = new Map(existing.map((task) => [task.id, task]));
    const categories = lists.filter((list) => list.id !== SOMEDAY && list.kind !== "notes");
    for (const { _key, ...task } of tasks) {
      if (!hasOpenStep(task)) continue;
      const title = String(task.title || "").trim();
      const tag = /(?<![\p{L}\p{N}_@'-])@[\p{L}\p{N}_'-]+/gu;
      const tags = title.match(tag) || [];
      const name = title.replace(tag, "").replace(/\s+/g, " ").trim() || title;
      const stamp = task.updatedAt || now;
      let category = categories.find((list) => list.name.toLowerCase() === name.toLowerCase());
      if (!category) {
        category = {
          id: task.id,
          name,
          kind: "tasks",
          color: "sage",
          sortOrder: lists.length + changes.filter((change) => change.key.startsWith("lists/")).length,
          updatedAt: stamp,
        };
        categories.push(category);
        changes.push({ key: "lists/" + category.id, payload: category });
      }
      const day = task.hasTime && task.dueDate ? localKey(new Date(task.dueDate)) : task.localDate || null;
      const steps = task.subtasks.filter((step) => step?.id && String(step.title || "").trim());
      steps.forEach((step, index) => {
        let id = String(step.id).toLowerCase();
        const taken = known.get(id);
        // Already made, by another device or an earlier pass.
        if (taken && taken.listID === category.id && !taken.deleted) return;
        // A repeating task's copies share their steps' IDs, so an earlier copy may have used this one.
        if (taken) id = repeats.occurrenceID(id, String(task.id).toLowerCase());
        if (known.has(id)) return;
        // A repeating step is left to tick again: ticking it is what makes its next copy.
        const done = !!step.completed && !task.repeat;
        const made = {
          id,
          title: [String(step.title).trim(), ...tags].join(" "),
          notes: "",
          listID: category.id,
          dueDate: null,
          localDate: day,
          hasTime: false,
          durationMinutes: 60,
          reminders: [],
          recurrenceRule: "",
          priority: task.priority || 0,
          tags: [...(task.tags || [])],
          subtasks: [],
          completedAt: done ? stamp : null,
          nextOccurrenceID: null,
          sortOrder: (task.sortOrder || 0) + index,
          createdAt: task.createdAt ?? null,
          updatedAt: stamp,
        };
        for (const field of ["deadline", "remindDue", "repeat", "repeatEvery"])
          if (task[field] !== undefined && task[field] !== null) made[field] = task[field];
        known.set(id, made);
        changes.push({ key: "tasks/" + id, payload: made });
      });
      const keeps =
        String(task.notes || "").trim() ||
        task.photos?.length ||
        task.hasTime ||
        task.reminders?.length ||
        task.conversionData;
      const key = _key || "tasks/" + task.id;
      if (keeps)
        changes.push({ key, payload: { ...task, title: name, listID: category.id, subtasks: [], updatedAt: now } });
      // One that was never saved (quick add) has nothing to delete.
      else if (known.has(task.id)) changes.push({ key, payload: task, deleted: true });
    }
    return changes;
  }

  const api = { convert, migrateRecurring, hasOpenStep, stepsToCategories, SCHEDULE_FOR_RULE };
  if (typeof module === "object") module.exports = api;
  else root.OrbitConversions = api;
})(typeof window === "object" ? window : globalThis);
