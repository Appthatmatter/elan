import SwiftUI
import UIKit

/// Listening practice made from the deck's own example sentences and their translations:
/// about 1,500 different ones, so you can't memorise the exercise itself.
struct Sentence: Identifiable, Hashable {
    let id: String
    let fr: String
    let en: String
    let deck: String
}

enum SentencePool {
    static func sentences(from cards: [Card], length: ClosedRange<Int>) -> [Sentence] {
        var seen = Set<String>()
        return cards.compactMap { c in
            guard c.isRecognition, !c.exFR.isEmpty, !c.exEN.isEmpty else { return nil }
            let fr = plain(c.exFR), en = plain(c.exEN)
            guard length.contains(fr.count), !fr.contains("/"), !fr.contains("___"), !fr.contains("→"),
                  seen.insert(fr).inserted else { return nil }
            return Sentence(id: c.id, fr: fr, en: en, deck: c.deck)
        }
    }

    /// Three wrong translations of similar length, from the same theme when possible.
    static func distractors(for s: Sentence, in pool: [Sentence]) -> [String] {
        let others = pool.filter { $0.id != s.id && $0.en != s.en }
        let near = others.sorted {
            let a = abs($0.en.count - s.en.count) + ($0.deck == s.deck ? 0 : 12)
            let b = abs($1.en.count - s.en.count) + ($1.deck == s.deck ? 0 : 12)
            return a != b ? a < b : $0.id < $1.id
        }
        var out: [String] = []
        for c in near.prefix(12).shuffled() where !out.contains(c.en) {
            out.append(c.en)
            if out.count == 3 { break }
        }
        return out
    }
}

/// Marks each word of the right sentence as heard or missed (longest common subsequence).
enum DictationCheck {
    enum Mark { case ok, accent, missed }

    static func words(_ s: String) -> [String] {
        s.replacingOccurrences(of: "’", with: "'").components(separatedBy: .whitespacesAndNewlines)
            .filter { $0.rangeOfCharacter(from: .alphanumerics) != nil }
    }

    static func norm(_ w: String) -> String {
        w.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    }

    static func bare(_ w: String) -> String {
        norm(w).folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr"))
            .replacingOccurrences(of: "œ", with: "oe")
    }

    static func compare(right: String, typed: String) -> [(String, Mark)] {
        let a = words(right), b = words(typed)
        let an = a.map(bare), bn = b.map(bare)
        var t = Array(repeating: Array(repeating: 0, count: bn.count + 1), count: an.count + 1)
        for i in stride(from: an.count - 1, through: 0, by: -1) {
            for j in stride(from: bn.count - 1, through: 0, by: -1) {
                t[i][j] = an[i] == bn[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
            }
        }
        var out: [(String, Mark)] = []
        var i = 0, j = 0
        while i < an.count {
            if j < bn.count && an[i] == bn[j] {
                out.append((a[i], norm(a[i]) == norm(b[j]) ? .ok : .accent))
                i += 1; j += 1
            } else if j < bn.count && t[i][j + 1] >= t[i + 1][j] {
                j += 1
            } else {
                out.append((a[i], .missed))
                i += 1
            }
        }
        return out
    }
}

/// Listen once, choose the meaning. Ten sentences, about three minutes.
struct ListeningQuizView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var pool: [Sentence] = []
    @State private var round: [Sentence] = []
    @State private var index = 0
    @State private var options: [String] = []
    @State private var picked: String? = nil
    @State private var score = 0
    @State private var played = false
    @State private var finished = false

    private var current: Sentence? { index < round.count ? round[index] : nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if finished {
                    DrillResult(score: score, total: round.count, restart: start, close: { dismiss() })
                } else if let s = current {
                    ProgressView(value: Double(index), total: Double(max(round.count, 1)))
                    Text("\(index + 1)/\(round.count)").font(.caption).foregroundColor(.secondary)
                    Button {
                        play(s)
                    } label: {
                        Image(systemName: "speaker.wave.3.fill").font(.system(size: 44))
                            .frame(width: 120, height: 120)
                            .background(Circle().fill(Theme.blue.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(played && picked == nil ? .secondary : Theme.blue)
                    .disabled(played && picked == nil)
                    .accessibilityLabel(L("Écouter", "Listen"))
                    Text(picked == nil ? (played ? L("Une seule écoute, comme à l'examen.", "One play only, like in the exam.")
                                                 : L("Touche pour écouter.", "Tap to listen."))
                                       : L("Touche pour réécouter.", "Tap to listen again."))
                        .font(.caption).foregroundColor(.secondary)
                    ForEach(options, id: \.self) { o in
                        Button { choose(o, s) } label: {
                            Text(o).font(.body).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(color(o, s))
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!played || picked != nil)
                        .opacity(played ? 1 : 0.5)
                    }
                    if picked != nil {
                        Text(s.fr).font(.title3.weight(.semibold)).multilineTextAlignment(.center).padding(.top, 4)
                        Button(action: next) {
                            Text(L("Suivant", "Next")).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.blueFill)
                    }
                }
            }
            .padding()
        }
        .navigationTitle(L("Écoute éclair", "Quick listening"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if round.isEmpty { start() } }
        .onDisappear { Speaker.shared.stop() }
    }

    private func color(_ o: String, _ s: Sentence) -> Color {
        guard let p = picked else { return Theme.card }
        if o == s.en { return Theme.green.opacity(0.2) }
        return o == p ? Theme.red.opacity(0.2) : Theme.card
    }

    private func start() {
        pool = SentencePool.sentences(from: store.cards, length: 25...130)
        round = Array(pool.shuffled().prefix(10))
        index = 0
        score = 0
        finished = round.isEmpty
        prepare()
    }

    private func prepare() {
        picked = nil
        played = false
        guard let s = current else { return }
        options = (SentencePool.distractors(for: s, in: pool) + [s.en]).shuffled()
    }

    private func play(_ s: Sentence) {
        played = true
        Speaker.shared.speak(s.fr, language: store.settings.voiceLanguage, rate: store.settings.speechRate)
    }

    private func choose(_ o: String, _ s: Sentence) {
        picked = o
        if o == s.en { score += 1; Haptics.success() } else { Haptics.soft() }
    }

    private func next() {
        index += 1
        if index >= round.count {
            finished = true
            store.logPractice(.listen, id: "quiz", score: score, total: round.count)
        } else {
            prepare()
        }
    }
}

/// Hear a sentence, type it, see exactly which words you missed. Trains the ear and spelling together.
struct DictationView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var round: [Sentence] = []
    @State private var index = 0
    @State private var typed = ""
    @State private var result: [(String, DictationCheck.Mark)]? = nil
    @State private var plays = 0
    @State private var right = 0
    @State private var total = 0
    @State private var finished = false
    @FocusState private var focused: Bool

    private var current: Sentence? { index < round.count ? round[index] : nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if finished {
                    DrillResult(score: right, total: total, unit: L("mots", "words"), restart: start, close: { dismiss() })
                } else if let s = current {
                    ProgressView(value: Double(index), total: Double(max(round.count, 1)))
                    HStack(spacing: 12) {
                        Button { play(s, slow: false) } label: {
                            Label(L("Écouter", "Listen"), systemImage: "speaker.wave.2.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.blueFill)
                        Button { play(s, slow: true) } label: {
                            Label(L("Lentement", "Slowly"), systemImage: "tortoise.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    Text(L("Écoutes : \(plays)", "Plays: \(plays)")).font(.caption).foregroundColor(.secondary)
                    TextField(L("Écris ce que tu entends", "Type what you hear"), text: $typed, axis: .vertical)
                        .lineLimit(2...5)
                        .padding(12)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.sentences)
                        .focused($focused)
                        .disabled(result != nil)
                    if let r = result {
                        VStack(alignment: .leading, spacing: 8) {
                            marked(r).font(.title3)
                            Text(s.en).font(.subheadline).foregroundColor(.secondary)
                            Text(L("Rouge = manqué · orange = accent à corriger", "Red = missed · orange = fix the accent"))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        .cardBackground()
                        Button(action: next) {
                            Text(L("Suivant", "Next")).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.blueFill)
                    } else {
                        Button { check(s) } label: {
                            Text(L("Vérifier", "Check")).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.blueFill)
                        .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .padding()
        }
        .navigationTitle(L("Dictée", "Dictation"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if round.isEmpty { start() } }
        .onDisappear { Speaker.shared.stop() }
    }

    private func marked(_ r: [(String, DictationCheck.Mark)]) -> Text {
        r.enumerated().reduce(Text("")) { acc, item in
            let (word, mark) = item.element
            let space = item.offset == 0 ? "" : " "
            switch mark {
            case .ok: return acc + Text(verbatim: space + word)
            case .accent: return acc + Text(verbatim: space + word).bold().foregroundColor(Theme.amber)
            case .missed: return acc + Text(verbatim: space + word).bold().foregroundColor(Theme.red)
            }
        }
    }

    private func start() {
        round = Array(SentencePool.sentences(from: store.cards, length: 20...75).shuffled().prefix(5))
        index = 0
        right = 0
        total = 0
        finished = round.isEmpty
        prepare()
    }

    private func prepare() {
        typed = ""
        result = nil
        plays = 0
    }

    private func play(_ s: Sentence, slow: Bool) {
        plays += 1
        Speaker.shared.speak(s.fr, language: store.settings.voiceLanguage,
                             rate: slow ? max(0.3, store.settings.speechRate * 0.7) : store.settings.speechRate)
    }

    private func check(_ s: Sentence) {
        focused = false
        let r = DictationCheck.compare(right: s.fr, typed: typed)
        result = r
        right += r.filter { $0.1 == .ok }.count
        total += r.count
        if r.allSatisfy({ $0.1 == .ok }) { Haptics.success() } else { Haptics.soft() }
    }

    private func next() {
        index += 1
        if index >= round.count {
            finished = true
            store.logPractice(.listen, id: "dictation", score: right, total: total)
        } else {
            prepare()
        }
    }
}

struct DrillResult: View {
    let score: Int
    let total: Int
    var unit: String = ""
    let restart: () -> Void
    let close: () -> Void

    var body: some View {
        let pct = total > 0 ? score * 100 / total : 0
        VStack(spacing: 16) {
            Text(pct >= 80 ? "🎉" : "💪").font(.system(size: 64))
            Text("\(score)/\(total) \(unit)").font(.largeTitle.weight(.bold)).monospacedDigit()
            Text(pct >= 80 ? L("Très bien. Augmente la vitesse de la voix dans Réglages pour progresser.", "Very good. Raise the voice speed in Settings to keep improving.")
                           : L("Continue : quelques minutes par jour font la différence.", "Keep going: a few minutes a day make the difference."))
                .multilineTextAlignment(.center).foregroundColor(.secondary)
            Button(action: restart) {
                Text(L("Encore une série", "Another round")).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.blueFill)
            Button(L("Terminer", "Done"), action: close).buttonStyle(.bordered)
        }
        .padding(.top, 40)
    }
}

/// What cards alone can't train: a small weekly target for each exam skill.
struct WeekCard: View {
    @EnvironmentObject var store: Store

    private let goals: [(Store.Skill, String, Int)] = [(.listen, "🎧", 5), (.read, "📖", 2), (.speak, "🗣️", 2), (.write, "✍️", 1)]

    private func name(_ s: Store.Skill) -> String {
        switch s {
        case .listen: return L("Écoute", "Listening")
        case .read: return L("Lecture", "Reading")
        case .speak: return L("Oral", "Speaking")
        case .write: return L("Écrit", "Writing")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Cette semaine", "This week")).font(.headline)
            HStack(spacing: 8) {
                ForEach(goals, id: \.0) { g in
                    let done = store.practiceThisWeek(g.0)
                    VStack(spacing: 3) {
                        Text(g.1).font(.title3)
                        Text("\(done)/\(g.2)").font(.subheadline.weight(.bold)).monospacedDigit()
                            .foregroundColor(done >= g.2 ? Theme.green : .primary)
                        Text(name(g.0)).font(.caption2).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background((done >= g.2 ? Theme.green : Theme.blue).opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .cardBackground()
    }
}

/// Everything written or said so far, to compare with today's level.
struct PracticeHistoryView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let items = store.data.practice.filter { $0.text != nil }.sorted { $0.date > $1.date }
        List {
            if items.isEmpty {
                Text(L("Tes textes et transcriptions apparaîtront ici.", "Your texts and transcripts will appear here."))
                    .foregroundColor(.secondary)
            }
            ForEach(items) { e in
                NavigationLink {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if let p = e.prompt { Text(p).font(.headline) }
                            Text(e.text ?? "").textSelection(.enabled).cardBackground()
                            AnalysisCard(analysis: TextAnalysis(e.text ?? ""))
                            Button {
                                UIPasteboard.general.string = (e.prompt.map { $0 + "\n\n" } ?? "") + (e.text ?? "")
                            } label: { Label(L("Copier", "Copy"), systemImage: "doc.on.doc") }
                                .buttonStyle(.bordered)
                        }
                        .padding()
                    }
                    .navigationTitle(e.date.formatted(date: .abbreviated, time: .omitted))
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text((e.skill == "write" ? "✍️ " : "🗣️ ") + (e.prompt ?? e.taskID)).lineLimit(2)
                        Text("\(e.date.formatted(date: .abbreviated, time: .omitted)) · \(e.words ?? 0) " + L("mots", "words"))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            .onDelete { idx in idx.map { items[$0] }.forEach { store.deletePractice($0) } }
        }
        .navigationTitle(L("Mes productions", "My answers"))
    }
}

/// Keeps the screen on while listening, speaking or waiting.
struct KeepAwake: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

extension View {
    func keepAwake() -> some View { modifier(KeepAwake()) }
}
