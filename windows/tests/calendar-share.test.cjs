const test = require("node:test");
const assert = require("node:assert/strict");
const { plan, shareWindow } = require("../calendar-share.cjs");

const now = new Date(2026, 11, 3, 10).getTime();
const linked = (extra = {}) => ({
  accounts: [{ id: "acc", provider: "google", email: "me@example.com", error: null }],
  calendars: [
    { id: "cal1", account: "acc", provider: "google", title: "Jaiten K", color: "#336699", shown: true },
    { id: "cal2", account: "acc", provider: "google", title: "Holidays", color: "#aa0000", shown: false },
  ],
  events: [
    {
      id: "ev1",
      calendarID: "cal1",
      account: "acc",
      provider: "google",
      title: "Kidz @ James'",
      allDay: true,
      startDay: "2026-12-05",
      endDay: "2026-12-07",
      location: "",
    },
    {
      id: "ev2",
      calendarID: "cal1",
      account: "acc",
      provider: "google",
      title: "Dentist",
      allDay: false,
      start: now,
      end: now + 3600000,
      location: "Main St",
    },
  ],
  ...extra,
});
const apply = (records, writes) => {
  const byKey = new Map(records.map((record) => [record.key, record]));
  for (const write of writes) byKey.set(write.key, write);
  return [...byKey.values()];
};

test("a calendar connected here is shared with the other devices, once", () => {
  const writes = plan({ records: [], linked: linked(), device: "desk", now });
  assert.deepEqual(writes.map((write) => write.key).sort(), ["calendars/cal1", "events/ev1", "events/ev2"]);
  const calendar = writes.find((write) => write.key === "calendars/cal1").payload;
  assert.equal(calendar.apple, false);
  assert.equal(calendar.device, "desk");
  assert.equal(calendar.writable, false, "edited on the computer that connects it");
  assert.equal(calendar.eventsFrom, shareWindow(now).from);
  const event = writes.find((write) => write.key === "events/ev1").payload;
  assert.deepEqual([event.startDay, event.endDay, event.calendarID], ["2026-12-05", "2026-12-07", "cal1"]);
  // Nothing changed: nothing to write.
  assert.deepEqual(plan({ records: apply([], writes), linked: linked(), device: "desk", now }), []);
});

test("a calendar another device already shares stays with that device", () => {
  const phone = [
    { key: "calendars/p1", payload: { id: "p1", device: "phone", title: "jaiten k", apple: false }, deleted: false },
    { key: "calendars/p2", payload: { id: "p2", device: "phone", title: "Holidays", apple: true }, deleted: false },
  ];
  assert.deepEqual(plan({ records: phone, linked: linked(), device: "desk", now }), []);
  // When the iPhone stops sharing it, this computer takes over.
  const gone = phone.map((record) => (record.key === "calendars/p1" ? { ...record, deleted: true } : record));
  assert.equal(plan({ records: gone, linked: linked(), device: "desk", now }).length, 3);
});

test("two devices that shared at once settle on one", () => {
  const mine = plan({ records: [], linked: linked(), device: "b-desk", now });
  const other = {
    key: "calendars/x",
    payload: { id: "x", device: "a-desk", title: "Jaiten K", apple: false },
    deleted: false,
  };
  const writes = plan({ records: [...apply([], mine), other], linked: linked(), device: "b-desk", now });
  assert.ok(
    writes.every((write) => write.deleted),
    "the higher device id withdraws",
  );
  const kept = plan({
    records: [...apply([], mine), { ...other, payload: { ...other.payload, device: "c-desk" } }],
    linked: linked(),
    device: "b-desk",
    now,
  });
  assert.deepEqual(kept, []);
});

test("disconnecting removes what was shared, a failed load keeps it, and a hide elsewhere sticks", () => {
  const shared = apply([], plan({ records: [], linked: linked(), device: "desk", now }));
  const none = plan({ records: shared, linked: { accounts: [], calendars: [], events: [] }, device: "desk", now });
  assert.equal(none.length, 3);
  assert.ok(none.every((write) => write.deleted));
  const failed = linked({ accounts: [{ id: "acc", error: "Offline" }], events: [] });
  assert.deepEqual(plan({ records: shared, linked: failed, device: "desk", now }), []);
  const hidden = shared.map((record) =>
    record.key === "calendars/cal1" ? { ...record, payload: { ...record.payload, shown: false } } : record,
  );
  assert.deepEqual(plan({ records: hidden, linked: linked(), device: "desk", now }), []);
  // Records other devices share are never touched.
  const phone = { key: "events/p", payload: { id: "p", device: "phone", calendarID: "p1" }, deleted: false };
  assert.ok(
    !plan({ records: [...shared, phone], linked: linked(), device: "desk", now }).some((w) => w.key === "events/p"),
  );
});
