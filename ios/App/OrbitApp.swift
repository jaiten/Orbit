import SwiftUI
import SwiftData
import WidgetKit
import UIKit
import Combine

@main struct OrbitApp: App {
    private let container: ModelContainer?
    private let startupError: String?
    init() {
        do {
            #if DEBUG
            let loaded = try Persistence.makeContainer(inMemory: ProcessInfo.processInfo.arguments.contains("--ui-testing"))
            if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
                // UI tests start with no @rules: they live in the shared defaults, not the in-memory store.
                SomedayRules.defaults.removeObject(forKey: SomedayRules.storageKey)
                SomedayRules.defaults.removeObject(forKey: SomedayRules.storageKey + "UpdatedAt")
                // Return closes quick add unless a test asks to keep adding.
                if ProcessInfo.processInfo.arguments.contains("--keep-capture-open") {
                    UserDefaults.standard.set(false, forKey: CaptureSettings.returnClosesKey)
                } else { UserDefaults.standard.removeObject(forKey: CaptureSettings.returnClosesKey) }
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-testing") && ProcessInfo.processInfo.arguments.contains("--today-load-fixture") {
                let context = loaded.mainContext
                let day = PlannerLogic.todayDate
                // A populated planner exercises Today with regular, avoiding and counter rows together.
                for i in 0..<500 {
                    let task = PlannerTask(title: "History \(i)", dueDate: day.addingTimeInterval(-86_400 * 30))
                    task.completedAt = day.addingTimeInterval(-86_400 * 30); context.insert(task)
                }
                context.insert(PlannerTask(title: "Today regression task", dueDate: day))
                for i in 0..<12 {
                    let habit = Habit(title: "Routine \(i)")
                    habit.createdAt = day.addingTimeInterval(-86_400 * 181); context.insert(habit)
                    for offset in 1...180 {
                        let key = PlannerLogic.dayKey(Calendar.current.date(byAdding: .day, value: -offset, to: day)!)
                        context.insert(HabitLog(habitID: habit.id, dayKey: key))
                    }
                }
                context.insert(Habit(title: "Avoid regression", frequencyRule: HabitRules.avoid))
                context.insert(Habit(title: "Counter regression", frequencyRule: HabitRules.counter))
                // A full day to scroll through (testTodayScrollingRedraws).
                if ProcessInfo.processInfo.arguments.contains("--today-scroll-fixture") {
                    for i in 0..<40 {
                        let timed = i % 3 == 0
                        let due = timed ? Calendar.current.date(bySettingHour: 7 + i / 3, minute: (i % 2) * 30, second: 0, of: day)! : day
                        let task = PlannerTask(title: "Scroll task \(i)", dueDate: due, hasTime: timed); task.sortOrder = i
                        context.insert(task)
                    }
                }
                try context.save()
            }
            // A lived-in planner for checking the design: a past month of check-ins, a counter, a category,
            // @tags with a rule and the month grid (testColoursMatchTheMockup).
            if ProcessInfo.processInfo.arguments.contains("--ui-testing") && ProcessInfo.processInfo.arguments.contains("--look-fixture") {
                let context = loaded.mainContext
                let day = PlannerLogic.todayDate
                let ago = { (offset: Int) in Calendar.current.date(byAdding: .day, value: -offset, to: day)! }
                let habits = [Habit(title: "Stretch", color: "clay"), Habit(title: "Vitamins", color: "lavender"),
                              Habit(title: "Journal", color: "sage"), Habit(title: "Meals", target: 3, color: "honey")]
                for (index, habit) in habits.enumerated() {
                    habit.createdAt = ago(40); context.insert(habit)
                    for offset in 1...30 where (offset * 7 + index) % 3 != 0 {
                        context.insert(HabitLog(habitID: habit.id, dayKey: PlannerLogic.dayKey(ago(offset)), count: habit.target))
                    }
                }
                let water = Habit(title: "Water", frequencyRule: HabitRules.counter); water.createdAt = ago(40); context.insert(water)
                let rule = SomedayRules.Rule(tag: "mums", trigger: .dates, start: PlannerLogic.dayKey(ago(3)), end: PlannerLogic.dayKey(ago(-3)))
                try? SomedayRules.save([rule])
                for title in ["Apply to job email", "Fix keyboard @mums", "Charge toothbrush @mums"] {
                    context.insert(PlannerTask(title: title, dueDate: day))
                }
                let christmas = TaskList(name: "Christmas shopping", color: "clay"); context.insert(christmas)
                for title in ["Wrapping paper", "Cards", "Gift for Sam"] {
                    context.insert(PlannerTask(title: title, dueDate: day, listID: christmas.id))
                }
                UserDefaults.standard.set(true, forKey: "showOverallProgress")
                try context.save()
            }
            container = loaded
            #else
            container = try Persistence.makeContainer()
            #endif
            startupError = nil
        }
        catch { container = nil; startupError = error.localizedDescription }
    }
    var body: some Scene {
        WindowGroup {
            if let container { RootView().modelContainer(container) }
            else {
                ContentUnavailableView("Your planner couldn’t open", systemImage: "externaldrive.badge.exclamationmark",
                    description: Text(startupError ?? "Please reopen Orbit."))
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            if let container { await BackgroundRefresh.run(container) }
        }
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("accentTheme") private var accentTheme = "coral"
    @AppStorage("consistencyRange") private var consistencyRange = 7
    @AppStorage("progressIncludesTasks") private var progressIncludesTasks = true
    @ObservedObject private var undo = UndoJournal.shared
    @ObservedObject private var ruleLink = RuleLink.shared
    @ObservedObject private var categoryFill = CategoryFill.shared
    /// Not observed here: sync status changes several times a pass, and observing it at the root redrew every page.
    private var sync: SyncService { SyncService.shared }
    @State private var selectedTab = OrbitTab.today
    @AppStorage("tabOrder") private var tabOrder = OrbitTab.defaultOrder
    /// Where the Undo toast has been dragged. It keeps going in that direction when swiped away, rather
    /// than snapping back as it fades.
    @State private var undoDrag: CGSize = .zero
    @State private var captureDockHeight: CGFloat = 0
    @State private var keyboardVisible = false
    @State private var errorMessage: String?
    @AppStorage("onboarded") private var onboarded = false
    @State private var showOnboarding = false
    @State private var openAccountAfterOnboarding = false
    @State private var showAccount = false
    @State private var confirmShakeUndo = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let _ = RenderCounter.hit("Root")
        shell
        .preferredColorScheme(appearance == "system" ? nil : (appearance == "dark" ? .dark : .light))
        .onOpenURL { url in
            if let code = RecoveryFlow.code(from: url) {
                showAccount = true
                Task { do { try await sync.acceptRecovery(code: code, context: context) } catch { errorMessage = error.localizedDescription } }
            }
            else if let notice = AuthConfirmation.notice(for: url) { showAccount = true; errorMessage = notice }
            else { selectedTab = .today }
        }
        .modifier(RecoverySheet())
        .fullScreenCover(isPresented: $showOnboarding, onDismiss: { if openAccountAfterOnboarding { showAccount = true } }) {
            OnboardingView { needsReminders, openAccount in
                onboarded = true; openAccountAfterOnboarding = openAccount; showOnboarding = false
                if needsReminders { Task { if await NotificationScheduler.shared.requestIfUndecided() { await refreshNotifications() } } }
            }.environment(\.orbitAccent, OrbitAccent(name: accentTheme))
        }
        .sheet(item: $ruleLink.focus) { focus in
            NavigationStack {
                CaptureRulesView(focusTag: focus.tag)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { ruleLink.focus = nil } } }
            }.environment(\.orbitAccent, OrbitAccent(name: accentTheme))
        }
        .sheet(item: $categoryFill.target) { target in
            CategoryFillSheet(target: target).environment(\.orbitAccent, OrbitAccent(name: accentTheme)).presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAccount) {
            NavigationStack { AccountView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAccount = false } } } }
        }
        .task {
            decideOnboarding()
            // Debug builds: say where Orbit was when it last closed unexpectedly (see Breadcrumbs).
            if let step = Breadcrumbs.takeUnfinished() { errorMessage = "Debug: Orbit last closed during “\(step)”." }
        }
        .task { do { try Migrations.run(context) } catch { errorMessage = error.localizedDescription }; applyNativeAccent(); DayTheme.sharedDefaults?.set(progressIncludesTasks, forKey: "progressIncludesTasks"); DayTheme.sharedDefaults?.set(consistencyRange, forKey: "consistencyRange"); DayTheme.sharedDefaults?.set(accentTheme, forKey: "accentTheme"); UsageSignals.recordVisit(); await refreshNotifications() }
        .onChange(of: progressIncludesTasks) { _, value in DayTheme.sharedDefaults?.set(value, forKey: "progressIncludesTasks"); WidgetCenter.shared.reloadAllTimelines() }
        .onChange(of: consistencyRange) { _, range in DayTheme.sharedDefaults?.set(range, forKey: "consistencyRange"); WidgetCenter.shared.reloadAllTimelines() }
        .onChange(of: accentTheme) { _, theme in applyNativeAccent(); DayTheme.sharedDefaults?.set(theme, forKey: "accentTheme"); WidgetCenter.shared.reloadAllTimelines() }
        .task {
            while !Task.isCancelled {
                if phase == .active { await SyncService.shared.run(context) }
                try? await Task.sleep(for: .seconds(SyncService.shared.pollInterval))
            }
        }
        // Travel or midnight: all-day dates stay on their day, habit reminders follow local time,
        // and timed reminders keep their instant.
        .onReceive(TimeChanges.publisher) { _ in
            do { try Migrations.run(context) } catch { errorMessage = error.localizedDescription }
            Task { await refreshNotifications() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("OrbitLocalChange"))) { _ in
            Task { await SyncService.shared.runAfterLocalChange(context) }
        }
        .onChange(of: phase) { _, value in
            if value == .active { UsageSignals.recordVisit(); SyncService.shared.resumeRealtime(); Task { await refreshNotifications(); await SyncService.shared.run(context) } }
            else {
                // A tick still waiting out its pause is saved before Orbit leaves the screen.
                CompletionHold.shared.flush(animated: false)
                SyncService.shared.suspendRealtime()
                // Locked notes lock again whenever Orbit leaves the screen.
                if value == .background { BackgroundRefresh.schedule(); NoteLock.shared.lock() }
            }
        }
        .alert("Orbit", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }
    private var plannerTabs: some View {
        TabView(selection: $selectedTab) {
            ForEach(OrbitTab.ordered(tabOrder)) { tab in
                tabPage(tab)
                    .statusBarScrim()
                    .overlay(alignment: .bottomLeading) { RenderCountsBadge().padding(.bottom, 130).padding(.leading, 8) }
                    .tabItem { Label(tab.title, systemImage: tab.symbol).environment(\.symbolVariants, .none) }
                    .tag(tab)
            }
        }
    }

    private var shell: some View {
        plannerTabs
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        .onPreferenceChange(CaptureDockHeight.self) { captureDockHeight = $0 }
        // The toast stays quiet for routine edits; shake can undo the latest local mutation.
        .overlay(alignment: .bottom) { undoToast }
        // While rows are selected, their actions float above the capture bar.
        .overlay(alignment: .bottom) {
            SelectionBar()
                .padding(.bottom, ([OrbitTab.today, .habits, .tasks, .notes].contains(selectedTab) ? captureDockHeight : 0) + (keyboardVisible ? 8 : 58))
                .animation(reduceMotion ? nil : .orbit, value: RowSelection.shared.active)
        }
        .onChange(of: selectedTab) { _, _ in RowSelection.shared.clear() }
        .overlay(alignment: .top) { CelebrationToast().padding(.top, 8) }
        .overlay { ConfettiOverlay() }
        .onReceive(NotificationCenter.default.publisher(for: .orbitShake)) { _ in
            if undo.shakeChange != nil && UIAccessibility.isShakeToUndoEnabled { confirmShakeUndo = true }
        }
        .alert("Undo \(undo.shakeChange?.kind.verb ?? "change")?", isPresented: $confirmShakeUndo) {
            Button("Cancel", role: .cancel) {}
            Button("Undo") {
                do { try undo.undo(in: context, latest: true); Task { try? await refreshReminders(context) } }
                catch { errorMessage = error.localizedDescription }
            }
        }
        .tint(DayTheme.accentText(accentTheme))
        // The one source for the accent: every view reads it from the environment and updates at once.
        .environment(\.orbitAccent, OrbitAccent(name: accentTheme))
    }

    private var undoToast: some View {
            ZStack {
                if let change = undo.change {
                    HStack(spacing: 14) {
                        Text(change.kind.rawValue).font(.subheadline)
                        Button("Undo", action: performUndo).font(.subheadline.weight(.semibold))
                            .foregroundStyle(OrbitAccent(name: accentTheme).text)
                        Button { undo.dismiss() } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                            .accessibilityLabel("Dismiss Undo")
                    }
                    .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 12)
                    .background(Color.orbitSurface, in: Capsule()).overlay(Capsule().strokeBorder(Color.orbitLine))
                    .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
                    .offset(x: undoDrag.width, y: max(0, undoDrag.height))
                    .opacity(max(0, 1 - Double(max(abs(undoDrag.width) / 220, max(0, undoDrag.height) / 120))))
                    .gesture(DragGesture(minimumDistance: 12)
                        .onChanged { value in undoDrag = value.translation }
                        .onEnded { value in
                            let sideways = abs(value.predictedEndTranslation.width) > 120 || abs(value.translation.width) > 60
                            let down = value.predictedEndTranslation.height > 80 || value.translation.height > 36
                            guard sideways || down else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { undoDrag = .zero }
                                return
                            }
                            // Carry on in the direction of the swipe, then remove it.
                            let width = sideways ? (value.translation.width < 0 ? -1 : 1) * 420 : value.translation.width
                            withAnimation(.easeOut(duration: 0.22)) { undoDrag = CGSize(width: width, height: down ? 140 : value.translation.height) } completion: {
                                var quiet = Transaction(); quiet.disablesAnimations = true
                                withTransaction(quiet) { undo.dismiss(); undoDrag = .zero }
                            }
                        })
                    .padding(.bottom, ([OrbitTab.today, .habits, .tasks, .notes].contains(selectedTab) ? captureDockHeight : 0) + (keyboardVisible ? 8 : 58))
                    // Arrives from below; leaves by fading and settling down slightly, never by jumping.
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)).combined(with: .offset(y: 12))))
                    .task(id: change.created) { try? await Task.sleep(for: .seconds(8)); if undo.change?.created == change.created { undo.dismiss() } }
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.86), value: undo.change?.created)
    }

    @ViewBuilder private func tabPage(_ tab: OrbitTab) -> some View {
        switch tab {
        case .today: TodayView()
        case .tasks: TasksView()
        case .notes: NotesView()
        case .habits: HabitsView()
        case .calendar: CalendarView()
        }
    }
    /// First launch only. People who already have plans skip it; UI tests skip it unless they pass --onboarding.
    private func decideOnboarding() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing") { showOnboarding = arguments.contains("--onboarding"); return }
        guard !onboarded else { return }
        let tasks = (try? context.fetchCount(FetchDescriptor<PlannerTask>())) ?? 0
        let habits = (try? context.fetchCount(FetchDescriptor<Habit>())) ?? 0
        if tasks + habits > 0 { onboarded = true } else { showOnboarding = true }
    }
    private func performUndo() {
        do { try undo.undo(in: context); Task { try? await refreshReminders(context) } } catch { errorMessage = error.localizedDescription }
    }
    private func applyNativeAccent() {
        let color = UIColor(DayTheme.accentColor(accentTheme))
        UIView.appearance().tintColor = color
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.tintColor = color
                window.backgroundColor = UIColor { traits in UIColor(DayTheme.canvas(traits.userInterfaceStyle == .dark ? .dark : .light)) }
            }
        }
    }
    private func refreshNotifications() async {
        do { try await NotificationScheduler.shared.replace(with: NotificationScheduler.reminders(context: context)) }
        catch { errorMessage = error.localizedDescription }
    }
}

/// All edits share persistence error reporting and reminder refresh.
struct MutationErrorModifier: ViewModifier {
    @Binding var error: String?
    func body(content: Content) -> some View {
        content.alert("Couldn’t finish that change", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
}

extension Notification.Name {
    /// The device was shaken (see UIWindow.motionEnded below); RootView offers Undo.
    static let orbitShake = Notification.Name("OrbitShake")
}

extension UIWindow {
    /// Shake to undo, as in other iOS apps. Only posts a notification; RootView decides what to offer.
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake { NotificationCenter.default.post(name: .orbitShake, object: nil) }
        super.motionEnded(motion, with: event)
    }
}

@MainActor func refreshReminders(_ context: ModelContext) async throws {
    try await NotificationScheduler.shared.replace(with: NotificationScheduler.reminders(context: context))
}

/// The password-change sheet after a recovery link. It watches sync on its own, so the rest of the app
/// doesn't redraw whenever sync status changes.
private struct RecoverySheet: ViewModifier {
    @ObservedObject private var sync = SyncService.shared
    func body(content: Content) -> some View {
        content.sheet(isPresented: $sync.recoveryReady) { NavigationStack { PasswordChangeView() } }
    }
}
