const { test } = require("node:test");
const assert = require("node:assert/strict");
const events = require("../ui/calendar-events.js");

test("location edits preserve, replace and explicitly clear addresses", () => {
  const event = { id: "a", title: "Visit", allDay: true, startDay: "2026-11-18", location: "Old address" };
  assert.equal(events.editRequest(event, { title: "Renamed" }).request.location, "Old address");
  const edited = events.editRequest(event, { location: "123 Main St" });
  assert.equal(events.effective(edited).location, "123 Main St");
  assert.equal(events.editRequest(edited, { location: "" }).request.location, "");
  assert.equal(events.editRequest({ ...event, location: undefined }, {}).request.location, undefined);
});

const at = (text) => new Date(text).getTime();
const timed = (id, start, end, extra = {}) => ({
  id,
  calendarID: "c1",
  title: id,
  allDay: false,
  start: at(start),
  end: at(end),
  ...extra,
});

test("hidden calendars and pending deletes stay out of view; pending edits show their new values", () => {
  const list = [
    timed("a", "2026-11-13T09:00:00", "2026-11-13T10:00:00"),
    timed("b", "2026-11-13T11:00:00", "2026-11-13T12:00:00", { calendarID: "c2" }),
    timed("c", "2026-11-13T13:00:00", "2026-11-13T14:00:00", { request: { kind: "delete", at: 1 } }),
    timed("d", "2026-11-13T15:00:00", "2026-11-13T16:00:00", {
      request: {
        kind: "edit",
        title: "Moved",
        allDay: false,
        start: at("2026-11-14T08:00:00"),
        end: at("2026-11-14T09:00:00"),
        at: 1,
      },
    }),
  ];
  const shown = events.visible(list, [
    { id: "c1", shown: true },
    { id: "c2", shown: false },
  ]);
  assert.deepEqual(
    shown.map((e) => e.id),
    ["a", "d"],
  );
  assert.equal(shown[1].title, "Moved");
  assert.equal(shown[1].pending, true);
  assert.deepEqual(
    events.timedOn(shown, "2026-11-14").map((item) => item.event.id),
    ["d"],
  );
});

test("all-day events cover each day up to their exclusive end day", () => {
  const trip = { id: "trip", calendarID: "c1", allDay: true, startDay: "2026-11-13", endDay: "2026-11-16" };
  assert.equal(events.allDayOn([trip], "2026-11-12").length, 0);
  assert.equal(events.allDayOn([trip], "2026-11-15").length, 1);
  assert.equal(events.allDayOn([trip], "2026-11-16").length, 0);
  assert.equal(events.allDayOn([{ ...trip, endDay: undefined }], "2026-11-13").length, 1);
});

test("timed events crossing midnight are clipped to each day", () => {
  const late = timed("late", "2026-11-13T23:00:00", "2026-11-14T01:30:00");
  const [first] = events.timedOn([late], "2026-11-13");
  const [second] = events.timedOn([late], "2026-11-14");
  assert.equal(first.durationMinutes, 60);
  assert.equal(second.dueDate, at("2026-11-14T00:00:00"));
  assert.equal(second.durationMinutes, 90);
});

test("edits and deletes keep the phone's snapshot and add a request for the iPhone to apply", () => {
  const event = timed("a", "2026-11-13T09:00:00", "2026-11-13T10:00:00");
  const edited = events.editRequest(
    event,
    { title: "Dentist", start: at("2026-11-13T10:00:00"), end: at("2026-11-13T09:00:00") },
    7,
  );
  assert.equal(edited.title, "a");
  assert.deepEqual(edited.request, {
    kind: "edit",
    title: "Dentist",
    allDay: false,
    start: at("2026-11-13T10:00:00"),
    end: at("2026-11-13T10:05:00"),
    at: 7,
  });
  const allDay = events.editRequest(event, { allDay: true, startDay: "2026-11-20" }, 8);
  assert.deepEqual(allDay.request, {
    kind: "edit",
    title: "a",
    allDay: true,
    startDay: "2026-11-20",
    endDay: "2026-11-21",
    at: 8,
  });
  assert.deepEqual(events.deleteRequest({ ...event, pending: true }, 9).request, { kind: "delete", at: 9 });
  assert.equal("pending" in events.deleteRequest({ ...event, pending: true }, 9), false);
});

test("an event is over once its end has passed; an all-day event once its last day is behind today", () => {
  const { ended } = require("../ui/calendar-events.js");
  const now = new Date(2026, 10, 26, 12, 0).getTime();
  assert.equal(ended({ start: now - 7200000, end: now - 3600000 }, now), true);
  assert.equal(ended({ start: now - 3600000, end: now + 3600000 }, now), false);
  assert.equal(ended({ start: now - 3600000 }, now), true);
  assert.equal(ended({ allDay: true, startDay: "2026-11-25", endDay: "2026-11-26" }, now), true);
  assert.equal(ended({ allDay: true, startDay: "2026-11-26" }, now), false);
  assert.equal(ended({ allDay: true, startDay: "2026-11-24", endDay: "2026-11-28" }, now), false);
});

test("an iPhone's Google or Outlook calendar shows once when this computer connects the same calendar", () => {
  const shared = [
    { id: "home", title: "Home", shown: true },
    { id: "icloud-work", title: "Work", shown: true, apple: true },
    { id: "google", title: "Jaiten K", shown: true, apple: false },
    { id: "outlook", title: "Team", shown: true, apple: false },
  ];
  const linked = [{ id: "g1", title: "jaiten k", provider: "google" }];
  const calendars = events.withoutLinked(shared, linked);
  assert.deepEqual(
    calendars.filter((calendar) => calendar.shown !== false).map((calendar) => calendar.id),
    ["home", "icloud-work", "outlook"],
  );
  assert.equal(calendars.find((calendar) => calendar.id === "google").alsoLinked, true);
  const list = [
    { id: "a", calendarID: "google", title: "Kidz @ James'", allDay: true, startDay: "2026-12-03" },
    { id: "b", calendarID: "outlook", title: "Standup", allDay: true, startDay: "2026-12-03" },
  ];
  assert.deepEqual(
    events.visible(list, calendars).map((event) => event.id),
    ["b"],
  );
  assert.deepEqual(
    events.visible(list, events.withoutLinked(shared, [])).map((event) => event.id),
    ["a", "b"],
    "with nothing connected here, every iPhone calendar shows",
  );
});

test("an event shows once when the same calendar reaches Orbit under two names", () => {
  const start = Date.UTC(2026, 11, 3, 17, 0);
  // The iPhone shares Google's primary calendar as "Jaiten K"; this computer connects it, named by its email.
  const fromPhone = [
    { id: "p1", device: "phone", title: "Kidz @ James' ", allDay: true, startDay: "2026-12-03", endDay: "2026-12-04" },
    { id: "p2", device: "phone", title: "Dentist", allDay: false, start, end: start + 3600000 },
    { id: "p3", device: "phone", title: "Only on the phone", allDay: false, start, end: start + 3600000 },
  ];
  const direct = [
    { id: "g1", title: "kidz @ james'", allDay: true, startDay: "2026-12-03", endDay: "2026-12-04" },
    { id: "g2", title: "Dentist", allDay: false, start: start + 10, end: start + 3600000 },
  ];
  assert.deepEqual(
    events.withoutDuplicates(fromPhone, direct).map((event) => event.id),
    ["p3"],
  );
  // A device that connects nothing sees both devices' copies and keeps the lower device id's.
  const fromDesk = direct.map((event) => ({ ...event, id: "d" + event.id, device: "desk" }));
  assert.deepEqual(
    events.withoutDuplicates([...fromPhone, ...fromDesk], []).map((event) => event.id),
    ["p3", "dg1", "dg2"],
  );
  // The same title at another time is a different event.
  assert.equal(
    events.withoutDuplicates([{ ...fromPhone[1], start: start + 7200000, end: start + 9000000 }], direct).length,
    1,
  );
});
