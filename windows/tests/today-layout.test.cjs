const { test } = require("node:test");
const assert = require("node:assert/strict");
const { TodayLayoutSync } = require("../today-layout.cjs");

test("Today layout travels between devices and an existing cloud layout wins over a legacy seed", async () => {
  const uid = "account";
  const metadata = { unrelated: "preserved" };
  let offline = false;
  const auth = {
    async getUser() {
      return offline ? { error: Error("Offline") } : { data: { user: { id: uid, user_metadata: metadata } } };
    },
    async updateUser({ data }) {
      Object.assign(metadata, data);
      return {};
    },
  };
  const device = () => {
    let stored;
    return new TodayLayoutSync({ setting: (_, value) => (value === undefined ? stored : (stored = value)) }, auth);
  };
  const mac = device();
  const windows = device();
  mac.save({ todayColumnShare: "63", todayPanelVisibility: '{"recent":false}', unrelated: "ignored" });
  await mac.run(uid);
  windows.save({ todayColumnShare: "48" }, true);
  assert.equal(await windows.run(uid), true);
  assert.deepEqual(windows.read().values, { todayColumnShare: "63", todayPanelVisibility: '{"recent":false}' });
  offline = true;
  windows.save({ todayColumnShare: "55" });
  await assert.rejects(windows.run(uid), /Offline/);
  assert.equal(windows.read().pending, "edit");
  offline = false;
  await windows.run(uid);
  mac.lastRead = 0;
  assert.equal(await mac.run(uid), true);
  assert.deepEqual(mac.read().values, { todayColumnShare: "55" });
  assert.equal(metadata.unrelated, "preserved");
});
