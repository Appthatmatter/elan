import SwiftUI

/// The listening or reading part of a session: the best next document, or a new one, or a dictation.
struct InputView: View {
    @EnvironmentObject var coach: Coach
    let module: Module
    let done: () -> Void
    @State private var doc: Doc?
    @State private var making = false
    @State private var error: String?
    @State private var dictation = false

    var body: some View {
        Group {
            if let doc { DocView(doc: doc, done: done).id(doc.id) }
            else if dictation { DictationView(done: done) }
            else {
                Column {
                    Title(text: module.label)
                    if making { Waiting(text: "Claude is writing a new document at your level, then checking its own questions…") }
                    if let error {
                        Problem(error)
                        HStack { Button("Try again", action: make); if module == .listen { Button("Do a dictation instead") { dictation = true } }; Button("Skip", action: done) }
                    }
                }
            }
        }
        .onAppear {
            guard doc == nil, !dictation, !making else { return }
            if let d = coach.nextDoc(module) { doc = d } else if coach.ready { make() } else if module == .listen { dictation = true } else { error = "You've read every built-in document. Connect Claude in Settings to get new ones." }
        }
    }

    private func make() {
        making = true
        error = nil
        Task {
            do { doc = try await coach.makeDoc(module) } catch { self.error = error.localizedDescription }
            making = false
        }
    }
}

struct DocView: View {
    @EnvironmentObject var coach: Coach
    let doc: Doc
    var testing = false
    let done: () -> Void
    @State private var answers: [Int: Int] = [:]
    @State private var checked = false
    @State private var plays = 0
    @ObservedObject private var speaker = Speaker.shared

    var body: some View {
        Column {
            Title(text: doc.title, sub: doc.context)
            if doc.module == .listen {
                HStack(spacing: 14) {
                    BigButton(plays == 0 ? "Play" : checked ? "Play again" : "Played once, like in the exam", key: nil) {
                        plays += 1
                        speaker.say(doc.text, language: coach.saved.prefs.voice, rate: coach.saved.prefs.rate)
                    }.disabled(speaker.talking || (plays > 0 && !checked)).accessibilityIdentifier("play")
                    if speaker.talking { ProgressView().controlSize(.small) }
                    Text(plays == 0 ? "Read the questions first." : "").foregroundStyle(.secondary)
                }
                if checked { Text(doc.text).french(18).textSelection(.enabled).panel() }
            } else {
                Text(doc.text).french(19).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).panel()
            }
            ForEach(Array(doc.questions.enumerated()), id: \.offset) { i, q in
                VStack(alignment: .leading, spacing: 9) {
                    Text("\(i + 1). \(q.prompt)").french(18).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(q.options.enumerated()), id: \.offset) { j, o in
                        Button { answers[i] = j } label: {
                            HStack {
                                Image(systemName: answers[i] == j ? "largecircle.fill.circle" : "circle").foregroundStyle(answers[i] == j ? Theme.blue : .secondary)
                                Text(o).french(17).multilineTextAlignment(.leading)
                                Spacer()
                                if checked, j == q.answer { Image(systemName: "checkmark").foregroundStyle(Theme.green) }
                                if checked, answers[i] == j, j != q.answer { Image(systemName: "xmark").foregroundStyle(Theme.red) }
                            }.padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(checked).accessibilityIdentifier("q\(i)-\(j)")
                    }
                    if checked { Text(q.why).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        AskClaude(about: "Document: \(doc.text)\nQuestion: \(q.prompt)\nRight answer: \(q.options[q.answer])\nReason: \(q.why)") }
                }.padding(.vertical, 4)
            }
            if checked {
                let r = doc.questions.indices.filter { answers[$0] == doc.questions[$0].answer }.count
                Text("\(r) of \(doc.questions.count) right").font(.title3.bold())
                if doc.module == .listen, r < doc.questions.count { Text("Play it again and follow the text: find the words you missed.").foregroundStyle(.secondary) }
                BigButton("Continue", action: done)
            } else {
                HStack {
                    BigButton(testing ? "Next" : "Check", key: nil, action: check).disabled(doc.module == .listen && plays == 0).accessibilityIdentifier("check-doc")
                    if answers.count < doc.questions.count { Text("Empty answers count as wrong.").foregroundStyle(.secondary) }
                }
            }
            if doc.generated { Text("Written by Claude for you. Voice: your Mac's.").font(.callout).foregroundStyle(.secondary) }
        }
        .timed()
        .onDisappear { speaker.stop() }
    }

    private func check() {
        speaker.stop()
        for (i, q) in doc.questions.enumerated() { coach.answered(doc, q, right: answers[i] == q.answer) }
        if testing { done() } else { checked = true }
    }
}

struct DocListView: View {
    @EnvironmentObject var coach: Coach
    let module: Module
    @State private var running: Doc?
    @State private var session = false
    @State private var making = false
    @State private var dictation = false
    @State private var error: String?

    var body: some View {
        if let d = running { DocView(doc: d) { running = nil }.id(d.id) }
        else if dictation { DictationView { dictation = false } }
        else {
            Column {
                Title(text: module.label, sub: module == .listen ? "You hear it once, like in the exam." : "Read, answer, then see the proof in the text.")
                if making { Waiting(text: "Claude is writing a new document at your level, then checking its own questions…") } else {
                    HStack(spacing: 14) {
                        if let d = coach.nextDoc(module) { BigButton("Next document") { running = d }.accessibilityIdentifier("next-doc") }
                        Menu("New document about…") {
                            Button("Surprise me") { make(nil) }
                            Divider()
                            ForEach(Coach.topics, id: \.self) { t in Button(t.prefix(1).uppercased() + t.dropFirst()) { make(t) } }
                        }.disabled(!coach.ready).controlSize(.large).fixedSize()
                        if module == .listen { Button("Dictation") { dictation = true }.controlSize(.large).accessibilityIdentifier("dictation") }
                    }
                }
                if let error { Problem(error) }
                VStack(alignment: .leading, spacing: 8) {
                    Text("The real thing, free").font(.headline)
                    Text(module == .listen ? "Your Mac's voice is clearer than the exam. Listen to real people every day too." : "Read real news too, a few minutes a day.").foregroundStyle(.secondary)
                    Link("RFI: Le français facile (daily news, with text)", destination: URL(string: "https://francaisfacile.rfi.fr")!)
                    Link("TV5MONDE: free TCF practice", destination: URL(string: "https://apprendre.tv5monde.com")!)
                }.panel()
                let done = Dictionary(grouping: coach.saved.answers, by: \.docID)
                ForEach(coach.allDocs.filter { $0.module == module }) { d in
                    Button { running = d } label: {
                        HStack {
                            Text(d.level).font(.callout.weight(.semibold)).foregroundStyle(Theme.blue).frame(width: 34, alignment: .leading)
                            Text(d.title)
                            Spacer()
                            if let a = done[d.id] { let last = a.suffix(d.questions.count); Text("\(last.filter(\.right).count)/\(last.count)").foregroundStyle(.secondary) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }

    private func make(_ topic: String?) {
        making = true
        error = nil
        Task {
            do { running = try await coach.makeDoc(module, topic: topic) } catch { self.error = error.localizedDescription }
            making = false
        }
    }
}

struct DictationView: View {
    @EnvironmentObject var coach: Coach
    let done: () -> Void
    @State private var round: [DeckSentence] = []
    @State private var index = 0
    @State private var typed = ""
    @State private var result: [(word: String, mark: Dictation.Mark)]?
    @State private var right = 0
    @State private var total = 0
    @FocusState private var focused: Bool

    var body: some View {
        Column {
            if index < round.count {
                let s = round[index]
                Title(text: "Dictation \(index + 1) of \(round.count)", sub: "Type what you hear. Play it as often as you need.")
                HStack {
                    Button { play(s, 1) } label: { Label("Listen", systemImage: "speaker.wave.2") }.controlSize(.large)
                    Button { play(s, 0.75) } label: { Label("Slowly", systemImage: "tortoise") }.controlSize(.large)
                }
                TextField("Écrivez ici…", text: $typed).textFieldStyle(.plain).font(.system(size: 20, design: .serif)).focused($focused).disabled(result != nil)
                    .padding(14).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10)).onSubmit { check(s) }.accessibilityIdentifier("answer")
                AccentBar(text: $typed)
                if let r = result {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(colored(r)).french(21).fixedSize(horizontal: false, vertical: true)
                        Text(s.en).foregroundStyle(.secondary)
                        Text("Red = missed · orange = check the accent").font(.callout).foregroundStyle(.secondary)
                    }.panel()
                    BigButton("Next") { index += 1; typed = ""; result = nil; focused = true; if index < round.count { play(round[index], 1) } }
                } else { BigButton("Check") { check(s) } }
            } else {
                Title(text: total > 0 ? "\(right * 100 / total)% of the words" : "Dictation", sub: "Missed small words like “de, y, en, l'” cost points in listening too.")
                BigButton("Continue", action: done)
            }
        }
        .timed()
        .onAppear {
            if round.isEmpty { round = Array(Library.deck.sentences.filter { $0.fr.count < 75 }.shuffled().prefix(6)); if let f = round.first { play(f, 1) } }
            focused = true
        }
        .onDisappear { Speaker.shared.stop() }
    }

    private func play(_ s: DeckSentence, _ f: Double) { Speaker.shared.say(s.fr, language: coach.saved.prefs.voice, rate: coach.saved.prefs.rate * f) }
    private func check(_ s: DeckSentence) {
        guard result == nil else { return }
        let r = Dictation.compare(right: s.fr, typed: typed)
        result = r
        right += r.filter { $0.mark == .ok }.count
        total += r.count
        focused = false
    }
    private func colored(_ r: [(word: String, mark: Dictation.Mark)]) -> AttributedString {
        r.enumerated().reduce(into: AttributedString("")) { out, x in
            var w = AttributedString((x.offset == 0 ? "" : " ") + x.element.word)
            if x.element.mark == .missed { w.foregroundColor = Theme.red }
            if x.element.mark == .accent { w.foregroundColor = Theme.amber }
            out += w
        }
    }
}
