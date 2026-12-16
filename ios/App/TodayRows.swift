import SwiftUI
import SwiftData

struct TodayItem: Identifiable {
    var task: PlannerTask? = nil
    var habit: Habit? = nil
    /// A small caption above the row ("This week"), where Today's habits move from daily to weekly or monthly.
    var caption: String? = nil
    var id: String { task.map { "task-" + $0.id.uuidString } ?? "habit-" + habit!.id.uuidString }
}

/// Rows inside a grouped list (one card with hairline dividers) draw no card of their own.
private struct GroupedRowsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var groupedRows: Bool {
        get { self[GroupedRowsKey.self] }
        set { self[GroupedRowsKey.self] = newValue }
    }
}

/// Rows laid straight on the page (the Tasks list): the page colour behind them, hairlines between, no card.
private struct FlatRowsKey: EnvironmentKey { static let defaultValue = false }
/// Rows that say "Today" before a time for a task on today (the Tasks list, where days are mixed).
private struct ListDatesKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var flatRows: Bool {
        get { self[FlatRowsKey.self] }
        set { self[FlatRowsKey.self] = newValue }
    }
    var listDates: Bool {
        get { self[ListDatesKey.self] }
        set { self[ListDatesKey.self] = newValue }
    }
}

/// Rows drawn as board tiles (the Habits page): tick on top, title and detail under it, the last seven days at
/// the foot, the whole tile tinted in the item's colour.
private struct BoardTileKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var boardTile: Bool {
        get { self[BoardTileKey.self] }
        set { self[BoardTileKey.self] = newValue }
    }
}

/// Seven small bars for the last seven days, taller and stronger on fuller days (oldest first).
struct WeekBars: View {
    let levels: [Double]
    let color: Color
    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(color.opacity(0.22 + 0.78 * level))
                    .frame(height: 3 + 17 * level)
                    .frame(maxWidth: .infinity)
            }
        }.frame(height: 20).accessibilityHidden(true)
    }
}

/// Tasks and habits in one card with hairline dividers inset past the tick, as in iOS Settings.
struct GroupedRows<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .environment(\.groupedRows, true)
            .orbitSurface(radius: CGFloat(DesignTokens.radiusRow))
            .clipShape(RoundedRectangle(cornerRadius: CGFloat(DesignTokens.radiusRow), style: .continuous))
    }
}

/// The soft shadow under a row that stands alone, and its outline with Increase Contrast. A grouped
/// row leaves both to its list.
struct RowChrome: ViewModifier {
    let enabled: Bool
    let shape: RoundedRectangle
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            // Shadow from the shape's path (cheap while scrolling), not from the row's content.
            content.background { shape.fill(Color.orbitSurface).shadow(color: .black.opacity(0.03), radius: 2, y: 1) }
                .overlay { if contrast == .increased { shape.strokeBorder(Color.orbitLine, lineWidth: 1) } }
        } else { content }
    }
}

/// A choice under a row (such as starting a timer). With `options` it is a menu.
struct TileMove { let title: String; let action: () -> Void; var options: [TileMove] = [] }
/// A short coloured label beside a row's title, such as a task's due date ("Due Fri").
struct TileBadge { let text: String; let tint: Color }
/// A one-tap button at the end of a row: a habit's minus (take one check-in off) or an avoid habit's slip.
struct TileAccessory { let systemImage: String; let label: String; let action: () -> Void }
/// One step of a task, drawn under it with a tick of its own.
struct TileStep: Identifiable { let id: UUID; let title: String; let done: Bool; let toggle: () -> Void }

/// Tasks and habits share the same controls: the check logs progress; the title opens details.
/// Swipe left for Delete (all the way deletes), right for Edit; touch and hold for everything else.
struct CheckTile: View {
    let title: String
    let subtitle: String
    let done: Bool
    let color: Color
    let completionLabel: String
    var toggle: () -> Void
    var edit: () -> Void
    var remove: () -> Void
    var moves: [TileMove] = []
    /// The detail is a habit count that has met its target (shown in the accent text colour).
    var met = false
    var icon: String? = nil
    /// A habit's own colour on its icon; tasks leave it neutral.
    var iconTint: Color? = nil
    var progress = 0 // 0: ordinary, 1: ready, 2: in progress
    var progressOptions: [TileMove] = []
    var allowsToggle = true
    var badge: TileBadge? = nil
    var accessory: TileAccessory? = nil
    /// Whether the title is struck through; nil follows `done`. A weekly habit ticked today but short of
    /// its goal for the week shows its tick without being struck through.
    var struck: Bool? = nil
    /// On Today a tap on the title checks the item off too; editing is a swipe right or in the touch-and-hold menu.
    var tapChecks = false
    /// A habit with several check-ins to reach (3 a day, 3 a week): how far along it is, 0–1. The circle
    /// fills as a ring until the goal is met, then shows the usual tick. nil for everything else.
    var fill: Double? = nil
    /// @tags in the title that have a Someday rule: drawn as accent links that open the rule.
    var ruleTags: [String] = []
    var openRule: (String) -> Void = { _ in }
    /// An open task's steps ("Christmas shopping": Mum, Dad, …), each ticked off on its own.
    var steps: [TileStep] = []
    /// On a board tile: the last seven days, 0–1 each, drawn as bars at the foot.
    var weekLevels: [Double] = []
    /// On a board tile: the habit's streak ("5 days in a row"), shown as a flame chip from 2 up.
    var streak: (count: Int, unit: String)? = nil
    /// While rows are selected (RowSelection): whether this one is, and how a tap picks or drops it. Nil
    /// means nothing is selected, and taps do what they always do.
    var selected: Bool? = nil
    var select: () -> Void = {}
    @Environment(\.boardTile) private var boardTile
    @Environment(\.orbitAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.groupedRows) private var grouped
    @Environment(\.flatRows) private var flat
    @Environment(\.colorScheme) private var scheme
    @AppStorage("compactRows") private var compactRows = false
    @Environment(\.dynamicTypeSize) private var typeSize
    private var rowHeight: CGFloat { compactRows && !typeSize.isAccessibilitySize ? 44 : (grouped ? 50 : 56) }
    /// A finger is down on the title; the whole row shows it, as rows do in iOS lists.
    @State private var pressed = false
    /// A long title cut off at two lines opens in place (no editor) on its first tap; VoiceOver reads it whole.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var expanded = false
    @State private var fullTitleHeight: CGFloat = 0
    @State private var shownTitleHeight: CGFloat = 0
    private var titleCut: Bool { fullTitleHeight > shownTitleHeight + 1 }
    private var foldsTitle: Bool { !boardTile && !typeSize.isAccessibilitySize }
    private var radius: CGFloat { boardTile ? 18 : grouped ? 0 : DayTheme.rowRadius }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    /// Rows stay neutral; only a task in progress carries a tint of its colour. Board tiles are tinted throughout.
    private var tint: Double { boardTile ? 0.10 : progress == 2 ? 0.16 : 0 }

    var body: some View {
        let _ = RenderCounter.hit("CheckTile")
        SwipeRow(radius: radius, edit: edit, remove: remove) { swipe in
            Group { if boardTile { tile(swipe) } else { row(swipe) } }
                .background { RowHighlight(pressed: pressed) }
                .background(color.opacity(tint))
                // Opaque even inside a grouped card, so a row slides and lifts as one solid piece.
                .background(flat ? DayTheme.canvas(scheme) : Color.orbitSurface)
        }
        .overlay(shape.strokeBorder(color.opacity(progress == 2 && !grouped ? 0.4 : 0), lineWidth: 1))
        .modifier(RowChrome(enabled: !grouped, shape: shape))
        // Selecting: a tap anywhere on the row picks or drops it, and a ring or tick at the leading edge says which.
        .overlay {
            if let selected {
                Button(action: select) {
                    ZStack(alignment: boardTile ? .topLeading : .leading) {
                        color.opacity(selected ? 0.10 : 0)
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(selected ? AnyShapeStyle(accent.fill) : AnyShapeStyle(.tertiary))
                            .background(Circle().fill(Color.orbitSurface).padding(2))
                            .padding(boardTile ? 12 : 0).padding(.leading, boardTile ? 0 : 12)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(title).accessibilityValue(selected ? "Selected" : "Not selected")
                    .accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("row-select")
            }
        }
        // Touch and hold lifts the row as a card of its own, with the text exactly where it was.
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: boardTile ? 18 : DayTheme.rowRadius, style: .continuous))
        .animation(reduceMotion ? nil : .orbit, value: progress)
    }

    private func row(_ swipe: SwipeRowState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button { if !swipe.takesTap() { toggle() } } label: {
                    tickMark.frame(width: CGFloat(DesignTokens.rowTickLarge), height: CGFloat(DesignTokens.rowTickLarge))
                        .frame(width: 46, height: rowHeight).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!allowsToggle).accessibilityLabel(completionLabel)
                    .accessibilityValue(progress == 2 ? "In progress" : "")
                Button { titleTap(swipe) } label: {
                    HStack(spacing: 8) {
                        if let icon { Image(systemName: icon).font(.system(size: 17)).foregroundStyle(iconTint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary)).frame(width: 20).accessibilityHidden(true) }
                        line
                    }.padding(.leading, -2)
                }
                    .buttonStyle(RowPress(pressed: $pressed)).accessibilityLabel(tapChecks ? title : "Edit " + title)
                    .accessibilityHint(tapChecks ? "Checks it off. Swipe right or touch and hold to edit." : "")
                    .accessibilityValue(subtitle).accessibilityIdentifier("checklist-title")
                    .modifier(RuleTagActions(tags: ruleTags, open: openRule))
                    // A long title folds to two lines; tapping it shows the rest. The chevron's whole column (the
                    // row's full height at its right edge) folds it again, well away from the check circle.
                    .overlay(alignment: .trailing) {
                        if foldsTitle && (expanded || titleCut) {
                            Button {
                                withAnimation(reduceMotion ? nil : .orbitFold) { expanded.toggle() }
                            } label: {
                                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                                    .rotationEffect(.degrees(expanded ? 180 : 0)).foregroundStyle(.tertiary)
                                    .frame(width: 44, alignment: .bottomTrailing).padding(.trailing, 4).padding(.bottom, 12)
                                    .frame(maxHeight: .infinity, alignment: .bottom).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel((expanded ? "Show less of " : "Show all of ") + title)
                                .accessibilityIdentifier("title-more")
                        }
                    }
                if !progressOptions.isEmpty {
                    Menu {
                        ForEach(progressOptions, id: \.title) { option in Button(option.title, action: option.action) }
                    } label: {
                        Image(systemName: progress == 0 ? "sparkles" : "ellipsis")
                            .font(.system(size: 16, weight: .medium)).frame(width: 44, height: rowHeight)
                    }.foregroundStyle(accent.text).accessibilityLabel("Progress options for " + title)
                }
                if let accessory {
                    // The button sits before the count ("− 1 of 3"), so counts line up down the list.
                    Button { if !swipe.takesTap() { accessory.action() } } label: {
                        Image(systemName: accessory.systemImage).font(.system(size: 14, weight: .semibold))
                            .frame(width: 36, height: rowHeight).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(accessory.label)
                    if splitsDetail {
                        Button { titleTap(swipe) } label: {
                            detailText.padding(.leading, 2).padding(.trailing, 14)
                                .frame(minHeight: rowHeight).contentShape(Rectangle())
                        }.buttonStyle(RowPress(pressed: $pressed)).accessibilityHidden(true)
                    }
                }
            }
            if !moves.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { moveButtons }
                    VStack(alignment: .leading, spacing: 4) { moveButtons }
                }.padding(.leading, 46).padding(.bottom, 6)
            }
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(steps) { step in
                        Button { if !swipe.takesTap() { step.toggle() } } label: {
                            HStack(spacing: 10) {
                                OrbitTick(done: step.done, color: color, size: 20)
                                Text(step.title).font(.subheadline)
                                    .foregroundStyle(step.done ? .secondary : .primary)
                                    .strikethrough(step.done, color: .secondary)
                                    .multilineTextAlignment(.leading)
                                    .animation(reduceMotion ? nil : .orbit, value: step.done)
                                Spacer(minLength: 0)
                            }.frame(minHeight: 36).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel((step.done ? "Reopen step " : "Complete step ") + step.title)
                            .accessibilityAddTraits(step.done ? .isSelected : [])
                            .accessibilityIdentifier("task-step")
                    }
                }.padding(.leading, 46 + 3).padding(.trailing, 14).padding(.bottom, 6)
            }
        }
    }

    /// The tick, a filling ring for a multi-check goal, or a task's start/finish circle.
    private var tickMark: some View {
        ZStack {
            if progress == 0, let fill, fill > 0, fill < 1 {
                // Part way to a multi-check goal: a ring that fills with each check-in.
                Circle().fill(color.opacity(0.10))
                Circle().strokeBorder(color.opacity(0.28), lineWidth: 2)
                Circle().trim(from: 0, to: fill)
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(1)
            } else if progress == 0 { OrbitTick(done: done || (fill ?? 0) >= 1, color: color) }
            else {
                Circle().fill(color.opacity(progress == 2 ? 0.16 : 0.06))
                Circle().strokeBorder(color.opacity(0.22), lineWidth: 2)
                Circle().trim(from: 0, to: progress == 2 ? 0.65 : 0)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                Image(systemName: progress == 2 ? "checkmark" : "play.fill")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(color)
            }
        }
    }

    /// A board tile: a larger tick on top (with any accessory beside it), the title and detail, then the week.
    private func tile(_ swipe: SwipeRowState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Button { if !swipe.takesTap() { toggle() } } label: {
                    tickMark.frame(width: 40, height: 40).frame(minWidth: 44, minHeight: 44, alignment: .topLeading).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!allowsToggle).accessibilityLabel(completionLabel)
                Spacer(minLength: 0)
                if let streak, streak.count >= 2 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill").font(.system(size: 11, weight: .semibold))
                        Text("\(streak.count)").font(.caption.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                    }.foregroundStyle(color).padding(.horizontal, 8).padding(.vertical, 4)
                        .background(color.opacity(0.16), in: Capsule())
                        .padding(.top, 8)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(streak.count) \(streak.unit)s in a row")
                        .accessibilityIdentifier("habit-streak")
                }
                if let accessory {
                    Button { if !swipe.takesTap() { accessory.action() } } label: {
                        Image(systemName: accessory.systemImage).font(.system(size: 14, weight: .semibold))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(accessory.label)
                }
            }
            Button { titleTap(swipe) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    titleContent.font(.body.weight(.semibold)).foregroundStyle(struck ?? done ? .secondary : .primary)
                        .strikethrough(struck ?? done, color: .secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                    detailText
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
                .buttonStyle(RowPress(pressed: $pressed)).accessibilityLabel(tapChecks ? title : "Edit " + title)
                .accessibilityValue(subtitle).accessibilityIdentifier("checklist-title")
            if !weekLevels.isEmpty { WeekBars(levels: weekLevels, color: color) }
        }.padding(14).frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
    }

    /// With a row button, the count moves out of the title so the button can sit just before it.
    private var splitsDetail: Bool { accessory != nil && !typeSize.isAccessibilitySize }
    private func titleTap(_ swipe: SwipeRowState) {
        if swipe.takesTap() { return }
        // A cut-off title opens up first, so reaching for the rest of it never checks it off or opens the editor.
        if foldsTitle && titleCut && !expanded && !voiceOver {
            withAnimation(reduceMotion ? nil : .orbitFold) { expanded = true }
            return
        }
        if tapChecks { if allowsToggle { toggle() } } else { edit() }
    }

    private var moveButtons: some View {
        ForEach(moves, id: \.title) { move in
            Group {
                if move.options.isEmpty {
                    Button(move.title) { move.action() }
                } else {
                    Menu {
                        ForEach(Array(move.options.enumerated()), id: \.offset) { _, option in Button(option.title, action: option.action) }
                    } label: {
                        HStack(spacing: 4) { Text(move.title); Image(systemName: "chevron.down").font(.caption2.weight(.semibold)) }
                    }.accessibilityLabel("\(move.title): \(title)")
                }
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(accent.text)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(accent.fill.opacity(DesignTokens.tintAccentFill), in: Capsule())
            .frame(minHeight: 44)
            .buttonStyle(OrbitPress())
        }
    }

    /// Rows look the same everywhere: the title (up to two lines) and its detail, with an open task's steps
    /// below. Notes and other details appear only when the task is opened.
    private var line: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 7) { titleText; badgeText; detailText }
            } else {
                HStack(spacing: 12) { titleText; Spacer(minLength: 8); badgeText; if !splitsDetail { detailText } }
            }
        }.padding(.trailing, splitsDetail ? 0 : 14).padding(.vertical, typeSize.isAccessibilitySize ? 10 : 4)
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading).contentShape(Rectangle())
    }
    /// The title, with each ruled @tag as an accent pill-like link to its rule (tapping it opens the rule,
    /// not the row). Without one it is plain text, as before.
    private var titleContent: Text {
        guard !ruleTags.isEmpty else { return Text(title) }
        var text = AttributedString()
        for part in SomedayRules.titleParts(title, ruled: Set(ruleTags)) {
            var piece = AttributedString(part.text)
            if let tag = part.tag {
                piece.link = RuleLink.url(tag)
                piece.foregroundColor = struck ?? done ? .secondary : accent.text
                piece.backgroundColor = accent.fill.opacity(struck ?? done ? 0.06 : 0.14)
                piece.font = .body.weight(.semibold)
            }
            text += piece
        }
        return Text(text)
    }
    private var titleText: some View {
        titleContent.font(.body).foregroundStyle(struck ?? done ? .secondary : .primary)
            .strikethrough(struck ?? done, color: .secondary)
            .lineLimit(typeSize.isAccessibilitySize || expanded ? nil : 2).fixedSize(horizontal: false, vertical: true)
            // The whole title measured at the same width, hidden: taller than what shows means it is cut off.
            .background(alignment: .topLeading) {
                titleContent.font(.body).fixedSize(horizontal: false, vertical: true).hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullTitleHeight = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownTitleHeight = $0 }
            .animation(reduceMotion ? nil : .orbit, value: struck ?? done)
            .tint(accent.text)
            .environment(\.openURL, OpenURLAction { url in
                guard let tag = RuleLink.tag(from: url) else { return .systemAction }
                openRule(tag)
                return .handled
            })
    }
    @ViewBuilder private var badgeText: some View {
        if let badge {
            Text(badge.text).font(.caption.weight(.medium)).foregroundStyle(badge.tint).lineLimit(1)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(badge.tint.opacity(0.12), in: Capsule())
                .fixedSize()
        }
    }
    @ViewBuilder private var detailText: some View {
        if !subtitle.isEmpty {
            Text(subtitle).font(.footnote).monospacedDigit().foregroundStyle(met ? accent.text : .secondary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        }
    }
}

/// VoiceOver: one action per ruled @tag in a row ("Rule @office, opens rule settings").
struct RuleTagActions: ViewModifier {
    let tags: [String]
    let open: (String) -> Void
    func body(content: Content) -> some View {
        tags.reduce(AnyView(content)) { view, tag in
            AnyView(view.accessibilityAction(named: "Rule @\(tag), opens rule settings") { open(tag) })
        }
    }
}

struct TaskRow: View {
    @AppStorage(SomedayRules.storageKey, store: SomedayRules.defaults) private var visibilityData = Data()
    /// The title's tags that have a rule; read only for titles with an "@", so most rows decode nothing.
    private var ruleTags: [String] {
        guard task.title.contains("@") else { return [] }
        return SomedayRules.ruledTags(in: task.title, rules: SomedayRules.decode(visibilityData))
    }
    @Environment(\.orbitAccent) private var accent
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.listDates) private var listDates
    let task: PlannerTask
    var completionDate: Date = .now
    var tapChecks = false
    var edit: () -> Void
    @State private var error: String?
    @State private var feedback = 0
    @State private var startedFeedback = 0
    /// Set when this row was just started, to suggest a timer once.
    @State private var suggestTimer = false
    /// The tick as it shows while a tap waits to be saved (CompletionHold); nil follows the task.
    @State private var pending: Bool?
    @ObservedObject private var focus = FocusSession.shared
    private var timing: Bool { focus.taskID == task.id }
    private var done: Bool { pending ?? (task.completedAt != nil) }
    private var holdKey: String { "task-" + task.id.uuidString }
    private var moves: [TileMove] {
        if progress == 2 && suggestTimer && !timing {
            return [TileMove(title: "Start a timer", action: {}, options: FocusSession.options(for: task).map { minutes in
                        TileMove(title: FocusSession.label(minutes)) { startTimer(minutes) }
                    }),
                    TileMove(title: "Not now") { suggestTimer = false }]
        }
        return []
    }
    /// 1: ready to start, 2: in progress. A tick that is waiting to be saved shows as an ordinary tick.
    private var progress: Int {
        guard pending == nil else { return 0 }
        return PlannerLogic.plannerDay(completionDate) == PlannerLogic.today && task.completedAt == nil && task.progressTracking == true ? (task.startedAt == nil ? 1 : 2) : 0
    }
    private var progressOptions: [TileMove] {
        guard task.completedAt == nil, pending == nil else { return [] }
        if task.progressTracking == true {
            var options: [TileMove] = []
            if task.startedAt != nil && !timing {
                options += FocusSession.options(for: task).map { minutes in TileMove(title: "Start \(FocusSession.label(minutes)) timer") { startTimer(minutes) } }
            }
            if timing { options.append(TileMove(title: "Stop timer") { Task { await focus.stop() } }) }
            if task.startedAt != nil { options.append(TileMove(title: "Reset progress") { change { try Mutations.setProgress(task, enabled: true, in: context) } }) }
            options.append(TileMove(title: "Turn off start & finish") { change { try Mutations.setProgress(task, enabled: false, in: context) } })
            return options
        }
        guard task.progressTracking == nil,
              TaskProgress.suggests(task.title) || TaskProgress.learned(for: task.title, excluding: task.id, in: context) == .suggest else { return [] }
        return [TileMove(title: "Track start & finish") { change { try Mutations.setProgress(task, enabled: true, in: context) } },
                TileMove(title: "No thanks") { change { try Mutations.setProgress(task, enabled: false, in: context) } }]
    }
    private var completionLabel: String { (done ? "Reopen " : progress == 1 ? "Start " : progress == 2 ? "Finish " : "Complete ") + task.title }
    private var subtitle: String {
        // Progress shows in the ring and row tint, so the title keeps the room (no "In progress" text).
        var parts: [String] = []
        // A task planned for a later day says which day, so Upcoming isn't a list of bare times.
        if task.completedAt == nil, let day = TodayRules.item(task).day, day > PlannerLogic.today { parts.append(Self.dayLabel(day)) }
        else if listDates, task.completedAt == nil, TodayRules.item(task).day == PlannerLogic.today { parts.append("Today") }
        if task.hasTime, let date = task.dueDate { parts.append(date.formatted(date: .omitted, time: .shortened)) }
        if !task.subtasks.isEmpty { parts.append("\(task.subtasks.filter(\.completed).count)/\(task.subtasks.count) steps") }
        let rule = task.nextOccurrenceID == nil ? RepeatRules.label(rule: task.repeats, every: task.repeatEvery) : ""
        if !rule.isEmpty { parts.append("↻ " + rule) }
        return parts.joined(separator: ", ")
    }
    /// "Tomorrow", a weekday within the week, or a short date.
    static func dayLabel(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return key }
        let days = Calendar.current.dateComponents([.day], from: PlannerLogic.todayDate, to: date).day ?? 0
        if days == 1 { return "Tomorrow" }
        return days < 7 ? date.formatted(.dateTime.weekday(.wide)) : date.formatted(.dateTime.month(.abbreviated).day())
    }
    /// An open task's due date ("Due Fri"), in red once it has passed (TodayRules.deadlineLabel).
    private var dueBadge: TileBadge? {
        guard !done, let due = TodayRules.deadlineLabel(task.deadline, today: PlannerLogic.today) else { return nil }
        switch due.state {
        case .overdue: return TileBadge(text: due.text, tint: .red)
        case .today, .soon: return TileBadge(text: due.text, tint: accent.text)
        case .later: return TileBadge(text: due.text, tint: .secondary)
        }
    }
    var body: some View {
        let _ = RenderCounter.hit("TaskRow")
        // A deleted task can still be drawn once while its row folds away; reading its
        // relationships then (subtasks) traps in SwiftData, so draw nothing.
        if task.isDeleted || task.modelContext == nil { EmptyView() } else { row }
    }
    @ObservedObject private var selection = RowSelection.shared
    private var row: some View {
        CheckTile(title: task.title, subtitle: subtitle, done: done, color: accent.fill,
                  completionLabel: completionLabel,
                  toggle: toggle, edit: edit, remove: remove, moves: moves, icon: ItemIcons.suggested(for: task.title), progress: progress, progressOptions: progressOptions, badge: dueBadge, tapChecks: tapChecks,
                  ruleTags: ruleTags, openRule: { RuleLink.shared.open($0) }, steps: steps,
                  selected: selection.active ? selection.tasks.contains(task.id) : nil,
                  select: { withAnimation(.orbit) { selection.toggle(task: task.id) } })
            .modifier(TaskActions(task: task, edit: edit, ruleTags: ruleTags)).modifier(MutationErrorModifier(error: $error))
            .sensoryFeedback(.impact(weight: .light), trigger: feedback)
            .sensoryFeedback(.impact(weight: .medium), trigger: startedFeedback)
    }
    /// An open task shows its steps; a finished one folds them away with it.
    private var steps: [TileStep] {
        guard !done, !task.subtasks.isEmpty else { return [] }
        return task.subtasks.filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }.map { step in
            TileStep(id: step.id, title: step.title, done: step.completed) { toggleStep(step.id) }
        }
    }
    /// Ticks one step. Ticking the last open step finishes the task too, with its usual tick and pause.
    private func toggleStep(_ id: UUID) {
        var steps = task.subtasks
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[index].completed.toggle()
        let finishing = steps[index].completed && !done && progress != 1 && steps.allSatisfy(\.completed)
        feedback += 1
        if steps[index].completed && !finishing { Sounds.play(.tick) }
        change {
            withAnimation(reduceMotion ? nil : .orbit) { task.subtasks = steps; task.updatedAt = .now }
            try Mutations.save(context)
        }
        if finishing { toggle() }
    }
    /// The tick answers at once; the task itself is saved after a short pause (CompletionHold), when
    /// the row folds away. Tapping again inside the pause simply takes the tick back.
    private func toggle() {
        if progress == 1 {
            change { try Mutations.setProgress(task, enabled: true, start: true, in: context); startedFeedback += 1 }
            // Settings → Quick add rules can start a timer by itself; otherwise one is offered.
            if CaptureRules.startTimer > 0 { startTimer(CaptureRules.startTimer) } else { suggestTimer = true }
            return
        }
        let saved = task.completedAt != nil, target = !done
        Breadcrumbs.mark("task tick tapped")
        feedback += 1
        if target { Sounds.play(.tick) }
        if target == saved { pending = nil; CompletionHold.shared.cancel(holdKey); return }
        pending = target
        CompletionHold.shared.schedule(holdKey) { commit(target) }
    }
    private func commit(_ target: Bool) {
        pending = nil
        guard task.modelContext != nil, !task.isDeleted, (task.completedAt != nil) != target else { return }
        do {
            Breadcrumbs.mark("task commit: saving")
            try Mutations.toggle(task, at: completionDate, in: context)
            Breadcrumbs.mark("task commit: saved")
            if task.completedAt != nil {
                let id = task.id
                Task { Breadcrumbs.mark("focus: stopIfMatching"); await FocusSession.shared.stopIfMatching(id); Breadcrumbs.mark("finished: focus checked") }
                Celebration.shared.settled(context: context)
            }
            ReminderRefresh.soon(context)
            Breadcrumbs.mark("finished: task commit")
        } catch { self.error = error.localizedDescription }
    }
    private func remove() {
        CompletionHold.shared.cancel(holdKey)
        withAnimation(reduceMotion ? nil : .orbitFold) { change { context.delete(task); try Mutations.save(context) } }
    }
    private func startTimer(_ minutes: Int) {
        suggestTimer = false
        Task { do { try await focus.start(task, minutes: minutes) } catch { self.error = error.localizedDescription } }
    }
    private func change(_ action: () throws -> Void) {
        do { try action(); Task { do { try await refreshReminders(context) } catch { self.error = error.localizedDescription } } }
        catch { self.error = error.localizedDescription }
    }
}

struct HabitRow: View {
    @ObservedObject private var selection = RowSelection.shared
    @Environment(\.modelContext) private var context
    @Environment(\.boardTile) private var boardTile
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let habit: Habit
    /// This habit's check-ins by day (PlannerLogic.countsByHabit), worked out once by the list.
    let counts: [String: Int]
    let date: Date
    var tapChecks = false
    var edit: () -> Void
    @State private var error: String?
    @State private var feedback = 0
    /// The tick as it shows while a tap waits to be saved (CompletionHold); nil follows the check-ins.
    @State private var pending: Bool?
    private var saved: Bool { PlannerLogic.checkedToday(habit, counts: counts, at: date) }
    private var checked: Bool { pending ?? saved }
    /// An avoid habit marked as slipped: that day can't be ticked (touch and hold to take the slip back).
    private var slipped: Bool { HabitRules.slipped(rule: habit.frequencyRule, counts: counts, day: PlannerLogic.dayKey(date)) }
    private var isToday: Bool { PlannerLogic.dayKey(date) == PlannerLogic.today }
    private var canLog: Bool { isToday && !slipped }
    private var todayCount: Int { counts[PlannerLogic.dayKey(date)] ?? 0 }
    /// One tap, no menu: an avoid habit's slip (or taking it back), or a minus on a habit partway through
    /// its check-ins (1 of 3) to take one off.
    private var accessory: TileAccessory? {
        guard isToday else { return nil }
        if habit.isAvoid {
            if slipped {
                return TileAccessory(systemImage: "arrow.uturn.backward", label: "Take back today's slip: " + habit.title, action: { markSlip(false) })
            }
            return TileAccessory(systemImage: "xmark", label: "I slipped today: " + habit.title, action: { markSlip(true) })
        }
        guard !habit.isCounter, pending == nil, !saved, todayCount > 0 else { return nil }
        return TileAccessory(systemImage: "minus", label: "Take one check-in off " + habit.title, action: { takeOneOff() })
    }
    private func markSlip(_ slip: Bool) {
        CompletionHold.shared.cancel(holdKey); pending = nil
        feedback += 1
        withAnimation(reduceMotion ? nil : .orbit) { change { try Mutations.slip(habit, at: date, slipped: slip, in: context) } }
    }
    private func takeOneOff() {
        feedback += 1
        change { try Mutations.undoLog(habit, at: date, in: context) }
    }
    private var holdKey: String { "habit-" + habit.id.uuidString }
    /// Met for its whole period: a weekly or monthly habit only once the week's or month's goal is reached.
    private var finished: Bool {
        guard HabitRules.period(habit.frequencyRule) != nil else { return checked }
        let extra = pending == true && !saved ? 1 : pending == false && saved ? -1 : 0
        return HabitRules.periodProgress(rule: habit.frequencyRule, counts: counts, day: PlannerLogic.dayKey(date), weekStart: HabitRules.weekStart()) + extra >= habit.target
    }
    /// For a habit that takes several check-ins (6 glasses a day, 3 times a week): the share done so far,
    /// so its circle fills up. Avoid habits, counters and one-check habits keep the plain tick.
    private var fill: Double? {
        guard !habit.isAvoid, !habit.isCounter, habit.target > 1 else { return nil }
        let extra = pending == true && !saved ? 1 : pending == false && saved ? -1 : 0
        let done = PlannerLogic.progress(habit, counts: counts, at: date) + extra
        return min(1, max(0, Double(done) / Double(habit.target)))
    }
    /// The last seven days for a board tile, oldest first: each day's check-ins against the daily target.
    private var weekLevels: [Double] {
        let target = Double(max(1, PlannerLogic.dailyTarget(habit)))
        return (0..<7).map { offset in
            let day = HabitRules.addDays(PlannerLogic.dayKey(date), offset - 6)
            return min(1, Double(counts[day] ?? 0) / target)
        }
    }
    /// The run of days (weeks, months) in a row; before today's check-in it still counts through yesterday.
    private var streak: (count: Int, unit: String)? {
        guard !habit.isCounter else { return nil }
        let rule = habit.frequencyRule, target = habit.isAvoid ? 1 : habit.target, today = PlannerLogic.dayKey(date)
        let run = [today, HabitRules.addDays(today, -1)].map {
            HabitRules.streak(rule: rule, target: target, counts: counts, day: $0, weekStart: HabitRules.weekStart())
        }.max() ?? 0
        return (run, HabitRules.period(rule) ?? "day")
    }
    private var restingToday: Bool {
        !habit.isAvoid && !HabitRules.isCounter(habit.frequencyRule) && HabitRules.period(habit.frequencyRule) == nil
            && !HabitRules.scheduledOn(rule: habit.frequencyRule, day: PlannerLogic.dayKey(date))
    }
    var body: some View {
        let _ = RenderCounter.hit("HabitRow")
        CheckTile(title: habit.title, subtitle: PlannerLogic.detail(habit, counts: counts, at: date), done: checked, color: DayTheme.color(habit.color),
                  completionLabel: (checked ? "Undo " : "Log ") + habit.title,
                  toggle: toggle, edit: edit, remove: remove, met: finished, icon: slipped ? "xmark.circle" : ItemIcons.symbol(habit.icon, title: habit.title), iconTint: DayTheme.color(habit.color), allowsToggle: canLog, accessory: accessory, struck: finished, tapChecks: tapChecks, fill: fill,
                  weekLevels: boardTile ? weekLevels : [], streak: boardTile ? streak : nil,
                  selected: selection.active ? selection.habits.contains(habit.id) : nil,
                  select: { withAnimation(.orbit) { selection.toggle(habit: habit.id) } })
            .animation(reduceMotion ? nil : .orbit, value: fill)
            .modifier(HabitActions(habit: habit, edit: edit, slipped: slipped, todayCount: isToday && !habit.isAvoid ? todayCount : 0))
            .modifier(MutationErrorModifier(error: $error))
            .sensoryFeedback(.impact(weight: .light), trigger: feedback)
            // A weekdays habit on a weekend (or the reverse) is resting: still there to log, but quieter.
            .opacity(restingToday && !checked ? 0.55 : 1)
    }
    private func toggle() {
        guard canLog else { return }
        feedback += 1
        // One of several check-ins today that does not yet meet the target: count it straight away.
        if !saved && pending == nil && (counts[PlannerLogic.dayKey(date)] ?? 0) + 1 < PlannerLogic.dailyTarget(habit) {
            Sounds.play(.tick)
            change { try Mutations.log(habit, at: date, in: context) }
            return
        }
        let target = !checked
        Breadcrumbs.mark("habit tick tapped")
        if target { Sounds.play(.tick) }
        if target == saved { pending = nil; CompletionHold.shared.cancel(holdKey); return }
        pending = target
        CompletionHold.shared.schedule(holdKey) { commit(target) }
    }
    private func commit(_ target: Bool) {
        pending = nil
        guard habit.modelContext != nil, !habit.isDeleted else { return }
        do {
            if target {
                try Mutations.log(habit, at: date, in: context)
                Celebration.shared.settled(context: context, habit: habit, at: date)
            } else {
                try Mutations.undoLog(habit, at: date, in: context)
            }
            ReminderRefresh.soon(context)
        } catch { self.error = error.localizedDescription }
    }
    private func remove() {
        CompletionHold.shared.cancel(holdKey)
        withAnimation(reduceMotion ? nil : .orbitFold) { change { try Conversions.remove(habit, in: context) } }
    }
    private func change(_ action: () throws -> Void) {
        do { try action(); Task { do { try await refreshReminders(context) } catch { self.error = error.localizedDescription } } }
        catch { self.error = error.localizedDescription }
    }
}

// Rows compare only what they are given to show, never their closures. A row's own task or habit changing
// still redraws it (SwiftData observes the properties its body reads); without this, every update of a
// page redrew every row on it, because closures and `completionDate: .now` always differ.
extension TaskRow: Equatable {
    nonisolated static func == (lhs: TaskRow, rhs: TaskRow) -> Bool {
        lhs.task === rhs.task && lhs.tapChecks == rhs.tapChecks
            && Calendar.current.isDate(lhs.completionDate, inSameDayAs: rhs.completionDate)
    }
}
extension HabitRow: Equatable {
    nonisolated static func == (lhs: HabitRow, rhs: HabitRow) -> Bool {
        lhs.habit === rhs.habit && lhs.counts == rhs.counts && lhs.tapChecks == rhs.tapChecks
            && Calendar.current.isDate(lhs.date, inSameDayAs: rhs.date)
    }
}

/// Which category dropdowns are open, by category id; kept between launches and shared by Today and Tasks.
enum CategoryExpansion {
    static let key = "expandedCategories"
    static func binding(_ stored: Binding<String>, id: UUID) -> Binding<Bool> {
        Binding(get: { stored.wrappedValue.split(separator: ",").contains(Substring(id.uuidString)) }, set: { open in
            var ids = stored.wrappedValue.split(separator: ",").map(String.init).filter { $0 != id.uuidString }
            if open { ids.append(id.uuidString) }
            stored.wrappedValue = ids.joined(separator: ",")
        })
    }
}

/// A task category as one row in its own card: where a task has its tick, a ring fills as the category's
/// tasks are done (a tick once they all are). Tapping it opens the card to show the open tasks beneath,
/// each checked off on its own.
struct CategoryGroup<Content: View>: View {
    let name: String
    let done: Int
    /// Tasks under way: each fills half its share of the ring.
    var started = 0
    let total: Int
    let color: Color
    @Binding var expanded: Bool
    /// The category's list. With it, the header has a + that adds a task straight into the category.
    var listID: UUID? = nil
    /// The day a task added with + gets, unless its text names one: today on Today, none on Tasks.
    var defaultDay: DefaultDay = .today
    /// A row inside another card (Today's to-dos): no card of its own, just its content clipped.
    var embedded = false
    /// With it, touching and holding the header offers Ungroup: the tasks stay, out of the category.
    var ungroup: (() -> Void)? = nil
    /// The Tasks list's look: a plain header on the page (a dot in the category's colour, its name, how many are
    /// open), the whole header folding it, and its rows straight on the page with hairlines between.
    var flat = false
    @State private var confirmingUngroup = false
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var adding = false
    /// "Added for Monday": shown for a moment when a task added with + lands where this list won't show it.
    @State private var receipt: String?
    private var fraction: Double { PlannerLogic.categoryFraction(done: done, started: started, total: total) }
    private var status: String {
        if total == 0 { return "No tasks yet" }
        let base = done == total ? "All done" : "\(done) of \(total) done"
        return started > 0 && done < total ? base + ", \(started) in progress" : base
    }
    private var accessibilityValue: String {
        let state = expanded ? "expanded" : "collapsed"
        if total == 0 { return "No tasks yet, " + state }
        let progress = started > 0 ? ", \(started) in progress" : ""
        return "\(done) of \(total) done\(progress), \(state)"
    }
    private func toggle() { withAnimation(reduceMotion ? nil : .orbitFold) { expanded.toggle(); if !expanded { adding = false } } }
    var body: some View {
        if flat { flatBody } else { cardBody }
    }
    private var open: Int { total - done }
    private var flatBody: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Circle().fill(color).frame(width: 10, height: 10)
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(total == 0 ? "" : open == 0 ? "Done" : "\(open)")
                        .font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                }.padding(.horizontal, 4).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .sensoryFeedback(.selection, trigger: expanded)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(name)
                .accessibilityValue(accessibilityValue)
                .accessibilityHint(expanded ? "Hides its tasks" : "Shows its tasks")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("category-group")
                .modifier(headerMenu)
            if expanded {
                VStack(spacing: 0) {
                    content
                    if adding, let listID {
                        if total > 0 { Divider().padding(.leading, 44) }
                        CategoryAddRow(name: name, listID: listID, defaultDay: defaultDay, color: color, close: {
                            withAnimation(reduceMotion ? nil : .orbitFold) { adding = false }
                        }, report: show).transition(.opacity)
                    }
                    if let receipt {
                        Label { Text(receipt).foregroundStyle(.secondary) } icon: { Image(systemName: "checkmark").foregroundStyle(color) }
                            .font(.footnote.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 44).padding(.vertical, 10)
                            .accessibilityIdentifier("category-add-receipt").transition(.opacity)
                    }
                }.transition(.opacity).zIndex(-1)
            }
        }
        .environment(\.groupedRows, true)
        .environment(\.flatRows, true)
        .clipped()
    }
    private var headerMenu: CategoryHeaderMenu {
        CategoryHeaderMenu(name: name, canAdd: listID != nil, ungroup: ungroup, confirming: $confirmingUngroup) {
            withAnimation(reduceMotion ? nil : .orbitFold) { expanded = true; adding = true }
        }
    }
    private var cardBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: toggle) {
                    HStack(spacing: 0) {
                        ZStack {
                            if total > 0 && done == total { OrbitTick(done: true, color: color) }
                            else {
                                // A ring with the number of tasks left inside: progress, never a box to tick.
                                Circle().strokeBorder(color.opacity(0.22), lineWidth: 2.5)
                                Circle().trim(from: 0, to: fraction)
                                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                    .rotationEffect(.degrees(-90)).padding(1.25)
                                if total > 0 {
                                    Text("\(total - done)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                        .foregroundStyle(color).contentTransition(.numericText())
                                }
                            }
                        }.frame(width: 28, height: 28)
                            .frame(width: 46, height: 56)
                            .animation(reduceMotion ? nil : .orbitFold, value: fraction)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                            Text(status)
                                .font(.footnote).monospacedDigit().foregroundStyle(.secondary).contentTransition(.numericText())
                        }.padding(.leading, -2)
                        Spacer(minLength: 8)
                    }.frame(minHeight: 56).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .sensoryFeedback(.selection, trigger: expanded)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityValue(accessibilityValue)
                    .accessibilityHint(expanded ? "Hides its tasks" : "Shows its tasks")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("category-group")
                    .contextMenu {
                        if listID != nil {
                            Button("Add a Task", systemImage: "plus") {
                                withAnimation(reduceMotion ? nil : .orbitFold) { expanded = true; adding = true }
                            }
                        }
                        if ungroup != nil {
                            Button("Ungroup", systemImage: "rectangle.stack.badge.minus") { confirmingUngroup = true }
                        }
                    }
                    .confirmationDialog("Ungroup \(name)?", isPresented: $confirmingUngroup, titleVisibility: .visible) {
                        Button("Ungroup") { ungroup?() }
                    } message: {
                        Text("Its tasks stay where they are, out of \(name), and the category is removed.")
                    }
                if listID != nil {
                    // Opens the category with a field at the bottom, ready to type.
                    Button {
                        withAnimation(reduceMotion ? nil : .orbitFold) { expanded = true; adding = true }
                    } label: {
                        Image(systemName: "plus").font(.body.weight(.medium)).foregroundStyle(.primary)
                            .frame(width: 34, height: 34).background(Color.orbitTrack(0.06), in: Circle())
                            .frame(width: 44, height: 56)
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Add to \(name)").accessibilityIdentifier("category-add")
                }
                Button(action: toggle) {
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .frame(width: 40, height: 56).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHidden(true).padding(.trailing, 4)
            }
            if expanded {
                Divider().padding(.leading, 56)
                // Its tasks slide down from under the header (the card clips them, so they unroll like a
                // dropdown) and slide back up as it closes. Reduce Motion keeps a plain fade.
                VStack(spacing: 0) {
                    content
                    if adding, let listID {
                        if total > 0 { Divider().padding(.leading, 44) }
                        CategoryAddRow(name: name, listID: listID, defaultDay: defaultDay, color: color, close: {
                            withAnimation(reduceMotion ? nil : .orbitFold) { adding = false }
                        }, report: show).transition(.opacity)
                    }
                    if let receipt {
                        Label { Text(receipt).foregroundStyle(.secondary) } icon: { Image(systemName: "checkmark").foregroundStyle(color) }
                            .font(.footnote.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 44).padding(.vertical, 10)
                            .accessibilityIdentifier("category-add-receipt").transition(.opacity)
                    }
                }.padding(.leading, 12)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)))
                    .zIndex(-1)
            }
        }
        .environment(\.groupedRows, true)
        .modifier(CategoryCard(embedded: embedded))
    }
    private func show(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
        withAnimation(reduceMotion ? nil : .orbit) { receipt = message }
        Task {
            try? await Task.sleep(for: .seconds(3))
            if receipt == message { withAnimation(reduceMotion ? nil : .orbit) { receipt = nil } }
        }
    }
}

/// A category's own card, or none when it sits inside another card (clipped either way, so its tasks unroll).
/// Touch and hold a category header: add a task to it, or ungroup it (its tasks stay, out of the category).
struct CategoryHeaderMenu: ViewModifier {
    let name: String
    let canAdd: Bool
    let ungroup: (() -> Void)?
    @Binding var confirming: Bool
    let add: () -> Void
    func body(content: Content) -> some View {
        content
            .contextMenu {
                if canAdd { Button("Add a Task", systemImage: "plus", action: add) }
                if ungroup != nil { Button("Ungroup", systemImage: "rectangle.stack.badge.minus") { confirming = true } }
            }
            .confirmationDialog("Ungroup \(name)?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Ungroup") { ungroup?() }
            } message: {
                Text("Its tasks stay where they are, out of \(name), and the category is removed.")
            }
    }
}

private struct CategoryCard: ViewModifier {
    let embedded: Bool
    func body(content: Content) -> some View {
        if embedded {
            content.clipped()
        } else {
            content.orbitSurface(radius: CGFloat(DesignTokens.radiusRow))
                .clipShape(RoundedRectangle(cornerRadius: CGFloat(DesignTokens.radiusRow), style: .continuous))
        }
    }
}

/// The field at the bottom of an open category: Return adds a task to it. What the text says still counts
/// ("tomorrow 6pm"), but it is always a task in this category, never a habit or a note.
struct CategoryAddRow: View {
    let name: String
    let listID: UUID
    let defaultDay: DefaultDay
    let color: Color
    let close: () -> Void
    /// Says where a task went when this list won't show it.
    let report: (String) -> Void
    @Environment(\.modelContext) private var context
    @State private var text = ""
    @State private var error: String?
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 0) {
            Circle().strokeBorder(color.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .frame(width: CGFloat(DesignTokens.rowTick), height: CGFloat(DesignTokens.rowTick)).frame(width: 44)
                .accessibilityHidden(true)
            TextField("Add to \(name)", text: $text)
                .focused($focused).submitLabel(.done)
                .onSubmit(add)
                .accessibilityIdentifier("category-add-field")
            if !text.isEmpty {
                Button(action: add) {
                    Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(color)
                        .frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("Add").transition(.opacity)
            }
        }.frame(minHeight: 50).padding(.trailing, 8)
            .onAppear { focused = true }
            .onChange(of: focused) { _, now in
                // Leaving an empty field puts it away.
                if !now && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { close() }
            }
            .modifier(MutationErrorModifier(error: $error))
    }
    private func add() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { focused = false; close(); return }
        var draft = QuickAdd.parse(text, defaultDay: defaultDay)
        draft.kind = .task
        draft.someday = false
        draft.list = nil
        guard !draft.title.isEmpty else { return }
        do {
            try QuickAddSaver.save(draft, listID: listID, in: context)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            text = ""
            // Somewhere this list won't show it (another day): say where it went.
            let shownDay: String? = switch defaultDay { case .today: PlannerLogic.today; case .day(let key): key; case .undated: nil }
            if let day = draft.date, let shownDay, day != shownDay, let date = CalendarShare.day(day) {
                report("Added for " + date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
            } else if draft.date == nil, shownDay != nil {
                report("Added with no date: it's on the Tasks page")
            }
            if CaptureSettings.returnCloses { focused = false; close() } else { focused = true }
        } catch { context.rollback(); self.error = error.localizedDescription }
    }
}
