import SwiftUI
import UIKit

struct PracticeView: View {
    @EnvironmentObject var store: Store

    private var orderedExams: [String] {
        switch store.settings.examType {
        case .tef: return ["TEF Canada", "TCF Canada"]
        default: return ["TCF Canada", "TEF Canada"]
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    WeekCard()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section(L("⚡️ 3 minutes d'écoute", "⚡️ 3 minutes of listening")) {
                    NavigationLink { ListeningQuizView() } label: {
                        drillRow("👂", L("Écoute éclair", "Quick listening"), L("10 phrases, une seule écoute, trouve le sens", "10 sentences, one play each, pick the meaning"))
                    }
                    NavigationLink { DictationView() } label: {
                        drillRow("✏️", L("Dictée", "Dictation"), L("5 phrases à écrire : tu vois chaque mot manqué", "5 sentences to type: see every word you missed"))
                    }
                }
                Section {
                    NCLCTargetCard(exam: store.settings.examType)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section(L("🎧 Documents d'examen · Écoute", "🎧 Exam-style documents · Listening")) {
                    ForEach(ComprehensionData.listening) { item in
                        NavigationLink { ComprehensionView(item: item) } label: { CompRow(item: item) }
                    }
                }
                Section(L("📖 Documents d'examen · Lecture", "📖 Exam-style documents · Reading")) {
                    ForEach(ComprehensionData.reading) { item in
                        NavigationLink { ComprehensionView(item: item) } label: { CompRow(item: item) }
                    }
                }
                ForEach(orderedExams, id: \.self) { exam in
                    Section(L("\(exam) · Oral", "\(exam) · Speaking")) {
                        ForEach(PracticeData.tasks.filter { $0.exam == exam && $0.skill == .oral }) { t in
                            NavigationLink { OralTaskView(task: t) } label: { TaskRow(task: t) }
                        }
                    }
                    Section(L("\(exam) · Écrit", "\(exam) · Writing")) {
                        ForEach(PracticeData.tasks.filter { $0.exam == exam && $0.skill == .ecrit }) { t in
                            NavigationLink { WritingTaskView(task: t) } label: { TaskRow(task: t) }
                        }
                    }
                }
            }
            .navigationTitle(L("Examen", "Exam"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink { PracticeHistoryView() } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityLabel(L("Mes productions", "My answers"))
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func drillRow(_ emoji: String, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 12) {
            Text(emoji).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(sub).font(.caption).foregroundColor(.secondary)
            }
        }
    }
}

struct CompRow: View {
    let item: CompItem
    var body: some View {
        let best = UserDefaults.standard.object(forKey: "comp-\(item.id)") as? Int
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.headline)
                Text("\(item.level) · \(item.questions.count) " + L("questions", "questions")).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            if let b = best {
                Text("\(b)/\(item.questions.count)")
                    .font(.caption.weight(.bold))
                    .foregroundColor(b == item.questions.count ? Theme.green : Theme.amber)
            }
        }
    }
}

struct TaskRow: View {
    let task: PracticeTask
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(task.title).font(.headline)
            Text(task.summary).font(.caption).foregroundColor(.secondary)
            Text(detail).font(.caption2.weight(.semibold)).foregroundColor(Theme.blue)
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        if task.skill == .oral {
            let prep = task.prepSeconds > 0 ? L("préparation \(TimeFmt.mmss(task.prepSeconds)) · ", "prep \(TimeFmt.mmss(task.prepSeconds)) · ") : ""
            return L("⏱ \(prep)parole \(TimeFmt.mmss(task.talkSeconds))", "⏱ \(prep)speaking \(TimeFmt.mmss(task.talkSeconds))")
        }
        let words = task.maxWords > 0 ? L("\(task.minWords)–\(task.maxWords) mots", "\(task.minWords)–\(task.maxWords) words") : L("\(task.minWords) mots minimum", "\(task.minWords) words minimum")
        return "✍️ \(words) · ~\(task.suggestedMinutes) min"
    }
}

enum TimeFmt {
    static func mmss(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }
}

// MARK: - Oral

struct OralTaskView: View {
    let task: PracticeTask
    @StateObject private var recorder = Recorder()
    @StateObject private var transcriber = Transcriber()
    @EnvironmentObject var store: Store
    @State private var spokenSeconds = 0
    @State private var loggedID: String? = nil
    @State private var promptIndex = 0
    @State private var phase: TimerPhase = .idle
    @State private var remaining = 0
    @State private var didPickPrompt = false
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    enum TimerPhase { case idle, prep, talk, done }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Sujet", "Topic")).font(.caption).foregroundColor(.secondary)
                    Text(task.prompts[promptIndex]).font(.title3.weight(.semibold))
                    Button {
                        nextPrompt()
                    } label: {
                        Label(L("Autre sujet", "Another topic"), systemImage: "shuffle")
                    }
                    .buttonStyle(.bordered)
                    .disabled(phase == .prep || phase == .talk)
                }
                .cardBackground()

                timerCard
                recorderCard

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Conseils", "Tips")).font(.headline)
                    ForEach(task.tips, id: \.self) { Text("• \($0)").font(.subheadline) }
                }
                .cardBackground()

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Phrases utiles", "Useful phrases")).font(.headline)
                    ForEach(task.phrases, id: \.self) { p in
                        HStack {
                            Text(p).font(.subheadline)
                            Spacer()
                            SpeakButton(text: p, small: true)
                        }
                    }
                }
                .cardBackground()
            }
            .padding()
        }
        .navigationTitle(task.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !didPickPrompt {
                promptIndex = Int.random(in: 0..<task.prompts.count)
                didPickPrompt = true
            }
        }
        .onReceive(ticker) { _ in tick() }
        .keepAwake()
        .onChange(of: transcriber.text) { t in
            guard !t.isEmpty else { return }
            store.attachTranscript(t, words: TextAnalysis(t).words, to: loggedID)
        }
        .onDisappear {
            recorder.stopRecording()
            recorder.stopPlaying()
        }
    }

    private var timerCard: some View {
        VStack(spacing: 12) {
            Text(phaseTitle).font(.headline).foregroundColor(phaseColor)
            Text(TimeFmt.mmss(phase == .idle ? (task.prepSeconds > 0 ? task.prepSeconds : task.talkSeconds) : remaining))
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 12) {
                if phase == .idle || phase == .done {
                    Button {
                        begin()
                    } label: {
                        Label(phase == .done ? L("Recommencer", "Restart") : L("Démarrer", "Start"), systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.blueFill)
                } else {
                    if phase == .prep {
                        Button {
                            startTalk()
                        } label: {
                            Label(L("Je suis prêt", "I'm ready"), systemImage: "forward.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    Button(role: .destructive) {
                        finish()
                    } label: {
                        Label(L("Arrêter", "Stop"), systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .cardBackground()
    }

    private var recorderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Enregistre-toi", "Record yourself")).font(.headline)
            Text(L("L'enregistrement démarre tout seul quand tu commences à parler. Réécoute-toi : c'est le meilleur moyen de repérer tes erreurs.", "Recording starts automatically when you start speaking. Listen back: it's the best way to spot your mistakes."))
                .font(.caption)
                .foregroundColor(.secondary)
            HStack(spacing: 12) {
                Button {
                    recorder.toggleRecording()
                } label: {
                    Label(recorder.isRecording ? "Stop" : L("Enregistrer", "Record"),
                          systemImage: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.red)
                Button {
                    recorder.togglePlay()
                } label: {
                    Label(recorder.isPlaying ? L("Pause", "Pause") : L("Réécouter", "Play back"),
                          systemImage: recorder.isPlaying ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!recorder.hasRecording || recorder.isRecording)
            }
            if recorder.permissionDenied {
                Text(L("Micro refusé : autorise-le dans Réglages iPhone › Élan.", "Microphone denied: allow it in iPhone Settings › Élan.")).font(.caption).foregroundColor(Theme.red)
            }
            if recorder.hasRecording && !recorder.isRecording {
                Button {
                    transcriber.transcribe(url: recorder.url, locale: store.settings.voiceLanguage)
                } label: {
                    Label(transcriber.working ? L("Transcription…", "Transcribing…") : L("📝 Transcrire et analyser ma réponse", "📝 Transcribe & check my answer"),
                          systemImage: "text.bubble")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(transcriber.working)
            }
            if let e = transcriber.error {
                Text(e).font(.caption).foregroundColor(Theme.red)
            }
            if !transcriber.text.isEmpty {
                Text(transcriber.text)
                    .font(.subheadline)
                    .padding(10)
                    .background(Color(uiColor: .tertiarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                AnalysisCard(analysis: TextAnalysis(transcriber.text), title: L("Analyse de ta réponse orale", "Check of your spoken answer"),
                             minutes: spokenSeconds > 0 ? Double(spokenSeconds) / 60 : nil)
                Text(transcriber.onDevice ? L("Transcrit sur ton iPhone.", "Transcribed on your iPhone.")
                                          : L("Transcrit par les serveurs d'Apple (environ 1 minute maximum) : la suite peut manquer.",
                                              "Transcribed by Apple's servers (about 1 minute at most): the rest may be missing."))
                    .font(.caption).foregroundColor(.secondary)
                Text(L("Repère : un débit naturel tourne autour de 100–150 mots/min. Copie la transcription dans Claude pour une correction détaillée.",
                       "Benchmark: natural speech is around 100–150 words/min. Paste the transcript into Claude for a detailed correction."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .cardBackground()
    }

    private var phaseTitle: String {
        switch phase {
        case .idle: return task.prepSeconds > 0 ? L("Préparation puis parole", "Preparation, then speaking") : L("Temps de parole", "Speaking time")
        case .prep: return L("Préparation : prends des notes", "Preparation: take notes")
        case .talk: return L("Parle ! 🎙️", "Speak! 🎙️")
        case .done: return L("Terminé ✅", "Finished ✅")
        }
    }

    private var phaseColor: Color {
        switch phase {
        case .prep: return Theme.amber
        case .talk: return Theme.red
        case .done: return Theme.green
        case .idle: return .primary
        }
    }

    private func nextPrompt() {
        guard task.prompts.count > 1 else { return }
        var n = promptIndex
        while n == promptIndex { n = Int.random(in: 0..<task.prompts.count) }
        promptIndex = n
    }

    private func begin() {
        if task.prepSeconds > 0 {
            phase = .prep
            remaining = task.prepSeconds
        } else {
            startTalk()
        }
    }

    private func startTalk() {
        phase = .talk
        remaining = task.talkSeconds
        Haptics.tap()
        if !recorder.isRecording { recorder.startRecording() }
    }

    private func finish() {
        if phase == .talk {
            spokenSeconds = task.talkSeconds - remaining
            // Counts as a real exercise from 30 seconds of speech.
            if spokenSeconds >= 30 { loggedID = store.logPractice(.speak, id: task.id, prompt: task.prompts[promptIndex]) }
        }
        phase = .done
        recorder.stopRecording()
        Haptics.success()
    }

    private func tick() {
        guard phase == .prep || phase == .talk else { return }
        if remaining > 0 { remaining -= 1 }
        if remaining == 30 && phase == .talk { Haptics.soft() }
        if remaining == 0 {
            if phase == .prep { startTalk() } else { finish() }
        }
    }
}

// MARK: - Writing

struct WritingTaskView: View {
    @EnvironmentObject var store: Store
    let task: PracticeTask
    @State private var savedNote = false
    @AppStorage private var text: String
    @State private var promptIndex = 0
    @State private var running = false
    @State private var elapsed = 0
    @State private var checks: Set<Int> = []
    @State private var copied = false
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(task: PracticeTask) {
        self.task = task
        _text = AppStorage(wrappedValue: "", "draft-\(task.id)")
        _promptIndex = State(initialValue: UserDefaults.standard.integer(forKey: "prompt-\(task.id)") % max(task.prompts.count, 1))
    }

    private var wordCount: Int {
        text.components(separatedBy: CharacterSet.whitespacesAndNewlines).filter { word in
            word.rangeOfCharacter(from: CharacterSet.letters.union(CharacterSet.decimalDigits)) != nil
        }.count
    }

    private var countColor: Color {
        if wordCount < task.minWords { return Theme.amber }
        if task.maxWords > 0 && wordCount > task.maxWords { return Theme.red }
        return Theme.green
    }

    private let checklist = [
        L("J'ai répondu à TOUS les points de la consigne", "I answered EVERY point of the task"),
        L("Registre cohérent (tu OU vous) du début à la fin", "Consistent register (tu OR vous) from start to finish"),
        L("Des connecteurs variés (de plus, cependant, donc…)", "Varied connectors (de plus, cependant, donc…)"),
        L("Accords vérifiés (-e, -s, participes passés)", "Agreements checked (-e, -s, past participles)"),
        L("Accents et majuscules vérifiés", "Accents and capitals checked"),
        L("Plusieurs temps verbaux bien utilisés", "Several tenses used correctly"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Sujet", "Topic")).font(.caption).foregroundColor(.secondary)
                    Text(task.prompts[promptIndex]).font(.headline)
                    Button {
                        nextPrompt()
                    } label: {
                        Label(L("Autre sujet", "Another topic"), systemImage: "shuffle")
                    }
                    .buttonStyle(.bordered)
                }
                .cardBackground()

                HStack {
                    Text(L("\(wordCount) mots", "\(wordCount) words"))
                        .font(.headline)
                        .foregroundColor(countColor)
                    Text(task.maxWords > 0 ? "(\(task.minWords)–\(task.maxWords))" : L("(min. \(task.minWords))", "(min. \(task.minWords))"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button {
                        running.toggle()
                    } label: {
                        Label("\(TimeFmt.mmss(elapsed)) / \(task.suggestedMinutes):00",
                              systemImage: running ? "pause.fill" : "timer")
                            .font(.subheadline.monospacedDigit())
                    }
                    .buttonStyle(.bordered)
                }

                TextEditor(text: $text)
                    .frame(minHeight: 260)
                    .padding(8)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                if task.maxWords > 0 && wordCount > 0 && (wordCount < task.minWords || wordCount > task.maxWords) {
                    Text(L("⚠️ TCF : reste entre \(task.minWords) et \(task.maxWords) mots. Hors de ces limites, ta copie peut être notée « A1 non atteint ».",
                           "⚠️ TCF: stay between \(task.minWords) and \(task.maxWords) words. Outside these limits your paper may be graded « A1 non atteint » (below A1)."))
                        .font(.footnote.weight(.semibold)).foregroundColor(Theme.amber)
                }
                if wordCount >= 20 {
                    AnalysisCard(analysis: TextAnalysis(text))
                }

                Button {
                    store.logPractice(.write, id: task.id, words: wordCount, text: text, prompt: task.prompts[promptIndex])
                    savedNote = true
                    running = false
                    Haptics.success()
                } label: {
                    Label(savedNote ? L("Enregistré dans Mes productions ✓", "Saved in My answers ✓") : L("J'ai fini : enregistrer", "I'm done: save it"),
                          systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.blueFill)
                .disabled(wordCount < 20 || savedNote)
                .onChange(of: text) { _ in savedNote = false }

                HStack {
                    Button {
                        UIPasteboard.general.string = text
                        copied = true
                    } label: {
                        Label(copied ? L("Copié ✓", "Copied ✓") : L("Copier le texte", "Copy text"), systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Button(role: .destructive) {
                        text = ""
                        elapsed = 0
                        running = false
                        checks = []
                    } label: {
                        Label(L("Effacer", "Erase"), systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                }
                Text(L("Astuce : copie ton texte et colle-le dans Claude avec « Corrige mon texte TCF/TEF et donne-moi un niveau NCLC estimé ».", "Tip: copy your text and paste it into Claude with \"Correct my TCF/TEF text and estimate my CLB level\"."))
                    .font(.caption)
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Relecture avant de rendre", "Check before submitting")).font(.headline)
                    ForEach(Array(checklist.enumerated()), id: \.offset) { i, item in
                        Button {
                            if checks.contains(i) { checks.remove(i) } else { checks.insert(i) }
                        } label: {
                            HStack(alignment: .top) {
                                Image(systemName: checks.contains(i) ? "checkmark.square.fill" : "square")
                                    .foregroundColor(checks.contains(i) ? Theme.green : .secondary)
                                Text(item).foregroundColor(.primary).multilineTextAlignment(.leading)
                            }
                            .font(.subheadline)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .cardBackground()

                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Conseils", "Tips")).font(.headline)
                    ForEach(task.tips, id: \.self) { Text("• \($0)").font(.subheadline) }
                    Text(L("Phrases utiles", "Useful phrases")).font(.headline).padding(.top, 6)
                    ForEach(task.phrases, id: \.self) { Text("• \($0)").font(.subheadline) }
                }
                .cardBackground()
            }
            .padding()
        }
        .navigationTitle(task.title)
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(ticker) { _ in
            if running { elapsed += 1 }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("OK") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }

    private func nextPrompt() {
        guard task.prompts.count > 1 else { return }
        promptIndex = (promptIndex + 1) % task.prompts.count
        UserDefaults.standard.set(promptIndex, forKey: "prompt-\(task.id)")
    }
}
