import SwiftUI
import SwiftData
import Speech
import AVFoundation

/// Listens until it is paused or finished, however long the person talks: each time the recogniser ends a
/// stretch (a long pause, its own time limit, a hiccup), what it heard is kept and listening starts again.
/// Recognition stays on the device where it can. Levels feed the waveform.
/// The last moments of sound, 0–1, oldest first. Apart from the listener, so the moving bars redraw alone
/// instead of the whole screen with every task on it, 25 times a second.
@MainActor final class VoiceMeter: ObservableObject {
    @Published fileprivate(set) var levels = Array(repeating: CGFloat(0), count: 24)
    fileprivate func push(_ level: CGFloat) { levels = Array(levels.dropFirst()) + [level] }
    fileprivate func rest() { levels = levels.map { _ in 0 } }
}

@MainActor final class VoiceListener: ObservableObject {
    enum State { case idle, listening, paused }
    @Published private(set) var state = State.idle
    /// Everything heard so far: finished stretches, then the one still being heard.
    @Published private(set) var transcript = ""
    let meter = VoiceMeter()
    @Published var error: String?
    private var kept = ""
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var session = UUID()
    private var audioActive = false
    /// Times in a row recognition failed as soon as it began.
    private var quickFailures = 0

    /// UI tests can't speak: `-voiceTranscript "…"` plays these words as if heard, a few at a time.
    private static var scripted: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-voiceTranscript"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    func start() async {
        guard state != .listening else { return }
        error = nil
        if let words = Self.scripted { play(words); return }
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard speech == .authorized else {
            error = "Allow Speech Recognition for Orbit in Settings → Privacy & Security, then try again."; return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "Allow the microphone for Orbit in Settings → Orbit, then try again."; return
        }
        guard let recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            error = "Speech recognition isn't available right now. Check your connection, or type your task."; return
        }
        self.recognizer = recognizer
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
            audioActive = true
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
            self.engine = engine
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                let level = Self.level(of: buffer)
                // The request is swapped when a stretch ends; append to whichever is current.
                Task { @MainActor in
                    guard let self else { return }
                    self.request?.append(buffer)
                    self.push(level)
                }
            }
            engine.prepare()
            try engine.start()
            state = .listening
            begin()
        } catch {
            stopAudio()
            self.error = "Couldn't start listening. Try again, or type your task."
        }
    }

    /// A new stretch of recognition on the running microphone.
    private func begin() {
        guard let recognizer, state == .listening else { return }
        let token = UUID(); session = token
        let began = Date.now
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition, quickFailures == 0 { request.requiresOnDeviceRecognition = true }
        self.request = request
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, failure in
            Task { @MainActor in
                guard let self, self.session == token else { return }
                if let result { self.hear(result.bestTranscription.formattedString) }
                if result?.isFinal == true || failure != nil {
                    // Keep what was heard and carry straight on listening. A recogniser that keeps failing at
                    // once (its on-device model missing, no connection) is tried without the model, then given up on.
                    let heardNothing = self.current.isEmpty
                    let failedAtOnce = failure != nil && heardNothing && Date.now.timeIntervalSince(began) < 1
                    self.quickFailures = failedAtOnce ? self.quickFailures + 1 : heardNothing ? self.quickFailures : 0
                    self.keep()
                    self.recognition = nil
                    self.request?.endAudio()
                    if self.quickFailures >= 4 {
                        self.quickFailures = 0
                        self.pause()
                        self.error = "Speech recognition stopped working. Check your connection, then tap the microphone to try again."
                    } else if self.state == .listening { self.begin() }
                }
            }
        }
    }

    private var current = ""
    private func hear(_ words: String) {
        current = words
        transcript = [kept, current].filter { !$0.isEmpty }.joined(separator: Self.joiner(kept))
    }
    /// A finished stretch ends a sentence, so the next words start a new task.
    private static func joiner(_ kept: String) -> String {
        guard let last = kept.trimmingCharacters(in: .whitespaces).last else { return "" }
        return ".!?".contains(last) ? " " : ". "
    }
    private func keep() {
        guard !current.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        kept = [kept, current].filter { !$0.isEmpty }.joined(separator: Self.joiner(kept))
        current = ""
        transcript = kept
    }

    func pause() {
        guard state == .listening else { return }
        state = .paused
        session = UUID()
        keep()
        recognition?.finish()
        stopAudio()
    }

    /// Stops for good; returns everything heard.
    @discardableResult func finish() -> String {
        if state == .listening { state = .paused }
        session = UUID()
        keep()
        recognition?.cancel()
        stopAudio()
        state = .idle
        return transcript
    }

    private func stopAudio() {
        if let engine { engine.stop(); engine.inputNode.removeTap(onBus: 0) }
        request?.endAudio()
        engine = nil; request = nil; recognition = nil
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioActive = false
        }
        meter.rest()
    }

    private func push(_ level: CGFloat) {
        meter.push(level)
    }

    nonisolated private static func level(of buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        // Speech sits around -50…-10 dB; map that to 0…1.
        let db = 20 * log10(max(rms, 0.000_01))
        return CGFloat(min(1, max(0, (db + 50) / 40)))
    }

    private func play(_ words: String) {
        state = .listening
        let token = UUID(); session = token
        let parts = words.split(separator: " ").map(String.init)
        Task { @MainActor in
            var heard: [String] = []
            for part in parts {
                try? await Task.sleep(for: .milliseconds(60))
                guard self.session == token else { return }
                heard.append(part)
                self.hear(heard.joined(separator: " "))
                self.push(CGFloat.random(in: 0.3...0.9))
            }
        }
    }
}

/// The microphone button beside the capture field: opens voice capture.
struct VoiceButton: View {
    var defaultDay: DefaultDay = .today
    var listID: UUID? = nil
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            Image(systemName: "mic").font(.system(size: 20)).foregroundStyle(.secondary).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Speak tasks")
        .accessibilityHint("Say everything you need to get done; each task appears as you speak")
        .accessibilityIdentifier("voice-capture")
        .fullScreenCover(isPresented: $open) { VoiceCaptureView(defaultDay: defaultDay, listID: listID) }
    }
}

/// Voice capture: say everything you need to get done. Each task appears as a card while you talk, with the
/// category and day Orbit picked up; the check adds them all.
struct VoiceCaptureView: View {
    var defaultDay: DefaultDay = .today
    var listID: UUID? = nil
    @StateObject private var listener = VoiceListener()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.orbitAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    /// Cards the person swiped away, by their words.
    @State private var dropped: Set<String> = []
    @State private var saved = 0

    private var categories: [TaskList] { lists.filter(\.isUserCategory) }
    struct Card: Identifiable {
        let id: Int
        let words: String
        var result: QuickAddResult
        let category: TaskList?
    }
    private var cards: [Card] {
        VoiceTasks.split(listener.transcript, categories: categories.map(\.name)).enumerated().compactMap { index, spoken in
            guard !dropped.contains(spoken.text) else { return nil }
            var result = QuickAdd.parse(spoken.text, defaultDay: defaultDay)
            guard !result.title.isEmpty else { return nil }
            if let name = spoken.category { result.list = name }
            let category = result.list.flatMap { name in categories.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame } }
                ?? (listID == nil ? CategorySuggestion.suggest(for: result, in: context) : categories.first { $0.id == listID })
            return Card(id: index, words: spoken.text, result: result, category: category)
        }
    }

    var body: some View {
        let cards = cards
        ZStack {
            background.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button { listener.finish(); dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(.primary)
                            .frame(width: 48, height: 48)
                            .background(.regularMaterial, in: Circle())
                            .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
                    }.buttonStyle(.plain).accessibilityLabel("Close").accessibilityIdentifier("voice-close")
                    Spacer()
                }.padding(.horizontal, 18).padding(.top, 8)
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(cards) { card in
                                VoiceCard(card: card, accent: accent.text) {
                                    withAnimation(reduceMotion ? nil : .orbit) { _ = dropped.insert(card.words) }
                                }.id(card.id)
                                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                            }
                        }.padding(.horizontal, 16).padding(.vertical, 14)
                            .animation(reduceMotion ? nil : .orbit, value: cards.map(\.words))
                    }.scrollIndicators(.hidden)
                        .onChange(of: cards.count) { _, _ in
                            if let last = cards.last { withAnimation(reduceMotion ? nil : .orbit) { scroller.scrollTo(last.id, anchor: .bottom) } }
                        }
                }
                VStack(spacing: 6) {
                    Text(heading).font(.title3.weight(.semibold)).contentTransition(.opacity)
                    Text(hint).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.padding(.horizontal, 28).padding(.bottom, 28)
                    .accessibilityElement(children: .combine)
                HStack(spacing: 14) {
                    Button { toggle() } label: {
                        Image(systemName: listener.state == .listening ? "pause.fill" : "mic.fill")
                            .font(.system(size: 20, weight: .semibold)).foregroundStyle(.primary.opacity(0.75))
                            .frame(width: 60, height: 60).background(Color.primary.opacity(0.06), in: Circle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(listener.state == .listening ? "Pause" : "Keep talking")
                        .accessibilityIdentifier("voice-pause")
                    Waveform(meter: listener.meter, color: accent.fill, live: listener.state == .listening)
                        .frame(maxWidth: .infinity).frame(height: 44)
                    Button { finish(cards) } label: {
                        Image(systemName: "checkmark").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 66, height: 66).background(accent.fill, in: Circle())
                            .shadow(color: accent.fill.opacity(0.35), radius: 12, y: 8)
                            .opacity(cards.isEmpty ? 0.4 : 1)
                    }.buttonStyle(.plain).disabled(cards.isEmpty)
                        .accessibilityLabel(cards.count > 1 ? "Add \(cards.count) tasks" : "Add task")
                        .accessibilityIdentifier("voice-done")
                }.padding(.horizontal, 22).padding(.bottom, 24)
            }
        }
        .task { await listener.start() }
        .onChange(of: phase) { _, value in if value != .active { listener.pause() } }
        .onDisappear { listener.finish() }
        .sensoryFeedback(.success, trigger: saved)
        .alert("Voice capture", isPresented: Binding(get: { listener.error != nil }, set: { if !$0 { listener.error = nil } })) {
            Button("OK") { listener.error = nil }
        } message: { Text(listener.error ?? "") }
    }

    private var heading: String {
        switch listener.state {
        case .listening: return "Listening…"
        case .paused: return "Paused"
        case .idle: return listener.error == nil ? "Starting…" : "Not listening"
        }
    }
    private var hint: String {
        if listener.state == .paused { return "Tap the microphone to keep talking, or the check to add." }
        return cards.isEmpty ? "Say everything you need to get done." : "Keep going. Say “then” between tasks."
    }

    private var background: some View {
        ZStack {
            DayTheme.canvas(scheme)
            RadialGradient(colors: [accent.fill.opacity(scheme == .dark ? 0.30 : 0.26), .clear], center: UnitPoint(x: 0.62, y: 0.46),
                           startRadius: 0, endRadius: 380)
            RadialGradient(colors: [Color(hex: 0xD19E4D).opacity(0.14), .clear], center: UnitPoint(x: 0.18, y: 0.84),
                           startRadius: 0, endRadius: 300)
        }
    }

    private func toggle() {
        if listener.state == .listening { listener.pause() } else { Task { await listener.start() } }
    }

    private func finish(_ cards: [Card]) {
        listener.finish()
        var added = 0, timed = false
        for card in cards {
            var result = card.result
            if result.list == nil, let category = card.category { result.list = category.name }
            if (try? QuickAddSaver.save(result, listID: listID, in: context)) != nil { added += 1; timed = timed || result.time != nil }
        }
        if added > 0 {
            Task {
                if timed { _ = await NotificationScheduler.shared.requestIfUndecided() }
                try? await refreshReminders(context)
            }
        }
        NotificationCenter.default.post(name: Notification.Name("orbitCaptureSubmitted"), object: nil)
        if added > 0 { saved += 1; Sounds.play(.tick) }
        dismiss()
    }
}

/// One task as it was heard: an open dashed circle, its title, and what Orbit picked up — its category and day.
private struct VoiceCard: View {
    let card: VoiceCaptureView.Card
    let accent: Color
    let drop: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Circle().strokeBorder(style: StrokeStyle(lineWidth: 1.6, dash: [3, 3])).foregroundStyle(.tertiary)
                .frame(width: 24, height: 24).padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(card.result.title).font(.title3.weight(.medium)).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    if let category = card.category {
                        HStack(spacing: 6) {
                            Circle().fill(DayTheme.color(category.color)).frame(width: 8, height: 8)
                            Text(category.name)
                        }.foregroundStyle(.secondary)
                    } else if let name = card.result.list {
                        Text(name).foregroundStyle(.secondary)
                    }
                    if let when { Label(when, systemImage: card.result.kind == .habit ? "repeat" : "calendar")
                            .font(.subheadline.weight(.medium)).foregroundStyle(accent)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(accent.opacity(0.12), in: Capsule())
                    }
                }.font(.subheadline)
            }
            Spacer(minLength: 0)
            Button(action: drop) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    .frame(width: 32, height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Leave out \(card.result.title)")
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .background(Color.orbitSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Color(hex: 0x783C28).opacity(0.10), radius: 15, y: 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("voice-card")
    }
    private var when: String? {
        let result = card.result
        if result.kind == .habit {
            return RepeatRules.label(rule: result.schedule ?? "DAILY", every: 1).capitalizedFirst
        }
        var parts: [String] = []
        if let day = result.date {
            parts.append(day == PlannerLogic.today ? "Today" : TaskRow.dayLabel(day))
        } else if result.someday { parts.append("Someday") }
        if let minutes = result.time {
            let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
            parts.append(date.formatted(date: .omitted, time: .shortened))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Thin rounded bars, louder in the middle; still and faint while paused.
private struct Waveform: View {
    @ObservedObject var meter: VoiceMeter
    let color: Color
    let live: Bool
    var body: some View {
        let levels = meter.levels
        HStack(spacing: 4) {
            ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                let edge = CGFloat(min(index, levels.count - 1 - index))
                let fade = min(1, 0.3 + edge * 0.16)
                Capsule().fill(color.opacity(live ? fade : 0.25))
                    .frame(width: 3, height: max(6, (live ? level : 0) * 40))
            }
        }.animation(.easeOut(duration: 0.08), value: levels)
            .accessibilityHidden(true)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
