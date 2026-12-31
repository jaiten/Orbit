// Quick add: one line of text becomes a task or a habit.
// Mirrors ios/Shared/QuickAdd.swift; phrases in shared/test-cases/quick-add.json.
const OrbitPlanning = (() => {
  const WEEKDAYS = { sun: 0, mon: 1, tue: 2, tues: 2, wed: 3, weds: 3, thu: 4, thur: 4, thurs: 4, fri: 5, sat: 6 };
  const MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
  // "sun", "sat" and "wed" are words too ("sun cream", "I sat with mum"), so on their own they are days only
  // after "on", "next" or "this", before a time, or closing the text.
  const DAY = "(sunday|monday|tuesday|wednesday|thursday|friday|saturday|mon|tues?|weds|thu(?:rs?)?|fri)";
  const SHORT_DAY = "(sun|sat|wed)";
  const ANY_DAY = `(?:${DAY}|${SHORT_DAY})`;
  const FULL_DAYS = { sun: "sunday", sat: "saturday", wed: "wednesday" };
  // Whole month names, so "Mark 20 papers" and "Marathon 10" are not dates in March.
  const MONTH =
    "(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\\.?";
  const DAY_NUMBER = "(3[01]|[12]\\d|0?[1-9])(?:st|nd|rd|th)?";
  /** "3-4:30pm", "6am to 9am", "9:30-11:00": a start and an end, each with its own am or pm, or none. */
  const RANGE =
    "(\\d{1,2})(?::([0-5]\\d))?\\s*(am|pm)?\\s*(?:-|–|—|to|until|till)\\s*(\\d{1,2})(?::([0-5]\\d))?\\s*(am|pm)?";
  const CLOCK =
    "(?:\\d{1,2}(?::\\d\\d)?\\s*(?:am|pm)?\\s*(?:-|–|—|to|until|till)\\s*\\d{1,2}(?::\\d\\d)?\\s*(?:am|pm)|\\d{1,2}(?::\\d\\d)?\\s*(?:am|pm)|\\d{1,2}:\\d\\d|noon)";
  /** Stands in for words kept in the title while the rest is read. */
  const KEPT = "\uE000";
  /** What may follow a word that closes the text: an hour and @tags. */
  const CLOSING = "(?:\\s+(?:at\\s+|@)?\\d{1,2})?(?:\\s+@\\S+)*\\s*$";
  /** "daily", "weekly"… repeat something when they close the text or stand before a time, not in "daily report". */
  const REPEATS = `(?=\\s+(?:at\\s+|@)?${CLOCK}(?=\\s)|${CLOSING})`;
  /** A number closing a task that starts like this is an amount ("Buy milk 2"), not an hour ("gym 6"). */
  const AMOUNT =
    /^\s*(?:buy|get|grab|order|purchase|pick up|pack|bring|need|print|mark|grade|sell|bake|make|add|write|send|count|find|collect|invite)\s/i;
  const ORDINAL = "(3[01]|[12]\\d|[1-9])(?:st|nd|rd|th)";
  const LASTS =
    /\sfor\s+(?:(an?\s+hour)(\s+and\s+a\s+half)?|(half\s+an\s+hour)|(\d+(?:\.\d+)?)\s*(h|hrs?|hours?|m|mins?|minutes?))(?=\s)/i;
  const beforeLastNumber = (text) => text.match(/(\S+)\s+\d{1,2}\s*$/)?.[1];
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
   * Returns { kind: "task" | "habit", title, date, time, schedule, someday, list, repeat }.
   * repeat is "weekly" for "every friday": a task on that day that comes back each week (every 2: every other).
   * duration is how many minutes "3-4:30pm" or "2pm for 2 hours" lasts, else null.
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
      if (match) text = text.slice(0, match.index) + " " + text.slice(match.index + match[0].length);
      return match;
    };
    const someday = !!take(/\ssomeday(?=\s)/i);
    const list = take(/\s#([\p{L}\p{N}_-]+)(?=\s)/u)?.[1] ?? null;
    const written = text.replace(/\s+/g, " ").trim();
    // "gym mon wed fri": several days in a row can't be one date. They stay in the title, whole, and the task is
    // planned for the first of them.
    let kept = null;
    text = text.replace(
      new RegExp(`\\s((?:every\\s+|on\\s+)?${ANY_DAY}(?:(?:\\s*[,/&+]\\s*|\\s+and\\s+|\\s+)${ANY_DAY})+)(?=\\s)`, "i"),
      (_, words) => {
        kept = words;
        return ` ${KEPT}`;
      },
    );
    // "brunch sat 10am with Tom": a short day right before a time is that day.
    text = text.replace(
      new RegExp(`(\\s)${SHORT_DAY}(?=\\s+(?:at\\s+|@)?${CLOCK}(?=\\s))`, "gi"),
      (_, space, word) => space + FULL_DAYS[word.toLowerCase()],
    );

    const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
    /**
     * A date phrase after `lead` (a pattern source): today, tomorrow, in 3 days, next week, friday, dec 4.
     * `bare` is what may stand before "in 3 days" and "next week" (no "on"), and `sure` what makes a short
     * day ("sat") a day wherever it stands.
     */
    const readDate = (lead, bare = lead, sure = lead) => {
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
          take(new RegExp(`${sure}(next\\s+|this\\s+)?${SHORT_DAY}(?=\\s)`, "i")) ||
          (sure !== lead && take(new RegExp(`\\s(next\\s+|this\\s+)${SHORT_DAY}(?=\\s)`, "i"))) ||
          (sure !== lead &&
            take(new RegExp(`\\s()${SHORT_DAY}(?=\\s+(?:morning|afternoon|evening|night)\\s|${CLOSING})`, "i"))))
      )
        return nextWeekday(today, weekdayOf(match[2]), /next/i.test(match[1] || ""));
      if (
        (match =
          take(new RegExp(`${lead}${MONTH}\\s+${DAY_NUMBER}(?=\\s)`, "i")) ||
          take(new RegExp(`${lead}${DAY_NUMBER}\\s+${MONTH}(?=\\s)`, "i")))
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
      ["every\\s*day", "daily", "DAILY"],
      ["every\\s+weekday", "weekdays", "WEEKDAYS"],
      ["every\\s+weekend", "weekends", "WEEKENDS"],
      ["every\\s+week", "weekly", "WEEKLY"],
    ];
    for (const [phrase, word, value] of repeats)
      if (!schedule && take(new RegExp(`\\s(?:${phrase}(?=\\s)|${word}${REPEATS})`, "i"))) schedule = value;
    // "every friday" keeps its day: a task on Friday that comes back each week ("every other friday", every two).
    const weekly = !schedule && take(new RegExp(`\\severy\\s+(other\\s+|second\\s+|2nd\\s+)?${ANY_DAY}(?=\\s)`, "i"));
    let repeat = weekly ? "weekly" : null,
      every = weekly?.[1] ? 2 : 1;
    // "every month on the 1st", "on the 1st of every month": a day of the month.
    const monthly =
      !schedule &&
      !weekly &&
      (take(new RegExp(`\\s(?:every|each)\\s+month\\s+(?:on\\s+)?(?:the\\s+)?${ORDINAL}(?=\\s)`, "i")) ||
        take(new RegExp(`\\s(?:on\\s+)?the\\s+${ORDINAL}\\s+of\\s+(?:every|each|the)\\s+month(?=\\s)`, "i")));
    if (monthly) repeat = "monthly";
    // "every 3 days", "every other week", "every month", "every year".
    const steps =
      !schedule &&
      !repeat &&
      take(
        /\severy\s+(?:(other|second|2nd|\d{1,2}|two|three|four|five|six)\s+(day|week|month|year)s?|(month|year))(?=\s)/i,
      );
    if (steps) {
      const word = (steps[1] || "1").toLowerCase();
      repeat = { day: "daily", week: "weekly", month: "monthly", year: "yearly" }[(steps[2] || steps[3]).toLowerCase()];
      every = Math.max(1, ["other", "second", "2nd"].includes(word) ? 2 : (NUMBERS[word] ?? Number(word)));
    }

    let time = null,
      duration = null;
    const range = text.match(new RegExp(`\\s(?:from\\s+|at\\s+)?${RANGE}(?=\\s)`, "i"));
    const span = range && readRange(range);
    if (span) {
      time = span.time;
      duration = span.duration;
      text = text.slice(0, range.index) + " " + text.slice(range.index + range[0].length);
    }
    const clock12 = time === null && take(/\s(?:at\s+)?(1[0-2]|0?[1-9])(?::([0-5]\d))?\s*(am|pm)(?=\s)/i);
    if (clock12)
      time = ((Number(clock12[1]) % 12) + (clock12[3].toLowerCase() === "pm" ? 12 : 0)) * 60 + Number(clock12[2] || 0);
    const clock24 = time === null && take(/\s(?:at\s+)?([01]?\d|2[0-3]):([0-5]\d)(?=\s)/);
    if (clock24) time = Number(clock24[1]) * 60 + Number(clock24[2]);
    if (time === null && take(/\s(?:at\s+)?noon(?=\s)/i)) time = 720;

    let date = null;
    if (weekly) date = nextWeekday(today, weekdayOf(weekly[2] || weekly[3]), false);
    else if (monthly) date = nextMonthDay(today, Number(monthly[1]));
    else if (kept)
      date = kept
        .match(new RegExp(`\\b${ANY_DAY}\\b`, "gi"))
        .map((word) => nextWeekday(today, weekdayOf(word), false))
        .sort((a, b) => a - b)[0];
    else if (!schedule) date = readDate("\\s(?:on\\s+)?", "\\s", "\\son\\s+");

    // A bare hour: "@6", "at 6", or a number ending the line ("gym 6"). Read after the date words,
    // so "jan 6" stays a date. On today it means the next 6 o'clock; on other days 7–11 is morning, 12–6 afternoon.
    // A number after words like "chapter" or "page" stays in the title ("Read chapter 3"), and so does an
    // amount ("Buy milk 2"), unless it was written straight after the day ("get haircut friday 2").
    const besideDay = beforeLastNumber(written) && beforeLastNumber(written) !== beforeLastNumber(text);
    const amount = AMOUNT.test(text) && !besideDay;
    const counted =
      /(?:^|\s)(?:chapter|ch|page|pg|part|step|level|lesson|unit|module|episode|ep|season|week|day|round|set|sets|room|floor|grade|year|no|number|version|ticket|issue|act|book|volume|vol|track|x)\s+(1[0-2]|[1-9])\s*$/i.test(
        text,
      );
    const bare =
      time === null &&
      (take(/\s(?:@|at\s+)(1[0-2]|0?[1-9])(?::([0-5]\d))?(?=\s)/i) ||
        (!counted && !amount && take(/(?<=\S)\s+(1[0-2]|[1-9])\s*$/)));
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

    // "at 2pm for 2 hours": how long, once there is a time for it to start from.
    const lasts = time !== null && duration === null && !schedule && text.match(LASTS);
    if (lasts) {
      const minutes = lasts[1]
        ? lasts[2]
          ? 90
          : 60
        : lasts[3]
          ? 30
          : Math.round(Number(lasts[4]) * (/^h/i.test(lasts[5]) ? 60 : 1));
      if (minutes >= 5 && minutes <= 1440) {
        duration = minutes;
        text = text.slice(0, lasts.index) + " " + text.slice(lasts.index + lasts[0].length);
      }
    }

    let title = text
      .replace(KEPT, () => kept)
      .replace(/\s+/g, " ")
      .trim()
      .replace(/\s(?:on|at|by)$/i, "");
    // Nothing but date words ("tomorrow"): they are the title, rather than nothing to add.
    if (!title && written && !someday && !list) {
      const day = defaultDate === "undated" ? null : defaultDate || key(today);
      return {
        kind: "task",
        title: written,
        date: day,
        time: null,
        schedule: null,
        someday,
        list,
        deadline: null,
        steps: [],
        repeat: null,
      };
    }
    if (schedule) return { kind: "habit", title, schedule, time, date: null, someday: false, list };
    // With a #category the text stays one task there: it can't be in two categories.
    const split = list ? { title, steps: [] } : splitSteps(title);
    title = split.title;
    const items = split.steps;
    if (someday || rules.conditional)
      return {
        kind: "task",
        title,
        date: null,
        time: null,
        schedule: null,
        someday: true,
        list,
        deadline,
        steps: items,
      };
    if (!date) {
      // Adding to a list: without date words the task stays in the list, undated.
      if (defaultDate === "undated" && time === null && !repeat)
        return { kind: "task", title, date: null, time, schedule: null, someday, list, deadline, steps: items };
      if (defaultDate === "undated") defaultDate = null;
      date = defaultDate ? new Date(defaultDate + "T12:00:00") : today;
      // A bare time that has already passed today means tomorrow.
      if (!defaultDate && time !== null && time < now.getHours() * 60 + now.getMinutes()) date = addDays(today, 1);
    }
    // "every monday 7am" on a Monday after 7 starts next week.
    if (weekly && key(date) === key(today) && time !== null && time < now.getHours() * 60 + now.getMinutes())
      date = addDays(today, 7);
    return {
      kind: "task",
      title,
      date: key(date),
      time,
      duration,
      schedule: null,
      someday,
      list,
      deadline,
      steps: items,
      repeat,
      every,
    };
  }

  /** A match of RANGE as its start and length, or null when it isn't clearly two times ("chapters 3-4"). */
  function readRange([, h1, m1, p1, h2, m2, p2]) {
    if (!p1 && !p2 && !(m1 && m2)) return null;
    const hours = (h) => (p1 || p2 ? h >= 1 && h <= 12 : h <= 23);
    if (!hours(Number(h1)) || !hours(Number(h2))) return null;
    // Every reading of an hour with no am or pm of its own; the shortest stretch is the one meant.
    const readings = (h, m, p) => {
      const minutes = Number(m || 0);
      if (!p1 && !p2) return [Number(h) * 60 + minutes];
      const morning = (Number(h) % 12) * 60 + minutes;
      return p ? [morning + (p.toLowerCase() === "pm" ? 720 : 0)] : [morning, morning + 720];
    };
    const spans = readings(h1, m1, p1).flatMap((from) =>
      readings(h2, m2, p2).map((to) => ({ time: from, duration: (to - from + 1440) % 1440 })),
    );
    return spans.filter((span) => span.duration >= 5).sort((a, b) => a.duration - b.duration)[0] ?? null;
  }
  /** The next `day` of a month, today included; the 31st is the last day of a shorter month. */
  function nextMonthDay(today, day) {
    const inMonth = (n) => {
      const last = new Date(today.getFullYear(), today.getMonth() + n + 1, 0).getDate();
      return new Date(today.getFullYear(), today.getMonth() + n, Math.min(day, last));
    };
    return inMonth(0) >= today ? inMonth(0) : inMonth(1);
  }

  /**
   * "Christmas shopping: mum, dad, sisters" → a category's name and its tasks (`steps`). Needs ": " and at least two items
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
    const at = (minutes) =>
      new Date(2000, 0, 1, Math.floor(minutes / 60), minutes % 60)
        .toLocaleTimeString(locale, {
          hour: "numeric",
          minute: "2-digit",
          // The 12/24-hour Calendar setting; undefined follows the locale.
          ...(hour12 === undefined ? {} : { hour12 }),
        })
        .replace(/\u202f/g, " "); // Some formats use a narrow no-break space before AM/PM.
    const clock =
      result.time === null
        ? ""
        : at(result.time) + (result.duration ? " – " + at((result.time + result.duration) % 1440) : "");
    const labels = { DAILY: "Daily", WEEKDAYS: "Weekdays", WEEKENDS: "Weekends", WEEKLY: "Weekly" };
    if (result.kind === "habit") return ["Habit", labels[result.schedule], clock].filter(Boolean).join(" · ");
    const steps = result.steps?.length ? `${result.steps.length} tasks` : "";
    const kind = steps ? "Category" : "Task";
    if (result.someday)
      return [steps ? kind : "", "Someday", steps, result.list ? "#" + result.list : ""].filter(Boolean).join(" · ");
    if (!result.date) return [kind, "Someday", steps, result.list ? "#" + result.list : ""].filter(Boolean).join(" · ");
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
    const unit = { daily: "day", weekly: "week", monthly: "month", yearly: "year" }[result.repeat];
    const repeats = !unit ? "" : result.every > 1 ? `Every ${result.every} ${unit}s` : `Every ${unit}`;
    return [kind, day, clock, repeats, due, steps, result.list ? "#" + result.list : ""].filter(Boolean).join(" · ");
  }

  return { parse, describe, expand };
})();
if (typeof module !== "undefined") module.exports = OrbitPlanning;
