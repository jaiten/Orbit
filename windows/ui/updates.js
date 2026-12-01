// Update events touch only these controls, never re-render an editor while someone is typing.
let updateStatus = { status: "unsupported", currentVersion: "", version: null, percent: 0 };
let preparingUpdate = false;

function updateControls(value = updateStatus) {
  updateStatus = value;
  const ready = value.status === "downloaded";
  const restart = $("#restart-update");
  restart.hidden = !ready;
  restart.title = ready ? `Install Orbit ${value.version} and reopen` : "";
  const home = $("#home-update");
  if (home) {
    home.hidden =
      !value.version ||
      value.version === value.currentVersion ||
      !["downloading", "downloaded", "error"].includes(value.status);
    const label = ready
      ? `Orbit ${value.version} is ready — restart to update`
      : value.status === "error"
        ? `Orbit ${value.version} is available — retry update`
        : `Downloading Orbit ${value.version}: ${value.percent}%`;
    home.title = label;
    home.setAttribute("aria-label", label);
    home.onclick = () => {
      if (ready) void restartToUpdate();
      else void goTo("settings").then(() => $("#update-status")?.scrollIntoView({ block: "center" }));
    };
  }
  const status = $("#update-status");
  const check = $("#check-updates");
  const install = $("#install-update");
  const download = $("#download-mac");
  const messages = {
    unsupported: isMac
      ? "Install new Mac builds over your current copy of Orbit."
      : "Automatic updates are available in the installed Windows app.",
    idle: isMac
      ? "Updates download in the background and install when you quit Orbit."
      : "Updates download automatically. You choose when to restart.",
    checking: "Checking for updates…",
    current: "You’re up to date.",
    downloading: `Downloading Orbit ${value.version}… ${value.percent}%`,
    downloaded: `Orbit ${value.version} is ready to install.`,
    installing: "Restarting to update…",
    error: "Couldn’t finish updating. Check your connection and try again.",
  };
  if (status) status.textContent = messages[value.status] || messages.idle;
  if (check) {
    check.hidden = value.status === "unsupported" || ready || value.status === "installing";
    check.disabled = ["checking", "downloading"].includes(value.status);
    check.textContent = value.status === "error" ? "Try again" : "Check for updates";
  }
  if (install) install.hidden = !ready;
  if (download) download.hidden = !["unsupported", "error"].includes(value.status);
}

async function checkForUpdates() {
  if (!api.updates) return;
  try {
    updateControls(await api.updates("check"));
  } catch {
    updateControls({ ...updateStatus, status: "error" });
  }
}

function updateDraftIsOpen() {
  return document.querySelector("dialog[open]") || inlineDraft.trim() || $("#inline-task-input")?.value.trim();
}

async function restartToUpdate() {
  if (preparingUpdate) return;
  preparingUpdate = true;
  try {
    if (updateDraftIsOpen()) {
      showNotice("Finish or clear your draft before restarting to update.");
      return;
    }
    const latest = await api.updates("prepare-install");
    updateControls(latest);
    if (latest.status !== "downloaded") return;
    if (page === "note") await saveNote(true);
    if (updateDraftIsOpen()) {
      showNotice("Finish or clear your draft before restarting to update.");
      return;
    }
    updateControls(await api.updates("install", latest.version));
  } catch (error) {
    showNotice(error.message);
  } finally {
    preparingUpdate = false;
  }
}

function bindUpdates() {
  updateControls();
  if ($("#download-mac"))
    $("#download-mac").onclick = () => action(() => api.openLink("https://getorbitplanner.com/download/mac/"));
  if ($("#check-updates"))
    $("#check-updates").onclick = async () => {
      try {
        updateControls(await api.updates("check"));
      } catch (error) {
        showNotice(error.message);
      }
    };
  if ($("#install-update")) $("#install-update").onclick = () => void restartToUpdate();
}

$("#restart-update").onclick = () => void restartToUpdate();
if (api.onUpdateStatus) api.onUpdateStatus(updateControls);
if (api.updates)
  void api
    .updates("status")
    .then(updateControls)
    .catch(() => {});
