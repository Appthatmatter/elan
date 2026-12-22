import SwiftUI

struct TaskListView: View {
    @EnvironmentObject var coach: Coach
    let module: Module
    @State private var open: PracticeTask?
    @State private var viewing: Work?

    private var tasks: [PracticeTask] {
        coach.tasks.filter { $0.skill == (module == .write ? .ecrit : .oral) }
            .sorted { ($0.exam == coach.saved.prefs.exam ? 0 : 1) < ($1.exam == coach.saved.prefs.exam ? 0 : 1) }
    }

    var body: some View {
        if let t = open {
            if module == .write { WriteView(task: t) { open = nil } } else { SpeakView(task: t) { open = nil } }
        } else if let w = viewing {
            Column {
                Button { viewing = nil } label: { Label("Back", systemImage: "chevron.left") }.buttonStyle(.borderless)
                Title(text: w.title, sub: w.prompt)
                if let f = w.feedback { FeedbackView(feedback: f, text: w.text) } else { Text(w.text).french(18).textSelection(.enabled).panel(); CorrectLater(work: w) }
            }
        } else {
            Column {
                Title(text: module.label, sub: module == .write ? "Timed, no dictionary, then corrected line by line." : "A real conversation or a talk, out loud, then corrected.")
                ForEach(tasks) { t in
                    Button { open = t } label: {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(t.title).font(.headline)
                                Text(t.summary).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Text(t.exam).font(.callout).foregroundStyle(.secondary)
                        }.panel().contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("task-\(t.id)")
                }
                let past = coach.saved.works.filter { $0.module == module }.reversed()
                if !past.isEmpty { Text("Done before").font(.title3.bold()).padding(.top, 8) }
                ForEach(Array(past)) { w in
                    Button { viewing = w } label: {
                        HStack {
                            Text(w.date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                            Text(w.title)
                            Spacer()
                            Text(w.feedback.map { "NCLC \($0.nclcLow == $0.nclcHigh ? "\($0.nclcLow)" : "\($0.nclcLow)–\($0.nclcHigh)")" } ?? "not corrected").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }
}

// MARK: - Writing

struct WriteView: View {
    @EnvironmentObject var coach: Coach
    let task: PracticeTask
    let done: () -> Void

    @State private var prompt = ""
    @State private var text = ""
    @State private var seconds = 0
    @State private var running = false
    @State private var busy = false
    @State private var error: String?
    @State private var work: Work?
    @State private var tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var words: Int { Engine.words(text) }
    private var limit: Int { task.suggestedMinutes * 60 }

    var body: some View {
        Column(width: 820) {
            if let w = work, let f = w.feedback {
                Title(text: "Your correction")
                FeedbackView(feedback: f, text: w.text)
                BigButton("Continue", key: nil, action: done)
            } else {
                Title(text: task.title, sub: task.summary)
                VStack(alignment: .leading, spacing: 12) {
                    Text(prompt).french(19).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if text.isEmpty { Button("Another subject") { another() }.buttonStyle(.link) }
                }.panel(Theme.blue)
                HStack {
                    Text("\(words) words").font(.headline).foregroundStyle(wordColor).monospacedDigit()
                    Text(task.maxWords > 0 ? "\(task.minWords)–\(task.maxWords)" : "at least \(task.minWords)").foregroundStyle(.secondary)
                    Spacer()
                    Text(clock).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(seconds > limit ? Theme.red : .primary)
                    Text("of \(task.suggestedMinutes) min").foregroundStyle(.secondary)
                }
                TextEditor(text: $text).font(.system(size: 18, design: .serif)).lineSpacing(6).scrollContentBackground(.hidden)
                    .autocorrectionDisabled().frame(minHeight: 300).padding(14)
                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12)).disabled(busy).accessibilityIdentifier("editor")
                AccentBar(text: $text)
                if seconds > limit { Text("Time's up. In the exam you'd stop here: send what you have.").foregroundStyle(Theme.red) }
                if let error { Problem(error) }
                if busy { Waiting(text: "Claude is correcting your text. This can take a minute.") }
                else if let w = work { CorrectLater(work: w); Button("Continue without a correction", action: done) }
                else {
                    HStack {
                        BigButton("Correct my text", key: nil, action: send).disabled(words < 20).accessibilityIdentifier("send")
                        if words < task.minWords { Text(words < 20 ? "Write at least 20 words." : "\(task.minWords - words) words short: that costs points in the exam.").foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .timed()
        .onAppear(perform: setUp)
        .onChange(of: text) { _, t in
            if !t.isEmpty, work == nil { running = true }
            coach.saved.drafts[task.id] = t.isEmpty ? nil : t
            coach.saved.drafts[task.id + "-prompt"] = t.isEmpty ? nil : prompt
        }
        .onReceive(tick) { _ in if running, !busy, work == nil { seconds += 1 } }
    }

    private var clock: String { String(format: "%d:%02d", seconds / 60, seconds % 60) }
    private var wordColor: Color {
        if words < task.minWords { return Theme.amber }
        return task.maxWords > 0 && words > task.maxWords ? Theme.red : Theme.green
    }

    private func setUp() {
        guard prompt.isEmpty else { return }
        if let d = coach.saved.drafts[task.id], let p = coach.saved.drafts[task.id + "-prompt"] { prompt = p; text = d } else { prompt = Engine.nextPrompt(task, coach.saved) }
    }

    private func another() {
        guard let i = task.prompts.firstIndex(of: prompt) else { return }
        prompt = task.prompts[(i + 1) % task.prompts.count]
    }

    private func send() {
        running = false
        let w = Work(date: coach.now, module: .write, taskID: task.id, title: task.title, prompt: prompt, text: text, words: words, seconds: seconds)
        coach.file(w)
        coach.saved.drafts[task.id] = nil
        coach.saved.drafts[task.id + "-prompt"] = nil
        work = w
        correct(w)
    }

    private func correct(_ w: Work) {
        busy = true
        error = nil
        Task {
            do {
                let f = try await coach.claude.correct(task: task, prompt: prompt, text: w.text, spoken: false, seconds: w.seconds)
                coach.attach(f, to: w.id)
                work?.feedback = f
            } catch { self.error = error.localizedDescription + " Your text is saved." }
            busy = false
        }
    }
}

/// When the correction didn't come: try again, or go through the normal Claude app by copy and paste.
struct CorrectLater: View {
    @EnvironmentObject var coach: Coach
    let work: Work
    @State private var busy = false
    @State private var error: String?
    @State private var copied = false

    private var saved: Work? { coach.saved.works.first { $0.id == work.id } }

    var body: some View {
        if let f = saved?.feedback { FeedbackView(feedback: f, text: work.text) }
        else if let task = coach.tasks.first(where: { $0.id == work.taskID }) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Not corrected yet").font(.headline)
                if busy { Waiting(text: "Claude is correcting…") } else {
                    HStack {
                        Button("Try again") { retry(task) }.disabled(!coach.ready)
                        Button(copied ? "Copied: paste it into the Claude app" : "Copy for the Claude app") {
                            let p = Prompts.examiner + "\n\n" + Prompts.correction(task: task, prompt: work.prompt, text: work.text, spoken: work.module == .speak, seconds: work.seconds)
                                + "\n\nReply with ONE JSON object only, in a code block, matching this schema:\n" + Prompts.correctionSchema
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(p, forType: .string)
                            copied = true
                        }
                        if copied { Button("Paste Claude's answer", action: paste) }
                    }
                }
                if let error { Problem(error) }
            }.panel()
        }
    }

    private func retry(_ t: PracticeTask) {
        busy = true
        error = nil
        Task {
            do { coach.attach(try await coach.claude.correct(task: t, prompt: work.prompt, text: work.text, spoken: work.module == .speak, seconds: work.seconds), to: work.id) } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func paste() {
        guard let s = NSPasteboard.general.string(forType: .string), let f = Claude.decode(Feedback.self, from: s) else {
            error = "That isn't Claude's answer. In the Claude app, copy the whole code block, then click Paste again."
            return
        }
        coach.attach(Prompts.clean(f, text: work.text), to: work.id)
    }
}

struct FeedbackView: View {
    @EnvironmentObject var coach: Coach
    let feedback: Feedback
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 18) {
                VStack {
                    Text(feedback.nclcLow == feedback.nclcHigh ? "\(feedback.nclcLow)" : "\(feedback.nclcLow)–\(feedback.nclcHigh)").font(.system(size: 34, weight: .bold)).monospacedDigit()
                    Text("NCLC, estimated").font(.caption).foregroundStyle(.secondary)
                }.frame(width: 110)
                Text(feedback.verdict).font(.title3).fixedSize(horizontal: false, vertical: true)
            }.panel(feedback.nclcLow >= 7 ? Theme.green : Theme.blue)

            if !feedback.topFixes.isEmpty {
                section("Do this next time") { ForEach(feedback.topFixes, id: \.self) { Label($0, systemImage: "arrow.up.right").fixedSize(horizontal: false, vertical: true) } }
            }
            section(feedback.mistakes.isEmpty ? "No mistakes found" : "\(feedback.mistakes.count) correction\(feedback.mistakes.count == 1 ? "" : "s"), in your notebook from tomorrow") {
                ForEach(feedback.mistakes, id: \.self) { m in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(marked(m.sentence, m.original, Theme.red)).french(18).fixedSize(horizontal: false, vertical: true)
                        Text(marked(m.fixed, m.corrected, Theme.green)).french(18).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Text("\(Library.name(m.skill)): \(m.why)").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            AskClaude(about: "« \(m.sentence) » → « \(m.fixed) ». Reason given: \(m.why)")
                        }
                    }.padding(.vertical, 6)
                    Divider()
                }
            }
            if !feedback.upgrades.isEmpty {
                section("Correct, but you can aim higher") {
                    ForEach(feedback.upgrades, id: \.self) { u in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(u.yours)  →  \(u.better)").french(18)
                            Text(u.why).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !feedback.strengths.isEmpty { section("What works") { ForEach(feedback.strengths, id: \.self) { Label($0, systemImage: "checkmark") } } }
            DisclosureGroup("Your text, corrected") { Text(feedback.corrected).french(18).textSelection(.enabled).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading) }
            Text("Claude can be wrong. Use “Ask why”, or delete a correction in My mistakes.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func section<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { Text(t).font(.title3.bold()); c() }
    }
}

// MARK: - Speaking

struct SpeakView: View {
    @EnvironmentObject var coach: Coach
    @StateObject private var ear = Listener()
    let task: PracticeTask
    let done: () -> Void

    @State private var prompt = ""
    @State private var turns: [Turn] = []
    @State private var typed = ""
    @State private var seconds = 0
    @State private var started = false
    @State private var typing = false
    @State private var waiting = false
    @State private var busy = false
    @State private var error: String?
    @State private var work: Work?
    @State private var tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Everything except TCF task 3 is a conversation in the exam.
    private var conversation: Bool { task.id != "tcf-o3" && coach.ready }
    private var mine: String { turns.filter(\.mine).map(\.text).joined(separator: "\n") }

    var body: some View {
        Column(width: 820) {
            if let w = work, let f = w.feedback {
                Title(text: "Your correction")
                Text(pace(w)).foregroundStyle(.secondary)
                if ear.fileURL != nil { Button { ear.replay() } label: { Label("Listen to your last answer", systemImage: "play.circle") } }
                FeedbackView(feedback: f, text: w.text)
                BigButton("Continue", key: nil, action: done)
            } else {
                Title(text: task.title, sub: task.summary)
                VStack(alignment: .leading, spacing: 10) {
                    Text(prompt).french(19).fixedSize(horizontal: false, vertical: true)
                    if !started { Button("Another subject", action: another).buttonStyle(.link) }
                }.panel(Theme.blue)
                if !started { intro } else { stage }
                if let e = error ?? ear.problem { Problem(e) }
            }
        }
        .timed()
        .onAppear { if prompt.isEmpty { prompt = Engine.nextPrompt(task, coach.saved) } }
        .onDisappear { Speaker.shared.stop(); Task { _ = await ear.stop() } }
        .onReceive(tick) { _ in if started, !busy, work == nil { seconds += 1 } }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(conversation ? "Claude plays the other person and answers out loud. Press the space bar to talk, and again when you've finished."
                 : "Talk for about \(max(1, task.talkSeconds / 60)) minutes without stopping. Press the space bar to start and to stop.")
            if task.id == "tef-ob" { Text("Tutoie ton ami(e).").french(16) } else if task.id == "tef-oa" { Text("Vouvoyez la personne.").french(16) }
            DisclosureGroup("Useful phrases") {
                VStack(alignment: .leading, spacing: 5) { ForEach(task.phrases, id: \.self) { Text($0).french(16) } }.padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !coach.ready, task.id != "tcf-o3" { Text("Claude isn't connected, so there's no one to answer you: speak alone, and get the correction later.").foregroundStyle(Theme.amber) }
            BigButton("Start", action: begin).accessibilityIdentifier("begin-speaking")
        }
    }

    private var stage: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(String(format: "%d:%02d", seconds / 60, seconds % 60)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(seconds > task.talkSeconds ? Theme.green : .primary)
                Text("of \(task.talkSeconds / 60) min").foregroundStyle(.secondary)
                Spacer()
                if task.id == "tef-oa" || task.id == "tcf-o2" { Text("\(questions) questions asked, aim for 10").foregroundStyle(.secondary) }
            }
            ForEach(turns) { t in
                HStack {
                    if t.mine { Spacer(minLength: 80) }
                    Text(t.text).french(17).textSelection(.enabled).padding(.horizontal, 14).padding(.vertical, 10)
                        .background(t.mine ? Theme.blue.opacity(0.14) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                    if !t.mine { Button { say(t.text) } label: { Image(systemName: "speaker.wave.2") }.buttonStyle(.borderless); Spacer(minLength: 40) }
                }
            }
            if ear.recording {
                Text(ear.heard.isEmpty ? "Listening…" : ear.heard).french(17).foregroundStyle(ear.heard.isEmpty ? .secondary : .primary).panel(Theme.blue)
            }
            if waiting { HStack { ProgressView().controlSize(.small); Text("…").foregroundStyle(.secondary) } }
            if busy { Waiting(text: "Claude is correcting what you said. This can take a minute.") }
            else if let w = work { CorrectLater(work: w); Button("Continue without a correction", action: done) }
            else {
                HStack(spacing: 14) {
                    Button(action: toggle) {
                        Label(ear.recording ? "I've finished" : "Talk", systemImage: ear.recording ? "stop.fill" : "mic.fill").font(.headline).padding(.horizontal, 12).padding(.vertical, 5)
                    }
                    .buttonStyle(.borderedProminent).tint(ear.recording ? Color(red: 0.72, green: 0.1, blue: 0.18) : Theme.fill).controlSize(.large)
                    .keyboardShortcut(typing ? KeyEquivalent("\u{1F}") : .space, modifiers: []).disabled(waiting)
                    if ear.recording { Capsule().fill(Theme.blue).frame(width: 12 + 130 * ear.level, height: 8).animation(.linear(duration: 0.1), value: ear.level) }
                    Spacer()
                    Button("End and correct", action: finish).disabled(ear.recording || waiting || Engine.words(mine) < 15).accessibilityIdentifier("end")
                }
                if !typing { Button("No microphone? Type instead") { typing = true }.buttonStyle(.link).accessibilityIdentifier("type-instead") }
                else { HStack {
                    TextField("Your answer in French", text: $typed).textFieldStyle(.roundedBorder).onSubmit(sendTyped).accessibilityIdentifier("typed-answer")
                    Button("Send", action: sendTyped).disabled(typed.isEmpty || waiting)
                } }
            }
        }
    }

    private var questions: Int { turns.filter(\.mine).map { $0.text.filter { $0 == "?" }.count }.reduce(0, +) }

    private func pace(_ w: Work) -> String {
        let m = Double(max(1, w.seconds)) / 60
        return "\(w.words) words in \(w.seconds / 60) min \(w.seconds % 60) s. " + (Double(w.words) / m < 60 && !conversation ? "Try to leave shorter pauses." : "")
    }

    private func another() {
        guard let i = task.prompts.firstIndex(of: prompt) else { return }
        prompt = task.prompts[(i + 1) % task.prompts.count]
    }

    private func begin() {
        started = true
        // In the TEF you start the call; in the others the examiner speaks first.
        if conversation { reply() }
    }

    private func toggle() {
        Speaker.shared.stop()
        if ear.recording {
            Task { add(await ear.stop()) }
        } else {
            error = nil
            Task { await ear.start(language: coach.saved.prefs.voice) }
        }
    }

    private func sendTyped() {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !waiting, !ear.recording else { return }
        typed = ""
        add(t)
    }

    private func add(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { error = "Nothing was heard. Check the microphone in System Settings › Sound, or type instead."; return }
        turns.append(Turn(mine: true, text: t))
        if conversation { reply() }
    }

    private func reply() {
        waiting = true
        error = nil
        Task {
            do {
                let s = try await coach.claude.partner(task: task, prompt: prompt, turns: turns)
                turns.append(Turn(mine: false, text: s))
                say(s)
            } catch { self.error = error.localizedDescription }
            waiting = false
        }
    }

    private func say(_ s: String) { Speaker.shared.say(s, language: coach.saved.prefs.voice, rate: coach.saved.prefs.rate) }

    private func finish() {
        Speaker.shared.stop()
        let all = conversation ? turns.map { ($0.mine ? "" : "Examinateur : ") + $0.text }.joined(separator: "\n") : mine
        let w = Work(date: coach.now, module: .speak, taskID: task.id, title: task.title, prompt: prompt, text: all, words: Engine.words(mine), seconds: seconds)
        coach.file(w)
        work = w
        busy = true
        error = nil
        Task {
            do {
                let f = try await coach.claude.correct(task: task, prompt: prompt, text: all, spoken: true, seconds: w.seconds)
                coach.attach(f, to: w.id)
                work?.feedback = f
            } catch { self.error = error.localizedDescription + " What you said is saved." }
            busy = false
        }
    }
}
