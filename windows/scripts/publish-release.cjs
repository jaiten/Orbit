// Publish only validated CI artifacts. An existing public release is never overwritten.
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");

function publishRelease({ version, repo, commit, dist, gh }) {
  if (!/^\d+\.\d+\.\d+$/.test(version || "") || repo !== "jaiten/Orbit" || !/^[a-f0-9]{40}$/.test(commit || ""))
    throw Error("Invalid release coordinates");
  const tag = `v${version}`;
  // GitHub's latest/download redirects use these fixed names. The release tag retains the version.
  const installers = [
    [`Orbit-Setup-${version}.exe`, "Orbit-Setup.exe"],
    [`Orbit-${version}-universal.dmg`, "Orbit-Mac.dmg"],
  ];
  const checkedAsset = (name) => {
    const file = path.resolve(dist, name);
    if (!fs.statSync(file).size) throw Error(`Empty release asset: ${file}`);
    return file;
  };
  const files = ["latest.yml", installers[0][0], `Orbit-Setup-${version}.exe.blockmap`, `Orbit-${version}.exe`].map(
    checkedAsset,
  );
  const macZip = `Orbit-${version}-universal.zip`;
  const macUpdateNames = ["latest-mac.yml", macZip, macZip + ".blockmap"];
  const hasMacUpdates = macUpdateNames.some((name) => fs.existsSync(path.resolve(dist, name)));
  if (hasMacUpdates) files.push(...macUpdateNames.map(checkedAsset));
  const sources = installers.map(([versioned]) => checkedAsset(versioned));
  installers.forEach(([, stable], index) => {
    const file = path.resolve(dist, stable);
    fs.copyFileSync(sources[index], file);
    files.push(file);
  });
  // The REST /releases/tags endpoint cannot find an unpublished draft with no tag ref.
  const findRelease = (tagArgs = [tag]) => {
    try {
      return JSON.parse(gh("release", "view", ...tagArgs, "--repo", repo, "--json", "isDraft,targetCommitish,assets"));
    } catch (error) {
      if (!/HTTP 404|release not found/i.test(String(error.stderr))) throw error;
      return null;
    }
  };
  let release = findRelease();
  if (release && !release.isDraft)
    return `${tag} is already published; bump windows/package.json to ship another update.`;
  if (release && release.targetCommitish !== commit) throw Error("Existing draft belongs to another commit");
  if (!hasMacUpdates && findRelease([])?.assets.some((asset) => asset.name === "latest-mac.yml"))
    throw Error("Cannot publish an ad hoc Mac build after automatic Mac updates have shipped");
  if (!release) {
    const notes = path.join(os.tmpdir(), "orbit-windows-release-notes.txt");
    const macNotes = hasMacUpdates
      ? "Install this signed build once from the website. It downloads future updates automatically and installs them when you quit Orbit. You can also check in Settings → Updates."
      : "These preview builds are not Apple-notarized. To update, download the latest disk image and replace the installed app.";
    fs.writeFileSync(
      notes,
      `Orbit ${version} for Windows and Mac\n\n## Windows\n\nRun Orbit-Setup-${version}.exe to install or upgrade. Your tasks, notes, habits, preferences and sign-in stay on this PC.\n\nInstalled Orbit versions from 0.3.4 download future updates automatically and offer a restart when ready. You can also check in Settings → Updates. The portable executable requires manual updates.\n\n## Mac\n\nOpen the universal disk image and drag Orbit to Applications. It runs on Apple silicon and Intel. ${macNotes}\n`,
    );
    gh(
      "release",
      "create",
      tag,
      "--repo",
      repo,
      "--target",
      commit,
      "--draft",
      "--title",
      `Orbit ${version} for Windows and Mac`,
      "--notes-file",
      notes,
    );
  }
  gh("release", "upload", tag, ...files, "--repo", repo, "--clobber");
  release = findRelease();
  for (const file of files) {
    const asset = release.assets.find((item) => item.name === path.basename(file));
    if (!asset || asset.size !== fs.statSync(file).size) throw Error(`Release upload incomplete: ${file}`);
  }
  // Move the latest links together only after every installer and Windows update file is present.
  gh("release", "edit", tag, "--repo", repo, "--draft=false", "--latest");
  return `Published https://github.com/${repo}/releases/tag/${tag}`;
}
if (require.main === module) {
  console.log(
    publishRelease({
      version: process.env.ORBIT_RELEASE_VERSION,
      repo: process.env.GITHUB_REPOSITORY,
      commit: process.env.GITHUB_SHA,
      dist: "dist",
      gh: (...args) => execFileSync("gh", args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }),
    }),
  );
}
module.exports = { publishRelease };
