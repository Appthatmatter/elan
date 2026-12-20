import Combine
import AVFoundation
import Foundation

/// Reads French aloud with the best installed iOS voice (Settings › Accessibility › Spoken Content › Voices
/// lets you download "Enhanced" or "Premium" French voices, which sound much more natural).
final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    func speak(_ raw: String, language: String, rate: Double) {
        let text = Speaker.clean(raw)
        guard !text.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        // Don't break a running voice recording (practice tab) by switching the audio category.
        if session.category != .playAndRecord {
            try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        }
        try? session.setActive(true, options: [])
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: text)
        u.voice = Speaker.bestVoice(for: language)
        u.rate = Float(rate)
        u.preUtteranceDelay = 0.05
        synth.speak(u)
    }

    func stop() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { release() }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { release() }

    /// Gives the audio back to your music/podcast once the voice is done.
    private func release() {
        let session = AVAudioSession.sharedInstance()
        guard !synth.isSpeaking, session.category == .playback else { return }
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
    }

    static func bestVoice(for language: String) -> AVSpeechSynthesisVoice? {
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }
        if let best = candidates.max(by: { $0.quality.rawValue < $1.quality.rawValue }) {
            return best
        }
        if let v = AVSpeechSynthesisVoice(language: language) { return v }
        return AVSpeechSynthesisVoice(language: "fr-FR")
    }

    /// Removes formatting and learner annotations so the voice reads natural French.
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "**", with: "")
        let patterns = [
            "\\((m\\.|f\\.|m\\./f\\.)\\)",   // (m.) (f.)
            "\\(faux ami\\)",
            "\\((e|le|ne|euse|trice|s)\\)",   // (e) endings
            "\\[[^\\]]*\\]",                  // [past regret] etc.
            "_{2,}",                          // blanks
            "\\+ (noun|infinitive|subjonctif|indicatif|conditionnel|adjective|nom)",
        ]
        for p in patterns {
            t = t.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        t = t.replacingOccurrences(of: " / ", with: ", ")
        t = t.replacingOccurrences(of: "→", with: ", ")
        t = t.replacingOccurrences(of: "·", with: ", ")
        // Drop emoji / symbols the voice would spell out.
        var kept = String.UnicodeScalarView()
        for scalar in t.unicodeScalars {
            let props = scalar.properties
            let isPictograph = props.isEmojiPresentation || (props.isEmoji && scalar.value > 0x2000)
            if !isPictograph { kept.append(scalar) }
        }
        t = String(kept)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
