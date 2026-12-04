// Quick add: one line of text becomes a task or a habit.
// Mirrors ios/Shared/QuickAdd.swift; phrases in shared/test-cases/quick-add.json.
const OrbitPlanning = (() => {
  const WEEKDAYS = { sun: 0, mon: 1, tue: 2, tues: 2, wed: 3, weds: 3, thu: 4, thur: 4, thurs: 4, fri: 5, sat: 6 };
  const MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
  const DAY = "(sun|mon|tues?|wed(?:nes)?|weds|thu(?:rs?)?|thurs|fri|sat(?:ur)?)(?:day)?";
  const MONTH = "(jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)[a-z]*\\.?";
  const NUMBERS = { a: 1, an: 1, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6 };

  const key = (d) =>
    `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  const weekdayOf = (word) => WEEKDAYS[word.toLowerCase().replace(/day$/, "").slice(0, 3)];
  const addDays = (d, n) => new Date(d.getFullYear(), d.getMonth(), d.getDate() + n);
  function addMonths(d, n) {
    const last = new Date(d.getFullYear(), d.getMonth() + n + 1, 0).getDate();
    return new Date(d.getFullYear(), d.getMonth() + n, Math.min(d.getDate(), last));
  }
  /** Nearest coming `weekday`; `skipToday` moves past today ("next fri"). */
  function nextWeekday(from, weekday, skipToday) {
    let offset = (weekday - from.getDay() + 7) % 7;
    if (offset === 0 && skipToday) offset = 7;
    return addDays(from, offset);
  }

  /**
   * Returns { kind: "task" | "habit", title, date, time, schedule, someday, list }.
   * date is a local "YYYY-MM-DD" (null for habits and Someday); time is minutes after midnight or null.
   * defaultDate is the day being viewed when it is not today, or "undated" when adding to a list.
   */
  /**
   * Quick add abbreviations: a whole word matching `abbr` (ignoring case and trailing punctuation) becomes
   * its text. Cases in shared/test-cases/shortcuts.json.
   */
  function expand(input, shortcuts = []) {
    if (!shortcuts?.length) return input;
    const table = new Map(
      shortcuts.filter((s) => s?.abbr && s?.text).map((s) => [String(s.abbr).toLowerCase(), String(s.text)]),
    );
    return String(input).replace(/(^|\s)(\S+)(?=\s|$)/g, (whole, space, word) => {
      if (table.has(word.toLowerCase())) return space + table.get(word.toLowerCase());
      const [, bare, tail] = word.match(/^(.*?)([.,!?;:]*)$/);
      return bare && table.has(bare.toLowerCase()) ? space + table.get(bare.toLowerCase()) + tail : whole;
    });
  }

  /**
   * `rules.conditional`: the text has an @tag with a Someday visibility rule, so it stays in Someday.
   * `rules.shortcuts`: abbreviations expanded before anything else is read.
   */
  function parse(input, defaultDate = null, now = new Date(), rules = {}) {
    let text = " " + expand(input, rules.shortcuts).trim() + " ";
    const take = (pattern) => {
      const match = text.match(pattern);
      if (match) text = text.replace(match[0], " ");
      return match;
    };
    const someday = !!take(/\ssomeday(?=\s)/i);
    const list = take(/\s#([\p{L}\p{N}_-]+)(?=\s)/u)?.[1] ?? null;

    const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
    /**
     * A date phrase after `lead` (a pattern source): today, tomorrow, in 3 days, next week, friday, dec 4.
     * `bare` is what may stand before "in 3 days" and "next week" (no "on").
     */
    const readDate = (lead, bare = lead) => {
      let match;
      if ((match = take(new RegExp(`${lead}(today|tonight)(?=\\s)`, "i")))) return today;
      if ((match = take(new RegExp(`${lead}(tomorrow|tmrw|tmr)(?=\\s)`, "i")))) return addDays(today, 1);
      if (
        (match = take(
          new RegExp(`${bare}in\\s+(\\d+|an?|one|two|three|four|five|six)\\s+(day|week|month)s?(?=\\s)`, "i"),
        ))
      ) {
        const n = NUMBERS[match[1].toLowerCase()] ?? Number(match[1]);
        const unit = match[2].toLowerCase();
        return unit === "month" ? addMonths(today, n) : addDays(today, unit === "week" ? n * 7 : n);
      }
      if ((match = take(new RegExp(`${bare}next\\s+week(?=\\s)`, "i")))) return nextWeekday(today, 1, true);
      if ((match = take(new RegExp(`${lead}(next\\s+|this\\s+)?${DAY}(?=\\s)`, "i"))))
        return nextWeekday(today, weekdayOf(match[2]), /next/i.test(match[1] || ""));
      if (
        (match =
          take(new RegExp(`${lead}${MONTH}\\s+(\\d{1,2})(?:st|nd|rd|th)?(?=\\s)`, "i")) ||
          take(new RegExp(`${lead}(\\d{1,2})(?:st|nd|rd|th)?\\s+${MONTH}(?=\\s)`, "i")))
      ) {
        const [monthWord, dayNumber] = /^\d/.test(match[1]) ? [match[2], match[1]] : [match[1], match[2]];
        const month = MONTHS.indexOf(monthWord.toLowerCase().slice(0, 3));
        let date = new Date(today.getFullYear(), month, Number(dayNumber));
        if (date < today) date = new Date(today.getFullYear() + 1, month, Number(dayNumber));
        return date;
      }
      return null;
    };
    // "due friday": the task's due date (its planned day still comes from the other date words, if any).
    const due = readDate("\\sdue\\s+(?:on\\s+)?");
    const deadline = due ? key(due) : null;

    let schedule = null;
    const repeats = [
      [/\s(?:every\s*day|daily)(?=\s)/i, "DAILY"],
      [/\s(?:every\s+weekday|weekdays)(?=\s)/i, "WEEKDAYS"],
      [/\s(?:every\s+weekend|weekends)(?=\s)/i, "WEEKENDS"],
      [/\s(?:every\s+week|weekly)(?=\s)/i, "WEEKLY"],
      [new RegExp(`\\severy\\s+${DAY}(?=\\s)`, "i"), "WEEKLY"],
    ];
    for (const [pattern, value] of repeats) if (!schedule && take(pattern)) schedule = value;

    let time = null;
    const clock12 = take(/\s(?:at\s+)?(1[0-2]|0?[1-9])(?::([0-5]\d))?\s*(am|pm)(?=\s)/i);
    if (clock12)
      time = ((Number(clock12[1]) % 12) + (clock12[3].toLowerCase() === "pm" ? 12 : 0)) * 60 + Number(clock12[2] || 0);
    const clock24 = time === null && take(/\s(?:at\s+)?([01]?\d|2[0-3]):([0-5]\d)(?=\s)/);
    if (clock24) time = Number(clock24[1]) * 60 + Number(clock24[2]);
    if (time === null && take(/\s(?:at\s+)?noon(?=\s)/i)) time = 720;

    let date = null;
    if (!schedule) date = readDate("\\s(?:on\\s+)?", "\\s");

    // A bare hour: "@6", "at 6", or a number ending the line ("gym 6"). Read after the date words,
    // so "jan 6" stays a date. On today it means the next 6 o'clock; on other days 7–11 is morning, 12–6 afternoon.
    // A number after words like "chapter" or "page" stays in the title ("Read chapter 3").
    const counted =
      /(?:^|\s)(?:chapter|ch|page|pg|part|step|level|lesson|unit|module|episode|ep|season|week|day|round|set|sets|room|floor|grade|year|no|number|version|ticket|issue|act|book|volume|vol|track|x)\s+(1[0-2]|[1-9])\s*$/i.test(
        text,
      );
    const bare =
      time === null &&
      (take(/\s(?:@|at\s+)(1[0-2]|0?[1-9])(?::([0-5]\d))?(?=\s)/i) ||
        (!counted && take(/(?<=\S)\s+(1[0-2]|[1-9])\s*$/)));
    if (bare) {
      const morning = (Number(bare[1]) % 12) * 60 + Number(bare[2] || 0),
        afternoon = morning + 720;
      const onToday = schedule
        ? false
        : date
          ? key(date) === key(today)
          : !defaultDate || defaultDate === "undated" || defaultDate === key(today);
      const minutes = now.getHours() * 60 + now.getMinutes();
      if (onToday) time = morning >= minutes ? morning : afternoon >= minutes ? afternoon : morning;
      else time = Number(bare[1]) % 12 >= 7 ? morning : afternoon;
    }

    let title = text
      .replace(/\s+/g, " ")
      .trim()
      .replace(/\s(?:on|at|by)$/i, "");
    if (schedule) return { kind: "habit", title, schedule, time, date: null, someday: false, list };
    const split = splitSteps(title);
    title = split.title;
    const steps = split.steps;
    if (someday || rules.conditional)
      return { kind: "task", title, date: null, time: null, schedule: null, someday: true, list, deadline, steps };
    if (!date) {
      // Adding to a list: without date words the task stays in the list, undated.
      if (defaultDate === "undated" && time === null)
        return { kind: "task", title, date: null, time, schedule: null, someday, list, deadline, steps };
      if (defaultDate === "undated") defaultDate = null;
      date = defaultDate ? new Date(defaultDate + "T12:00:00") : today;
      // A bare time that has already passed today means tomorrow.
      if (!defaultDate && time !== null && time < now.getHours() * 60 + now.getMinutes()) date = addDays(today, 1);
    }
    return { kind: "task", title, date: key(date), time, schedule: null, someday, list, deadline, steps };
  }

  /**
   * "Christmas shopping: mum, dad, sisters" → the title and its steps. Needs ": " and at least two items
   * separated by commas, so "Read: chapter 3" and links stay whole. A leading "and " is dropped.
   */
  function splitSteps(title) {
    const colon = title.indexOf(": ");
    if (colon < 0) return { title, steps: [] };
    const head = title.slice(0, colon).trim();
    const steps = title
      .slice(colon + 2)
      .split(",")
      .map((item) => item.trim().replace(/^and\s+/i, ""))
      .filter(Boolean);
    return head && steps.length >= 2 ? { title: head, steps } : { title, steps: [] };
  }

  /** Text for the preview chip, e.g. "Habit · Weekdays · 7:00 AM" or "Task · Tomorrow · 6:00 PM · #work". */
  function describe(result, now = new Date(), locale, { hour12 } = {}) {
    if (!result.title) return "";
    const clock =
      result.time === null
        ? ""
        : new Date(2000, 0, 1, Math.floor(result.time / 60), result.time % 60)
            .toLocaleTimeString(locale, {
              hour: "numeric",
              minute: "2-digit",
              // The 12/24-hour Calendar setting; undefined follows the locale.
              ...(hour12 === undefined ? {} : { hour12 }),
            })
            .replace(/\u202f/g, " "); // Some formats use a narrow no-break space before AM/PM.
    const labels = { DAILY: "Daily", WEEKDAYS: "Weekdays", WEEKENDS: "Weekends", WEEKLY: "Weekly" };
    if (result.kind === "habit") return ["Habit", labels[result.schedule], clock].filter(Boolean).join(" · ");
    const steps = result.steps?.length ? `${result.steps.length} steps` : "";
    if (result.someday) return ["Someday", steps, result.list ? "#" + result.list : ""].filter(Boolean).join(" · ");
    if (!result.date)
      return ["Task", "Someday", steps, result.list ? "#" + result.list : ""].filter(Boolean).join(" · ");
    const today = key(now),
      tomorrow = key(addDays(now, 1));
    const day =
      result.date === today
        ? "Today"
        : result.date === tomorrow
          ? "Tomorrow"
          : new Date(result.date + "T12:00:00").toLocaleDateString(locale, {
              weekday: "short",
              month: "short",
              day: "numeric",
            });
    const due = result.deadline
      ? "Due " +
        (result.deadline === today
          ? "today"
          : result.deadline === tomorrow
            ? "tomorrow"
            : new Date(result.deadline + "T12:00:00").toLocaleDateString(locale, {
                weekday: "short",
                month: "short",
                day: "numeric",
              }))
      : "";
    return ["Task", day, clock, due, steps, result.list ? "#" + result.list : ""].filter(Boolean).join(" · ");
  }

  return { parse, describe, expand };
})();
if (typeof module !== "undefined") module.exports = OrbitPlanning;
