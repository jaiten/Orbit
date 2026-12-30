// The feel of finishing things: sounds, the day-complete moment, milestone badges and the accents they
// unlock. Badges come from synced data (rewards.js), so Windows and iPhone agree; what has already been
// celebrated is remembered on this PC so nothing is announced twice.

/**
 * Short synthesised sounds (no files): a soft wooden pop for a check-off, a rising chime for a finished
 * day, a sparkle for a badge. A note is [frequency, start, length, volume, end frequency?]: with an end
 * frequency the pitch falls quickly towards it, which reads as a pop rather than a beep.
 */
const OrbitSounds = (() => {
  let context = null;
  const enabled = () => localStorage.getItem("sounds") !== "off";
  // The same layers as scripts/make_sounds.py (iOS plays the WAVs it writes): [kind, frequency, start s,
  // length s, volume, end frequency]. Tones fall in pitch over their first 35% (a knock, not a beep);
  // "noise" is a band-passed click centred on the frequency.
  const notes = {
    tick: [
      ["sine", 300, 0, 0.12, 0.16, 120],
      ["triangle", 600, 0, 0.05, 0.035, 260],
      ["noise", 2400, 0, 0.014, 0.05, 0],
    ],
    day: [
      ["sine", 523.25, 0, 0.22, 0.09, 392],
      ["noise", 3000, 0, 0.01, 0.03, 0],
      ["sine", 659.25, 0.09, 0.22, 0.09, 494],
      ["noise", 3200, 0.09, 0.01, 0.03, 0],
      ["sine", 783.99, 0.18, 0.24, 0.09, 587],
      ["noise", 3400, 0.18, 0.01, 0.03, 0],
      ["sine", 1046.5, 0.3, 0.6, 0.08, 1000],
      ["triangle", 523.25, 0.3, 0.4, 0.04, 500],
      ["noise", 3600, 0.3, 0.012, 0.035, 0],
    ],
    badge: [
      ["sine", 440, 0, 0.18, 0.11, 300],
      ["noise", 2800, 0, 0.012, 0.04, 0],
      ["sine", 659.25, 0.11, 0.45, 0.09, 620],
      ["triangle", 329.6, 0.11, 0.3, 0.035, 300],
      ["noise", 3200, 0.11, 0.012, 0.04, 0],
    ],
  };
  let noiseBuffer = null,
    restTimer = null;
  /** Starting audio takes a tenth of a second, so it happens while idle, not on the first tick. */
  function warm() {
    if (context || !enabled()) return;
    try {
      context = new AudioContext();
      void context.suspend();
    } catch {
      /* Audio can be unavailable. */
    }
  }
  function play(kind) {
    if (!enabled() || !notes[kind]) return;
    if (!context) {
      // Not started yet: the tick is drawn first and its sound follows, so the click never waits for it.
      setTimeout(() => {
        warm();
        if (context) play(kind);
      }, 60);
      return;
    }
    try {
      clearTimeout(restTimer);
      if (context.state === "suspended") void context.resume();
      // Between sounds the audio device is let go, so it doesn't keep the computer awake.
      restTimer = setTimeout(() => void context.suspend(), 4000);
      const start = context.currentTime + 0.01;
      for (const [type, frequency, at, length, volume, endFrequency] of notes[kind]) {
        const t = start + at,
          gain = context.createGain();
        gain.gain.setValueAtTime(0, t);
        gain.gain.linearRampToValueAtTime(volume, t + 0.003);
        gain.gain.exponentialRampToValueAtTime(0.0001, t + length);
        gain.connect(context.destination);
        let source;
        if (type === "noise") {
          if (!noiseBuffer) {
            noiseBuffer = context.createBuffer(1, Math.ceil(context.sampleRate * 0.05), context.sampleRate);
            const data = noiseBuffer.getChannelData(0);
            for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1;
          }
          source = context.createBufferSource();
          source.buffer = noiseBuffer;
          const filter = context.createBiquadFilter();
          filter.type = "bandpass";
          filter.frequency.value = frequency;
          filter.Q.value = 1.2;
          source.connect(filter).connect(gain);
        } else {
          source = context.createOscillator();
          source.type = type;
          source.frequency.setValueAtTime(frequency, t);
          if (endFrequency) source.frequency.exponentialRampToValueAtTime(endFrequency, t + length * 0.35);
          source.connect(gain);
        }
        source.start(t);
        source.stop(t + length + 0.05);
      }
    } catch {
      /* Audio can be unavailable; finishing things still works. */
    }
  }
  return { play, enabled, warm };
})();
// The sound device and the spell checker each take a tenth of a second or more to start, which was felt as a
// freeze while typing. They start in a pause instead: nothing pressed for a second.
let lastInput = performance.now();
for (const type of ["keydown", "pointerdown", "wheel"])
  addEventListener(type, () => (lastInput = performance.now()), { capture: true, passive: true });
function warmUp() {
  if (performance.now() - lastInput < 1000) return void setTimeout(warmUp, 400);
  OrbitSounds.warm();
  globalThis.orbit?.spell?.("orbit");
}
setTimeout(warmUp, 1100);

/** A burst of confetti in the accent and habit colours, for a finished day or a new badge. */
function confetti() {
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  const canvas = document.createElement("canvas");
  canvas.className = "confetti";
  canvas.width = innerWidth * devicePixelRatio;
  canvas.height = innerHeight * devicePixelRatio;
  document.body.append(canvas);
  const ink = canvas.getContext("2d");
  ink.scale(devicePixelRatio, devicePixelRatio);
  const style = getComputedStyle(document.documentElement);
  const colours = ["--accent", "--sage", "--lavender", "--honey", "--clay"].map((name) =>
    style.getPropertyValue(name).trim(),
  );
  const pieces = Array.from({ length: 90 }, () => ({
    x: innerWidth / 2 + (Math.random() - 0.5) * 160,
    y: innerHeight * 0.55,
    vx: (Math.random() - 0.5) * 9,
    vy: -6 - Math.random() * 8,
    size: 4 + Math.random() * 5,
    turn: Math.random() * Math.PI,
    spin: (Math.random() - 0.5) * 0.3,
    colour: colours[Math.floor(Math.random() * colours.length)] || "#e87359",
  }));
  const started = performance.now();
  const frame = (now) => {
    const age = now - started;
    ink.clearRect(0, 0, innerWidth, innerHeight);
    for (const piece of pieces) {
      piece.vy += 0.28;
      piece.vx *= 0.99;
      piece.x += piece.vx;
      piece.y += piece.vy;
      piece.turn += piece.spin;
      ink.save();
      ink.globalAlpha = Math.max(0, 1 - age / 1800);
      ink.translate(piece.x, piece.y);
      ink.rotate(piece.turn);
      ink.fillStyle = piece.colour;
      ink.fillRect(-piece.size / 2, -piece.size / 4, piece.size, piece.size / 2);
      ink.restore();
    }
    if (age < 1800) requestAnimationFrame(frame);
    else canvas.remove();
  };
  requestAnimationFrame(frame);
}

/** The note above the writing bar (shared with streak milestones). */
let momentTimer;
function showMoment(title, text, { colour = "", big = false } = {}) {
  const box = $("#celebration");
  if (!box) return;
  box.innerHTML = `<span class="celebration-burst ${colour ? "fill-" + colour : ""}" aria-hidden="true"></span><strong>${esc(title)}</strong><span>${esc(text)}</span>`;
  box.classList.toggle("big", big);
  box.hidden = false;
  box.classList.remove("show");
  void box.offsetWidth;
  box.classList.add("show");
  clearTimeout(momentTimer);
  momentTimer = setTimeout(() => (box.hidden = true), big ? 5000 : 4000);
}

/** Today's plan: tasks for today (not notes) and habits due today, and how many are done. */
function todayProgress() {
  const day = today();
  const tasks = rows("tasks").filter((t) => !t.isNote && OrbitPlanner.onDay(planItem(t), day, day));
  const habits = rows("habits").filter((h) => (!h.createdAt || plannerDay(h.createdAt) <= day) && dueOn(h));
  return {
    total: tasks.length + habits.length,
    done: tasks.filter((t) => t.completedAt).length + habits.filter((h) => checked(h)).length,
  };
}
const rewardValues = () => {
  // A counter's taps are not achievements, so they stay out of badges. (Worked out once, not per check-in.)
  const counters = counterIDs();
  const logs = rows("habit_logs").filter((l) => !counters.has(l.habitID));
  const daily = rows("habits").filter((h) => !OrbitHabits.isCounter(h) && !OrbitHabits.period(h));
  return {
    ...OrbitRewards.metrics(
      rows("tasks").map((t) => ({ completedDay: t.completedAt ? plannerDay(t.completedAt) : null, isNote: t.isNote })),
      logs,
    ),
    habitStreak: OrbitRewards.habitStreak(
      daily,
      (habit, day) => OrbitHabits.streak(habit, logs, day, weekStart),
      today(),
      OrbitHabits.addDays(today(), -1),
    ),
  };
};
const counterIDs = () =>
  new Set(
    rows("habits")
      // Counters' taps are not achievements (an avoid habit's slip is a count below zero, never counted).
      .filter((h) => OrbitHabits.isCounter(h))
      .map((h) => h.id),
  );
const readSet = (key) => {
  try {
    return new Set(JSON.parse(localStorage.getItem(key) || "null") || []);
  } catch {
    return new Set();
  }
};
/** Badges earned so far: from the data, plus any celebrated before (so an accent never locks again). */
function earnedBadges() {
  return [...new Set([...readSet("earnedBadges"), ...OrbitRewards.earned(rewardValues())])];
}
/** Accents you can pick now. */
const availableAccents = () => OrbitRewards.accents(earnedBadges());

/** Called when something is checked off here (not undone): a soft tick, and celebrations may follow. */
let lastLocalCompletion = 0;
function noteCompletion() {
  lastLocalCompletion = Date.now();
  OrbitSounds.play("tick");
}

/**
 * After each load: new badges and a newly finished day are celebrated, but only right after something
 * was finished on this PC; changes arriving from another device are recorded quietly.
 */
let rewardsReady = false,
  dayWasComplete = false;
function checkRewards() {
  const earned = OrbitRewards.earned(rewardValues());
  const seen = readSet("earnedBadges");
  const fresh = earned.filter((id) => !seen.has(id));
  const progress = todayProgress();
  const dayComplete = progress.total > 0 && progress.done === progress.total;
  const local = Date.now() - lastLocalCompletion < 5000;
  if (rewardsReady && local) {
    if (dayComplete && !dayWasComplete && localStorage.getItem("dayCompleteShown") !== today()) {
      localStorage.setItem("dayCompleteShown", today());
      setTimeout(() => {
        OrbitSounds.play("day");
        confetti();
        showMoment("Day complete", `All ${progress.total} done. Nice work.`, { big: true });
      }, 350);
    } else if (fresh.length) {
      const badge = OrbitRewards.data.badges.find((b) => b.id === fresh.at(-1));
      setTimeout(() => {
        OrbitSounds.play("badge");
        confetti();
        showMoment(
          `Badge: ${badge.title}`,
          badge.unlocks ? `${badge.unlocks[0].toUpperCase() + badge.unlocks.slice(1)} accent unlocked` : badge.detail,
          { big: true },
        );
      }, 350);
    }
  }
  if (rewardsReady && local) void offerEveningCheckIn();
  if (fresh.length || !rewardsReady)
    localStorage.setItem("earnedBadges", JSON.stringify([...new Set([...seen, ...earned])]));
  dayWasComplete = dayComplete;
  rewardsReady = true;
}

/** Settings row that opens Milestones, with how many badges are earned. */
/** Settings → Milestones: every badge, earned or with its progress, and what it unlocks. */
function milestonesBody() {
  const have = new Set(earnedBadges());
  const values = rewardValues();
  const cards = OrbitRewards.progress(values)
    .map((badge) => {
      const done = have.has(badge.id);
      const reward = badge.unlocks ? `Unlocks ${badge.unlocks}` : "";
      const swatch = badge.unlocks
        ? `<i class="accent-swatch" data-swatch="${badge.unlocks}" aria-hidden="true"></i>`
        : "";
      return `<div class="badge-card ${done ? "earned" : ""}">
        <span class="badge-medal" aria-hidden="true">${done ? "★" : "☆"}</span>
        <span class="badge-text"><strong>${esc(badge.title)}</strong><small>${esc(badge.detail)}${reward ? ` · ${swatch}${esc(reward)}` : ""}</small>
        ${done ? "" : `<span class="badge-bar" role="progressbar" aria-label="${esc(badge.title)} progress" aria-valuemin="0" aria-valuemax="${badge.goal}" aria-valuenow="${badge.value}"><i data-progress="${badge.value / badge.goal}"></i></span>`}</span>
      </div>`;
    })
    .join("");
  return `<div id="milestones">
    <p class="secondary">${values.completions} things done on ${values.activeDays} ${values.activeDays === 1 ? "day" : "days"}. Badges unlock new accent colours.</p>
    <div class="badge-grid">${cards}</div></div>`;
}
function bindMilestones() {
  document
    .querySelectorAll("[data-swatch]")
    .forEach((dot) => dot.style.setProperty("background", `var(--swatch-${dot.dataset.swatch})`));
  document
    .querySelectorAll(".badge-bar i[data-progress]")
    .forEach((bar) => (bar.style.width = `${Number(bar.dataset.progress) * 100}%`));
}

/**
 * After the first thing finished on this PC, a one-time offer of the evening check-in (off until
 * chosen): a reminder at 8 PM, only on days something is still left.
 */
async function offerEveningCheckIn() {
  if (localStorage.getItem("eveningOffered") || !api.desktopSettings) return;
  localStorage.setItem("eveningOffered", "yes");
  const settings = await api.desktopSettings().catch(() => null);
  if (!settings || settings.eveningCheckIn !== null || !settings.notifications) return;
  const card = document.createElement("div");
  card.className = "evening-offer";
  card.setAttribute("role", "dialog");
  card.setAttribute("aria-label", "Evening check-in");
  card.innerHTML = `<strong>Want a gentle evening check-in?</strong><span>At 8 PM, only if something is still left that day.</span>
    <button class="evening-close" data-evening="off" aria-label="Close" title="Close">×</button>
    <div><button class="primary" data-evening="on">Turn on</button><button data-evening="off">Not now</button></div>`;
  document.body.append(card);
  card.querySelectorAll("[data-evening]").forEach(
    (button) =>
      (button.onclick = async () => {
        card.remove();
        if (button.dataset.evening === "on") {
          await api.desktopSettings({ eveningCheckIn: 20 * 60 }).catch(() => {});
          showMoment("Evening check-in on", "Change the time in Settings.");
        }
      }),
  );
}
