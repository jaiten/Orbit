const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { publishRelease } = require("../scripts/publish-release.cjs");

test("a release stays in draft until every asset is present, then repeated runs leave it untouched", () => {
  const dist = fs.mkdtempSync(path.join(os.tmpdir(), "orbit-release-"));
  const commit = "a".repeat(40);
  const files = [
    "latest.yml",
    "Orbit-Setup-0.3.4.exe",
    "Orbit-Setup-0.3.4.exe.blockmap",
    "Orbit-0.3.4.exe",
    "Orbit-Setup.exe",
    "Orbit-Mac.dmg",
  ];
  const macUpdates = ["latest-mac.yml", "Orbit-0.3.4-universal.zip", "Orbit-0.3.4-universal.zip.blockmap"];
  let release = null;
  let latest = null;
  let omitAsset = true;
  let uploads = 0;
  const gh = (...args) => {
    assert.equal(args[0], "release", "Drafts must be looked up through a draft-aware API");
    switch (args[1]) {
      case "view":
        if (args[2] === "--repo" && latest) return JSON.stringify(latest);
        if (args[2] === "v0.3.4" && release) return JSON.stringify(release);
        throw Object.assign(Error("missing release"), { stderr: "release not found" });
      case "create":
        release = { isDraft: true, targetCommitish: commit, assets: [] };
        return "";
      case "upload":
        uploads++;
        release.assets = args
          .slice(3, args.indexOf("--repo"))
          .filter((file) => !omitAsset || path.basename(file) !== "Orbit-Mac.dmg")
          .map((file) => ({ name: path.basename(file), size: fs.statSync(file).size }));
        return "";
      case "edit":
        assert.deepEqual(release.assets.map((asset) => asset.name).sort(), [...files, ...macUpdates].sort());
        assert.ok(args.includes("--draft=false"));
        release.isDraft = false;
        return "";
      default:
        throw Error("Unexpected command");
    }
  };
  try {
    // The fixed-name copy is made by publishRelease itself.
    const versioned = [...files.slice(0, 4), "Orbit-0.3.4-universal.dmg"];
    versioned.slice(0, -1).forEach((name) => fs.writeFileSync(path.join(dist, name), name));
    const options = { version: "0.3.4", repo: "jaiten/Orbit", commit, dist, gh };
    assert.throws(() => publishRelease(options), /Orbit-0.3.4-universal.dmg/);
    assert.equal(release, null);
    fs.writeFileSync(path.join(dist, versioned.at(-1)), versioned.at(-1));
    latest = { assets: [{ name: "latest-mac.yml" }] };
    assert.throws(() => publishRelease(options), /after automatic Mac updates have shipped/);
    latest = null;
    assert.throws(() => publishRelease(options), /upload incomplete/);
    assert.equal(release.isDraft, true);
    omitAsset = false;
    fs.writeFileSync(path.join(dist, macUpdates[0]), macUpdates[0]);
    assert.throws(() => publishRelease(options), /Orbit-0.3.4-universal.zip/);
    macUpdates.slice(1).forEach((name) => fs.writeFileSync(path.join(dist, name), name));
    assert.match(publishRelease(options), /Published https/);
    assert.equal(release.isDraft, false);
    assert.equal(
      fs.readFileSync(path.join(dist, "Orbit-Setup.exe"), "utf8"),
      "Orbit-Setup-0.3.4.exe",
      "The fixed-name installer is the versioned one",
    );
    assert.equal(fs.readFileSync(path.join(dist, "Orbit-Mac.dmg"), "utf8"), "Orbit-0.3.4-universal.dmg");
    const count = uploads;
    assert.match(publishRelease(options), /already published/);
    assert.equal(uploads, count, "A public release must not be overwritten");
    release.isDraft = true;
    release.targetCommitish = "b".repeat(40);
    assert.throws(() => publishRelease(options), /another commit/);
  } finally {
    fs.rmSync(dist, { recursive: true, force: true });
  }
});
