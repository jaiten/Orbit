const { migrateRecurring, stepsToCategories } = require("./ui/conversions.js");

/** Applies data migrations to the local store. Records awaiting conflict review are left alone. */
function runMigrations(store, now = Date.now()) {
  // This runs after every change; most of the time there is nothing to migrate, so check cheaply first.
  if (store.hasLegacyRepeats && !store.hasLegacyRepeats() && !store.hasOpenSteps()) return 0;
  const rows = store.rows().filter((r) => !r.deleted && !r.conflict);
  const entity = (name) => rows.filter((r) => r.key.startsWith(name + "/")).map((r) => ({ ...r.payload, _key: r.key }));
  const repeats = migrateRecurring(entity("tasks"), entity("habit_logs"), now);
  if (repeats.length) store.batch(repeats);
  // Steps from older versions become tasks in a category. Read again: the step above may have moved some.
  const live = store.rows();
  const all = (name) => live.filter((r) => r.key.startsWith(name + "/"));
  const tasks = all("tasks").filter((r) => !r.deleted && !r.conflict);
  const steps = stepsToCategories(
    tasks.map((r) => ({ ...r.payload, _key: r.key })),
    {
      existing: all("tasks").map((r) => ({ ...r.payload, deleted: r.deleted })),
      lists: all("lists")
        .filter((r) => !r.deleted)
        .map((r) => r.payload),
      now,
    },
  );
  if (steps.length) store.batch(steps);
  return repeats.length + steps.length;
}

module.exports = { runMigrations };
