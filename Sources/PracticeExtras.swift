import Foundation
import Speech
import SwiftUI

// MARK: - Text analysis (writing + transcribed speech)

struct TextAnalysis {
    let words: Int
    let sentences: Int
    let paragraphs: Int
    let connectors: [String]
    let repeated: [(String, Int)]
    let mixesTuVous: Bool

    static let connectorList = [
        "cependant", "pourtant", "toutefois", "néanmoins", "en revanche", "par contre", "de plus", "en outre",
        "par ailleurs", "d'ailleurs", "donc", "par conséquent", "c'est pourquoi", "ainsi", "en effet", "car",
        "puisque", "étant donné que", "grâce à", "à cause de", "bien que", "même si", "malgré", "certes",
        "alors que", "tandis que", "afin de", "afin que", "pour que", "tout d'abord", "ensuite", "enfin",
        "en conclusion", "pour conclure", "en somme", "bref", "d'une part", "d'autre part", "non seulement",
        "par exemple", "notamment", "autrement dit", "quant à", "en ce qui concerne", "à mon avis", "selon moi",
        "il est vrai que", "pour toutes ces raisons", "contrairement à", "au lieu de", "dans le but de",
    ]

    init(_ raw: String) {
        let text = raw.replacingOccurrences(of: "’", with: "'")
        let lower = " " + text.lowercased()
            .replacingOccurrences(of: "[\\n,.;:!?«»()\"]", with: " ", options: .regularExpression) + " "
        let tokens = text.lowercased().components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'-")).inverted)
            .filter { !$0.isEmpty }
        words = text.components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .filter { $0.rangeOfCharacter(from: CharacterSet.letters.union(.decimalDigits)) != nil }.count
        sentences = text.components(separatedBy: CharacterSet(charactersIn: ".!?"))
            .filter { $0.trimmingCharacters(in: .whitespacesAndNewlines).count > 2 }.count
        paragraphs = text.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        connectors = TextAnalysis.connectorList.filter { lower.contains(" " + $0 + " ") || lower.contains(" " + $0 + "'") }
        var counts: [String: Int] = [:]
        for t in tokens where t.count >= 6 { counts[t, default: 0] += 1 }
        repeated = counts.filter { $0.value >= 3 }.sorted { $0.value > $1.value }.prefix(5).map { ($0.key, $0.value) }
        let tu = [" tu ", " te ", " t'", " ton ", " ta ", " tes ", " toi "].contains { lower.contains($0) }
        let vous = [" vous ", " votre ", " vos "].contains { lower.contains($0) }
        mixesTuVous = tu && vous
    }
}

struct AnalysisCard: View {
    let analysis: TextAnalysis
    var title: String = L("Analyse automatique", "Automatic check")
    var minutes: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            HStack(spacing: 10) {
                StatBox(value: "\(analysis.words)", label: L("mots", "words"), color: Theme.blue)
                StatBox(value: "\(analysis.connectors.count)", label: L("connecteurs", "connectors"),
                        color: analysis.connectors.count >= 4 ? Theme.green : Theme.amber)
                if let m = minutes, m > 0 {
                    StatBox(value: "\(Int(Double(analysis.words) / m))", label: L("mots/min", "words/min"), color: Theme.purple)
                } else {
                    StatBox(value: "\(analysis.paragraphs)", label: L("paragraphes", "paragraphs"), color: Theme.purple)
                }
            }
            if analysis.connectors.isEmpty {
                Text(L("⚠️ Aucun connecteur repéré : ajoute « de plus », « cependant », « par conséquent »…",
                       "⚠️ No connectors found: add « de plus », « cependant », « par conséquent »…"))
                    .font(.subheadline).foregroundColor(Theme.amber)
            } else {
                Text(L("✅ Connecteurs : ", "✅ Connectors: ") + analysis.connectors.joined(separator: ", "))
                    .font(.subheadline)
                if analysis.connectors.count < 4 {
                    Text(L("Vise au moins 4 connecteurs de familles différentes (cause, opposition, addition, conclusion).",
                           "Aim for at least 4 connectors from different families (cause, contrast, addition, conclusion)."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            if analysis.mixesTuVous {
                Text(L("⚠️ Tu mélanges « tu » et « vous » : garde un seul registre.", "⚠️ You mix « tu » and « vous »: keep one register."))
                    .font(.subheadline).foregroundColor(Theme.red)
            }
            if !analysis.repeated.isEmpty {
                Text(L("🔁 Mots répétés : ", "🔁 Repeated words: ") + analysis.repeated.map { "\($0.0) ×\($0.1)" }.joined(separator: ", ")
                     + L(" → varie avec des synonymes.", " → vary with synonyms."))
                    .font(.subheadline)
            }
        }
        .cardBackground()
    }
}

// MARK: - Speech-to-text for the oral practice (on the recording)

final class Transcriber: ObservableObject {
    @Published var text: String = ""
    @Published var working = false
    @Published var error: String? = nil
    private var task: SFSpeechRecognitionTask?

    func transcribe(url: URL, locale: String) {
        error = nil
        text = ""
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.error = L("Autorise la reconnaissance vocale dans Réglages iPhone › Élan.", "Allow speech recognition in iPhone Settings › Élan.")
                    return
                }
                guard let rec = SFSpeechRecognizer(locale: Locale(identifier: locale)) ?? SFSpeechRecognizer(locale: Locale(identifier: "fr-FR")),
                      rec.isAvailable else {
                    self.error = L("Reconnaissance vocale indisponible pour le moment.", "Speech recognition isn't available right now.")
                    return
                }
                let req = SFSpeechURLRecognitionRequest(url: url)
                req.shouldReportPartialResults = false
                self.working = true
                self.task = rec.recognitionTask(with: req) { result, err in
                    DispatchQueue.main.async {
                        if let r = result, r.isFinal {
                            self.text = r.bestTranscription.formattedString
                            self.working = false
                        } else if let e = err {
                            self.working = false
                            if self.text.isEmpty { self.error = e.localizedDescription }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - CLB 7 targets (IRCC equivalency charts)

struct NCLCTargetCard: View {
    let exam: ExamType

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("🎯 Objectif NCLC 7 : scores à viser", "🎯 CLB 7 target: scores to aim for")).font(.headline)
            if exam != .tef { row("TCF Canada", [("CO", "458–502"), ("CE", "453–498"), ("EE", "10–11"), ("EO", "10–11")]) }
            if exam != .tcf { row("TEF Canada", [("CO", "249–279"), ("CE", "207–232"), ("EE", "310–348"), ("EO", "310–348")]) }
            Text(L("CO = compréhension orale · CE = écrite · EE = expression écrite · EO = orale. NCLC 7 est exigé dans CHACUNE des 4 compétences. TEF : « Équivalence ancien score » utilisée par Entrée express. Source : IRCC, tableaux d'équivalence.",
                   "CO = listening · CE = reading · EE = writing · EO = speaking. CLB 7 is required in EACH of the 4 skills. TEF: the \"Équivalence ancien score\" used by Express Entry. Source: IRCC equivalency charts."))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .cardBackground()
    }

    private func row(_ name: String, _ cells: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.subheadline.weight(.bold))
            HStack(spacing: 6) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, c in
                    VStack(spacing: 2) {
                        Text(c.0).font(.caption2.weight(.bold)).foregroundColor(Theme.blue)
                        Text(c.1).font(.caption.monospacedDigit())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Theme.blue.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }
}

// MARK: - Listening / reading practice

struct ComprehensionView: View {
    @EnvironmentObject var store: Store
    let item: CompItem
    @State private var picked: [Int: Int] = [:]
    @State private var plays = 0
    @State private var showText = false

    private var done: Bool { picked.count == item.questions.count }
    private var score: Int { item.questions.indices.filter { picked[$0] == item.questions[$0].answer }.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Pill(text: "\(item.level) · " + (item.kind == .listen ? L("Écoute", "Listening") : L("Lecture", "Reading")), color: Theme.purple)
                    Text(item.context).font(.subheadline).foregroundColor(.secondary)
                }
                if item.kind == .listen {
                    VStack(spacing: 10) {
                        Button {
                            plays += 1
                            Speaker.shared.speak(item.text, language: store.settings.voiceLanguage, rate: store.settings.speechRate)
                        } label: {
                            Label(plays == 0 ? L("▶︎ Écouter le document", "▶︎ Play the recording") : L("↻ Réécouter", "↻ Play again"),
                                  systemImage: "speaker.wave.3.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        Text(L("Écoutes : \(plays) · À l'examen, tu n'entends le document qu'une seule fois.",
                               "Plays: \(plays) · In the exam you hear it only once."))
                            .font(.caption)
                            .foregroundColor(plays > 1 ? Theme.amber : .secondary)
                        if done {
                            Button(showText ? L("Masquer la transcription", "Hide transcript") : L("Voir la transcription", "Show transcript")) {
                                showText.toggle()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .cardBackground()
                }
                if item.kind == .read || showText {
                    Text(item.text)
                        .font(.body)
                        .cardBackground()
                }
                ForEach(Array(item.questions.enumerated()), id: \.offset) { qi, q in
                    QuestionBlock(question: q, picked: picked[qi]) { choice in
                        if picked[qi] == nil {
                            picked[qi] = choice
                            if choice == q.answer { Haptics.success() } else { Haptics.soft() }
                            if picked.count == item.questions.count {
                                UserDefaults.standard.set(score, forKey: "comp-\(item.id)")
                            }
                        }
                    }
                }
                if done {
                    Text(L("Score : \(score)/\(item.questions.count)", "Score: \(score)/\(item.questions.count)"))
                        .font(.title3.weight(.bold))
                        .foregroundColor(score == item.questions.count ? Theme.green : Theme.amber)
                        .frame(maxWidth: .infinity)
                    Button(L("Recommencer", "Try again")) {
                        picked = [:]
                        plays = 0
                        showText = false
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding()
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { Speaker.shared.stop() }
    }
}

struct QuestionBlock: View {
    let question: CompQuestion
    let picked: Int?
    let choose: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question.prompt).font(.headline)
            ForEach(Array(question.options.enumerated()), id: \.offset) { i, opt in
                Button {
                    choose(i)
                } label: {
                    HStack {
                        Text(opt).foregroundColor(.primary).multilineTextAlignment(.leading)
                        Spacer()
                        if let p = picked {
                            if i == question.answer {
                                Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.green)
                            } else if i == p {
                                Image(systemName: "xmark.circle.fill").foregroundColor(Theme.red)
                            }
                        }
                    }
                    .padding(12)
                    .background(background(for: i))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(picked != nil)
            }
            if picked != nil {
                Text("💡 " + question.why).font(.subheadline).foregroundColor(.secondary)
            }
        }
        .cardBackground()
    }

    private func background(for i: Int) -> Color {
        guard let p = picked else { return Color(uiColor: .tertiarySystemBackground) }
        if i == question.answer { return Theme.green.opacity(0.15) }
        if i == p { return Theme.red.opacity(0.15) }
        return Color(uiColor: .tertiarySystemBackground)
    }
}
