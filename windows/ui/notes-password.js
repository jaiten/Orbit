// The notes password, synced as one preferences record so a note locked on one device opens with the
// same password on the others (iPhone: NotesPassword.swift; cases in shared/test-cases/notes-password.json).
//
// The password itself never leaves the device that typed it: the record holds only a PBKDF2-SHA256
// verifier — a random salt, the iteration count and the derived 32 bytes, all as hex. The salt string's
// UTF-8 bytes are the PBKDF2 salt, as the earlier device-only lock stored it, so old hashes still check.
// `password` is null once the password has been removed.
(function (root) {
  const recordID = "00000000-0000-4000-8000-000000000005";
  const ITERATIONS = 210000;
  const hexPattern = /^[0-9a-f]+$/;
  const subtle = () => (root.crypto || globalThis.crypto).subtle;
  const hex = (bytes) => [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");

  /** A verifier this app can check: hex salt and 64-hex-digit hash, a sane iteration count, nothing else. */
  function valid(verifier) {
    return (
      !!verifier &&
      typeof verifier === "object" &&
      Object.keys(verifier).every((key) => ["salt", "iterations", "hash"].includes(key)) &&
      typeof verifier.salt === "string" &&
      verifier.salt.length >= 16 &&
      verifier.salt.length <= 128 &&
      hexPattern.test(verifier.salt) &&
      typeof verifier.hash === "string" &&
      verifier.hash.length === 64 &&
      hexPattern.test(verifier.hash) &&
      Number.isInteger(verifier.iterations) &&
      verifier.iterations >= 10000 &&
      verifier.iterations <= 10000000
    );
  }
  /** A preferences record a backup or another device may hold: a verifier, or null once removed. */
  const validRecord = (p) =>
    !!p && typeof p === "object" && p.id === recordID && (p.password === null || valid(p.password));

  async function derive(password, salt, iterations = ITERATIONS) {
    const key = await subtle().importKey("raw", new TextEncoder().encode(password), "PBKDF2", false, ["deriveBits"]);
    const bits = await subtle().deriveBits(
      { name: "PBKDF2", hash: "SHA-256", salt: new TextEncoder().encode(salt), iterations },
      key,
      256,
    );
    return hex(bits);
  }
  /** A new verifier for `password`, with a fresh random salt. */
  async function create(password, salt = hex((root.crypto || globalThis.crypto).getRandomValues(new Uint8Array(16)))) {
    return { salt, iterations: ITERATIONS, hash: await derive(password, salt) };
  }
  /** Whether `password` matches `verifier`. Compares every digit, so timing says nothing. */
  async function check(password, verifier) {
    if (!valid(verifier)) return false;
    const hash = await derive(password, verifier.salt, verifier.iterations);
    let difference = hash.length ^ verifier.hash.length;
    for (let i = 0; i < hash.length; i++) difference |= hash.charCodeAt(i) ^ verifier.hash.charCodeAt(i);
    return difference === 0;
  }
  /** The record to save: the verifier (or null to remove the password) and when it changed. */
  const record = (verifier, updatedAt = Date.now()) => ({
    id: recordID,
    password:
      verifier && valid(verifier)
        ? { salt: verifier.salt, iterations: verifier.iterations, hash: verifier.hash }
        : null,
    updatedAt,
  });

  const api = { recordID, ITERATIONS, valid, validRecord, derive, create, check, record };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.OrbitNotesPassword = api;
})(typeof window === "undefined" ? globalThis : window);
