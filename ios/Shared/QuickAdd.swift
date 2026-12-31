import Foundation

/// What one line of quick add text becomes. `date` is a local calendar day ("YYYY-MM-DD"),
/// `time` is minutes after midnight. Habits and Someday items have no date.
struct QuickAddResult: Equatable {
    enum Kind: String { case task, habit }
    var kind: Kind
    var title: String
    var date: String?
    var time: Int?
    var schedule: String?
    var someday = false
    var list: String?
    /// The task's due date from "due friday" (YYYY-MM-DD), apart from the day it is planned for.
    var deadline: String? = nil
    /// "Christmas shopping: mum, dad, sisters": a category's name (the title) and its tasks, from a list after a colon.
    var steps: [String] = []
    /// "weekly" for "every friday": a task on that day that comes back each week (RepeatRules).
    var repeats: String? = nil
    /// 2 for "every other friday".
    var every = 1
    /// Minutes, from "3-4:30pm" or "2pm for 2 hours".
    var duration: Int? = nil
}

/// Which day plain text lands on: today, the day being viewed, or no day when adding to a list.
enum DefaultDay: Equatable { case today, day(String), undated }

/// Quick add grammar. Mirrors windows/ui/planning.js; phrases in shared/test-cases/quick-add.json.
enum QuickAdd {
    /// Today capture follows the configured planner-day boundary; a selected Calendar date is exact.
    static func captureDay(initialDate: Date?, now: Date = .now, calendar: Calendar = .current,
                           dayStartMinutes: Int = DayStart.minutes) -> Date {
        initialDate ?? calendar.startOfDay(for: DayStart.shifted(now, minutes: dayStartMinutes))
    }

    // "sun", "sat" and "wed" are words too ("sun cream", "I sat with mum"), so on their own they are days only
    // after "on", "next" or "this", before a time, or closing the text.
    private static let day = "(sunday|monday|tuesday|wednesday|thursday|friday|saturday|mon|tues?|weds|thu(?:rs?)?|fri)"
    private static let shortDay = "(sun|sat|wed)"
    // Whole month names, so "Mark 20 papers" and "Marathon 10" are not dates in March.
    private static let month = #"(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?"#
    private static let dayNumber = #"(3[01]|[12]\d|0?[1-9])(?:st|nd|rd|th)?"#
    /// "3-4:30pm", "6am to 9am", "9:30-11:00": a start and an end, each with its own am or pm, or none.
    private static let range = #"(\d{1,2})(?::([0-5]\d))?\s*(am|pm)?\s*(?:-|–|—|to|until|till)\s*(\d{1,2})(?::([0-5]\d))?\s*(am|pm)?"#
    private static let clock = #"(?:\d{1,2}(?::\d\d)?\s*(?:am|pm)?\s*(?:-|–|—|to|until|till)\s*\d{1,2}(?::\d\d)?\s*(?:am|pm)|\d{1,2}(?::\d\d)?\s*(?:am|pm)|\d{1,2}:\d\d|noon)"#
    private static let ordinal = "(3[01]|[12]\\d|[1-9])(?:st|nd|rd|th)"
    private static let lasts = #"\sfor\s+(?:(an?\s+hour)(\s+and\s+a\s+half)?|(half\s+an\s+hour)|(\d+(?:\.\d+)?)\s*(h|hrs?|hours?|m|mins?|minutes?))(?=\s)"#
    /// Stands in for words kept in the title while the rest is read.
    private static let kept = "\u{E000}"
    /// A match of `range` as its start and length, or nil when it isn't clearly two times ("chapters 3-4").
    private static func readRange(_ m: [String?]) -> (time: Int, duration: Int)? {
        let marked = m[3] != nil || m[6] != nil
        guard marked || (m[2] != nil && m[5] != nil), let first = Int(m[1]!), let last = Int(m[4]!) else { return nil }
        let hours = marked ? 1...12 : 0...23
        guard hours.contains(first), hours.contains(last) else { return nil }
        // Every reading of an hour with no am or pm of its own; the shortest stretch is the one meant.
        func readings(_ hour: Int, _ minute: String?, _ half: String?) -> [Int] {
            let minute = minute.flatMap { Int($0) } ?? 0
            guard marked else { return [hour * 60 + minute] }
            let morning = hour % 12 * 60 + minute
            return half.map { [morning + ($0.lowercased() == "pm" ? 720 : 0)] } ?? [morning, morning + 720]
        }
        return readings(first, m[2], m[3]).flatMap { from in
            readings(last, m[5], m[6]).map { (time: from, duration: ($0 - from + 1440) % 1440) }
        }.filter { $0.duration >= 5 }.min { $0.duration < $1.duration }
    }
    /// What may follow a word that closes the text: an hour and @tags.
    private static let closing = #"(?:\s+(?:at\s+|@)?\d{1,2})?(?:\s+@\S+)*\s*$"#
    /// "daily", "weekly"… repeat something when they close the text or stand before a time, not in "daily report".
    private static let closesRepeat = #"(?=\s+(?:at\s+|@)?"# + clock + #"(?=\s)|"# + closing + ")"
    /// A number closing a task that starts like this is an amount ("Buy milk 2"), not an hour ("gym 6").
    private static let amountStart = #"(?i)^\s*(?:buy|get|grab|order|purchase|pick up|pack|bring|need|print|mark|grade|sell|bake|make|add|write|send|count|find|collect|invite)\s"#
    /// The word before a number that closes the text.
    private static func beforeLastNumber(_ text: String) -> String? {
        guard let range = text.range(of: #"\S+\s+\d{1,2}\s*$"#, options: .regularExpression) else { return nil }
        return text[range].split(whereSeparator: \.isWhitespace).first.map(String.init)
    }
    private static let weekdays = ["sun": 0, "mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let numbers = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6]

    /// Removes matched phrases from the text as they are understood.
    private struct Text {
        var value: String
        /// With `when`, a match it turns down stays in the text.
        mutating func take(_ pattern: String, leaving replacement: String = " ", when: ([String?]) -> Bool = { _ in true }) -> [String?]? {
            let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            guard let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
            let groups = (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: value).map { String(value[$0]) } }
            guard when(groups) else { return nil }
            if let range = Range(match.range, in: value) { value.replaceSubrange(range, with: replacement) }
            return groups
        }
    }

    /// `now` defaults to the planner clock (DayStart), so "today" and "tomorrow" follow the day start.
    /// An @tag with a Someday visibility rule (`visibilityRules`) keeps the task in Someday.
    /// Abbreviations (`shortcuts`) are expanded before anything else is read.
    static func parse(_ input: String, defaultDay: DefaultDay = .today, now: Date = DayStart.shifted(.now), calendar: Calendar = .current,
                      visibilityRules: [SomedayRules.Rule] = SomedayRules.rules,
                      shortcuts: [CaptureRules.Shortcut] = CaptureRules.shortcuts) -> QuickAddResult {
        let input = CaptureRules.expand(input, shortcuts: shortcuts)
        var text = Text(value: " " + input.trimmingCharacters(in: .whitespacesAndNewlines) + " ")
        let someday = text.take(#"\ssomeday(?=\s)"#) != nil
        let conditional = !SomedayRules.tags(in: input).isDisjoint(with: visibilityRules.map(\.tag))
        let list = text.take(#"\s#([\p{L}\p{N}_-]+)(?=\s)"#)?[1] ?? nil

        let written = text.value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        // "gym mon wed fri": several days in a row can't be one date. They stay in the title, whole, and the task is
        // planned for the first of them.
        let anyDay = "(?:" + day + "|" + shortDay + ")"
        let days = text.take(#"\s((?:every\s+|on\s+)?"# + anyDay + #"(?:(?:\s*[,/&+]\s*|\s+and\s+|\s+)"# + anyDay + #")+)(?=\s)"#, leaving: " " + kept)?[1]
        // "brunch sat 10am with Tom": a short day right before a time is that day.
        for (short, full) in [("sun", "sunday"), ("sat", "saturday"), ("wed", "wednesday")] {
            text.value = text.value.replacingOccurrences(of: #"(?i)(\s)"# + short + #"(?=\s+(?:at\s+|@)?"# + clock + #"(?=\s))"#,
                                                         with: "$1" + full, options: .regularExpression)
        }

        let today = calendar.startOfDay(for: now)
        func adding(_ component: Calendar.Component, _ value: Int) -> Date { calendar.date(byAdding: component, value: value, to: today)! }
        func nextWeekday(_ weekday: Int, skipToday: Bool) -> Date {
            var offset = (weekday - (calendar.component(.weekday, from: today) - 1) + 7) % 7
            if offset == 0 && skipToday { offset = 7 }
            return adding(.day, offset)
        }
        /// A date phrase after `lead` (a pattern): today, tomorrow, in 3 days, next week, friday, dec 4.
        /// `bare` is what may stand before "in 3 days" and "next week" (no "on"), and `sure` what makes a short
        /// day ("sat") a day wherever it stands.
        func readDate(_ lead: String, bare: String, sure: String) -> Date? {
            if text.take(lead + #"(today|tonight)(?=\s)"#) != nil { return today }
            if text.take(lead + #"(tomorrow|tmrw|tmr)(?=\s)"#) != nil { return adding(.day, 1) }
            if let m = text.take(bare + #"in\s+(\d+|an?|one|two|three|four|five|six)\s+(day|week|month)s?(?=\s)"#) {
                let n = numbers[m[1]!.lowercased()] ?? Int(m[1]!) ?? 1
                switch m[2]!.lowercased() {
                case "month": return adding(.month, n)
                case "week": return adding(.day, n * 7)
                default: return adding(.day, n)
                }
            }
            if text.take(bare + #"next\s+week(?=\s)"#) != nil { return nextWeekday(1, skipToday: true) }
            if let m = text.take(lead + #"(next\s+|this\s+)?"# + day + #"(?=\s)"#) {
                let word = m[2]!.lowercased()
                return nextWeekday(weekdays[String(word.prefix(3))] ?? 0, skipToday: m[1]?.lowercased().hasPrefix("next") == true)
            }
            if let m = text.take(sure + #"(next\s+|this\s+)?"# + shortDay + #"(?=\s)"#)
                ?? (sure == lead ? nil : text.take(#"\s(next\s+|this\s+)"# + shortDay + #"(?=\s)"#)
                    ?? text.take(#"\s()"# + shortDay + #"(?=\s+(?:morning|afternoon|evening|night)\s|"# + closing + ")")) {
                return nextWeekday(weekdays[m[2]!.lowercased()] ?? 0, skipToday: m[1]?.lowercased().hasPrefix("next") == true)
            }
            if let m = text.take(lead + month + #"\s+"# + dayNumber + #"(?=\s)"#) ?? text.take(lead + dayNumber + #"\s+"# + month + #"(?=\s)"#) {
                let (monthWord, dayNumber) = m[1]!.first!.isNumber ? (m[2]!, m[1]!) : (m[1]!, m[2]!)
                let monthIndex = (months.firstIndex(of: String(monthWord.lowercased().prefix(3))) ?? 0) + 1
                let year = calendar.component(.year, from: today)
                var found = calendar.date(from: DateComponents(year: year, month: monthIndex, day: Int(dayNumber)!))
                if let date = found, date < today { found = calendar.date(from: DateComponents(year: year + 1, month: monthIndex, day: Int(dayNumber)!)) }
                return found
            }
            return nil
        }
        // "due friday": the task's due date (its planned day still comes from the other date words, if any).
        let deadline = readDate(#"\sdue\s+(?:on\s+)?"#, bare: #"\sdue\s+(?:on\s+)?"#, sure: #"\sdue\s+(?:on\s+)?"#).map { PlannerLogic.dayKey($0, calendar: calendar) }

        var schedule: String?
        for (phrase, word, value) in [(#"every\s*day"#, "daily", "DAILY"), (#"every\s+weekday"#, "weekdays", "WEEKDAYS"),
                                      (#"every\s+weekend"#, "weekends", "WEEKENDS"), (#"every\s+week"#, "weekly", "WEEKLY")] where schedule == nil {
            if text.take(#"\s(?:"# + phrase + #"(?=\s)|"# + word + closesRepeat + ")") != nil { schedule = value }
        }
        // "every friday" keeps its day: a task on Friday that comes back each week ("every other friday", every two).
        var weekly: Int?, repeats: String?, every = 1
        if schedule == nil, let m = text.take(#"\severy\s+(other\s+|second\s+|2nd\s+)?"# + anyDay + #"(?=\s)"#), let word = m[2] ?? m[3] {
            weekly = weekdays[String(word.lowercased().prefix(3))]
            repeats = "weekly"; every = m[1] == nil ? 1 : 2
        }
        // "every month on the 1st", "on the 1st of every month": a day of the month.
        var monthly: Int?
        if schedule == nil, repeats == nil,
           let m = text.take(#"\s(?:every|each)\s+month\s+(?:on\s+)?(?:the\s+)?"# + ordinal + #"(?=\s)"#)
            ?? text.take(#"\s(?:on\s+)?the\s+"# + ordinal + #"\s+of\s+(?:every|each|the)\s+month(?=\s)"#) {
            monthly = Int(m[1]!); repeats = "monthly"
        }
        // "every 3 days", "every other week", "every month", "every year".
        if schedule == nil, repeats == nil,
           let m = text.take(#"\severy\s+(?:(other|second|2nd|\d{1,2}|two|three|four|five|six)\s+(day|week|month|year)s?|(month|year))(?=\s)"#) {
            let word = m[1]?.lowercased() ?? "1"
            repeats = ["day": "daily", "week": "weekly", "month": "monthly", "year": "yearly"][(m[2] ?? m[3])!.lowercased()]
            every = max(1, ["other", "second", "2nd"].contains(word) ? 2 : numbers[word] ?? Int(word) ?? 1)
        }

        var time: Int?, duration: Int?
        if let m = text.take(#"\s(?:from\s+|at\s+)?"# + range + #"(?=\s)"#, when: { readRange($0) != nil }), let span = readRange(m) {
            time = span.time; duration = span.duration
        } else if let m = text.take(#"\s(?:at\s+)?(1[0-2]|0?[1-9])(?::([0-5]\d))?\s*(am|pm)(?=\s)"#) {
            time = (Int(m[1]!)! % 12 + (m[3]!.lowercased() == "pm" ? 12 : 0)) * 60 + (m[2].flatMap { Int($0) } ?? 0)
        } else if let m = text.take(#"\s(?:at\s+)?([01]?\d|2[0-3]):([0-5]\d)(?=\s)"#) {
            time = Int(m[1]!)! * 60 + Int(m[2]!)!
        } else if text.take(#"\s(?:at\s+)?noon(?=\s)"#) != nil { time = 720 }

        var date: Date?
        if let weekly { date = nextWeekday(weekly, skipToday: false) }
        else if let monthly {
            // Today included; the 31st is the last day of a shorter month.
            let start = calendar.dateInterval(of: .month, for: today)!.start
            date = (0...1).compactMap { offset -> Date? in
                guard let month = calendar.date(byAdding: .month, value: offset, to: start),
                      let last = calendar.range(of: .day, in: .month, for: month)?.count else { return nil }
                return calendar.date(byAdding: .day, value: min(monthly, last) - 1, to: month)
            }.first { $0 >= today }
        } else if let days {
            let regex = try! NSRegularExpression(pattern: #"\b"# + anyDay + #"\b"#, options: [.caseInsensitive])
            date = regex.matches(in: days, range: NSRange(days.startIndex..., in: days))
                .compactMap { Range($0.range, in: days).flatMap { weekdays[String(days[$0].lowercased().prefix(3))] } }
                .map { nextWeekday($0, skipToday: false) }.min()
        }
        else if schedule == nil { date = readDate(#"\s(?:on\s+)?"#, bare: #"\s"#, sure: #"\son\s+"#) }

        // A bare hour: "@6", "at 6", or a number ending the line ("gym 6"). Read after the date words,
        // so "jan 6" stays a date. On today it means the next 6 o'clock; on other days 7–11 is morning, 12–6 afternoon.
        // A number after words like "chapter" or "page" stays in the title ("Read chapter 3"), and so does an
        // amount ("Buy milk 2"), unless it was written straight after the day ("get haircut friday 2").
        let besideDay = beforeLastNumber(written) != nil && beforeLastNumber(written) != beforeLastNumber(text.value)
        let amount = text.value.range(of: amountStart, options: .regularExpression) != nil && !besideDay
        let counted = text.value.range(of: #"(?i)(?:^|\s)(?:chapter|ch|page|pg|part|step|level|lesson|unit|module|episode|ep|season|week|day|round|set|sets|room|floor|grade|year|no|number|version|ticket|issue|act|book|volume|vol|track|x)\s+(1[0-2]|[1-9])\s*$"#, options: .regularExpression) != nil
        if time == nil, let m = text.take(#"\s(?:@|at\s+)(1[0-2]|0?[1-9])(?::([0-5]\d))?(?=\s)"#) ?? (counted || amount ? nil : text.take(#"(?<=\S)\s+(1[0-2]|[1-9])\s*$"#)) {
            let hour = Int(m[1]!)! % 12, minute = m.count > 2 ? (m[2].flatMap { Int($0) } ?? 0) : 0
            let morning = hour * 60 + minute, afternoon = morning + 720
            let onToday: Bool
            if schedule != nil { onToday = false }
            else if let date { onToday = calendar.isDate(date, inSameDayAs: today) }
            else if case .day(let key) = defaultDay { onToday = key == PlannerLogic.dayKey(today, calendar: calendar) }
            else { onToday = true }
            if onToday {
                let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
                time = morning >= minutes ? morning : afternoon >= minutes ? afternoon : morning
            } else {
                time = hour >= 7 ? morning : afternoon
            }
        }

        // "at 2pm for 2 hours": how long, once there is a time for it to start from.
        if time != nil, duration == nil, schedule == nil {
            func minutes(_ m: [String?]) -> Int {
                if m[1] != nil { return m[2] == nil ? 60 : 90 }
                if m[3] != nil { return 30 }
                return Int(((Double(m[4]!) ?? 0) * (m[5]!.lowercased().hasPrefix("h") ? 60 : 1)).rounded())
            }
            duration = text.take(lasts, when: { (5...1440).contains(minutes($0)) }).map(minutes)
        }

        var title = text.value.replacingOccurrences(of: kept, with: days ?? "").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\s(?:on|at|by)$"#, with: "", options: [.regularExpression, .caseInsensitive])
        // Nothing but date words ("tomorrow"): they are the title, rather than nothing to add.
        if title.isEmpty, !written.isEmpty, !someday, list == nil {
            let date: String? = switch defaultDay {
            case .undated: nil
            case .day(let key): key
            case .today: PlannerLogic.dayKey(today, calendar: calendar)
            }
            return QuickAddResult(kind: .task, title: written, date: date)
        }
        if let schedule { return QuickAddResult(kind: .habit, title: title, date: nil, time: time, schedule: schedule, list: list) }
        // With a #category the text stays one task there: it can't be in two categories.
        let (head, steps) = list == nil ? splitSteps(title) : (title, [])
        title = head
        if someday || conditional { return QuickAddResult(kind: .task, title: title, date: nil, time: nil, someday: true, list: list, deadline: deadline, steps: steps) }
        if date == nil {
            var fallback = defaultDay
            // Adding to a list: without date words the task stays in the list, undated.
            if fallback == .undated {
                if time == nil && repeats == nil { return QuickAddResult(kind: .task, title: title, date: nil, time: nil, list: list, deadline: deadline, steps: steps) }
                fallback = .today
            }
            if case .day(let key) = fallback {
                return QuickAddResult(kind: .task, title: title, date: key, time: time, list: list, deadline: deadline, steps: steps,
                                      repeats: repeats, every: every, duration: duration)
            }
            date = today
            // A bare time that has already passed today means tomorrow.
            let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
            if let time, time < minutes { date = adding(.day, 1) }
        }
        // "every monday 7am" on a Monday after 7 starts next week.
        if weekly != nil, let time, calendar.isDate(date!, inSameDayAs: today),
           time < calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now) { date = adding(.day, 7) }
        return QuickAddResult(kind: .task, title: title, date: PlannerLogic.dayKey(date!, calendar: calendar), time: time, list: list, deadline: deadline, steps: steps,
                              repeats: repeats, every: every, duration: duration)
    }

    /// On Habits everything is a habit: the schedule closest to how often the text says it repeats.
    static func habitSchedule(_ repeats: String?) -> String { repeats.flatMap { ["weekly": "WEEKLY", "monthly": "MONTHLY"][$0] } ?? "DAILY" }

    /// "Christmas shopping: mum, dad, sisters" → a category's name and its tasks. Needs ": " and at least two items
    /// separated by commas, so "Read: chapter 3" and links stay whole. A leading "and " is dropped.
    static func splitSteps(_ title: String) -> (title: String, steps: [String]) {
        guard let colon = title.range(of: ": ") else { return (title, []) }
        let head = title[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
        let steps = title[colon.upperBound...].split(separator: ",").map { item in
            item.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^and\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        }.filter { !$0.isEmpty }
        guard !head.isEmpty, steps.count >= 2 else { return (title, []) }
        return (head, steps)
    }

    /// Text for the preview chip, e.g. "Habit · Weekdays · 7:00 AM" or "Task · Tomorrow · 6:00 PM · List: Personal".
    static func describe(_ result: QuickAddResult, now: Date = DayStart.shifted(.now), calendar: Calendar = .current) -> String {
        guard !result.title.isEmpty else { return "" }
        func at(_ minutes: Int) -> String {
            // Time formats may use a narrow no-break space before AM/PM; the chip uses a plain space on both apps.
            calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now)!.formatted(date: .omitted, time: .shortened)
                .replacingOccurrences(of: "\u{202F}", with: " ")
        }
        let clock = result.time.map { time in at(time) + (result.duration.map { " – " + at((time + $0) % 1440) } ?? "") }
        let list = result.list.map { "List: " + $0 }
        if result.kind == .habit { return (["Habit", HabitRules.label(result.schedule ?? "DAILY")] + [clock].compactMap { $0 }).joined(separator: " · ") }
        let steps: String? = result.steps.isEmpty ? nil : "\(result.steps.count) tasks"
        let kind = steps == nil ? "Task" : "Category"
        if result.someday { return ((steps == nil ? [] : [kind]) + ["Someday"] + [steps, list].compactMap { $0 }).joined(separator: " · ") }
        guard let day = result.date else { return ([kind, "Someday"] + [steps, list].compactMap { $0 }).joined(separator: " · ") }
        let today = PlannerLogic.dayKey(now, calendar: calendar)
        let tomorrow = PlannerLogic.dayKey(calendar.date(byAdding: .day, value: 1, to: now)!, calendar: calendar)
        let label = day == today ? "Today" : day == tomorrow ? "Tomorrow"
            : (HabitRules.date(day).map { $0.formatted(Date.FormatStyle(timeZone: TimeZone(identifier: "UTC")!).weekday(.abbreviated).month(.abbreviated).day()) } ?? day)
        let due = result.deadline.map { key in
            "Due " + (key == today ? "today" : key == tomorrow ? "tomorrow"
                : (HabitRules.date(key).map { $0.formatted(Date.FormatStyle(timeZone: TimeZone(identifier: "UTC")!).weekday(.abbreviated).month(.abbreviated).day()) } ?? key))
        }
        let repeats = result.repeats.map { RepeatRules.label(rule: $0, every: result.every) }
        return ([kind, label] + [clock, repeats, due, steps, list].compactMap { $0 }).joined(separator: " · ")
    }

    /// The local start of a parsed day, plus its time when there is one.
    static func start(of day: String, time: Int?, calendar: Calendar = .current) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        guard let time else { return start }
        return calendar.date(bySettingHour: time / 60, minute: time % 60, second: 0, of: start)
    }
}
