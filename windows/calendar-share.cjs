// Shares the Google and Outlook calendars connected on this computer with Orbit's other devices through sync,
// so a calendar is connected once, wherever that is. Same records as an iPhone shares (ios/App/CalendarShare.swift):
// `calendars/<id>` per calendar and `events/<id>` per event from two weeks ago to four months ahead.
//
// The first device to share a calendar is its source: a calendar another device already shares (same title, case
// aside) is not shared again from here, and this computer shows its own direct copy instead (withoutLinked in
// ui/calendar-events.js). Records are written and removed only by the device that shares them. Events shared from
// here are read-only on other devices for now; they are edited on the computer that connects them.

const DAYS_BACK = 14,
  DAYS_AHEAD = 120;
const sameTitle = (a, b) => String(a || "").toLowerCase() === String(b || "").toLowerCase();

/** Day key ("2026-12-03") in local time. */
function dayKey(date) {
  const pad = (n) => String(n).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

/** The days whose events are shared: the first, and the day after the last. */
function shareWindow(now) {
  const start = new Date(now);
  start.setHours(0, 0, 0, 0);
  start.setDate(start.getDate() - DAYS_BACK);
  const end = new Date(start);
  end.setDate(end.getDate() + DAYS_AHEAD);
  return { from: dayKey(start), through: dayKey(end) };
}

/** Objects equal whatever their key order. */
function same(a, b) {
  const sort = (value) =>
    value && typeof value === "object" && !Array.isArray(value)
      ? Object.fromEntries(
          Object.keys(value)
            .sort()
            .map((key) => [key, sort(value[key])]),
        )
      : value;
  return JSON.stringify(sort(a)) === JSON.stringify(sort(b));
}

/**
 * The writes that bring this device's shared calendar records in line with what it connects.
 * `records`: every calendars/ and events/ record here ({ key, payload, deleted }).
 * `linked`: CalendarAccounts.snapshot() (accounts with error, calendars with shown, events of shown calendars).
 * Returns [{ key, payload, deleted }].
 */
function plan({ records, linked, device, enabled = true, now = Date.now() }) {
  const live = records.filter((record) => !record.deleted && /^(calendars|events)\//.test(record.key));
  const mine = live.filter((record) => record.payload?.device === device);
  // Google, Outlook and other accounts shared by other devices (an iCloud "Home" is a different calendar).
  const others = live.filter(
    (record) =>
      record.key.startsWith("calendars/") && record.payload?.device !== device && record.payload?.apple === false,
  );
  const failed = new Set(linked.accounts.filter((account) => account.error).map((account) => account.id));
  const window = shareWindow(now);
  const desired = new Map();
  const kept = new Set();
  for (const calendar of enabled ? linked.calendars : []) {
    const key = "calendars/" + calendar.id;
    const current = mine.find((record) => record.key === key);
    // An account that didn't load keeps what it shared before rather than taking it off the other devices.
    if (failed.has(calendar.account)) {
      if (current) {
        kept.add(calendar.id);
        desired.set(key, current.payload);
      }
      continue;
    }
    if (calendar.shown === false) continue;
    // Another device shared it first: that device stays its source. Two that shared it at the same moment
    // settle on the one with the lower device id.
    const elsewhere = others.filter((record) => sameTitle(record.payload?.title, calendar.title));
    if (elsewhere.some((record) => !current || String(record.payload.device) < device)) continue;
    desired.set(key, {
      id: calendar.id,
      device,
      title: calendar.title,
      account: calendar.email || "",
      color: calendar.color || "#8e8e93",
      writable: false,
      // Turned off on another device: stays off there and everywhere else, as for an iPhone's calendars.
      shown: current?.payload?.shown !== false,
      apple: false,
      provider: calendar.provider,
      eventsFrom: window.from,
      eventsThrough: window.through,
    });
  }
  const shared = new Set([...desired.values()].map((payload) => payload.id));
  for (const record of mine)
    if (record.key.startsWith("events/") && kept.has(record.payload?.calendarID))
      desired.set(record.key, record.payload);
  for (const event of enabled ? linked.events : []) {
    if (!shared.has(event.calendarID) || kept.has(event.calendarID)) continue;
    const payload = {
      id: event.id,
      device,
      calendarID: event.calendarID,
      title: event.title || "Event",
      allDay: !!event.allDay,
      recurring: !!event.recurring,
      location: event.location || "",
    };
    if (event.allDay) Object.assign(payload, { startDay: event.startDay, endDay: event.endDay });
    else Object.assign(payload, { start: event.start, end: event.end });
    desired.set("events/" + event.id, payload);
  }
  const writes = [];
  for (const [key, payload] of desired) {
    const current = mine.find((record) => record.key === key);
    if (current && same(current.payload, payload)) continue;
    // Never take over a record another device shares.
    if (!current && live.some((record) => record.key === key)) continue;
    writes.push({ key, payload, deleted: false });
  }
  for (const record of mine) if (!desired.has(record.key)) writes.push({ ...record, deleted: true });
  return writes;
}

module.exports = { plan, shareWindow, DAYS_BACK, DAYS_AHEAD };
