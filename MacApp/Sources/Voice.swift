import AVFoundation
import Combine
import Speech

/// Reads French aloud with the best French voice installed on this Mac.
final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()
    @Published private(set) var talking = false
    /// Every call to the voice goes through this queue: it can wait for the sound system (slow Bluetooth
    /// headphones, for example), and that must never freeze the window.
    private let queue = DispatchQueue(label: "voice", qos: .userInitiated)
    private let synth = AVSpeechSynthesizer()
    private var reading = 0
    private var pending = 0
    private var done: (() -> Void)?

    override init() { super.init(); synth.delegate = self }

    func say(_ raw: String, language: String, rate: Double, then: (() -> Void)? = nil) {
        stop()
        let turns = Self.turns(in: Self.clean(raw))
        guard !turns.isEmpty else { then?(); return }
        done = then
        pending = turns.count
        talking = true
        let mine = reading
        queue.async {
            let voices = Self.voices(for: language)
            for (i, t) in turns.enumerated() {
                let u = Line(string: t)
                u.reading = mine
                u.rate = Float(rate)
                u.preUtteranceDelay = i == 0 ? 0.05 : 0.25
                u.voice = voices.first ?? AVSpeechSynthesisVoice(language: "fr-FR")
                if turns.count > 1, i % 2 == 1 {
                    // A second voice when there is one, otherwise the same one, lower.
                    if voices.count > 1 { u.voice = voices[1] } else { u.pitchMultiplier = 0.8 }
                }
                self.synth.speak(u)
            }
        }
    }

    func stop() {
        done = nil
        pending = 0
        reading += 1
        if talking { queue.async { self.synth.stopSpeaking(at: .immediate) } }
        talking = false
    }

    /// Remembers which reading a sentence belongs to, so a late "finished" from an old one is ignored.
    private final class Line: AVSpeechUtterance { var reading = 0 }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        let r = (u as? Line)?.reading
        DispatchQueue.main.async {
            guard r == self.reading else { return }
            self.pending = max(0, self.pending - 1)
            guard self.pending == 0, self.talking else { return }
            self.talking = false
            let d = self.done
            self.done = nil
            d?()
        }
    }

    static func turns(in text: String) -> [String] {
        guard text.hasPrefix("—") else { return text.isEmpty ? [] : [text] }
        return text.components(separatedBy: "—").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Best first. The robotic "Eloquence" voices and the novelty ones are skipped.
    static func voices(for language: String) -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == language && !$0.identifier.lowercased().contains("eloquence") && !$0.identifier.contains("synthesis.voice.") }
            .sorted { $0.quality.rawValue != $1.quality.rawValue ? $0.quality.rawValue > $1.quality.rawValue : $0.identifier < $1.identifier }
    }

    static func onlyBasicVoice(_ language: String) -> Bool { (voices(for: language).first?.quality ?? .default) == .default }

    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "_{2,}", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Records you and writes down what you say.
@MainActor
final class Listener: ObservableObject {
    @Published private(set) var recording = false
    @Published private(set) var heard = ""
    @Published private(set) var level: Double = 0
    @Published var problem: String?

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var settled = ""
    private var current = ""
    private var round = 0
    private var file: AVAudioFile?
    private(set) var fileURL: URL?
    private var player: AVAudioPlayer?

    func start(language: String) async {
        guard !recording else { return }
        problem = nil
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            problem = "The microphone is off for Élan Coach. Turn it on in System Settings › Privacy & Security › Microphone, or type instead."
            return
        }
        let allowed = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { @Sendable s in c.resume(returning: s == .authorized) } }
        guard allowed else {
            problem = "Speech recognition is off for Élan Coach. Turn it on in System Settings › Privacy & Security › Speech Recognition, or type instead."
            return
        }
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) ?? SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
        guard let r = recognizer, r.isAvailable else {
            problem = "French speech recognition isn't available right now. Turn on Dictation with French in System Settings › Keyboard, or type instead."
            return
        }
        settled = ""
        heard = ""
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { problem = "No microphone found."; return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("elan-parole.caf")
        file = try? AVAudioFile(forWriting: url, settings: format.settings)
        fileURL = url
        input.removeTap(onBus: 0)
        let box = Box()
        self.box = box
        let f = file
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { @Sendable [weak self] buffer, _ in
            box.request?.append(buffer)
            try? f?.write(from: buffer)
            let l = Self.loudness(buffer)
            Task { @MainActor in self?.level = l }
        }
        do { engine.prepare(); try engine.start() } catch {
            input.removeTap(onBus: 0)
            problem = "The microphone couldn't start: \(error.localizedDescription)"
            return
        }
        recording = true
        listen()
    }

    private final class Box: @unchecked Sendable { var request: SFSpeechAudioBufferRecognitionRequest? }
    private var box: Box?

    /// Apple may close a long recognition by itself (about a minute online): a new one takes over and nothing is lost.
    private func listen() {
        guard recording, let r = recognizer else { return }
        round += 1
        let mine = round
        let q = SFSpeechAudioBufferRecognitionRequest()
        q.shouldReportPartialResults = true
        q.addsPunctuation = true
        if r.supportsOnDeviceRecognition { q.requiresOnDeviceRecognition = true }
        request = q
        box?.request = q
        current = ""
        task = r.recognitionTask(with: q) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self, mine == self.round else { return }
                if let text, !text.isEmpty {
                    // On-device recognition can start a new phrase and forget the previous one: keep it.
                    if text.count + 12 < self.current.count, !self.current.hasPrefix(String(text.prefix(8))) { self.settle(self.current) }
                    self.current = text
                    self.heard = self.join(self.settled, text)
                }
                if final || error != nil {
                    self.settle(self.current)
                    self.current = ""
                    self.heard = self.settled
                    if self.recording {
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        if mine == self.round { self.listen() }
                    }
                }
            }
        }
    }

    private func settle(_ s: String) { settled = join(settled, s) }
    private func join(_ a: String, _ b: String) -> String { a.isEmpty ? b : b.isEmpty ? a : a + " " + b }

    /// Stops and gives the last words time to arrive.
    func stop() async -> String {
        guard recording else { return heard }
        recording = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if task == nil || task?.state == .completed { break }
        }
        round += 1
        task?.cancel()
        task = nil
        file = nil
        level = 0
        return heard
    }

    func replay() {
        guard let u = fileURL, let p = try? AVAudioPlayer(contentsOf: u) else { return }
        player = p
        p.play()
    }

    nonisolated static func loudness(_ b: AVAudioPCMBuffer) -> Double {
        guard let d = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += d[i] * d[i] }
        return min(1, Double((sum / Float(b.frameLength)).squareRoot()) * 8)
    }
}
