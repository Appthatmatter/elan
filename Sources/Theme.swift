import SwiftUI
import UIKit

/// Interface language: French by default, English if the switch in Réglages / Settings is on.
enum UILang {
    static let key = "uiEnglish"
    static var english: Bool { UserDefaults.standard.bool(forKey: key) }
}

func L(_ fr: String, _ en: String) -> String { UILang.english ? en : fr }

enum Theme {
    static let blue = Color(red: 0.15, green: 0.39, blue: 0.92)
    static let red = Color(red: 0.78, green: 0.06, blue: 0.18)
    static let green = Color(red: 0.09, green: 0.55, blue: 0.33)
    static let amber = Color(red: 0.85, green: 0.52, blue: 0.0)
    static let purple = Color(red: 0.43, green: 0.24, blue: 0.75)
    static let card = Color(uiColor: .secondarySystemBackground)
}

/// Turns "Il **faut** que…" into a Text with bold segments (no Markdown parser surprises with "___").
func rich(_ s: String, boldColor: Color? = nil) -> Text {
    let parts = s.components(separatedBy: "**")
    var result = Text("")
    for (i, p) in parts.enumerated() {
        if p.isEmpty { continue }
        if i % 2 == 1 {
            var t = Text(verbatim: p).bold()
            if let c = boldColor { t = t.foregroundColor(c) }
            result = result + t
        } else {
            result = result + Text(verbatim: p)
        }
    }
    return result
}

/// Plain text without ** markers (for search, speech, sharing).
func plain(_ s: String) -> String { s.replacingOccurrences(of: "**", with: "") }

struct GenderBadge: View {
    let gender: String
    var body: some View {
        if gender == "m" {
            Label(L("masculin", "masculine"), systemImage: "circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Theme.blue)
        } else if gender == "f" {
            Label(L("féminin", "feminine"), systemImage: "circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Theme.red)
        }
    }
}

struct Pill: View {
    let text: String
    var color: Color = Theme.blue
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.opacity(0.15))
            .foregroundColor(color)
            .clipShape(Capsule())
    }
}

extension View {
    func cardBackground() -> some View {
        self
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
}

extension Notification.Name {
    static let elanShake = Notification.Name("elanShake")
}

/// Shake the phone → undo the last answer (like AnkiMobile).
extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            NotificationCenter.default.post(name: .elanShake, object: nil)
        }
        super.motionEnded(motion, with: event)
    }
}
