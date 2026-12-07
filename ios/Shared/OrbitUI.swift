import SwiftUI

// The building blocks of the website's app screens, shared by the app and its widgets.
// Sizes, tints and springs come from DesignTokens (shared/design-tokens.json). Fonts are
// text styles so Dynamic Type still scales: caption2 is the 11pt eyebrow, title2 the 22pt
// plan count, subheadline the 15pt section title and footnote the 13pt detail.

extension Animation {
    /// Rows, chips and buttons.
    static var orbit: Animation { .easeInOut(duration: 0.18) }
    /// Livelier, for presses.
    static var orbitLift: Animation { .spring(response: DesignTokens.springLift.response, dampingFraction: DesignTokens.springLift.damping) }
    /// Large elements and progress.
    static var orbitSoft: Animation { .spring(response: DesignTokens.springSoft.response, dampingFraction: DesignTokens.springSoft.damping) }
    /// Rows joining or leaving a list, and a row settling after a swipe: quick, with no bounce.
    static var orbitFold: Animation { .spring(response: DesignTokens.springUi.response, dampingFraction: DesignTokens.springUi.damping) }
    /// A row leaving its list fades faster than its neighbours close the gap, so text never overlaps.
    static var orbitLeave: Animation { .easeOut(duration: 0.14) }
}

extension AnyTransition {
    /// For rows in a list: fades in with the list's own animation and out a little sooner.
    static var orbitRow: AnyTransition {
        .asymmetric(insertion: .opacity, removal: .opacity.animation(.orbitLeave))
    }
}

extension Color {
    static let orbitLine = Color(DesignTokens.line)
    static let orbitSurface = Color(DesignTokens.surface)
    /// Ink at a small strength, for tracks under progress and grids.
    static func orbitTrack(_ strength: Double) -> Color { Color(DesignTokens.ink).opacity(strength) }
}

/// Tiny uppercase label above cards and sections ("YOUR PLAN").
struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.caption2.weight(.semibold)).tracking(DesignTokens.typeEyebrow * DesignTokens.typeEyebrowTracking)
            .foregroundStyle(.secondary).lineLimit(1)
    }
}

/// Eyebrow, large title (tight tracking) and a muted subtitle, with small tools on the right.
struct PageHeader<Trailing: View>: View {
    let eyebrow: String
    let title: String
    var subtitle = ""
    @ViewBuilder var trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.orbitAccent) private var accent
    init(eyebrow: String, title: String, subtitle: String = "", @ViewBuilder trailing: () -> Trailing) {
        self.eyebrow = eyebrow; self.title = title; self.subtitle = subtitle; self.trailing = trailing()
    }
    var body: some View {
        Group {
            if typeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 8) { heading; tools }
            } else {
                HStack(alignment: .top) { heading; Spacer(minLength: 8); tools }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !eyebrow.isEmpty { Text(eyebrow).font(.footnote.weight(.semibold)).foregroundStyle(accent.text).fixedSize(horizontal: false, vertical: true) }
            Text(title).font(.largeTitle.weight(.semibold)).tracking(-0.6).fixedSize(horizontal: true, vertical: true).accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty { Text(subtitle).font(.body).foregroundStyle(.secondary) }
        }
    }
    private var tools: some View {
        HStack(spacing: 8) { trailing }.fixedSize(horizontal: true, vertical: false).font(.body).foregroundStyle(.secondary).buttonStyle(OrbitToolbarButton())
    }
}
extension PageHeader where Trailing == EmptyView {
    init(eyebrow: String, title: String, subtitle: String = "") { self.init(eyebrow: eyebrow, title: title, subtitle: subtitle) { EmptyView() } }
}

/// A section title with a quiet note on the right ("Habits · Repeats").
struct SectionLabel: View {
    let title: String
    var note = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary) }
        }.padding(.horizontal, 4).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// Plain header tools: text or an icon in the secondary colour.
struct OrbitToolbarButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        // Plain text and icons in the secondary colour: no bubble, so the page title leads.
        configuration.label.contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.45 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Shared row and card treatment across the app.
struct OrbitSurface: ViewModifier {
    var radius = CGFloat(DesignTokens.radiusRow)
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // The shadow comes from the background shape, not the content: Core Animation can then draw it
        // from the shape's path instead of rendering every card offscreen on each frame while scrolling.
        content.background {
            shape.fill(Color.orbitSurface).shadow(color: .black.opacity(0.03), radius: 2, y: 1)
        }
            // A hairline edge, so white cards read on the paper page; stronger with Increase Contrast.
            .overlay {
                if contrast == .increased { shape.strokeBorder(Color.orbitLine, lineWidth: 1) }
                else { shape.strokeBorder(Color.orbitTrack(0.08), lineWidth: 0.5) }
            }
    }
}
extension View {
    func orbitSurface(radius: CGFloat = CGFloat(DesignTokens.radiusRow)) -> some View { modifier(OrbitSurface(radius: radius)) }
    func orbitCard() -> some View { padding(18).frame(maxWidth: .infinity, alignment: .leading).modifier(OrbitSurface(radius: CGFloat(DesignTokens.radiusCard))) }
}

/// Forms and lists sit on the warm canvas instead of the system's cool grey.
struct OrbitFormBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background(DayTheme.canvas(scheme))
    }
}
extension View {
    func orbitFormBackground() -> some View { modifier(OrbitFormBackground()) }
}

/// Press feedback: a small spring scale.
struct OrbitPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.985 : 1).animation(.orbitLift, value: configuration.isPressed)
    }
}

/// Press feedback for a row: the text stays exactly where it is and the row reports the press, so
/// the whole row can highlight as rows do in iOS lists (see `RowHighlight`).
struct RowPress: ButtonStyle {
    @Binding var pressed: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { _, now in pressed = now }
    }
}

/// The grey wash over a pressed row. It appears at once and fades when the finger lifts.
struct RowHighlight: View {
    let pressed: Bool
    var body: some View {
        Color.primary.opacity(pressed ? 0.07 : 0)
            .animation(pressed ? nil : .easeOut(duration: 0.3), value: pressed)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct TickMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.width * 0.21, y: rect.height * 0.52))
        p.addLine(to: CGPoint(x: rect.width * 0.4, y: rect.height * 0.71))
        p.addLine(to: CGPoint(x: rect.width * 0.79, y: rect.height * 0.31))
        return p
    }
}

/// Round checkbox: a 2pt ring at 45%; done fills it, draws a white tick (280ms) and pops 1 → 1.14 → 1.
struct OrbitTick: View {
    let done: Bool
    var color: Color
    var size = CGFloat(DesignTokens.rowTickLarge)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pop: CGFloat = 1
    /// Completing: a ring and eight sparks burst out once (Windows: .tick.pop::before/::after).
    @State private var burst = UUID?.none
    var body: some View {
        ZStack {
            // An open tick is a neutral ring; it takes its colour only when done.
            Circle().strokeBorder(done ? color : Color.orbitTrack(0.28), lineWidth: DesignTokens.rowTickRing)
            Circle().fill(color).scaleEffect(done ? 1 : 0.6).opacity(done ? 1 : 0)
                .animation(reduceMotion ? .easeOut(duration: 0.2) : .orbit, value: done)
            TickMark().trim(from: 0, to: done ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: max(2, size * 0.12), lineCap: .round, lineJoin: .round))
                .padding(size * 0.08)
                .animation(reduceMotion ? nil : .easeOut(duration: DesignTokens.tickDrawSeconds).delay(done ? 0.08 : 0), value: done)
        }
        .frame(width: size, height: size).scaleEffect(pop)
        .overlay { if let burst { CompletionBurst(color: color, size: size).id(burst) } }
        .onChange(of: done) { _, now in
            guard now, !reduceMotion else { return }
            Breadcrumbs.mark("tick: pop and burst")
            withAnimation(.easeOut(duration: 0.16)) { pop = DesignTokens.tickPop } completion: { withAnimation(.orbit) { pop = 1 } }
            let id = UUID(); burst = id
            Task { try? await Task.sleep(for: .milliseconds(600)); if burst == id { burst = nil } }
        }
        .accessibilityHidden(true)
    }
}

/// A ring and eight sparks that burst out from the centre once, when shown. Used by the tick and by
/// streak milestones.
struct CompletionBurst: View {
    let color: Color
    var size: CGFloat = 26
    var duration = 0.55
    @State private var progress: CGFloat = 0
    var body: some View {
        ZStack {
            Circle().stroke(color, lineWidth: 2).scaleEffect(1 + progress).opacity(0.7 * (1 - progress))
            ForEach(0..<8, id: \.self) { index in
                Circle().fill(color).frame(width: 4, height: 4)
                    .offset(y: -size * (0.5 + 0.4 * progress))
                    .rotationEffect(.degrees(Double(index) * 45))
                    .opacity(1 - progress)
            }
        }
        .frame(width: size, height: size).allowsHitTesting(false).accessibilityHidden(true)
        .onAppear { withAnimation(.easeOut(duration: duration)) { progress = 1 } }
    }
}

/// "Your plan": a progress ring that fills with a soft spring, beside the day's count.
struct PlanCard: View {
    let done: Int
    let total: Int
    var accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var fraction: CGFloat { total == 0 ? 0 : CGFloat(done) / CGFloat(total) }
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.orbitTrack(DesignTokens.tintProgressTrack), lineWidth: 5)
                Circle().trim(from: 0, to: fraction)
                    .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .orbitSoft, value: done)
            }.frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(done) of \(total) done").font(.headline).monospacedDigit()
                    .contentTransition(.opacity).animation(reduceMotion ? nil : .orbitFold, value: done)
                Text("Your plan for today").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .modifier(OrbitSurface(radius: CGFloat(DesignTokens.radiusCard)))
        .accessibilityElement(children: .ignore).accessibilityLabel("Your plan: \(done) of \(total) done")
    }
}

/// Calendar-style boxes: seven days across, then the next week below, oldest first. Boxes stay
/// square and are sized to whichever runs out first, the width or the height. A nil level is a
/// day still to come.
struct BoxGrid: View {
    let levels: [Double?]
    let color: Color
    var weeks = DesignTokens.gridWeeks
    var gap = CGFloat(DesignTokens.gridGap)
    /// History stays compact; widgets pass nil to expand into their available space.
    var maximumCell: CGFloat? = 14
    var horizontal = false
    /// A timeline: this many days a row, oldest first, read left to right (history uses 21: three
    /// weeks a row, four rows for 12 weeks), so the grid fills the width and stays short.
    var timeline: Int? = nil
    private var columns: Int { timeline ?? (horizontal ? weeks : 7) }
    private var rows: Int { timeline.map { (levels.count + $0 - 1) / $0 } ?? (horizontal ? 7 : weeks) }
    @ViewBuilder var body: some View {
        if let maximumCell {
            // In the app, the cells are flattened into one layer so a page of history scrolls smoothly.
            // (Widgets pass nil and draw normally.)
            grid.frame(width: maximumCell * CGFloat(columns) + gap * CGFloat(columns - 1),
                       height: maximumCell * CGFloat(rows) + gap * CGFloat(rows - 1))
                .drawingGroup()
        } else {
            grid.aspectRatio(CGFloat(columns) / CGFloat(rows), contentMode: .fit)
        }
    }
    private var grid: some View {
        GeometryReader { proxy in
            let side = max(2, min((proxy.size.width - gap * CGFloat(columns - 1)) / CGFloat(columns), (proxy.size.height - gap * CGFloat(rows - 1)) / CGFloat(rows)))
            VStack(alignment: .leading, spacing: gap) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = timeline != nil ? row * columns + column : horizontal ? column * 7 + row : row * 7 + column
                            let level = index < levels.count ? levels[index] : nil
                            RoundedRectangle(cornerRadius: min(CGFloat(DesignTokens.gridRadius), side / 3), style: .continuous)
                                .fill(level == nil ? Color.clear : Color.orbitTrack(DesignTokens.tintGridTrack))
                                .overlay {
                                    if let level, level > 0 {
                                        RoundedRectangle(cornerRadius: min(CGFloat(DesignTokens.gridRadius), side / 3), style: .continuous)
                                            .fill(color.opacity(DesignTokens.gridMinOpacity + (1 - DesignTokens.gridMinOpacity) * min(1, level)))
                                    }
                                }
                                .frame(width: side, height: side)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .ignore)
    }
    /// Days for the grid: whole weeks in the locale's order, ending with this week.
    static func days(weeks: Int = DesignTokens.gridWeeks, now: Date = PlannerLogic.todayDate, calendar: Calendar = .current) -> [Date] {
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: -7 * (weeks - 1), to: thisWeek) ?? thisWeek
        return (0..<(weeks * 7)).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }
}

/// Seven circular check-ins with daily progress, neutral off days and a spoken status for each date.
struct WeekSegments: View {
    let done: [Bool]
    let days: [Date]
    let color: Color
    var scheduled: [Bool] = []
    var available: [Bool] = []
    var progress: (counts: [String: Int], target: Int)? = nil
    /// When supplied, past and present cells become buttons for correcting missed check-ins.
    var toggle: ((Date) -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: typeSize.isAccessibilitySize ? 4 : 7), spacing: 12) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                let checked = done.indices.contains(index) && done[index]
                let due = !scheduled.indices.contains(index) || scheduled[index]
                let existed = !available.indices.contains(index) || available[index]
                let recorded = progress?.counts[PlannerLogic.dayKey(day)] ?? 0
                let count: Int? = progress != nil && existed && (due || recorded > 0) ? recorded : nil
                let status = count.map { "\($0) of \(progress?.target ?? 1) check-ins" }
                    ?? (checked ? "Checked" : !existed ? "Before this habit was added" : due ? "Not checked" : "Not scheduled")
                let fill = checked ? color : (count ?? 0) > 0 ? color.opacity(0.35) : Color.orbitTrack(DesignTokens.tintProgressTrack)
                let cell = VStack(spacing: 6) {
                    ZStack {
                        Circle().fill(fill)
                        if let count {
                            Text(count, format: .number).font(.system(size: 11, weight: .bold)).monospacedDigit()
                                .foregroundStyle(checked ? Color.black.opacity(0.85) : Color.primary)
                        } else if checked { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black.opacity(0.85)) }
                        else if !due || !existed { Image(systemName: "minus").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary) }
                    }.frame(width: 26, height: 26)
                    Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.formatted(date: .complete, time: .omitted)), \(status)")
                let calendar = Calendar.current
                let today = PlannerLogic.todayDate
                let earliest = calendar.date(byAdding: .day, value: -6, to: today) ?? today
                if let toggle, existed, calendar.startOfDay(for: day) >= earliest, calendar.startOfDay(for: day) <= today {
                    Button { toggle(day) } label: { cell }
                        .buttonStyle(.plain)
                        .accessibilityHint(checked ? "Removes one check-in" : "Adds a check-in for this day")
                } else { cell }
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Last 7 days")
    }
}

/// A readable preview that wraps with larger text and long list names. The background is opaque so
/// the chip stays legible over whatever scrolls behind it.
struct PreviewChip: View {
    let text: String
    var identifier = "quick-add-preview"
    @Environment(\.orbitAccent) private var accent
    var body: some View {
        if !text.isEmpty {
            let shape = RoundedRectangle(cornerRadius: CGFloat(DesignTokens.radiusInput), style: .continuous)
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(accent.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(accent.fill.opacity(0.2), in: shape)
                .background(Color.orbitSurface, in: shape)
                .overlay(shape.strokeBorder(accent.fill.opacity(0.35), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                .accessibilityIdentifier(identifier)
        }
    }
}

/// Pages hide the navigation bar, so content scrolled up would pass under the clock and Dynamic Island.
/// A band of the page colour sits behind the status bar instead, fading out just below it.
struct StatusBarScrim: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            let canvas = DayTheme.canvas(scheme)
            VStack(spacing: 0) {
                // Zero height inside the safe area; the colour itself fills the status bar above it.
                canvas.ignoresSafeArea(edges: .top).frame(height: 0)
                LinearGradient(colors: [canvas, canvas.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 8)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
extension View {
    func statusBarScrim() -> some View { modifier(StatusBarScrim()) }
}
