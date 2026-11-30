const { isDeepStrictEqual } = require("node:util");
const metadataKey = "orbit_today_layout";
const panelNames = [
  "tasks",
  "upcoming",
  "recent",
  "plan",
  "habits",
  "habits-weekly",
  "habits-monthly",
  "habits-avoid",
  "counters",
  "heatmap",
];

function layoutValues(value) {
  const layout = {};
  if (!value || typeof value !== "object") return layout;
  for (const [key, allowed] of Object.entries({
    todayHabitsSplit: ["on", "off"],
    overallProgressRange: ["7", "30"],
    upcomingDays: ["1", "3", "7", "14"],
  })) {
    if (allowed.includes(value[key])) layout[key] = value[key];
  }
  const share = Number(value.todayColumnShare);
  if (share >= 35 && share <= 75) layout.todayColumnShare = String(share);
  for (const key of ["todayPanelLayout", "todayPanelVisibility"]) {
    const input = value[key];
    if (typeof input !== "string" || input.length > 2048) continue;
    let raw;
    try {
      raw = JSON.parse(input);
    } catch {
      continue;
    }
    const panels = {};
    for (const id of panelNames) {
      const item = raw?.[id];
      if (key === "todayPanelVisibility" && typeof item === "boolean") panels[id] = item;
      if (
        key === "todayPanelLayout" &&
        ["main", "side"].includes(item?.column) &&
        Number.isInteger(item.order) &&
        item.order >= 0 &&
        item.order < panelNames.length
      )
        panels[id] = { column: item.column, order: item.order };
    }
    if (Object.keys(panels).length) layout[key] = JSON.stringify(panels);
  }
  return layout;
}

class TodayLayoutSync {
  constructor(store, auth) {
    this.store = store;
    this.auth = auth;
    this.lastRead = 0;
  }

  read() {
    return JSON.parse(this.store.setting(metadataKey) || "null");
  }

  save(layout, seed = false) {
    if (seed && this.read()) return;
    const values = layoutValues(layout);
    if (seed && !Object.keys(values).length) return;
    this.store.setting(metadataKey, JSON.stringify({ values, pending: seed ? "seed" : "edit" }));
  }

  reset() {
    this.store.setting(metadataKey, JSON.stringify({ values: {} }));
    this.lastRead = 0;
  }

  async run(uid) {
    const before = this.read();
    if (!before?.pending && Date.now() - this.lastRead < 20000) return false;
    const { data, error } = await this.auth.getUser();
    if (error) throw error;
    if (data.user?.id !== uid || !isDeepStrictEqual(this.read(), before)) return;
    this.lastRead = Date.now();
    const cloud = data.user.user_metadata?.[metadataKey];
    if (before?.pending && (before.pending === "edit" || cloud == null)) {
      if (!isDeepStrictEqual(layoutValues(cloud), before.values)) {
        const { error: updateError } = await this.auth.updateUser({ data: { [metadataKey]: before.values } });
        if (updateError) throw updateError;
      }
      if (isDeepStrictEqual(this.read(), before))
        this.store.setting(metadataKey, JSON.stringify({ values: before.values }));
      return false;
    }
    if (cloud == null) return false;
    const values = layoutValues(cloud);
    if (isDeepStrictEqual(before?.values, values) && !before?.pending) return false;
    this.store.setting(metadataKey, JSON.stringify({ values }));
    return true;
  }
}

module.exports = { TodayLayoutSync };
