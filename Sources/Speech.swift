import Combine
import AVFoundation
import Foundation

/// Reads French aloud with the best installed iOS voice (Settings › Accessibility › Spoken Content › Voices
/// lets you download "Enhanced" or "Premium" French voices, which sound much more natural).
final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()
    private var pending = 0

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
        let voice = Speaker.bestVoice(for: language)
        let turns = Speaker.turns(in: text)
        pending = turns.count
        for (i, turn) in turns.enumerated() {
            let u = AVSpeechUtterance(string: turn)
            u.voice = voice
            u.rate = Float(rate)
            u.preUtteranceDelay = i == 0 ? 0.05 : 0.25
            // Dialogues: two clearly different speakers instead of one voice talking to itself.
            if turns.count > 1 { u.pitchMultiplier = i % 2 == 0 ? 1.15 : 0.8 }
            synth.speak(u)
        }
    }

    /// "— Tu viens ? — Oui !" → two turns. Any other text stays in one piece.
    static func turns(in text: String) -> [String] {
        guard text.hasPrefix("—") else { return [text] }
        let parts = text.components(separatedBy: "—").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.count > 1 ? parts : [text]
    }

    func stop() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        pending = max(0, pending - 1)
        if pending == 0 { release() }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { release() }

    /// Gives the audio back to your music/podcast once the voice is done.
    private func release() {
        let session = AVAudioSession.sharedInstance()
        guard !synth.isSpeaking, session.category == .playback else { return }
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
    }

    static func bestVoice(for language: String) -> AVSpeechSynthesisVoice? {
        // Skip the robotic "Eloquence" voices (Eddy, Flo, Reed…), which iOS lists with the same quality as the normal one.
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language == language && !$0.identifier.lowercased().contains("eloquence")
        }
        if let best = candidates.max(by: { $0.quality.rawValue < $1.quality.rawValue }) {
            return best
        }
        if let v = AVSpeechSynthesisVoice(language: language) { return v }
        return AVSpeechSynthesisVoice(language: "fr-FR")
    }

    /// True when only the basic, robotic-sounding voice is installed (a free download fixes it).
    static func hasOnlyBasicVoice(for language: String) -> Bool {
        (bestVoice(for: language)?.quality ?? .default) == .default
    }

    /// Removes formatting and learner annotations so the voice reads natural French.
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "**", with: "")
        let patterns = [
            "\\((m\\.|f\\.|m\\./f\\.)\\)",   // (m.) (f.)
            "\\(faux ami\\)",
            "\\((the|spoken|writing|written|formal|informal|Québec|Quebec|France|fam\\.|oral|écrit|after)[^)]*\\)",
            "\\((e|le|ne|euse|trice|s)\\)",   // (e) endings
            "\\[[^\\]]*\\]",                  // [past regret] etc.
            "_{2,}",                          // blanks
            "\\+ (noun|infinitive|subjonctif|indicatif|conditionnel|adjective|nom)",
        ]
        for p in patterns {
            t = t.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        t = t.replacingOccurrences(of: "\\bqqn\\b", with: "quelqu'un", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\bqqch\\b", with: "quelque chose", options: .regularExpression)
        // "J'en veux plus" (more) has a final s that "je n'en veux plus" (no more) doesn't: the voice can't guess it.
        t = t.replacingOccurrences(of: "(?i)\\bj['’]en veux plus\\b", with: "J'en veux plusse", options: .regularExpression)
        t = t.replacingOccurrences(of: "([.!?]) / ", with: "$1 ", options: .regularExpression)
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
