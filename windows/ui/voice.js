// Voice capture: say everything you need to get done. The listener (voice.cjs) reports what it has heard so
// far; each task appears as a card with the category and day Orbit picked up, and the check adds them all as
// one change (one undo). Esc closes without adding; Space pauses; Enter adds.
let voiceOpen = false,
  voiceHeard = "",
  voiceState = "idle",
  voiceDropped = new Set(),
  voiceContext = { defaultDate: null, listID: null },
  voiceLevels = Array(16).fill(0),
  voiceFrame = 0;

function voiceCards() {
  const categories = taskCategories();
  return OrbitVoiceTasks.split(
    voiceHeard,
    categories.map((list) => list.name),
  )
    .filter((spoken) => !voiceDropped.has(spoken.text))
    .map((spoken) => {
      const result = parseCapture(spoken.text, voiceContext.defaultDate);
      if (spoken.category) result.list = spoken.category;
      const named = result.list && categories.find((list) => list.name.toLowerCase() === result.list.toLowerCase());
      const category =
        named ||
        (voiceContext.listID
          ? categories.find((list) => list.id === voiceContext.listID)
          : suggestedCategory(result, null));
      return { words: spoken.text, result, category };
    })
    .filter((card) => card.result.title);
}

function voiceWhen(result) {
  if (result.kind === "habit") return OrbitPlanning.describe(result).split(" · ").slice(1).join(" ") || "Habit";
  const parts = [];
  if (result.date)
    parts.push(
      result.date === today()
        ? "Today"
        : result.date === OrbitHabits.addDays(today(), 1)
          ? "Tomorrow"
          : localDay(result.date).toLocaleDateString([], { weekday: "short", month: "short", day: "numeric" }),
    );
  else if (result.someday) parts.push("Someday");
  if (result.time !== null && result.time !== undefined) {
    const at = new Date();
    at.setHours(Math.floor(result.time / 60), result.time % 60, 0, 0);
    parts.push(at.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }));
  }
  return parts.join(" ");
}

function renderVoice() {
  const cards = voiceCards();
  $("#voice-cards").innerHTML = cards
    .map(({ words, result, category }) => {
      const when = voiceWhen(result);
      const where = category
        ? `<span class="voice-category"><span class="list-dot ${colorName(category.color)}" aria-hidden="true"></span>${esc(category.name)}</span>`
        : "";
      return `<li class="voice-card" data-voice-card><span class="voice-tick" aria-hidden="true"></span><div class="voice-body"><div class="voice-title">${esc(result.title)}</div>${where || when ? `<div class="voice-meta">${where}${when ? `<span class="voice-when">${esc(when)}</span>` : ""}</div>` : ""}</div><button type="button" class="voice-drop" data-voice-drop="${esc(words)}" aria-label="Leave out ${esc(result.title)}"><svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6 6 18"/></svg></button></li>`;
    })
    .join("");
  const list = $("#voice-cards");
  list.scrollTop = list.scrollHeight;
  const listening = voiceState === "listening";
  $("#voice-panel").classList.toggle("paused", !listening);
  $("#voice-heading").textContent = listening ? "Listening…" : voiceState === "paused" ? "Paused" : "Starting…";
  $("#voice-hint").textContent =
    voiceState === "paused"
      ? "Press the microphone to keep talking, or the check to add."
      : cards.length
        ? "Keep going. Say “then” between tasks. Esc to cancel."
        : "Say everything you need to get done. Esc to cancel.";
  const pause = $("#voice-pause");
  pause.setAttribute("aria-label", listening ? "Pause" : "Keep talking");
  pause.innerHTML = listening
    ? '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6v12M15 6v12"/></svg>'
    : '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg>';
  const done = $("#voice-done");
  done.disabled = !cards.length;
  done.setAttribute("aria-label", cards.length > 1 ? `Add ${cards.length} tasks` : "Add task");
}

function drawVoiceWave() {
  voiceFrame = 0;
  const wave = $("#voice-wave");
  if (!voiceOpen) return;
  if (wave.children.length !== voiceLevels.length) wave.innerHTML = voiceLevels.map(() => "<i></i>").join("");
  const n = voiceLevels.length;
  [...wave.children].forEach((bar, i) => {
    const edge = Math.min(i, n - 1 - i);
    bar.style.height = `${Math.max(4, voiceLevels[i] * 28)}px`;
    bar.style.opacity = String(Math.min(1, 0.3 + edge * 0.2));
  });
}
function pushVoiceLevel(value) {
  voiceLevels = [...voiceLevels.slice(1), Math.max(0, Math.min(1, Number(value) || 0))];
  if (!voiceFrame) voiceFrame = requestAnimationFrame(drawVoiceWave);
}

function openVoice() {
  if (voiceOpen) return;
  voiceOpen = true;
  voiceHeard = "";
  voiceState = "idle";
  voiceDropped = new Set();
  voiceContext = quickAddContext();
  voiceLevels = voiceLevels.map(() => 0);
  $("#voice-panel").hidden = false;
  renderVoice();
  drawVoiceWave();
  $("#voice-done").focus();
  api.voice("start");
}

function closeVoice() {
  if (!voiceOpen) return;
  voiceOpen = false;
  api.voice("stop");
  $("#voice-panel").hidden = true;
  $("#inline-dictate")?.focus();
}

function addVoiceTasks() {
  const cards = voiceCards();
  if (!cards.length) return;
  closeVoice();
  action(async () => {
    const previous = quickContext;
    quickContext = voiceContext;
    const tasks = [],
      extra = [];
    try {
      for (const { result, category } of cards) {
        if (!result.list && category && result.kind === "task") result.list = category.name;
        const records = quickRecords(result);
        if (records.habit) extra.push(...records.changes);
        else {
          tasks.push(records.task);
          for (const change of records.extra) if (!extra.some((c) => c.key === change.key)) extra.push(change);
        }
      }
    } finally {
      quickContext = previous;
    }
    await saveTasks(tasks, extra);
    const count = cards.length;
    showNotice(count === 1 ? `Added “${cards[0].result.title}”.` : `Added ${count} tasks.`, { dismissAfter: 4000 });
  });
}

api.onVoice?.((message) => {
  if (!voiceOpen) return;
  if (message.type === "text") {
    voiceHeard = String(message.text || "");
    if (voiceState === "idle") voiceState = "listening";
    renderVoice();
  } else if (message.type === "level") pushVoiceLevel(message.value);
  else if (message.type === "state") {
    voiceState = message.state === "listening" ? "listening" : "paused";
    if (voiceState !== "listening") voiceLevels = voiceLevels.map(() => 0);
    renderVoice();
    drawVoiceWave();
  } else if (message.type === "error") {
    voiceState = "paused";
    renderVoice();
    showNotice(String(message.message || "Voice capture stopped."), { dismissAfter: 8000 });
  }
});

// Windows reports words, not sound levels: let the bars fall back between words.
setInterval(() => {
  if (!voiceOpen || voiceState !== "listening") return;
  pushVoiceLevel(voiceLevels[voiceLevels.length - 1] * 0.6);
}, 90);

$("#voice-pause").onclick = () => {
  if (voiceState === "listening") api.voice("pause");
  else {
    voiceState = "idle";
    renderVoice();
    api.voice("resume");
  }
};
$("#voice-done").onclick = addVoiceTasks;
$("#voice-cards").onclick = (event) => {
  const drop = event.target.closest("[data-voice-drop]");
  if (!drop) return;
  voiceDropped.add(drop.dataset.voiceDrop);
  renderVoice();
};
document.addEventListener(
  "keydown",
  (event) => {
    if (!voiceOpen || event.isComposing) return;
    if (event.key === "Escape") {
      event.preventDefault();
      event.stopPropagation();
      closeVoice();
    } else if (event.key === "Enter" && !event.target.closest?.("#voice-pause, [data-voice-drop]")) {
      event.preventDefault();
      event.stopPropagation();
      addVoiceTasks();
    } else if (event.key === " " && !event.target.closest?.("button")) {
      event.preventDefault();
      $("#voice-pause").click();
    }
  },
  true,
);
