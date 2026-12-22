import SwiftUI
import UIKit

/// Interface language: French by default, English if the switch in Réglages / Settings is on.
enum UILang {
    static let key = "uiEnglish"
    static var english: Bool { UserDefaults.standard.bool(forKey: key) }
}

func L(_ fr: String, _ en: String) -> String { UILang.english ? en : fr }

enum Theme {
    /// Brighter versions in dark mode, so coloured text stays readable on black.
    static let blue = adaptive((0.15, 0.39, 0.92), dark: (0.42, 0.64, 1.0))
    static let red = adaptive((0.78, 0.06, 0.18), dark: (1.0, 0.45, 0.47))
    static let green = adaptive((0.09, 0.55, 0.33), dark: (0.32, 0.80, 0.52))
    static let amber = adaptive((0.72, 0.42, 0.0), dark: (1.0, 0.70, 0.25))
    static let purple = adaptive((0.43, 0.24, 0.75), dark: (0.74, 0.60, 1.0))
    /// Behind white text: the same in both modes.
    static let blueFill = Color(red: 0.15, green: 0.39, blue: 0.92)
    static let purpleFill = Color(red: 0.43, green: 0.24, blue: 0.75)

    private static func adaptive(_ l: (CGFloat, CGFloat, CGFloat), dark d: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(uiColor: UIColor { t in
            let c = t.userInterfaceStyle == .dark ? d : l
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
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
