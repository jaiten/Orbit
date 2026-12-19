// Settings: appearance, accent, reminders and your data. Account has its own page.
const appearances = ["system", "light", "dark"];
function applyAppearance(name) {
  if (!appearances.includes(name)) name = "system";
  document.documentElement.dataset.appearance = name;
  try {
    localStorage.setItem("appearance", name);
  } catch {
    /* Storage can be unavailable; the choice still applies for this session. */
  }
  void window.orbit?.setAppearance?.(name)?.catch?.(() => {});
  // After the theme changes, once styles have settled.
  setTimeout(() => typeof syncTitleBar === "function" && syncTitleBar(), 0);
}
// On Windows 11 the sidebar shows the window's Mica material (see polish.css).
if (window.orbit?.mica) document.documentElement.dataset.mica = "";
// The window buttons sit over the page: they take its background and text colours.
if (window.orbit?.titleOverlay) document.documentElement.dataset.titleBar = "overlay";
// On a Mac the traffic lights sit over the sidebar's top-left instead (see unslop.css).
if (window.orbit?.titleMac) document.documentElement.dataset.titleMac = "";
function syncTitleBar() {
  if (!window.orbit?.titleOverlay) return;
  const hex = (css) => {
    const [r, g, b] = (css.match(/\d+(\.\d+)?/g) || []).map(Number);
    return (
      "#" +
      [r, g, b]
        .map((n) =>
          Math.round(n || 0)
            .toString(16)
            .padStart(2, "0"),
        )
        .join("")
    );
  };
  const style = getComputedStyle(document.querySelector("main") || document.body);
  void window.orbit
    .setTitleBar({ color: hex(style.backgroundColor), symbolColor: hex(style.color) })
    ?.catch?.(() => {});
}
matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => setTimeout(syncTitleBar, 0));
applyAppearance(localStorage.getItem("appearance") || "system");

function choiceButtons(attribute, values, current) {
  return values
    .map(
      (name) =>
        `<button data-${attribute}="${name}" aria-pressed="${current === name}">${name[0].toUpperCase() + name.slice(1)}</button>`,
    )
    .join("");
}

function applyCompact(value) {
  document.documentElement.dataset.compact = String(value);
  localStorage.setItem("compactRows", String(value));
}
applyCompact(localStorage.getItem("compactRows") === "true");

/** Keeps the quick add bar out of sight until you type (see polish.css, data-capture-hidden). */
function applyCaptureHidden(value) {
  document.documentElement.dataset.captureHidden = String(value);
  localStorage.setItem("captureHidden", String(value));
}
applyCaptureHidden(localStorage.getItem("captureHidden") === "true");

const calendarToggle = (calendar, attribute, subtitle) =>
  `<label class="toggle calendar-toggle" data-event-color="${/^#[0-9a-f]{6}$/i.test(calendar.color || "") ? calendar.color : "var(--muted)"}"><input type="checkbox" ${attribute}="${esc(calendar.id)}" ${calendar.shown === false ? "" : "checked"} /><span class="calendar-name"><i></i><span>${esc(calendar.title)}${subtitle ? `<small>${esc(subtitle)}</small>` : ""}</span></span></label>`;

/** Whether Settings → Calendar → Your calendars is open; kept across re-renders. */
let calendarDropdownOpen = false;

/**
 * Settings → Calendar: every calendar in one dropdown, grouped by account (Google and Microsoft
 * accounts linked on this device, then calendars shared from the other devices), then the
 * buttons to connect another account.
 */
function calendarList() {
  const { accounts = [], calendars = [], available = {} } = state.linkedCalendars || {};
  const service = { google: "Google", microsoft: "Outlook" };
  const linkedAccounts = accounts
    .map(
      (account) => `<div class="linked-account">
        <div class="linked-account-head"><span><strong>${esc(service[account.provider])}</strong><small>${esc(account.email)}</small></span><button data-disconnect-account="${esc(account.id)}">Disconnect</button></div>
        ${account.error ? `<p class="secondary linked-account-error">${esc(account.error)}</p>` : ""}
        <div class="calendar-toggles">${calendars
          .filter((calendar) => calendar.account === account.id)
          .sort((a, b) => !!b.primary - !!a.primary || String(a.title).localeCompare(String(b.title)))
          .map((calendar) => calendarToggle(calendar, "data-linked-calendar", calendar.writable ? "" : "Read-only"))
          .join("")}</div>
      </div>`,
    )
    .join("");
  const connect = ["google", "microsoft"]
    .map(
      (provider) =>
        `<button data-connect-calendar="${provider}" ${available[provider] ? "" : "disabled"}>Connect ${provider === "google" ? "Google Calendar" : "Outlook / Microsoft 365"}</button>`,
    )
    .join("");
  // A calendar also connected above is listed there only; turning it off here would hide it on the iPhone too.
  const shared = sharedCalendars().filter((calendar) => !calendar.alsoLinked);
  const sharedGroups = [...new Set(shared.map((calendar) => calendar.account || "Other devices"))]
    .sort((a, b) => a.localeCompare(b))
    .map(
      (account) => `<div class="linked-account">
        <div class="linked-account-head"><span><strong>${esc(account)}</strong><small>From your other devices</small></span></div>
        <div class="calendar-toggles">${shared
          .filter((calendar) => (calendar.account || "Other devices") === account)
          .sort((a, b) => String(a.title).localeCompare(String(b.title)))
          .map((calendar) => calendarToggle(calendar, "data-calendar-shown", ""))
          .join("")}</div>
      </div>`,
    )
    .join("");
  const all = [
    ...calendars.filter((calendar) => accounts.some((account) => account.id === calendar.account)),
    ...shared,
  ];
  const shownCount = all.filter((calendar) => calendar.shown !== false).length;
  const dropdown = all.length
    ? `<details class="calendar-dropdown" id="calendar-dropdown" ${calendarDropdownOpen ? "open" : ""}>
        <summary><span>Your calendars</span><small>${shownCount === all.length ? `${all.length} shown` : `${shownCount} of ${all.length} shown`}</small></summary>
        <div class="calendar-dropdown-body">${linkedAccounts}${sharedGroups}
          ${shared.length ? '<p class="secondary">Turning off a calendar from another device hides it on every device. Calendars from another computer are read-only here; edits to an iPhone\'s calendars are saved the next time Orbit syncs on that iPhone.</p>' : ""}
        </div>
      </details>`
    : `${linkedAccounts}<p class="secondary">No calendars yet. Connect an account below, or connect calendars in Orbit on your iPhone (Settings → Calendars) or another computer signed in to the same Orbit account.</p>`;
  return `<h3>Calendars</h3>
    ${dropdown}
    <h3>Connect an account</h3>
    <p class="secondary">Connect Google or Outlook to see and edit its calendars here. Changes are saved straight to the calendar, and the first device to connect a calendar shares it with the rest.</p>
    <div class="fields calendar-connect">${connect}</div>
    <label class="toggle"><input type="checkbox" id="calendar-share-toggle" /> Share these calendars with your other devices</label>
    ${available.google || available.microsoft ? "" : '<p class="secondary">Calendar sign-in isn\'t set up in this build of Orbit.</p>'}`;
}

/** Settings → Sidebar order: drag a row (anywhere but its buttons); the others slide out of the way. */
function bindNavOrderDrag() {
  const list = $(".nav-order-list");
  if (!list) return;
  list.querySelectorAll("li[data-nav-item]").forEach((item) => {
    item.onpointerdown = (down) => {
      if (down.button !== 0 || down.target.closest("button")) return;
      down.preventDefault();
      item.setPointerCapture(down.pointerId);
      item.classList.add("dragging");
      const offset = down.clientY - item.getBoundingClientRect().top;
      let shift = 0;
      item.onpointermove = (move) => {
        // The row follows the pointer and trades places with a neighbour once it passes that neighbour's middle.
        const top = move.clientY - offset;
        const rows = [...list.querySelectorAll("li[data-nav-item]")];
        const previous = rows[rows.indexOf(item) - 1],
          next = rows[rows.indexOf(item) + 1];
        if (previous && top < previous.getBoundingClientRect().top + previous.offsetHeight / 2) previous.before(item);
        else if (next && top + item.offsetHeight > next.getBoundingClientRect().top + next.offsetHeight / 2)
          next.after(item);
        shift = top - (item.getBoundingClientRect().top - shift);
        item.style.transform = `translateY(${shift}px)`;
      };
      const finish = () => {
        item.onpointermove = item.onpointerup = item.onpointercancel = null;
        item.classList.remove("dragging");
        item.style.transform = "";
        const order = [...list.querySelectorAll("li[data-nav-item]")].map((row) => row.dataset.navItem);
        if (order.join(",") !== navOrder().join(",")) saveNavOrder(order);
        render();
      };
      item.onpointerup = finish;
      item.onpointercancel = finish;
    };
  });
}

/**
 * Shuffle colours: every habit, task category and note section gets a new colour at random, never the one
 * it had and never the same as the item before it. One change, so Undo (Ctrl+Z) puts them all back.
 */
async function shuffleColours() {
  const items = [
    ...rows("habits").map((item) => ["habits", item]),
    ...rows("lists")
      .filter((list) => list.id !== SOMEDAY)
      .map((item) => ["lists", item]),
  ];
  if (!items.length) return showNotice("Add a habit or a category first.", { dismissAfter: 3000 });
  let previous = null;
  const changes = items.map(([entity, item]) => {
    const choices = HABIT_COLORS.filter((c) => c !== item.color && c !== previous);
    previous = choices[Math.floor(Math.random() * choices.length)];
    return { key: `${entity}/${item.id}`, payload: { ...clean(item), color: previous, updatedAt: Date.now() } };
  });
  await action(() => api.batch(changes));
  showNotice(
    `New colours for ${items.length} ${items.length === 1 ? "item" : "items"}. ${shortcutLabel("Ctrl+Z")} puts them back.`,
    {
      dismissAfter: 4000,
    },
  );
}
/** Accent choices: unlocked ones as buttons; locked ones show which badge opens them. */
function accentButtons(current) {
  const open = new Set(availableAccents());
  return accents
    .map((name) => {
      const label = name[0].toUpperCase() + name.slice(1);
      const swatch = `<i class="accent-swatch" data-swatch="${name}" aria-hidden="true"></i>`;
      if (open.has(name))
        return `<button data-accent="${name}" aria-pressed="${current === name}">${swatch}${label}</button>`;
      const badge = OrbitRewards.unlockedBy(name);
      return `<button class="locked-accent" disabled title="Unlocks with the ${esc(badge?.title || "")} badge (${esc(badge?.detail || "")})" aria-label="${label}, locked: ${esc(badge?.detail || "")}">${swatch}🔒 ${label}</button>`;
    })
    .join("");
}

/** Says in words how the locked accents open, since a disabled button's tooltip is easy to miss. */
function lockedAccentsNote() {
  const open = new Set(availableAccents());
  const locked = accents.filter((name) => !open.has(name));
  if (!locked.length) return "";
  const parts = locked.map((name) => {
    const badge = OrbitRewards.unlockedBy(name);
    return `${name[0].toUpperCase() + name.slice(1)}: ${badge?.detail || "earn its badge"}`;
  });
  return `<p class="secondary locked-accents-note">Locked colours open with Milestones badges. ${esc(parts.join(". "))}.</p>`;
}

function renderSettings() {
  const root = document.documentElement.dataset;
  // Two columns: the sections listed on the left jump to them in the pane on the right (see bindSettingsNav).
  return `<header class="page-head"><div><div class="eyebrow">Preferences</div><h1>Settings</h1></div></header>
    <div class="settings-split"><nav class="settings-nav" id="settings-nav" aria-label="Settings sections"></nav><div class="settings-pane">
    <section class="settings-block" id="account-settings"><h2>Account</h2>
      ${accountBody()}
    </section>
    <section class="settings-block" id="appearance-settings"><h2>Appearance</h2>
      <div class="accent-options segmented" role="group" aria-label="Appearance">${choiceButtons("appearance", appearances, root.appearance)}</div>
      <h3>Accent</h3><div class="accent-options segmented" role="group" aria-label="Accent">${accentButtons(root.accent)}</div>${lockedAccentsNote()}
      <div class="settings-field"><span>Habit and list colours</span><button id="shuffle-colours" title="Give every habit, task category and note section a new colour">Shuffle colours</button></div>
      <label class="toggle"><input type="checkbox" id="compact-rows" ${root.compact === "true" ? "checked" : ""} /> Compact habits and tasks</label>
      <label class="toggle"><input type="checkbox" id="sounds-toggle" ${OrbitSounds.enabled() ? "checked" : ""} /> Sounds when you finish things</label>
    </section>
    <section class="settings-block" id="sidebar-order"><h2>Layout</h2>
      <h3>Sidebar order</h3>
      <ol class="nav-order-list">${navOrder()
        .map(
          (name, index, all) =>
            `<li data-nav-item="${name}"><span class="nav-order-grip" aria-hidden="true">⠿</span><span>${NAV_NAMES[name]}</span><kbd>${shortcutLabel(`Ctrl+${index + 1}`)}</kbd><button class="icon-button small" data-nav-move="${name}" data-step="-1" aria-label="Move ${NAV_NAMES[name]} up" ${index === 0 ? "disabled" : ""}>↑</button><button class="icon-button small" data-nav-move="${name}" data-step="1" aria-label="Move ${NAV_NAMES[name]} down" ${index === all.length - 1 ? "disabled" : ""}>↓</button></li>`,
        )
        .join("")}</ol>
      <button id="restore-nav-order" ${localStorage.getItem("tabOrder") ? "" : "disabled"}>Restore default order</button>
    </section>
    <section class="settings-block" id="today-preferences"><h2>Today</h2>
      <div class="settings-field"><span>Day starts at</span>${macPicker(
        "day-start",
        "Day starts at",
        OrbitPlanner.DAY_START_CHOICES.map((minutes) => [String(minutes), OrbitPlanner.dayStartLabel(minutes)]),
        String(dayStart()),
      )}</div>
      <label class="toggle"><input type="checkbox" id="progress-tasks" ${localStorage.getItem("progressIncludesTasks") !== "false" ? "checked" : ""} /> Include tasks in daily progress</label>
      <div class="settings-field"><span>Overall progress</span>${macPicker(
        "overall-range",
        "Overall progress range",
        [
          ["7", "Past week"],
          ["30", "Past month"],
        ],
        localStorage.getItem("overallProgressRange") === "7" ? "7" : "30",
      )}</div>
      ${
        isMac
          ? `<div class="settings-field"><span>Widget history</span>${macPicker(
              "widget-range",
              "Widget history",
              [
                ["7", "Past week"],
                ["30", "Past month"],
              ],
              String(widgetRange()),
            )}</div>`
          : ""
      }
    </section>
    <section class="settings-block" id="quick-add-settings"><h2>Quick add</h2>
      <label class="toggle"><input type="checkbox" id="capture-hidden" ${root.captureHidden === "true" ? "checked" : ""} /> Hide quick add until I type</label>
      <div class="settings-field"><span>Quick add from anywhere</span><div id="global-shortcut-wrap"></div></div>
      ${rulesBody()}
    </section>
    <section class="settings-block" id="calendar-preferences"><h2>Calendar</h2>
      <div class="settings-field"><span>Clock format</span>${macPicker(
        "calendar-clock",
        "Calendar clock format",
        [
          ["12", "12 hour (AM / PM)"],
          ["24", "24 hour"],
        ],
        localStorage.getItem("calendarClock") === "24" ? "24" : "12",
      )}</div>
      <div class="settings-field"><span>Start week on</span>${macPicker(
        "calendar-week-start",
        "Start week on",
        [
          ["0", "Sunday"],
          ["1", "Monday"],
        ],
        String(calendarWeekStart === 1 ? 1 : 0),
      )}</div>
      <div class="settings-field"><span>Task colour</span>${macPicker(
        "calendar-task-color",
        "Colour of tasks in Calendar",
        calendarTaskColorChoices(),
        calendarTaskColorChoice(),
      )}</div>
      ${calendarList()}
    </section>
    <section class="settings-block" id="desktop-settings"><h2>Notifications</h2>
      <label class="toggle"><input type="checkbox" id="notifications-toggle" /> Show reminders for tasks and habits</label>
      <div class="settings-field"><span>Tasks with a time</span>${macPicker(
        "task-reminder",
        "Remind me of tasks with a time",
        TASK_REMINDER_CHOICES.map(([value, label]) => [String(value), label]),
        String(captureRules().taskReminder),
      )}</div>
      <p class="secondary">A task with its own reminders uses those instead. Syncs to your iPhone.</p>
      <div class="settings-field"><span>Evening check-in</span><div id="evening-wrap"></div></div>
      <p class="secondary">Only if something is still left that day.</p>
    </section>
    <section class="settings-block" id="writing-settings"><h2>Notes & Writing</h2>
      <label class="toggle"><input type="checkbox" id="autocorrect-toggle" ${OrbitAutocorrect.settings().enabled ? "checked" : ""} /> Correct as you type</label>
      <label class="toggle"><input type="checkbox" id="autocorrect-apostrophes" ${OrbitAutocorrect.settings().apostrophes ? "checked" : ""} /> Add apostrophes (dont → don't, im → I'm)</label>
      <label class="toggle"><input type="checkbox" id="autocorrect-spelling" ${OrbitAutocorrect.settings().spelling ? "checked" : ""} /> Fix one-letter typos the spell checker is sure about</label>
      <label class="settings-stack" for="autocorrect-rules"><span>Your rules, one per line</span>
        <textarea id="autocorrect-rules" rows="3" placeholder="btw = by the way" spellcheck="false">${esc(OrbitAutocorrect.customText())}</textarea></label>
      <p class="secondary">${shortcutLabel("Ctrl+Z")} right after a correction takes it back.</p>
      <button id="notes-password">${OrbitLocks.hasPassword() ? "Change Notes Password" : "Set Notes Password"}</button>
      <p class="secondary">One password unlocks locked notes and sections on all your devices. Right-click a note or section to lock it.</p>
    </section>
    <section class="settings-block" id="shortcut-settings"><h2>Shortcuts</h2>
      <button id="show-shortcuts">Keyboard Shortcuts</button>
      <p class="secondary">Every keyboard shortcut in Orbit, in one list.</p>
    </section>
    <section class="settings-block" id="milestone-settings"><h2>Milestones</h2>
      ${milestonesBody()}
    </section>
    <section class="settings-block" id="data-settings"><h2>Data & Backup</h2>
      <button id="export-backup">Export Everything (JSON)</button><button id="export-csv">Export Tasks (CSV)</button
      ><button id="import-backup">Import…</button>
      <p class="secondary">The JSON file holds your tasks, lists and habit history and can be imported on iPhone, Mac or Windows. No account details are included.</p>
      <div id="import-confirm"></div>
      ${
        hasExamples()
          ? `<button id="remove-examples">Remove Examples</button>
      <p class="secondary">Removes the example tasks, list and habits. Anything you added stays.</p>`
          : ""
      }
    </section>
    <section class="settings-block" id="update-settings"><h2>Updates</h2>
      <p id="update-status" class="secondary" role="status"></p>
      ${isMac ? '<button id="download-mac">Download latest for Mac</button>' : ""}
      <button id="check-updates">Check for updates</button><button id="install-update" hidden>Restart to update</button>
    </section>
    </div></div>
  `;
}

/**
 * Settings shows one section at a time: the sections are listed on the left (the list stays in view), and
 * choosing one shows only that section on the right. The choice is kept while the app is open, by the
 * section's id so it survives re-renders. Arrow keys move between sections in the list.
 */
let settingsSection = "";
function bindSettingsNav() {
  const nav = $("#settings-nav");
  if (!nav) return;
  const blocks = [...document.querySelectorAll(".settings-pane > .settings-block")].filter((block) =>
    block.querySelector("h2"),
  );
  if (!blocks.length) return;
  nav.innerHTML =
    blocks
      .map(
        (block) =>
          `<button type="button" role="tab" data-settings-jump="${esc(block.id)}" aria-controls="${esc(block.id)}">${esc(block.querySelector("h2").textContent)}</button>`,
      )
      .join("") +
    `<p class="secondary app-version">Orbit ${esc(state.version || "")} for ${isMac ? "Mac" : "Windows"}</p>`;
  nav.setAttribute("role", "tablist");
  nav.setAttribute("aria-orientation", "vertical");
  const show = (id, focus = false) => {
    if (!blocks.some((block) => block.id === id)) id = blocks[0].id;
    settingsSection = id;
    blocks.forEach((block) => {
      block.hidden = block.id !== id;
      block.setAttribute("role", "tabpanel");
    });
    nav.querySelectorAll("[data-settings-jump]").forEach((button) => {
      const on = button.dataset.settingsJump === id;
      button.classList.toggle("selected", on);
      button.setAttribute("aria-selected", String(on));
      button.tabIndex = on ? 0 : -1;
      if (on && focus) button.focus();
    });
  };
  nav.onclick = (event) => {
    const button = event.target.closest("[data-settings-jump]");
    if (!button) return;
    show(button.dataset.settingsJump);
    scrollTo({ top: 0 });
  };
  nav.onkeydown = (event) => {
    const step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
    if (!step) return;
    event.preventDefault();
    const index = blocks.findIndex((block) => block.id === settingsSection);
    show(blocks[(index + step + blocks.length) % blocks.length].id, true);
  };
  show(settingsSection);
}

/** Opens Settings at a section by its block id (e.g. "quick-add-settings"), for links from elsewhere. */
/** Old page names that now open a Settings section. */
const SETTINGS_PAGES = { account: "account-settings", rules: "quick-add-settings", milestones: "milestone-settings" };
function openSettingsSection(id) {
  settingsSection = id;
}

function bindSettings() {
  bindSettingsNav();
  if ($("#overall-range"))
    bindPickers(
      {
        "overall-range": (value) => {
          localStorage.setItem("overallProgressRange", value);
          publishTodayLayout();
          render();
        },
        "widget-range": (value) => {
          localStorage.setItem("consistencyRange", value);
          refreshMacWidgets();
        },
        "day-start": (value) =>
          action(() =>
            put("preferences", {
              ...(rows("preferences").find((p) => p.id === OrbitPlanner.PREFERENCES_ID) || {}),
              id: OrbitPlanner.PREFERENCES_ID,
              dayStartMinutes: Number(value),
              updatedAt: Date.now(),
            }),
          ),
      },
      $("#today-preferences"),
    );
  bindCaptureRules();
  if ($("#progress-tasks"))
    $("#progress-tasks").onchange = (event) =>
      localStorage.setItem("progressIncludesTasks", String(event.target.checked));
  if ($("#calendar-clock"))
    bindPickers(
      {
        "calendar-clock": (value) => {
          localStorage.setItem("calendarClock", value);
          render();
        },
        "calendar-task-color": (value) => {
          localStorage.setItem("calendarTaskColor", value);
          render();
        },
        "calendar-week-start": (value) => {
          localStorage.setItem("calendarWeekStart", value);
          calendarWeekStart = Number(value);
          render();
        },
      },
      $("#calendar-preferences"),
    );
  applyCalendarStyles($("#calendar-preferences") || document);
  const calendarDropdown = $("#calendar-dropdown");
  if (calendarDropdown) calendarDropdown.ontoggle = () => (calendarDropdownOpen = calendarDropdown.open);
  document.querySelectorAll("[data-linked-calendar]").forEach((box) => {
    box.onchange = () =>
      void action(() =>
        api.linkedCalendars({ command: "show", calendar: box.dataset.linkedCalendar, shown: box.checked }),
      );
  });
  document.querySelectorAll("[data-disconnect-account]").forEach((button) => {
    button.onclick = () =>
      void action(() => api.linkedCalendars({ command: "disconnect", account: button.dataset.disconnectAccount }));
  });
  // Sign-in finishes in the browser, which can take a while, so it doesn't hold up other actions.
  document.querySelectorAll("[data-connect-calendar]").forEach((button) => {
    button.onclick = async () => {
      button.disabled = true;
      showNotice("Finish signing in in your browser, then come back to Orbit.");
      try {
        const account = await api.linkedCalendars({ command: "connect", provider: button.dataset.connectCalendar });
        showNotice(`Connected ${account.email}.`, { dismissAfter: 4000 });
      } catch (error) {
        showNotice(error.message);
      } finally {
        button.disabled = false;
        await load(true);
      }
    };
  });
  document.querySelectorAll("[data-calendar-shown]").forEach((box) => {
    box.onchange = () => {
      const calendar = rows("calendars").find((item) => item.id === box.dataset.calendarShown);
      if (calendar) void action(() => put("calendars", { ...calendar, shown: box.checked, shownAt: Date.now() }));
    };
  });
  document.querySelectorAll("[data-nav-move]").forEach(
    (b) =>
      (b.onclick = () => {
        const order = navOrder();
        saveNavOrder(
          OrbitNavOrder.move(order, b.dataset.navMove, order.indexOf(b.dataset.navMove) + Number(b.dataset.step)),
        );
        render();
        $(`[data-nav-move="${b.dataset.navMove}"][data-step="${b.dataset.step}"]:not([disabled])`)?.focus();
      }),
  );
  bindNavOrderDrag();
  if ($("#restore-nav-order"))
    $("#restore-nav-order").onclick = () => {
      localStorage.removeItem("tabOrder");
      applyNavOrder();
      render();
    };
  if ($("#compact-rows")) $("#compact-rows").onchange = (event) => applyCompact(event.target.checked);
  if ($("#capture-hidden")) $("#capture-hidden").onchange = (event) => applyCaptureHidden(event.target.checked);
  if ($("#shuffle-colours")) $("#shuffle-colours").onclick = () => void shuffleColours();
  if ($("#sounds-toggle"))
    $("#sounds-toggle").onchange = (event) => {
      localStorage.setItem("sounds", event.target.checked ? "on" : "off");
      if (event.target.checked) OrbitSounds.play("tick");
    };
  bindMilestones();
  document.querySelectorAll("button[data-accent]").forEach(
    (b) =>
      (b.onclick = () => {
        applyAccent(b.dataset.accent);
        render();
      }),
  );
  document.querySelectorAll("button[data-appearance]").forEach(
    (b) =>
      (b.onclick = () => {
        applyAppearance(b.dataset.appearance);
        render();
      }),
  );
  document.querySelectorAll("[data-open-page]").forEach(
    (b) =>
      (b.onclick = () => {
        page = b.dataset.openPage;
        render();
      }),
  );
  if ($("#desktop-settings")) void loadDesktopSettings();
  if ($("#show-shortcuts")) $("#show-shortcuts").onclick = openShortcuts;
  if ($("#writing-settings")) {
    for (const [id, key] of [
      ["#autocorrect-toggle", "enabled"],
      ["#autocorrect-apostrophes", "apostrophes"],
      ["#autocorrect-spelling", "spelling"],
    ])
      $(id).onchange = (event) => OrbitAutocorrect.saveSettings({ [key]: event.target.checked });
    $("#autocorrect-rules").oninput = (event) => localStorage.setItem("autocorrectRules", event.target.value);
    $("#notes-password").onclick = async () => {
      if (await OrbitLocks.changePassword()) render();
    };
  }
  const exportAs = (mode) =>
    action(async () => {
      const message = await api.backup(mode);
      if (message) showNotice(message);
    });
  if ($("#export-backup")) $("#export-backup").onclick = () => exportAs("export");
  if ($("#export-csv")) $("#export-csv").onclick = () => exportAs("export-csv");
  if ($("#remove-examples")) $("#remove-examples").onclick = () => action(removeExamples);
  if ($("#import-backup")) $("#import-backup").onclick = () => void previewImport().catch((e) => showNotice(e.message));
}

const globalShortcutLabel = (accelerator) =>
  accelerator ? shortcutLabel(accelerator.replace("CommandOrControl", "Ctrl")).replaceAll("+", " + ") : "Off";

const EVENING_CHOICES = [
  ["off", "Off"],
  ...[19, 20, 21, 22].map((hour) => [String(hour * 60), calendarTime(new Date(2000, 0, 1, hour)).replace(":00", "")]),
];
async function loadDesktopSettings() {
  const show = (settings) => {
    const toggle = $("#notifications-toggle"),
      wrap = $("#global-shortcut-wrap");
    if (!toggle || !wrap) return;
    toggle.checked = settings.notifications;
    wrap.innerHTML = macPicker(
      "global-shortcut",
      "Quick add shortcut",
      settings.shortcuts.map((shortcut) => [shortcut, globalShortcutLabel(shortcut)]),
      settings.shortcut,
    );
    // The saved shortcut can be taken by another app since Orbit last started; say so here.
    if (settings.shortcutTaken && settings.shortcut)
      wrap.insertAdjacentHTML(
        "beforeend",
        `<p class="secondary shortcut-taken" role="status">${esc(globalShortcutLabel(settings.shortcut))} is used by another app, so it does nothing right now. Choose another.</p>`,
      );
    const change = async (values) => {
      try {
        show(await api.desktopSettings(values));
      } catch (error) {
        showNotice(error.message);
      }
    };
    const share = $("#calendar-share-toggle");
    if (share) {
      share.checked = settings.shareCalendars !== false;
      share.onchange = (event) => void change({ shareCalendars: event.target.checked });
    }
    toggle.onchange = (event) => void change({ notifications: event.target.checked });
    bindPickers({ "global-shortcut": (value) => void change({ shortcut: value }) }, wrap);
    bindPickers(
      { "task-reminder": (value) => void action(() => saveCaptureRules({ taskReminder: Number(value) })) },
      $("#desktop-settings"),
    );
    const evening = $("#evening-wrap");
    if (evening) {
      evening.innerHTML = macPicker(
        "evening-check-in",
        "Evening check-in",
        EVENING_CHOICES,
        String(settings.eveningCheckIn ?? "off"),
      );
      bindPickers(
        { "evening-check-in": (value) => void change({ eveningCheckIn: value === "off" ? null : Number(value) }) },
        evening,
      );
    }
    if (settings.message) showNotice(settings.message);
  };
  try {
    show(await api.desktopSettings());
  } catch (error) {
    showNotice(error.message);
  }
}

/** Shows what an import would do before anything changes; differing items need an explicit choice. */
async function previewImport() {
  const plan = await api.backup("choose");
  if (!plan) return;
  const panel = $("#import-confirm");
  const changed = plan.changed.length
    ? `<p>${plan.changed.length} ${plan.changed.length === 1 ? "item differs" : "items differ"} from yours:</p>
       <ul class="import-list">${plan.changed.map((c) => `<li>${esc(c.title)}</li>`).join("")}</ul>
       <label class="toggle"><input type="checkbox" id="replace-changed" /> Replace ${plan.changed.length === 1 ? "it" : "them"} with the imported ${plan.changed.length === 1 ? "version" : "versions"}</label>`
    : "";
  panel.innerHTML = `<div class="import-preview">
      <p><strong>${plan.added}</strong> new ${plan.added === 1 ? "item" : "items"} will be added. ${plan.same} already here.</p>
      ${changed}
      <button class="primary" id="confirm-import">Import</button><button id="cancel-import">Cancel</button>
    </div>`;
  $("#cancel-import").onclick = () => panel.replaceChildren();
  $("#confirm-import").onclick = () =>
    action(async () => showNotice(await api.backup("restore", { replaceChanged: !!$("#replace-changed")?.checked })));
}
