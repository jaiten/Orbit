import Foundation
import Speech
import AVFoundation

// Orbit's voice capture on the Mac. The app runs this helper while its voice panel is open: it listens until
// told to pause or stop, however long the person talks, and writes one JSON object per line:
//   {"type":"state","state":"listening"|"paused"}   {"type":"text","text":"everything heard so far"}
//   {"type":"level","value":0.42}                   {"type":"error","message":"…"}
// It reads "pause", "resume" and "stop" on stdin. Recognition stays on the Mac where it can.

final class Listener {
    private let queue = DispatchQueue(label: "orbit.speech")
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var listening = false
    private var session = UUID()
    private var kept = ""
    private var current = ""
    private var lastLevel = Date.distantPast

    func emit(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let line = String(data: data, encoding: .utf8) else { return }
        FileHandle.standardOutput.write((line + "\n").data(using: .utf8)!)
    }
    func fail(_ message: String) { emit(["type": "error", "message": message]) }

    func start() {
        SFSpeechRecognizer.requestAuthorization { status in
            self.queue.async {
                guard status == .authorized else {
                    return self.fail("Allow Speech Recognition for Orbit in System Settings → Privacy & Security, then try again.")
                }
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    self.queue.async {
                        guard granted else { return self.fail("Allow the microphone for Orbit in System Settings → Privacy & Security → Microphone, then try again.") }
                        self.listen()
                    }
                }
            }
        }
    }

    private func listen() {
        guard !listening else { return }
        guard let recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            return fail("Speech recognition isn't available right now. Check your connection, or type your task.")
        }
        self.recognizer = recognizer
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return fail("No microphone found. Connect one, or type your task.") }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.queue.async { self.request?.append(buffer) }
            self.level(buffer)
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return fail("Couldn't start the microphone. Try again, or type your task.")
        }
        self.engine = engine
        listening = true
        emit(["type": "state", "state": "listening"])
        begin()
    }

    /// A new stretch of recognition on the running microphone; when one ends, what it heard is kept.
    private func begin() {
        guard listening, let recognizer else { return }
        let token = UUID(); session = token
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, failure in
            guard let self else { return }
            self.queue.async {
                guard self.session == token else { return }
                if let result { self.hear(result.bestTranscription.formattedString) }
                if result?.isFinal == true || failure != nil {
                    self.keep()
                    self.task = nil
                    self.request?.endAudio()
                    if self.listening { self.begin() }
                }
            }
        }
    }

    private static func joiner(_ kept: String) -> String {
        guard let last = kept.trimmingCharacters(in: .whitespaces).last else { return "" }
        return ".!?".contains(last) ? " " : ". "
    }
    private func hear(_ words: String) {
        current = words
        let text = [kept, current].filter { !$0.isEmpty }.joined(separator: Self.joiner(kept))
        emit(["type": "text", "text": text])
    }
    private func keep() {
        guard !current.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        kept = [kept, current].filter { !$0.isEmpty }.joined(separator: Self.joiner(kept))
        current = ""
    }

    private func level(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let db = 20 * log10(max(sqrt(sum / Float(buffer.frameLength)), 0.000_01))
        let value = min(1, max(0, (db + 50) / 40))
        queue.async {
            // About 25 a second is plenty for the waveform.
            guard Date().timeIntervalSince(self.lastLevel) > 0.04 else { return }
            self.lastLevel = Date()
            self.emit(["type": "level", "value": (Double(value) * 100).rounded() / 100])
        }
    }

    func pause() { queue.sync { pauseNow() } }
    func resume() { queue.async { if !self.listening { self.listen() } } }
    private func pauseNow() {
        guard listening else { return }
        listening = false
        session = UUID()
        keep()
        task?.finish(); task = nil
        request?.endAudio(); request = nil
        engine?.stop(); engine?.inputNode.removeTap(onBus: 0); engine = nil
        emit(["type": "state", "state": "paused"])
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
let listener = Listener()
listener.start()
DispatchQueue.global().async {
    while let line = readLine() {
        let command = line.trimmingCharacters(in: .whitespaces)
        switch command {
        case "pause": listener.pause()
        case "resume": listener.resume()
        case "stop": listener.pause(); exit(0)
        default: break
        }
    }
    // The app went away: stop listening.
    exit(0)
}
dispatchMain()
