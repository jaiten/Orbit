const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const password = require("../ui/notes-password.js");
const { merge } = require("../merge.cjs");
const { Store } = require("../store.cjs");
const { PlannerTools, encodeBackup, decodeBackup } = require("../planner-tools.cjs");

const shared = JSON.parse(fs.readFileSync(path.join(__dirname, "../../shared/test-cases/notes-password.json"), "utf8"));
const key = `preferences/${password.recordID}`;

test("the verifier matches iPhone's: shared PBKDF2 cases", async () => {
  assert.equal(password.recordID, shared.recordID);
  for (const row of shared.cases) {
    const verifier = { salt: row.salt, iterations: row.iterations, hash: row.hash };
    assert.equal(await password.derive(row.password, row.salt, row.iterations), row.hash, row.password);
    assert.equal(password.valid(verifier), true);
    assert.equal(await password.check(row.password, verifier), true);
    assert.equal(await password.check(row.password + " ", verifier), false);
  }
  for (const row of shared.invalid) assert.equal(password.valid(row), false, JSON.stringify(row));
});

test("a new password syncs only a salted verifier, never the password", async () => {
  const verifier = await password.create("orbit");
  assert.match(verifier.salt, /^[0-9a-f]{32}$/);
  assert.equal(verifier.iterations, password.ITERATIONS);
  assert.notEqual((await password.create("orbit")).salt, verifier.salt, "each password gets its own salt");
  const record = password.record(verifier, 1000);
  assert.deepEqual(Object.keys(record).sort(), ["id", "password", "updatedAt"]);
  assert.equal(JSON.stringify(record).includes("orbit"), false);
  assert.equal(password.validRecord(record), true);
  assert.equal(await password.check("orbit", record.password), true);
  assert.equal(await password.check("Orbit", record.password), false);
  // Removing the password syncs null; a record carrying anything else is refused.
  assert.equal(password.validRecord(password.record(null)), true);
  assert.equal(password.validRecord({ ...record, password: { ...verifier, plain: "orbit" } }), false);
  assert.equal(password.validRecord({ ...record, id: "00000000-0000-4000-8000-000000000002" }), false);
});

test("two devices changing the password at once ask which to keep, never mixing salt and hash", async () => {
  const base = password.record(await password.create("first"), 1);
  const mac = password.record(await password.create("mac"), 2);
  const windows = password.record(await password.create("windows"), 3);
  assert.equal(merge(mac, windows, base), null);
  // One side changed it: that change wins.
  assert.deepEqual(merge(base, windows, base).password, windows.password);
  assert.deepEqual(merge(mac, base, base).password, mac.password);
});

test("backups carry the verifier, and an invalid one is refused", async () => {
  const record = password.record(await password.create("orbit"), 5);
  const data = encodeBackup([{ key, payload: record, deleted: false }]);
  assert.deepEqual(decodeBackup(data)[0].payload, record);
  const bad = JSON.parse(data);
  bad.records[0].payload.password = { password: "orbit" };
  assert.throws(() => decodeBackup(JSON.stringify(bad)), /Invalid preferences/);
});

test("setting or changing the password is not an Undo step", async () => {
  const s = new Store(":memory:"),
    t = new PlannerTools(s);
  try {
    t.change([{ key, payload: password.record(await password.create("orbit"), 1) }]);
    assert.equal(t.canUndo, false);
    t.change([
      {
        key: "tasks/11111111-1111-4111-8111-111111111111",
        payload: { id: "11111111-1111-4111-8111-111111111111", title: "Read" },
      },
    ]);
    t.change([{ key, payload: password.record(await password.create("new"), 2) }]);
    t.undo();
    const saved = s.rows().find((r) => r.key === key);
    assert.equal(await password.check("new", saved.payload.password), true, "undo left the password alone");
    assert.equal(saved.dirty, 1, "the password waits to sync");
  } finally {
    s.close();
  }
});
