const PAGE = 500,
  LIST_PAGE = 1000,
  OVERLAP_MS = 120000,
  FULL_EVERY_MS = 6 * 3600000;

/**
 * How a pass asks the server for other devices' changes (the same rules as iOS, ios/App/SyncPull.swift):
 * normally only records stamped (`updated_at`) at or after the newest stamp seen, less a two-minute overlap
 * for writes that commit a moment late (tombstones included: deleted records keep their row). Rarely
 * (first sync, every six hours, or while the server has no stamps) a full check lists every key and
 * revision and downloads only records newer than this PC's copy. Store.accept skips what it already has.
 */
function needsFull(cursor, lastFull, now) {
  return !cursor || !lastFull || now - lastFull > FULL_EVERY_MS || now < lastFull;
}
/** The server has no updated_at column yet (migration 20261129120000 not applied). */
function missingStamps(e) {
  return e?.code === "42703" || /updated_at/.test(e?.message || "");
}
function later(a, b) {
  const x = a ? Date.parse(a) : NaN,
    y = b ? Date.parse(b) : NaN;
  if (Number.isNaN(x)) return Number.isNaN(y) ? null : b;
  return y > x ? b : a;
}
async function changes(client, cursor) {
  const from = Date.parse(cursor);
  if (Number.isNaN(from)) throw Error("Bad sync cursor");
  const result = { rows: [], listed: 0, cursor, full: false };
  let lower = new Date(from - OVERLAP_MS).toISOString(),
    skip = 0;
  for (;;) {
    const { data, error } = await client
      .from("orbit_records")
      .select("*")
      .gte("updated_at", lower)
      .order("updated_at")
      .order("key")
      .range(skip, skip + PAGE - 1);
    if (error) throw error;
    result.rows.push(...data);
    for (const row of data) result.cursor = later(result.cursor, row.updated_at);
    if (data.length < PAGE) break;
    // Next page: from the last stamp, skipping the rows with that exact stamp already read.
    const last = data[data.length - 1].updated_at,
      same = data.filter((row) => row.updated_at === last).length;
    if (last === lower) skip += same;
    else {
      lower = last;
      skip = same;
    }
  }
  return result;
}
async function full(client, known) {
  const result = { rows: [], listed: 0, cursor: null, full: true },
    stale = [];
  let stamps = true;
  for (let offset = 0; ; offset += LIST_PAGE) {
    const { data, error } = await client
      .from("orbit_records")
      .select(stamps ? "key,revision,updated_at" : "key,revision")
      .order("key")
      .range(offset, offset + LIST_PAGE - 1);
    if (error && stamps && offset === 0 && missingStamps(error)) {
      stamps = false;
      offset -= LIST_PAGE;
      continue;
    }
    if (error) throw error;
    result.listed += data.length;
    for (const row of data) {
      result.cursor = later(result.cursor, row.updated_at);
      if (row.revision > (known.get(row.key) ?? 0)) stale.push(row.key);
    }
    if (data.length < LIST_PAGE) break;
  }
  if (stale.length > 400) {
    // Mostly new to this PC (a first sync): whole pages are fewer requests than batches of keys.
    const wanted = new Set(stale);
    for (let offset = 0; ; offset += PAGE) {
      const { data, error } = await client
        .from("orbit_records")
        .select("*")
        .order("key")
        .range(offset, offset + PAGE - 1);
      if (error) throw error;
      result.rows.push(...data.filter((row) => wanted.has(row.key)));
      if (data.length < PAGE) break;
    }
  } else
    for (let start = 0; start < stale.length; start += 80) {
      const { data, error } = await client
        .from("orbit_records")
        .select("*")
        .in("key", stale.slice(start, start + 80));
      if (error) throw error;
      result.rows.push(...data);
    }
  return result;
}

/** The server takes 128 KB a record, and its copy of the JSON is a little longer than ours. */
const SYNC_BYTES = 125000;
const tooLong = (payload) => Buffer.byteLength(JSON.stringify(payload)) > SYNC_BYTES;
/** A record too long for the server stays on this device, without holding up the rest. */
const staysHere = (row) => !row.deleted && tooLong(row.payload);
function longStatus(rows) {
  if (rows.length > 1) return `${rows.length} notes are too long to sync, so they stay on this device`;
  const { title } = rows[0].payload;
  return `${title ? `“${title.slice(0, 40)}”` : "A note"} is too long to sync, so it stays on this device`;
}

class Sync {
  constructor(store, client, notify) {
    Object.assign(this, { store, client, notify, busy: false, again: false, status: "Saved on this device" });
    this.now = () => Date.now();
  }
  async run() {
    if (this.busy) {
      this.again = true;
      return;
    }
    if (!this.client) return;
    this.busy = true;
    this.again = false;
    const started = Date.now();
    let uploaded = 0,
      pulled = 0,
      listed = 0,
      mode = "",
      outcome = "ok";
    // The store's change number says whether this pass changed anything (no need to compare every record).
    const before = this.store.seq();
    try {
      const {
        data: { session },
        error,
      } = await this.client.auth.getSession();
      if (error) throw error;
      if (!session) {
        this.status = "Saved on this device";
        return;
      }
      this.store.bind(session.user.id);
      if (this.syncTodayLayout) {
        try {
          await this.syncTodayLayout(session.user.id);
        } catch (error) {
          // This preference can retry independently of tasks, notes and habits.
          console.warn("Orbit Today layout sync:", error.code || error.name);
        }
      }
      // Photos of records waiting to upload; every record's after a full check is due (see needsFull).
      if (this.beforeUpload)
        await this.beforeUpload(
          session.user.id,
          needsFull(
            this.store.setting("sync_cursor") || null,
            Number(this.store.setting("sync_full_at") || 0),
            this.now(),
          ),
        );
      this.status = "Syncing…";
      this.notify("status");
      for (const r of this.store.conflictRows()) this.store.accept(r.conflict);
      for (const row of this.store.dirtyRows().filter((r) => !r.conflict && !staysHere(r))) {
        // Deleting a long note still reaches the other devices, without its text.
        const payload = tooLong(row.payload) ? { ...row.payload, notes: "", photos: [] } : row.payload;
        const { data, error } = await this.client.rpc("orbit_put", {
          p_key: row.key,
          p_payload: payload,
          p_deleted: row.deleted,
          p_base: row.revision,
          p_mutation: row.mutation,
        });
        if (error) throw error;
        if (data.accepted) this.store.accept(data.record, row);
        else this.store.accept(data.record);
        uploaded++;
      }
      // Only records changed since the last pass; the full key/revision check runs on the first sync,
      // every few hours, and while the server has no change stamps (same rules as iOS: SyncPull.swift).
      const cursor = this.store.setting("sync_cursor") || null,
        lastFull = Number(this.store.setting("sync_full_at") || 0);
      let result = null;
      if (!needsFull(cursor, lastFull, this.now())) {
        try {
          result = await changes(this.client, cursor);
        } catch (e) {
          if (!missingStamps(e)) throw e;
        }
      }
      if (!result) result = await full(this.client, this.store.revisions());
      for (const row of result.rows) this.store.accept(row);
      pulled = result.rows.length;
      listed = result.listed;
      mode = result.full ? "full" : "changes";
      this.store.setting("sync_cursor", result.cursor || "");
      if (result.full) this.store.setting("sync_full_at", String(this.now()));
      const dirty = this.store.dirtyRows().filter((r) => r.conflict || !staysHere(r)),
        long = this.store.dirtyRows().filter((r) => !r.conflict && staysHere(r));
      this.status = this.store.conflictRows().length
        ? "A change needs review"
        : dirty.length
          ? "Changes waiting to sync"
          : long.length
            ? longStatus(long)
            : "All changes synced";
      if (dirty.some((r) => !r.conflict)) this.again = true;
    } catch (e) {
      outcome = e?.name || "error";
      this.status = `Saved locally · ${e.message}`;
      this.again = false;
    } finally {
      this.busy = false;
      this.notify("status");
      if (before !== this.store.seq()) this.notify("data");
      console.info("orbit.sync", { durationMs: Date.now() - started, mode, listed, uploaded, pulled, outcome });
      if (this.again) queueMicrotask(() => void this.run());
    }
  }
}
module.exports = { Sync, needsFull, missingStamps, changes, full, OVERLAP_MS, FULL_EVERY_MS, SYNC_BYTES };
