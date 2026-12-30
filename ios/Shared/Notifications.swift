import Foundation
import UserNotifications
import SwiftData

actor NotificationScheduler {
    static let shared = NotificationScheduler()
    private let center = UNUserNotificationCenter.current()

    func requestPermission() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Asks the first time something with a reminder is added, never up front. Later answers live in Settings.
    func requestIfUndecided() async -> Bool {
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return false }
        return (try? await requestPermission()) ?? false
    }

    struct Reminder: Sendable {
        let id: String
        let title: String
        let body: String
        let date: Date
        /// Habit reminders follow local time; task reminders are fixed instants.
        var floating = false
    }

    /// iOS limits pending requests; keep the nearest 60 and refill on every foreground/edit.
    /// Storage has no reminder cap. Only Orbit-owned pending notifications are replaced.
    func replace(with reminders: [Reminder]) async throws {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.identifier.hasPrefix("orbit.") }.map(\.identifier))
        for reminder in reminders.filter({ $0.date > .now }).sorted(by: { $0.date < $1.date }).prefix(60) {
            let content = UNMutableNotificationContent()
            content.title = reminder.title; content.body = reminder.body; content.sound = .default
            var components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.date)
            if !reminder.floating { components.timeZone = Calendar.current.timeZone }
            try await center.add(UNNotificationRequest(identifier: reminder.id, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }
    }

    @MainActor static func reminders(context: ModelContext, now: Date = .now) throws -> [Reminder] {
        let tasks = try context.fetch(FetchDescriptor<PlannerTask>())
        let habits = try context.fetch(FetchDescriptor<Habit>())
        let logs = try context.fetch(FetchDescriptor<HabitLog>())
        var result = tasks.filter { $0.completedAt == nil && $0.listID != TodayRules.somedayID }.flatMap { task in
            task.reminders.enumerated().map { index, date in
                Reminder(id: "orbit.task.\(task.id).\(index)", title: task.title, body: "Reminder", date: date)
            }
        }
        // A task at a time reminds then (or a little before: Settings → Reminders), unless it has reminders of its
        // own. Worked out here rather than stored, so moving the task moves it. The desktop app does the same.
        let before = CaptureRules.taskReminder
        for task in tasks where before >= 0 && task.completedAt == nil && !task.note && task.listID != TodayRules.somedayID && task.hasTime && task.reminders.isEmpty {
            guard let due = task.dueDate else { continue }
            result.append(Reminder(id: "orbit.time.\(task.id)", title: task.title, body: before == 0 ? "Now" : "In \(before) minutes",
                                   date: due.addingTimeInterval(TimeInterval(-before * 60))))
        }
        // "Remind me the day before" a due date: 9 AM local time the day before.
        for task in tasks where task.completedAt == nil && !task.note && task.remindDue == true {
            guard let due = task.deadline, let start = QuickAdd.start(of: due, time: 9 * 60),
                  let date = Calendar.current.date(byAdding: .day, value: -1, to: start) else { continue }
            result.append(Reminder(id: "orbit.due.\(task.id).\(due)", title: task.title, body: "Due tomorrow", date: date, floating: true))
        }
        // Every habit's check-ins read once: scanning all the logs for each habit and day froze the app after a tick.
        let counts = PlannerLogic.countsByHabit(logs)
        for habit in habits where habit.reminderMinutes != nil || habit.nudgeMinutes != nil {
            for offset in 0..<7 {
                let day = Calendar.current.date(byAdding: .day, value: offset, to: now)!
                if !PlannerLogic.isDue(habit, counts: counts[habit.id] ?? [:], at: day) || PlannerLogic.checkedToday(habit, counts: counts[habit.id] ?? [:], at: day) { continue }
                for (kind, minutes) in [("reminder", habit.reminderMinutes), ("nudge", habit.nudgeMinutes)] {
                    guard let minutes, let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) else { continue }
                    result.append(Reminder(id: "orbit.habit.\(habit.id).\(offset).\(kind)", title: habit.title,
                        body: kind == "nudge" ? "Not checked yet today." : "Habit reminder", date: date, floating: true))
                }
            }
        }
        // The evening check-in (Settings → Reminders): only on days something is still left, saying what.
        let evening = UserDefaults.standard.object(forKey: "eveningCheckIn") as? Int ?? -1
        if evening >= 0 {
            let todayKey = PlannerLogic.today
            for offset in 0..<7 {
                let day = Calendar.current.date(byAdding: .day, value: offset, to: PlannerLogic.todayDate)!
                let key = PlannerLogic.dayKey(day)
                let habitsLeft = habits.filter { PlannerLogic.plannerDay($0.createdAt) <= key && PlannerLogic.isDue($0, counts: counts[$0.id] ?? [:], at: day) && !PlannerLogic.checkedToday($0, counts: counts[$0.id] ?? [:], at: day) }.count
                let tasksLeft = tasks.filter { !$0.note && $0.completedAt == nil && TodayRules.onDay(TodayRules.item($0), day: key, today: todayKey) }.count
                guard let body = Rewards.eveningText(habitsLeft: habitsLeft, tasksLeft: tasksLeft),
                      let date = Calendar.current.date(bySettingHour: evening / 60, minute: evening % 60, second: 0, of: day) else { continue }
                result.append(Reminder(id: "orbit.evening.\(key)", title: "Evening check-in", body: body, date: date, floating: true))
            }
        }
        return result
    }
}
