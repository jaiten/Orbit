const test = require("node:test");
const assert = require("node:assert/strict");
const { randomUUID } = require("node:crypto");
const { Store } = require("../store.cjs");
const { Sync, needsFull, missingStamps, OVERLAP_MS, FULL_EVERY_MS } = require("../sync.cjs");

/** A stand-in for Supabase: orbit_put plus just the orbit_records filters sync uses, counting rows served. */
function fakeServer({ stamps = true } = {}) {
  const rows = new Map();
  let clock = Date.parse("2026-11-29T08:00:00Z");
  const server = { rows, stamps, served: 0, requests: 0 };
  // Postgres-style stamps: microseconds and an offset.
  const stamp = (ms) => new Date(ms).toISOString().replace("Z", "") + "123+00:00";
  server.advance = (ms) => (clock += ms);
  server.put = (key, payload = { title: "Task" }, { deleted = false, at } = {}) => {
    clock = at ?? clock + 300000;
    const row = {
      key,
      payload,
      deleted,
      revision: (rows.get(key)?.revision ?? 0) + 1,
      mutation: randomUUID(),
      updated_at: stamp(clock),
    };
    rows.set(key, row);
    return row;
  };
  class Query {
    constructor() {
      this.filters = [];
      this.orders = [];
    }
    select(columns) {
      this.columns = columns;
      return this;
    }
    gte(column, value) {
      this.filters.push((row) => Date.parse(row[column]) >= Date.parse(value));
      this.usesStamps = true;
      return this;
    }
    in(column, values) {
      this.filters.push((row) => values.includes(row[column]));
      return this.run();
    }
    order(column) {
      this.orders.push(column);
      if (column === "updated_at") this.usesStamps = true;
      return this;
    }
    range(from, to) {
      this.from = from;
      this.to = to;
      return this.run();
    }
    async run() {
      server.requests++;
      if (!server.stamps && (this.usesStamps || this.columns.includes("updated_at")))
        return { data: null, error: { code: "42703", message: "column orbit_records.updated_at does not exist" } };
      let data = [...rows.values()].filter((row) => this.filters.every((f) => f(row)));
      data.sort((a, b) => {
        for (const column of this.orders) {
          const x = column === "updated_at" ? Date.parse(a[column]) : a[column],
            y = column === "updated_at" ? Date.parse(b[column]) : b[column];
          if (x !== y) return x < y ? -1 : 1;
        }
        return 0;
      });
      if (this.from !== undefined) data = data.slice(this.from, this.to + 1);
      if (this.columns !== "*") {
        const columns = this.columns.split(",");
        data = data.map((row) => Object.fromEntries(columns.filter((c) => c in row).map((c) => [c, row[c]])));
      }
      server.served += data.length;
      return { data: structuredClone(data), error: null };
    }
  }
  server.client = {
    auth: { getSession: async () => ({ data: { session: { user: { id: "alice" } } }, error: null }) },
    from: () => new Query(),
    rpc: async (_name, { p_key, p_payload, p_deleted, p_base, p_mutation }) => {
      const current = rows.get(p_key);
      if (current && current.revision !== p_base) return { data: { accepted: false, record: current }, error: null };
      const row = server.put(p_key, p_payload, { deleted: p_deleted });
      row.mutation = p_mutation;
      return { data: { accepted: true, record: structuredClone(row) }, error: null };
    },
  };
  server.reset = () => {
    server.served = 0;
    server.requests = 0;
  };
  return server;
}
const key = (kind, n) => `${kind}/${String(n).padStart(8, "0")}-0000-4000-8000-000000000000`;
function setup(server) {
  const store = new Store(":memory:");
  const sync = new Sync(store, server.client, () => {});
  let now = Date.parse("2026-11-29T09:00:00Z");
  sync.now = () => now;
  const log = console.info;
  console.info = () => {};
  return {
    store,
    sync,
    later: (ms) => (now += ms),
    done: () => {
      console.info = log;
      store.close();
    },
  };
}

test("a pass downloads only records changed since the last one (before: every record)", async () => {
  const server = fakeServer();
  for (let n = 0; n < 2000; n++) server.put(key("tasks", n));
  const { store, sync, later, done } = setup(server);
  try {
    await sync.run();
    assert.equal(store.rows().length, 2000);
    assert.ok(store.setting("sync_cursor"));

    later(60000);
    server.put(key("tasks", 5), { title: "Edited elsewhere" });
    server.put(key("tasks", 7), { title: "Task" }, { deleted: true });
    server.put(key("habits", 1), { title: "New habit" });
    server.reset();
    let seq = store.seq();
    await sync.run();
    // Before this change every pass read all 2,003 full records; now the three, plus the previous cursor's own
    // record inside the overlap window (already here, so not written).
    assert.equal(server.served, 4);
    assert.equal(server.requests, 1);
    assert.equal(store.changedSince(seq).length, 3, "only the three changed records were written");
    assert.equal(store.row(key("tasks", 5)).payload.title, "Edited elsewhere");
    assert.equal(store.row(key("tasks", 7)).deleted, true, "tombstones arrive like any change");
    assert.equal(store.row(key("habits", 1)).payload.title, "New habit");
    console.log(`# orbit_records rows read per pass: before=2003 after=${server.served}`);

    // Nothing new: only the overlap's one record is read, and nothing is written.
    server.reset();
    seq = store.seq();
    await sync.run();
    assert.equal(server.served, 1);
    assert.equal(store.changedSince(seq).length, 0);
  } finally {
    done();
  }
});

test("the full check runs on the first sync and then every few hours, reading keys and revisions", async () => {
  const server = fakeServer();
  for (let n = 0; n < 30; n++) server.put(key("tasks", n));
  const { store, sync, later, done } = setup(server);
  try {
    await sync.run();
    const cursor = store.setting("sync_cursor");
    later(FULL_EVERY_MS + 1000);
    server.put(key("tasks", 3), { title: "Changed" });
    server.reset();
    await sync.run();
    // 30 light rows, then the one newer record.
    assert.equal(server.served, 31);
    assert.equal(store.row(key("tasks", 3)).payload.title, "Changed");
    assert.notEqual(store.setting("sync_cursor"), cursor);
    server.reset();
    await sync.run();
    assert.equal(server.served, 1, "back to asking for changes");
  } finally {
    done();
  }
});

test("an upload's own record and late commits inside the overlap are handled once", async () => {
  const server = fakeServer();
  server.put(key("tasks", 1));
  const { store, sync, done } = setup(server);
  try {
    await sync.run();
    const cursor = store.setting("sync_cursor");
    server.put(key("tasks", 2), { title: "Committed late" }, { at: Date.parse(cursor) - 5000 });
    store.put(key("tasks", 9), { title: "Mine" });
    await sync.run();
    assert.equal(store.row(key("tasks", 2)).payload.title, "Committed late");
    const mine = store.row(key("tasks", 9));
    assert.equal(mine.dirty, 0);
    assert.equal(mine.revision, 1);
    assert.equal(store.dirtyRows().length, 0);
  } finally {
    done();
  }
});

test("pages continue past many changes that share a stamp", async () => {
  const server = fakeServer();
  server.put(key("lists", 0));
  const { store, sync, done } = setup(server);
  try {
    await sync.run();
    const shared = Date.parse(store.setting("sync_cursor")) + 400000;
    for (let n = 0; n < 700; n++) server.put(key("tasks", n), { title: "Same moment" }, { at: shared });
    for (let n = 0; n < 600; n++) server.put(key("habits", n), { title: "Habit" });
    await sync.run();
    assert.equal(store.rows().length, 1301);
    assert.equal(Date.parse(store.setting("sync_cursor")), Date.parse(server.rows.get(key("habits", 599)).updated_at));
  } finally {
    done();
  }
});

test("before the server has stamps, every pass keeps to the full check", async () => {
  const server = fakeServer({ stamps: false });
  server.put(key("tasks", 1));
  const { store, sync, later, done } = setup(server);
  try {
    await sync.run();
    assert.equal(store.rows().length, 1);
    assert.equal(store.setting("sync_cursor"), "");
    assert.match(sync.status, /All changes synced/);
    server.put(key("tasks", 2));
    later(1000);
    await sync.run();
    assert.equal(store.rows().length, 2);
  } finally {
    done();
  }
});

test("clearing the planner forgets the cursor, so a later sign-in downloads everything", () => {
  const store = new Store(":memory:");
  store.setting("sync_cursor", "2026-11-29T08:00:00+00:00");
  store.setting("sync_full_at", "1");
  store.clearPlanner();
  assert.equal(store.setting("sync_cursor"), undefined);
  assert.equal(store.setting("sync_full_at"), undefined);
  store.close();
});

test("full-check timing and missing-column detection", () => {
  const now = Date.parse("2026-11-29T09:00:00Z");
  assert.equal(needsFull(null, now, now), true);
  assert.equal(needsFull("x", 0, now), true);
  assert.equal(needsFull("x", now - 3600000, now), false);
  assert.equal(needsFull("x", now - FULL_EVERY_MS - 1, now), true);
  assert.equal(needsFull("x", now + 60000, now), true, "a clock moved back");
  assert.equal(missingStamps({ code: "42703" }), true);
  assert.equal(missingStamps({ message: "offline" }), false);
  assert.equal(OVERLAP_MS, 120000, "same overlap as iOS (SyncPull.overlap)");
});

test("a note too long for the server stays here, says so, and doesn't hold up the rest", async () => {
  const server = fakeServer();
  const { store, sync, done } = setup(server);
  try {
    const long = { title: "Novel", isNote: true, notes: "é".repeat(70000) };
    store.put(key("tasks", 1), long);
    store.put(key("tasks", 2), { title: "Short" });
    await sync.run();
    assert.equal(server.rows.has(key("tasks", 1)), false);
    assert.equal(server.rows.get(key("tasks", 2)).payload.title, "Short");
    assert.equal(sync.status, "“Novel” is too long to sync, so it stays on this device");
    assert.equal(sync.again, false);
    store.put(key("tasks", 1), long, true);
    await sync.run();
    assert.equal(server.rows.get(key("tasks", 1)).deleted, true);
    assert.equal(sync.status, "All changes synced");
    assert.throws(() => store.put(key("tasks", 3), { title: "x", notes: "x".repeat(2000001) }), /too long to save/);
  } finally {
    done();
  }
});
