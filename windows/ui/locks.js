// Locked notes, locked sections and hidden sections.
//
// One password unlocks everything that is locked, on every device. It never leaves this device: only a
// salted PBKDF2 verifier syncs, as one preferences record (notes-password.js; iPhone: NotesPassword.swift),
// so a password set here opens the same notes on iPhone, Mac and Windows, and a change carries over.
// Before it synced, the verifier was kept in localStorage only; that one is uploaded once and dropped.
// The lock keeps locked pages, and the pages of a locked section, out of view until the password is
// entered. Unlocking lasts until the window is minimised or hidden, or "Lock now" is chosen.
//
// A hidden section shows its pages without their titles or text in lists and search; opening a page
// shows it as usual.
const OrbitLocks = (() => {
  const LEGACY_KEY = "notesLock";
  let unlocked = false;

  /** The verifier kept on this device before the password synced, if any. */
  const legacy = () => {
    try {
      const saved = JSON.parse(localStorage.getItem(LEGACY_KEY) || "null");
      const verifier = saved && { salt: saved.salt, iterations: saved.iterations || 210000, hash: saved.hash };
      return OrbitNotesPassword.valid(verifier) ? verifier : null;
    } catch {
      return null;
    }
  };
  const record = () => rows("preferences").find((p) => p.id === OrbitNotesPassword.recordID);
  /** The synced verifier; the device-only one until it has been uploaded. Null when there is none. */
  const verifier = () => {
    const synced = record();
    if (synced) return OrbitNotesPassword.valid(synced.password) ? synced.password : null;
    return legacy();
  };
  const hasPassword = () => !!verifier();
  /** Saves the verifier (null removes the password) and reads it back, so the next check sees it. */
  async function save(value) {
    await put("preferences", OrbitNotesPassword.record(value, Math.max(Date.now(), (record()?.updatedAt ?? 0) + 1)));
    await load(true);
  }
  async function setPassword(password) {
    await save(await OrbitNotesPassword.create(password));
    localStorage.removeItem(LEGACY_KEY);
    unlocked = true;
  }
  const check = (password) => OrbitNotesPassword.check(password, verifier());
  /**
   * Uploads a password kept only on this device. When another device's password has already synced,
   * that one is the notes password everywhere and this device's old one is dropped.
   */
  let migrating = false;
  async function migrate() {
    const old = legacy();
    if (!old || migrating) return;
    if (record()) return localStorage.removeItem(LEGACY_KEY);
    migrating = true;
    try {
      await save(old);
      localStorage.removeItem(LEGACY_KEY);
    } catch (error) {
      console.warn("orbit.notesPassword", error);
    } finally {
      migrating = false;
    }
  }

  const list = (id) => (id ? rows("lists").find((l) => l.id === id) : null);
  /** Whether a note sits behind the password: locked itself, or in a locked section. */
  const isLocked = (note) => !!note && (note.locked === true || list(note.listID)?.locked === true);
  /** Locked and not yet unlocked this session. */
  const isSealed = (note) => isLocked(note) && !unlocked;
  const sectionSealed = (id) => list(id)?.locked === true && !unlocked;
  /** A page in a hidden section: no title or text in lists and search. */
  const isHidden = (note) => !!note && list(note.listID)?.hidden === true;
  const anyLocks = () => rows("tasks").some((t) => t.isNote && t.locked) || rows("lists").some((l) => l.locked);

  /** Locks again. An open locked page is saved and swapped for a blank page to write on. */
  function lockNow() {
    if (!unlocked) return;
    if (page === "note" && isLocked(rows("tasks").find((t) => t.id === noteID))) {
      void saveNote().then(() => {
        unlocked = false;
        if (page === "note" && isLocked(rows("tasks").find((t) => t.id === noteID))) openNote(null);
        else render();
      });
      return;
    }
    unlocked = false;
    if (["note", "lists"].includes(page)) render();
  }
  // Minimising or hiding the window locks again.
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) lockNow();
  });

  /**
   * Asks for the password (or to create one, when none is set). Resolves true once unlocked; false if
   * cancelled. `mode` "change" asks for the current password, then a new one.
   */
  function prompt({ mode = hasPassword() ? "unlock" : "create", reason = "" } = {}) {
    let dialog = $("#lock-dialog");
    if (!dialog) {
      dialog = document.createElement("dialog");
      dialog.id = "lock-dialog";
      dialog.className = "lock-dialog";
      dialog.setAttribute("aria-labelledby", "lock-dialog-title");
      document.body.append(dialog);
    }
    const creating = mode === "create" || mode === "new";
    const title = { create: "Set a notes password", unlock: "Unlock notes", change: "Change notes password" }[
      mode === "new" ? "change" : mode
    ];
    dialog.innerHTML = `<form method="dialog" class="lock-form">
      <svg class="ui-icon lock-glyph" viewBox="0 0 24 24" aria-hidden="true"><path d="${LOCK_PATH}"/></svg>
      <h2 id="lock-dialog-title">${title}</h2>
      <p class="secondary">${esc(
        reason ||
          (creating
            ? "One password locks every locked note and section, on all your devices. It can't be recovered, so choose one you'll remember."
            : "Enter your notes password."),
      )}</p>
      <input type="password" name="password" aria-label="${creating ? "New password" : "Password"}" placeholder="${creating ? "New password" : "Password"}" autocomplete="${creating ? "new-password" : "current-password"}" required />
      ${creating ? '<input type="password" name="confirm" aria-label="Confirm password" placeholder="Confirm password" autocomplete="new-password" required />' : ""}
      <p class="lock-error" role="alert"></p>
      <footer><button type="button" data-lock-cancel>Cancel</button><button type="submit" class="primary">${creating ? "Set password" : mode === "change" ? "Next" : "Unlock"}</button></footer>
    </form>`;
    const form = dialog.querySelector("form"),
      error = dialog.querySelector(".lock-error");
    return new Promise((resolve) => {
      let result = false;
      dialog.querySelector("[data-lock-cancel]").onclick = () => dialog.close();
      dialog.addEventListener("close", () => resolve(result), { once: true });
      form.onsubmit = async (event) => {
        event.preventDefault();
        const password = form.elements.password.value;
        if (creating) {
          if (password.length < 4) return (error.textContent = "Use at least 4 characters.");
          if (password !== form.elements.confirm.value) return (error.textContent = "The passwords don't match.");
          await setPassword(password);
          result = true;
          dialog.close();
          return;
        }
        if (!(await check(password))) {
          error.textContent = "That password isn't right.";
          form.elements.password.select();
          dialog
            .querySelector(".lock-form")
            .animate(
              [
                { transform: "translateX(0)" },
                { transform: "translateX(-6px)" },
                { transform: "translateX(6px)" },
                { transform: "translateX(0)" },
              ],
              { duration: 220 },
            );
          return;
        }
        if (mode === "change") {
          dialog.close();
          result = await prompt({ mode: "new", reason: "Choose a new password." });
          return;
        }
        unlocked = true;
        result = true;
        dialog.close();
      };
      openDialog(dialog);
      form.elements.password.focus();
    });
  }
  /** Resolves true when locked content may be shown: already unlocked, or the password was entered. */
  const unlock = async (reason) => unlocked || (await prompt({ reason }));
  /** Before locking something, make sure a password exists (creating one if needed). */
  const ensurePassword = async () => hasPassword() || (await prompt({ mode: "create" }));

  return {
    isLocked,
    isSealed,
    isHidden,
    sectionSealed,
    hasPassword,
    anyLocks,
    unlock,
    ensurePassword,
    lockNow,
    changePassword: () => prompt({ mode: hasPassword() ? "change" : "create" }),
    migrate,
    get unlocked() {
      return unlocked;
    },
  };
})();
const UNLOCK_PATH = "M6 11h12v10H6zM8 11V7a4 4 0 0 1 7.5-2";
const LOCK_PATH = "M6 11h12v10H6zM8 11V7a4 4 0 0 1 8 0v4";

/** Lock / Remove lock for a note, for its menus. */
function lockEntries(note) {
  if (!note) return [];
  const own = note.locked === true;
  return [
    [
      own ? "Remove lock" : "Lock note",
      async () => {
        if (
          own
            ? !(await OrbitLocks.unlock("Enter your password to remove this lock."))
            : !(await OrbitLocks.ensurePassword())
        )
          return;
        if (page === "note" && noteID === note.id) await saveNote();
        const current = rows("tasks").find((t) => t.id === note.id) || note;
        await action(() => put("tasks", { ...clean(current), locked: own ? null : true, updatedAt: Date.now() }));
      },
    ],
  ];
}
/** Lock / hide choices for a note section's menu. */
function sectionLockEntries(id) {
  const section = rows("lists").find((l) => l.id === id);
  if (!section) return [];
  const save = (change) => action(() => put("lists", { ...clean(section), ...change, updatedAt: Date.now() }));
  return [
    [
      section.locked ? "Unlock section" : "Lock section",
      async () => {
        if (
          section.locked
            ? !(await OrbitLocks.unlock("Enter your password to unlock this section."))
            : !(await OrbitLocks.ensurePassword())
        )
          return;
        await save({ locked: section.locked ? null : true });
      },
    ],
    [section.hidden ? "Show titles" : "Hide titles", () => save({ hidden: section.hidden ? null : true })],
  ];
}
/** "Move to section" for a note's menus: General (no section), each note section, then Someday. As on iOS. */
/** Moves a note to a section (null: no section). Saves an open page first. */
async function moveNoteTo(id, listID) {
  if (page === "note" && noteID === id) await saveNote();
  const current = rows("tasks").find((t) => t.id === id);
  if (!current || (current.listID || null) === listID) return;
  await action(() => put("tasks", { ...clean(current), listID, updatedAt: Date.now() }));
}
function noteMoveEntry(note) {
  const move = (listID) => moveNoteTo(note.id, listID);
  const here = note.listID || null;
  const choices = [[null, "General"], ...orderedLists("notes").map((l) => [l.id, l.name]), [SOMEDAY, "Someday"]];
  return ["Move to section", null, choices.map(([id, name]) => [id === here ? `${name} ✓` : name, () => move(id)])];
}
/** Opens a note's page as a task (from right-click), unlocking first if needed. */
async function noteMenuToTask(note) {
  if (OrbitLocks.isSealed(note) && !(await OrbitLocks.unlock())) return;
  if (page === "note" && noteID === note.id) await saveNote();
  const current = rows("tasks").find((t) => t.id === note.id) || note;
  await action(async () => {
    await put("tasks", noteToTask(current));
    pendingNotes.delete(current.id);
    if (lastNoteID === current.id) {
      lastNoteID = null;
      localStorage.removeItem("lastNoteID");
    }
    if (noteID === current.id) {
      noteID = null;
      page = "lists";
    }
  });
}
