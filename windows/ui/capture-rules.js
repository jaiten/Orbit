// Quick add rules (Settings → Quick add rules), synced as one preferences record like Day starts at.
//   progressWords: words that always turn on start & finish for a new task with one of them in its title.
//   startTimer: minutes of focus timer that start by themselves when you start a start & finish task (0: off).
//   noteWords: a capture with more words than this becomes a note (0: only with a line break).
//   taskReminder: when a task at a time reminds: minutes before it (0: at the time), or -1 for never.
//   shortcuts: abbreviations quick add expands, [{ abbr, text }] (OrbitPlanning.expand).
// The same screen holds the Someday visibility rules (someday-rules.js), synced as their own record.
// iPhone: ios/Shared/CaptureRules.swift.
const CAPTURE_RULES_ID = "00000000-0000-4000-8000-000000000003";
/** Lengths offered for the automatic timer (iPhone: CaptureRules.startTimerChoices). */
const START_TIMER_CHOICES = [15, 25, 30, 45, 60, 90];
const TASK_REMINDER_CHOICES = [
  [-1, "Off"],
  [0, "At the time"],
  [10, "10 minutes before"],
  [30, "30 minutes before"],
];
function captureRules() {
  const record = rows("preferences").find((p) => p.id === CAPTURE_RULES_ID) || {};
  return {
    progressWords: Array.isArray(record.progressWords) ? record.progressWords.filter((w) => typeof w === "string") : [],
    shortcuts: Array.isArray(record.shortcuts)
      ? record.shortcuts.filter((s) => typeof s?.abbr === "string" && typeof s?.text === "string" && s.abbr && s.text)
      : [],
    startTimer: START_TIMER_CHOICES.includes(record.startTimer) ? record.startTimer : 0,
    taskReminder: TASK_REMINDER_CHOICES.some(([value]) => value === record.taskReminder) ? record.taskReminder : 0,
    noteWords: OrbitNotes.WORD_CHOICES.includes(record.noteWords) ? record.noteWords : OrbitNotes.WORD_LIMIT,
  };
}
/** Whether captured text becomes a note, at the length chosen in Settings → Quick add. */
const makesNote = (text) => OrbitNotes.isNote(text, captureRules().noteWords);
/** "mtg = meeting with the team" per line (also -> or →) into [{ abbr, text }]; the last line for a word wins. */
function parseShortcuts(text) {
  const table = new Map();
  for (const line of String(text).split(/\r?\n/)) {
    const match = line.match(/^\s*(\S{1,24})\s*(?:=|->|→)\s*(.{1,200}?)\s*$/);
    if (match) table.set(match[1].toLowerCase(), { abbr: match[1].toLowerCase(), text: match[2] });
  }
  return [...table.values()];
}
const shortcutLines = (shortcuts) => shortcuts.map((s) => `${s.abbr} = ${s.text}`).join("\n");
/**
 * Expands an abbreviation as soon as its word is finished with a space, so you see the words that will be
 * saved. Ctrl+Z takes it back, like autocorrect.
 */
function attachShortcuts(field) {
  field.addEventListener("input", (event) => {
    if (event.inputType !== "insertText" || event.data !== " " || page === "lists") return;
    const caret = field.selectionStart;
    if (caret !== field.selectionEnd) return;
    const before = field.value.slice(0, caret - 1);
    const word = before.match(/(?:^|\s)(\S+)$/)?.[1];
    if (!word) return;
    const expanded = OrbitPlanning.expand(word, captureRules().shortcuts);
    if (expanded === word) return;
    field.setSelectionRange(caret - 1 - word.length, caret - 1);
    document.execCommand("insertText", false, expanded);
    const next = caret + expanded.length - word.length;
    field.setSelectionRange(next, next);
  });
}
function saveCaptureRules(change) {
  return put("preferences", { ...captureRules(), ...change, id: CAPTURE_RULES_ID, updatedAt: Date.now() });
}
/** Start & finish learned from earlier tasks (see OrbitPlanner.learnedProgress): null, "suggest" or "auto". */
function learnedProgress(title, exceptID = null) {
  const history = rows("tasks")
    .filter((t) => t.id !== exceptID && !t.isNote && (t.progressTracking === true || t.progressTracking === false))
    .map((t) => ({ title: t.title, tracking: t.progressTracking === true }));
  return OrbitPlanner.learnedProgress(title, history, captureRules().progressWords);
}
/** Settings row that opens Quick add rules, with a one-line summary of what is set. */
/** Settings → Quick add: @rules, abbreviations and start & finish words, under the section's own toggles. */
function rulesBody() {
  const rules = captureRules();
  return `<div class="settings-field"><span>Long text becomes a note</span>${macPicker(
    "note-words",
    "Long text becomes a note",
    OrbitNotes.WORD_CHOICES.map((words) => [String(words), words ? `After ${words} words` : "Only with a new line"]),
    String(rules.noteWords),
  )}</div>
  <p class="secondary">Words like “tomorrow” and “6pm” aren't counted. ${shortcutLabel("Ctrl+Shift+Enter")} always adds a task. Syncs to your iPhone.</p>
  <div class="settings-sub" id="capture-rules">
    <h3>@rules</h3>
    ${somedayRulesBlock()}
  </div>
  <div class="settings-sub">
    <h3>Abbreviations</h3>
    <label class="settings-stack" for="capture-shortcuts"><span>One per line</span>
      <textarea id="capture-shortcuts" rows="4" spellcheck="false" placeholder="mtg = meeting with the team&#10;gs = grocery shopping #errands&#10;standup = Standup weekdays 9:30am">${esc(shortcutLines(rules.shortcuts))}</textarea></label>
    <p class="secondary">In quick add, the word expands when you type a space after it, on this device and your iPhone. The text can use quick add words like #category, a day or a time.</p>
  </div>
  <div class="settings-sub">
    <h3>Start &amp; finish</h3>
    <label class="settings-stack" for="progress-rules"><span>Always track start &amp; finish for tasks with these words</span>
      <input id="progress-rules" placeholder="laundry, print, bake" spellcheck="false" value="${esc(rules.progressWords.join(", "))}" /></label>
    <div class="settings-field"><span>Timer when you start</span>${macPicker(
      "start-timer",
      "Timer when you start a task",
      [["0", "Off"], ...START_TIMER_CHOICES.map((minutes) => [String(minutes), timerLabel(minutes)])],
      String(rules.startTimer),
    )}</div>
    <p class="secondary">Orbit also learns: after you track start &amp; finish on a task, similar tasks suggest it, and from the second time on they start with it. Turn it off on one to teach it otherwise. With a timer chosen, starting a task starts a focus timer for that long, here and on your iPhone.</p>
  </div>`;
}
function bindCaptureRules() {
  // The @rule draft lives while Quick add rules is open, so a sync redraw keeps what you were typing.
  if (page !== "settings" || settingsSection !== "quick-add-settings") somedayDraft = null;
  bindSomedayRules();
  const shortcuts = $("#capture-shortcuts");
  if (shortcuts)
    shortcuts.onchange = () =>
      void action(async () => {
        const parsed = parseShortcuts(shortcuts.value);
        await saveCaptureRules({ shortcuts: parsed });
        shortcuts.value = shortcutLines(parsed);
        showNotice(`${parsed.length} ${parsed.length === 1 ? "abbreviation" : "abbreviations"} saved.`, {
          dismissAfter: 3000,
        });
      });
  if ($("#start-timer"))
    // Only this picker: the @rule cards bind their own.
    bindPickers(
      { "start-timer": (value) => void action(() => saveCaptureRules({ startTimer: Number(value) })) },
      $("#start-timer").closest(".settings-field"),
    );
  if ($("#note-words"))
    bindPickers(
      { "note-words": (value) => void action(() => saveCaptureRules({ noteWords: Number(value) })) },
      $("#note-words").closest(".settings-field"),
    );
  const words = $("#progress-rules");
  if (words)
    words.onchange = () =>
      void action(() =>
        saveCaptureRules({
          progressWords: [
            ...new Set(
              words.value
                .split(",")
                .map((w) => w.trim().toLowerCase())
                .filter(Boolean),
            ),
          ],
        }),
      );
}

function somedayRules() {
  const record = rows("preferences").find((p) => p.id === OrbitSomedayRules.recordID);
  return Array.isArray(record?.rules) ? record.rules.filter(OrbitSomedayRules.valid) : [];
}

function visibilityCalendars() {
  return [...rows("calendars"), ...linked().calendars].filter((calendar) => calendar.shown !== false);
}

/** Events on `day` in `calendars`, each with its calendar's title, for matching rules. */
function eventsOnDay(day, calendars, events) {
  const start = +localDay(day);
  const next = +localDay(OrbitCalendarEvents.addDays(day, 1));
  const titles = new Map(calendars.map((calendar) => [calendar.id, calendar.title]));
  return events
    .filter(
      (event) =>
        titles.has(event.calendarID) &&
        (event.allDay
          ? event.startDay <= day && day < (event.endDay || OrbitCalendarEvents.addDays(event.startDay, 1))
          : event.start < next && (event.end || event.start + 1) > start),
    )
    .map((event) => ({ ...event, title: event.title || "", calendarTitle: titles.get(event.calendarID) }));
}

function activeSomedayTags(day) {
  const rules = somedayRules();
  const hasCalendarRule = rules.some((rule) => OrbitSomedayRules.usesCalendar(rule.trigger));
  const calendars = hasCalendarRule ? visibilityCalendars() : [];
  const events = calendars.length ? eventsOnDay(day, calendars, ruleCalendarEvents()) : [];
  const active = rules.filter((rule) => {
    if (!OrbitSomedayRules.usesCalendar(rule.trigger)) return OrbitSomedayRules.matches(rule, day);
    // The same calendar can arrive twice (shared from iPhone and linked here): read every copy.
    const sources = calendars.filter(
      (calendar) => rule.calendar === OrbitSomedayRules.anyCalendar || calendar.title === rule.calendar,
    );
    if (!sources.length) return false;
    const accounts = sources.map((source) => linked().accounts.find((item) => item.id === source.account));
    // A linked calendar that loaded proves an absence. So does an iPhone calendar for a day inside the window of
    // events the iPhone says it shares (eventsFrom ≤ day < eventsThrough); outside it, absence proves nothing.
    const proves = (source, index) =>
      accounts[index]
        ? !accounts[index].error
        : !!source.eventsFrom && source.eventsFrom <= day && day < (source.eventsThrough || "");
    if (rule.trigger === "noEvent" && !sources.some(proves)) return false;
    if (rule.trigger === "event" && accounts.every((account) => account?.error)) return false;
    const ids = new Set(sources.map((source) => source.id));
    const titles = events.filter((event) => ids.has(event.calendarID)).map((event) => event.title);
    return OrbitSomedayRules.matches(rule, day, titles);
  });
  return new Set(active.map((rule) => rule.tag));
}

/**
 * Open Someday tasks whose @tag has a rule matching `day` (today or later), for Calendar and Coming up.
 * The returned function remembers each day's rules for one render.
 */
function somedayMatcher(tasks) {
  const tagged = somedayRules().length
    ? tasks.filter(
        (task) => task.listID === SOMEDAY && !task.completedAt && OrbitSomedayRules.tags(task.title || "").size,
      )
    : [];
  const cache = new Map();
  return (day) => {
    if (!tagged.length || day < today()) return [];
    if (!cache.has(day)) {
      const active = activeSomedayTags(day);
      cache.set(
        day,
        active.size ? tagged.filter((task) => OrbitSomedayRules.onToday(task, day, active, plannerDay)) : [],
      );
    }
    return cache.get(day);
  };
}

function somedayRulesBlock() {
  return `<div id="someday-rules">
    <p class="secondary">Put an @tag in a task, like “Print slides @office”, to keep it in Someday until a rule for that tag says today's the day. For calendar rules, start typing an event and pick it from your calendars, or type your own. Several rules for one tag: any can show it.</p>
    <div id="someday-rule-rows" class="rule-cards"></div>
    <div class="settings-actions">
      <button type="button" id="someday-rule-add">Add rule</button>
      <button type="button" id="someday-rule-example">Add office and home example</button>
      <button type="button" class="primary" id="someday-rule-save">Save rules</button>
    </div>
  </div>`;
}

/** Distinct event titles from the past two months and the next three, most frequent first. Same as iPhone. */
function eventSuggestions() {
  const calendars = visibilityCalendars();
  const byID = new Map(calendars.map((calendar) => [calendar.id, calendar]));
  const now = today();
  const from = +localDay(OrbitCalendarEvents.addDays(now, -60));
  const through = +localDay(OrbitCalendarEvents.addDays(now, 90));
  const found = new Map();
  for (const event of ruleCalendarEvents()) {
    const calendar = byID.get(event.calendarID);
    const title = (event.title || "").trim();
    if (!calendar?.title || !title) continue;
    const startDay = event.allDay ? event.startDay : dayKey(new Date(event.start));
    const at = +localDay(startDay);
    if (!(at >= from && at < through)) continue;
    const key = calendar.title + "|" + title.toLowerCase();
    const item = found.get(key) || { title, calendar: calendar.title, color: calendar.color, count: 0, next: "" };
    item.count++;
    const endDay = event.allDay ? event.endDay || startDay : dayKey(new Date(event.end || event.start));
    if (endDay >= now && (!item.next || startDay < item.next)) item.next = startDay < now ? now : startDay;
    found.set(key, item);
  }
  return [...found.values()].sort((a, b) => b.count - a.count || a.title.localeCompare(b.title));
}

/** What a rule does today, so you can see whether it reads your calendar the way you expect. */
function ruleStatus(rule, shownTitles, todayEvents) {
  const name = (rule.title || "").trim();
  const day = today();
  if (!OrbitSomedayRules.usesCalendar(rule.trigger)) {
    if (!OrbitSomedayRules.valid({ ...rule, tag: rule.tag || "x" })) return null;
    return OrbitSomedayRules.matches({ ...rule, tag: "x" }, day)
      ? { on: true, text: "On Today today." }
      : { on: false, text: "Not on Today today." };
  }
  if (!name) return null;
  if (!shownTitles.length) return { on: false, text: "Show a calendar in Settings → Calendar for this rule to work." };
  if (rule.calendar !== OrbitSomedayRules.anyCalendar && !shownTitles.includes(rule.calendar))
    return {
      on: false,
      text: `The “${rule.calendar}” calendar is hidden or missing, so this rule never shows tasks. Pick another calendar.`,
    };
  const [event] = OrbitSomedayRules.matchingEvents(rule, todayEvents);
  if (rule.trigger === "event")
    return event
      ? { on: true, text: `On Today today: “${event.title}” in ${event.calendarTitle}.` }
      : { on: false, text: `Not on Today today: no event with “${name}” in its title.` };
  return event
    ? { on: false, text: `Not on Today today: “${event.title}” is in ${event.calendarTitle}.` }
    : { on: true, text: `On Today today: no event with “${name}” in its title.` };
}

let somedayDraft = null;
/** A rule to scroll to and highlight when Quick add rules opens (a ruled @tag in a task was clicked). */
let focusRuleTag = null;
/** Settings → Quick add rules, scrolled to the first rule for `tag` and highlighted. */
function openSomedayRule(tag) {
  closeRowMenu();
  somedayDraft = null;
  focusRuleTag = tag;
  openSettingsSection("quick-add-settings");
  void goTo("settings");
}
function revealFocusedRule(list) {
  if (!focusRuleTag) return;
  const tag = focusRuleTag;
  focusRuleTag = null;
  const index = somedayDraft.findIndex((rule) => rule.tag === tag);
  const card = list.querySelector(`[data-rule-index="${index}"]`);
  if (!card) return;
  list.querySelectorAll(".rule-focus").forEach((other) => other.classList.remove("rule-focus"));
  card.classList.add("rule-focus");
  card.scrollIntoView({ block: "center", behavior: reducedMotion() ? "auto" : "smooth" });
  card.querySelector('[name="tag"]')?.focus({ preventScroll: true });
}
function bindSomedayRules() {
  const list = $("#someday-rule-rows");
  if (!list) return;
  if (!somedayDraft)
    somedayDraft = somedayRules().map((rule) =>
      OrbitSomedayRules.usesCalendar(rule.trigger) && !rule.calendar
        ? { ...rule, calendar: OrbitSomedayRules.anyCalendar }
        : { ...rule },
    );
  const draft = somedayDraft;
  const suggestions = eventSuggestions();
  const calendars = visibilityCalendars();
  const shownTitles = [...new Set(calendars.map((calendar) => calendar.title).filter(Boolean))].sort();
  const todayEvents = eventsOnDay(today(), calendars, ruleCalendarEvents());
  const empty = () => ({
    id: crypto.randomUUID(),
    tag: "",
    trigger: "event",
    calendar: OrbitSomedayRules.anyCalendar,
    title: "",
    start: today(),
    end: "",
    interval: 1,
  });
  const option = (key, label, selection) =>
    `<option value="${esc(key)}" ${key === selection ? "selected" : ""}>${esc(label)}</option>`;
  const statusHTML = (rule) => {
    const status = ruleStatus(rule, shownTitles, todayEvents);
    return status ? `<span class="rule-dot" aria-hidden="true"></span>${esc(status.text)}` : "";
  };
  const paintStatus = (card, rule) => {
    const status = ruleStatus(rule, shownTitles, todayEvents);
    const line = card.querySelector("[data-rule-status]");
    line.innerHTML = statusHTML(rule);
    line.classList.toggle("on", !!status?.on);
    line.hidden = !status;
  };
  const renderRules = () => {
    list.innerHTML =
      draft
        .map((rule, index) => {
          const sources = [
            ...new Set(
              [...shownTitles, rule.calendar].filter((name) => name && name !== OrbitSomedayRules.anyCalendar),
            ),
          ].sort();
          const status = ruleStatus(rule, shownTitles, todayEvents);
          const condition = OrbitSomedayRules.usesCalendar(rule.trigger)
            ? `<div class="rule-event"><label>Event<input name="title" value="${esc(rule.title)}" maxlength="200" placeholder="Start typing, e.g. Office day" autocomplete="off" spellcheck="false" role="combobox" aria-autocomplete="list" aria-expanded="false"></label>
                 <div class="rule-suggestions" role="listbox" hidden></div></div>
               <label>In calendar<select name="calendar">${option(OrbitSomedayRules.anyCalendar, "Any calendar", rule.calendar)}${sources.map((name) => option(name, name, rule.calendar)).join("")}</select></label>`
            : `<label>Start date<input name="start" type="date" value="${esc(rule.start)}"></label>
               ${
                 rule.trigger === "dates"
                   ? `<label>End date (optional)<input name="end" type="date" data-placeholder="No end" value="${esc(rule.end)}"></label>`
                   : `<label>Every (in ${rule.trigger})<input name="interval" type="number" min="1" max="52" value="${rule.interval}"></label>`
               }`;
          return `<fieldset class="rule-card" data-rule-index="${index}">
            <div class="rule-head"><label class="rule-tag" title="Tag"><span aria-hidden="true">@</span><input name="tag" placeholder="office" value="${esc(rule.tag)}" maxlength="40" aria-label="Tag" spellcheck="false"></label>
              <button type="button" class="rule-remove" data-remove-rule aria-label="Remove rule" title="Remove rule">Remove</button></div>
            <label>Show on Today<select name="trigger">${Object.entries(OrbitSomedayRules.triggers)
              .map(([key, label]) => option(key, label, rule.trigger))
              .join("")}</select></label>
            ${condition}
            <p class="rule-status${status?.on ? " on" : ""}" data-rule-status ${status ? "" : "hidden"}>${statusHTML(rule)}</p></fieldset>`;
        })
        .join("") || '<p class="secondary rule-empty">No @rules yet.</p>';
  };
  const cardOf = (element) => element.closest("[data-rule-index]");
  const ruleOf = (element) => draft[Number(cardOf(element)?.dataset.ruleIndex)];
  const hideSuggestions = (card) => {
    const box = card?.querySelector(".rule-suggestions");
    if (!box) return;
    box.hidden = true;
    card.querySelector('[name="title"]').setAttribute("aria-expanded", "false");
  };
  const showSuggestions = (input) => {
    const card = cardOf(input);
    const rule = ruleOf(input);
    const box = card.querySelector(".rule-suggestions");
    const query = input.value.trim().toLowerCase();
    const chosen = suggestions.some((item) => item.title.toLowerCase() === query && item.calendar === rule.calendar);
    const matches = chosen
      ? []
      : suggestions
          .filter((item) => item.title.toLowerCase().includes(query))
          .sort(
            (a, b) =>
              b.title.toLowerCase().startsWith(query) - a.title.toLowerCase().startsWith(query) || b.count - a.count,
          )
          .slice(0, 6);
    const known = suggestions.some((item) => item.title.toLowerCase() === query);
    const day = (key) =>
      key === today()
        ? "today"
        : "next " + localDay(key).toLocaleDateString(undefined, { weekday: "short", day: "numeric", month: "short" });
    box.innerHTML = !shownTitles.length
      ? '<p class="secondary">Show a calendar in Settings → Calendar to pick from your events.</p>'
      : matches
          .map(
            (item, i) =>
              `<button type="button" role="option" data-suggestion="${i}" data-event-color="${/^#[0-9a-f]{6}$/i.test(item.color || "") ? item.color : "var(--muted)"}"><i></i><span><strong>${esc(item.title)}</strong><small>${esc([item.calendar, item.next ? day(item.next) : "", item.count > 1 ? item.count + "×" : ""].filter(Boolean).join(" · "))}</small></span></button>`,
          )
          .join("") +
        (query && !known && !chosen && !matches.length
          ? `<p class="secondary">Not in your calendars yet. The rule still works once an event with “${esc(input.value.trim())}” in its title appears.</p>`
          : "");
    box
      .querySelectorAll("[data-event-color]")
      .forEach((item) => item.style.setProperty("--event-color", item.dataset.eventColor));
    box._matches = matches;
    box.hidden = !box.innerHTML;
    input.setAttribute("aria-expanded", String(!box.hidden));
  };
  const pick = (card, item) => {
    const rule = draft[Number(card.dataset.ruleIndex)];
    rule.title = item.title;
    rule.calendar = item.calendar;
    card.querySelector('[name="title"]').value = item.title;
    const select = card.querySelector('[name="calendar"]');
    if (![...select.options].some((o) => o.value === item.calendar))
      select.add(new Option(item.calendar, item.calendar));
    select.value = item.calendar;
    hideSuggestions(card);
    paintStatus(card, rule);
  };
  list.oninput = (event) => {
    const field = event.target;
    const rule = ruleOf(field);
    if (!rule || !(field.name in rule)) return;
    rule[field.name] = field.name === "interval" ? field.valueAsNumber : field.value;
    if (field.name === "title") showSuggestions(field);
    paintStatus(cardOf(field), rule);
  };
  list.onfocusin = (event) => {
    if (event.target.name === "title") showSuggestions(event.target);
  };
  list.onfocusout = (event) => {
    const card = cardOf(event.target);
    if (card && !card.contains(event.relatedTarget)) hideSuggestions(card);
  };
  list.onkeydown = (event) => {
    if (event.target.name !== "title") return;
    const card = cardOf(event.target);
    const box = card.querySelector(".rule-suggestions");
    const options = [...box.querySelectorAll("[data-suggestion]")];
    if (event.key === "Escape") hideSuggestions(card);
    else if (event.key === "ArrowDown" && options.length && !box.hidden) {
      event.preventDefault();
      options[0].focus();
    } else if (event.key === "Enter" && options.length && !box.hidden) {
      event.preventDefault();
      pick(card, box._matches[0]);
    }
  };
  list.addEventListener("keydown", (event) => {
    const option = event.target.closest?.("[data-suggestion]");
    if (!option || !["ArrowDown", "ArrowUp", "Escape"].includes(event.key)) return;
    event.preventDefault();
    const card = cardOf(option);
    if (event.key === "Escape") return card.querySelector('[name="title"]').focus();
    const sibling = event.key === "ArrowDown" ? option.nextElementSibling : option.previousElementSibling;
    (sibling?.matches("[data-suggestion]") ? sibling : card.querySelector('[name="title"]')).focus();
  });
  list.onchange = (event) => {
    const rule = ruleOf(event.target);
    if (rule && event.target.name in rule && event.target.name !== "title")
      rule[event.target.name] = event.target.value;
    if (event.target.name === "trigger") {
      if (OrbitSomedayRules.usesCalendar(rule.trigger) && !rule.calendar) rule.calendar = OrbitSomedayRules.anyCalendar;
      if (!rule.start) rule.start = today();
      renderRules();
    } else if (rule) paintStatus(cardOf(event.target), rule);
  };
  list.onclick = (event) => {
    const suggestion = event.target.closest("[data-suggestion]");
    if (suggestion) {
      const card = cardOf(suggestion);
      return pick(card, card.querySelector(".rule-suggestions")._matches[Number(suggestion.dataset.suggestion)]);
    }
    const button = event.target.closest("[data-remove-rule]");
    if (!button) return;
    draft.splice(Number(cardOf(button).dataset.ruleIndex), 1);
    renderRules();
  };
  $("#someday-rule-add").onclick = () => {
    draft.push(empty());
    renderRules();
    list.querySelector(".rule-card:last-of-type [name='tag']")?.focus();
  };
  $("#someday-rule-example").onclick = () => {
    draft.push(
      { ...empty(), tag: "office", title: "Office day" },
      { ...empty(), tag: "home", title: "Office day", trigger: "noEvent" },
    );
    renderRules();
  };
  $("#someday-rule-save").onclick = () =>
    void action(async () => {
      const rules = draft.map((rule) => ({ ...rule, tag: rule.tag.trim().replace(/^@/, "").toLowerCase() }));
      if (!rules.every(OrbitSomedayRules.valid))
        throw Error("Give each rule a tag (letters and numbers) and an event or dates.");
      const id = OrbitSomedayRules.recordID;
      await put("preferences", { id, rules, updatedAt: Date.now() });
      // Tasks already tagged before the rule existed are still on their own day; offer to hand them to the rule.
      const ruled = new Set(rules.map((rule) => rule.tag));
      const tagged = rows("tasks").filter(
        (task) =>
          !task.isNote &&
          !task.completedAt &&
          task.listID !== SOMEDAY &&
          [...OrbitSomedayRules.tags(task.title || "")].some((tag) => ruled.has(tag)),
      );
      if (!tagged.length) return showNotice("Someday rules saved.", { dismissAfter: 4000 });
      showNotice(
        `Someday rules saved. ${tagged.length} open ${tagged.length === 1 ? "task already has" : "tasks already have"} a ruled tag.`,
        {
          action: {
            label: "Let the rules show them",
            run: () =>
              action(async () => {
                await saveTasks(tagged.map((task) => OrbitPlanner.moveToSomeday(task)));
                showNotice(`Moved ${tagged.length} to Someday. They show in Today when a rule matches.`, {
                  dismissAfter: 5000,
                });
              }),
          },
        },
      );
    });
  renderRules();
  revealFocusedRule(list);
}
