(function (root) {
  const recordID = "00000000-0000-4000-8000-000000000004";
  const triggers = {
    event: "On days with an event",
    noEvent: "On days without an event",
    dates: "On a date or date range",
    weeks: "Every few weeks",
    months: "Every few months",
  };
  const usesCalendar = (trigger) => trigger === "event" || trigger === "noEvent";
  // "Any calendar": the rule looks in every shown calendar. Same value as iPhone (SomedayRules.anyCalendar).
  const anyCalendar = "*";
  /** The events (with calendarTitle and title) a calendar rule looks for: same calendar, title contains. */
  function matchingEvents(rule, events) {
    const needle = (rule?.title || "").trim().toLowerCase();
    if (!usesCalendar(rule?.trigger) || !needle) return [];
    return events.filter(
      (event) =>
        (rule.calendar === anyCalendar || event.calendarTitle === rule.calendar) &&
        (event.title || "").toLowerCase().includes(needle),
    );
  }
  const tags = (title) =>
    new Set(
      Array.from(title.toLowerCase().matchAll(/(?<![\p{L}\p{N}_@'-])@([\p{L}\p{N}_'-]+)/gu), (match) => match[1]),
    );
  /** Where each @tag sits in a title: [{ start, end, tag }] (UTF-16 offsets, start at the "@"). */
  const tagRanges = (title) =>
    Array.from(String(title ?? "").matchAll(/(?<![\p{L}\p{N}_@'-])@([\p{L}\p{N}_'-]+)/gu), (match) => ({
      start: match.index,
      end: match.index + match[0].length,
      tag: match[1].toLowerCase(),
    }));
  const marker = /^[\p{L}\p{N}_'-]+$/u;
  const keyDate = (key) => {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(key)) return null;
    const date = new Date(key + "T00:00:00Z");
    return Number.isFinite(+date) && date.toISOString().slice(0, 10) === key ? date : null;
  };
  function valid(rule) {
    if (typeof rule?.tag !== "string" || !marker.test(rule.tag) || rule.tag !== rule.tag.toLowerCase()) return false;
    if (usesCalendar(rule.trigger)) return !!rule.calendar && typeof rule.title === "string" && !!rule.title.trim();
    if (!keyDate(rule.start)) return false;
    if (rule.trigger === "dates") return !rule.end || (!!keyDate(rule.end) && rule.end >= rule.start);
    return (
      ["weeks", "months"].includes(rule.trigger) &&
      Number.isInteger(rule.interval) &&
      rule.interval >= 1 &&
      rule.interval <= 52
    );
  }
  function matches(rule, day, eventTitles) {
    if (!valid(rule)) return false;
    if (usesCalendar(rule.trigger)) {
      if (!eventTitles) return false;
      const found = eventTitles.some((title) => title.toLowerCase().includes(rule.title.trim().toLowerCase()));
      return rule.trigger === "event" ? found : !found;
    }
    if (day < rule.start) return false;
    if (rule.trigger === "dates") return day <= (rule.end || rule.start);
    const target = keyDate(day);
    if (!target) return false;
    const anchor = keyDate(rule.start);
    // Every few weeks: the whole week (seven days from the start's weekday) of every Nth week.
    if (rule.trigger === "weeks") return Math.floor(Math.round((target - anchor) / 86400000) / 7) % rule.interval === 0;
    // Every few months: the whole month of every Nth month (from the start date on).
    const months =
      (target.getUTCFullYear() - anchor.getUTCFullYear()) * 12 + target.getUTCMonth() - anchor.getUTCMonth();
    return months % rule.interval === 0;
  }
  function onToday(task, day, active, plannerDay) {
    if (task.completedAt && plannerDay(task.completedAt) !== day) return false;
    return active.size > 0 && [...tags(task.title || "")].some((tag) => active.has(tag));
  }
  const monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const shortDay = (key) => monthNames[Number(key.slice(5, 7)) - 1] + " " + Number(key.slice(8, 10));
  /** When a rule shows its tasks, in a few words: "Shows on Office day", "Shows every 2 weeks". Same as iPhone. */
  function summary(rule) {
    const title = (rule.title || "").trim();
    const every = (unit) => (rule.interval > 1 ? `Shows every ${rule.interval} ${unit}s` : `Shows every ${unit}`);
    switch (rule.trigger) {
      case "event":
        return /\bday$/i.test(title) ? `Shows on ${title}` : `Shows on days with ${title}`;
      case "noEvent":
        return `Shows on days without ${title}`;
      case "dates":
        return !rule.end || rule.end === rule.start
          ? `Shows on ${shortDay(rule.start)}`
          : rule.start.slice(0, 4) === rule.end.slice(0, 4)
            ? `Shows ${shortDay(rule.start)} – ${shortDay(rule.end)}`
            : `Shows ${shortDay(rule.start)}, ${rule.start.slice(0, 4)} – ${shortDay(rule.end)}, ${rule.end.slice(0, 4)}`;
      case "weeks":
        return every("week");
      default:
        return every("month");
    }
  }
  /**
   * The capture chip's part for a title whose @tags have rules: "Rule @office · Shows on Office day", one
   * pair per ruled tag in the order they appear; several rules for a tag join with "or". "" without one.
   */
  function chip(title, rules) {
    const seen = new Set();
    const parts = [];
    for (const { tag } of tagRanges(title)) {
      const own = rules.filter((rule) => rule.tag === tag);
      if (seen.has(tag) || !own.length) continue;
      seen.add(tag);
      const shows = own.map(summary);
      parts.push(`Rule @${tag}`, [shows[0], ...shows.slice(1).map((text) => text.replace(/^Shows /, ""))].join(" or "));
    }
    return parts.join(" · ");
  }
  const api = {
    recordID,
    triggers,
    usesCalendar,
    anyCalendar,
    matchingEvents,
    tags,
    tagRanges,
    valid,
    matches,
    onToday,
    summary,
    chip,
  };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.OrbitSomedayRules = api;
})(typeof window === "undefined" ? globalThis : window);
