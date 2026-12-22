import SwiftUI

/// One question: pick, type or translate. Return checks, Return again moves on; 1–3 picks an option.
struct QuestionView: View {
    @EnvironmentObject var coach: Coach
    let item: Item
    let label: String
    /// Placement test: no explanations and an "I don't know" button.
    var testing = false
    let next: (Bool) -> Void

    @State private var options: [String] = []
    @State private var picked: String?
    @State private var typed = ""
    @State private var verdict: Engine.Verdict?
    @State private var judging = false
    @State private var judged: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(label).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            if item.kind == .translate {
                Text("Say it in French, then type it").foregroundStyle(.secondary)
                Text(item.prompt).font(.system(size: 23, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(filled).french(24).fixedSize(horizontal: false, vertical: true)
            }

            if item.kind == .choice {
                VStack(spacing: 10) {
                    ForEach(Array(options.enumerated()), id: \.element) { i, o in
                        Button { choose(o) } label: {
                            HStack {
                                Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary)
                                Text(o).french(18)
                                Spacer()
                                if verdict != nil, o == item.answers[0] { Image(systemName: "checkmark").foregroundStyle(Theme.green) }
                                if verdict != nil, o == picked, o != item.answers[0] { Image(systemName: "xmark").foregroundStyle(Theme.red) }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 11).contentShape(Rectangle())
                            .background(back(o), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain).keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: []).disabled(verdict != nil)
                        .accessibilityIdentifier("option-\(i)")
                    }
                }
            } else {
                TextField(item.kind == .translate ? "En français…" : "Missing word", text: $typed)
                    .textFieldStyle(.plain).font(.system(size: 20, design: .serif)).focused($focused).disabled(verdict != nil)
                    .padding(14).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    .onSubmit(check).accessibilityIdentifier("answer")
                AccentBar(text: $typed).disabled(verdict != nil)
            }

            if let v = verdict, !testing { result(v) }

            HStack(spacing: 14) {
                if verdict == nil {
                    if item.kind != .choice { BigButton("Check", action: check).disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty) }
                    Button("I don't know") { settle(.wrong) }.accessibilityIdentifier("dont-know")
                } else if !testing {
                    BigButton("Next") { next(verdict != .wrong) }.accessibilityIdentifier("next")
                }
            }
        }
        .onAppear { options = item.options.shuffled(); focused = true }
    }

    private var filled: String {
        guard let v = verdict, !testing, item.prompt.contains("___") else { return item.prompt }
        _ = v
        return item.prompt.replacingOccurrences(of: "___", with: item.answers[0])
    }

    private func back(_ o: String) -> Color {
        guard verdict != nil, !testing else { return .primary.opacity(0.06) }
        return o == item.answers[0] ? Theme.green.opacity(0.16) : o == picked ? Theme.red.opacity(0.14) : .primary.opacity(0.03)
    }

    @ViewBuilder private func result(_ v: Engine.Verdict) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch v {
            case .right: Label("Right", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Theme.green)
            case .accent: Label("Right, but watch the accents", systemImage: "checkmark.circle").font(.headline).foregroundStyle(Theme.amber)
            case .wrong: Label("Not yet", systemImage: "xmark.circle.fill").font(.headline).foregroundStyle(Theme.red)
            }
            if item.kind != .choice, v != .right { Text(item.answers[0]).french(20).textSelection(.enabled) }
            Text(item.why).fixedSize(horizontal: false, vertical: true)
            if let judged { Text(judged).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if item.kind == .translate, v == .wrong, !typed.isEmpty {
                    // There's often more than one good translation.
                    if coach.ready { Button(judging ? "Checking…" : "Is mine right too?") { judge() }.disabled(judging) }
                    else { Button("Mine means the same: count it") { verdict = .right } }
                }
                AskClaude(about: "Question: \(item.prompt)\nRight answer: \(item.answers[0])\nLearner answered: \(picked ?? typed)\nExplanation given: \(item.why)")
            }
        }
        .panel(v == .wrong ? Theme.red : v == .accent ? Theme.amber : Theme.green)
    }

    private func choose(_ o: String) { picked = o; settle(o == item.answers[0] ? .right : .wrong) }
    private func check() { guard verdict == nil, !typed.trimmingCharacters(in: .whitespaces).isEmpty else { return }; settle(Engine.check(typed, against: item.answers)) }
    private func settle(_ v: Engine.Verdict) { verdict = v; focused = false; if testing { next(v != .wrong) } }

    private func judge() {
        judging = true
        Task {
            do {
                let r = try await coach.claude.judge(english: item.prompt, french: typed, model: item.answers[0])
                judged = r.why
                if r.ok { verdict = .right }
            } catch { judged = error.localizedDescription }
            judging = false
        }
    }
}

/// French letters for a Canadian or US keyboard.
struct AccentBar: View {
    @Binding var text: String
    var body: some View {
        HStack(spacing: 5) {
            ForEach(["é", "è", "ê", "à", "â", "ç", "î", "ï", "ô", "û", "ù", "œ"], id: \.self) { c in
                Button(c) { text += c }.buttonStyle(.bordered).controlSize(.small).font(.system(size: 14, design: .serif))
            }
        }
    }
}

struct LessonView: View {
    let skill: Skill
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(skill.lesson, id: \.self) { l in
                Text(.init(l)).font(.system(size: 16)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(skill.examples, id: \.self) { e in
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.fr).french(20).fixedSize(horizontal: false, vertical: true)
                    Text(e.en).foregroundStyle(.secondary)
                }.panel(Theme.blue)
            }
        }
    }
}

struct DrillView: View {
    @EnvironmentObject var coach: Coach
    let skills: [Skill]
    let count: Int
    let done: () -> Void

    @State private var queue: [(Skill, Item)] = []
    @State private var index = 0
    @State private var lesson: Skill?
    @State private var right = 0
    @State private var asked = 0
    @State private var retry: Set<String> = []
    @State private var made = false
    @State private var note: String?

    var body: some View {
        Column {
            if let lesson {
                Title(text: lesson.en, sub: lesson.fr)
                LessonView(skill: lesson)
                BigButton("Got it, test me") { coach.lessonRead(lesson.id); self.lesson = nil }
            } else if index < queue.count {
                let (s, i) = queue[index]
                ProgressView(value: Double(index), total: Double(queue.count))
                QuestionView(item: i, label: s.en) { ok in answer(s, i, ok) }.id("\(index)-\(i.id)")
                Button("Show me the rule") { lesson = s }.buttonStyle(.link)
            } else if asked > 0 {
                Title(text: "\(right) of \(asked) right the first time", sub: right * 10 >= asked * 8 ? "Solid. These come back later, less often." : "These points come back in the next days until they stick.")
                ForEach(skills) { s in MasteryRow(skill: s) }
                if let note { Text(note).foregroundStyle(.secondary) }
                BigButton("Continue", action: done)
            }
        }
        .timed()
        .onAppear(perform: setUp)
    }

    private func setUp() {
        guard queue.isEmpty else { return }
        queue = Engine.drill(coach.saved, skills: skills, count: count, now: coach.now)
        if queue.isEmpty { done(); return }
        // Teach first when the skill is weak and the rule hasn't been read in the last 3 days.
        if let s = skills.first, coach.mastery(s.id) < 0.6 {
            let last = coach.saved.skills[s.id]?.lastLesson ?? .distantPast
            if coach.now.timeIntervalSince(last) > 3 * Engine.day { lesson = s }
        }
        addFresh()
    }

    /// While you work through these, Claude writes new questions about your own mistakes.
    private func addFresh() {
        guard coach.ready, !made, let s = skills.first else { return }
        made = true
        let mine = coach.saved.mistakes.filter { $0.skill == s.id }.suffix(5)
        Task {
            guard let fresh = try? await coach.claude.drills(s, mistakes: Array(mine)) else { return }
            // Only while you're still in the middle of the drill.
            if index < queue.count { queue += fresh.prefix(4).map { (s, $0) } }
        }
    }

    private func answer(_ s: Skill, _ i: Item, _ ok: Bool) {
        if retry.contains(i.id) {
            if ok { retry.remove(i.id) }
        } else {
            asked += 1
            if ok { right += 1 }
            coach.record(s.id, item: i, right: ok, by: Engine.evidence(for: i.kind))
            // Missed: it comes back once at the end of this round.
            if !ok { retry.insert(i.id); queue.append((s, i)) }
        }
        index += 1
    }
}

struct MasteryRow: View {
    @EnvironmentObject var coach: Coach
    let skill: Skill
    var body: some View {
        let m = coach.mastery(skill.id), seen = (coach.saved.skills[skill.id]?.seen ?? 0) > 0
        HStack(spacing: 12) {
            Text(skill.en)
            Spacer()
            let n = Engine.recentErrors(coach.saved.skills[skill.id] ?? SkillState(), now: coach.now)
            if n > 0 { Text("\(n) in your texts").font(.callout).foregroundStyle(Theme.red) }
            ProgressView(value: m).tint(m > 0.75 ? Theme.green : m > 0.45 ? Theme.amber : Theme.red).frame(width: 150)
            Text(seen ? "\(Int((m * 100).rounded()))%" : "–").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }
}

struct SkillListView: View {
    @EnvironmentObject var coach: Coach
    @State private var open: Skill?
    @State private var drilling: Skill?

    var body: some View {
        if let s = drilling {
            DrillView(skills: [s], count: 10) { drilling = nil }.id(s.id)
        } else {
            Column(width: 860) {
                Title(text: "Grammar", sub: "36 points that cost marks in TEF and TCF. The most useful one for you right now is at the top.")
                ForEach(Engine.ranked(coach.saved, coach.skills, now: coach.now)) { r in
                    Button { open = r.skill } label: { MasteryRow(skill: r.skill).contentShape(Rectangle()) }.buttonStyle(.plain)
                    Divider()
                }
            }
            .sheet(item: $open) { s in
                VStack(alignment: .leading, spacing: 18) {
                    Title(text: s.en, sub: s.fr + " · " + s.level)
                    LessonView(skill: s)
                    HStack { Button("Close") { open = nil }.keyboardShortcut(.cancelAction); Spacer(); BigButton("Practise this") { open = nil; drilling = s } }
                }
                .padding(28).frame(width: 640)
            }
        }
    }
}

// MARK: - Your own mistakes

struct FixView: View {
    @EnvironmentObject var coach: Coach
    let done: () -> Void
    @State private var queue: [Mistake] = []
    @State private var index = 0
    @State private var typed = ""
    @State private var verdict: Bool?
    @State private var again: Set<String> = []
    @State private var fixed = 0
    @FocusState private var focused: Bool

    var body: some View {
        Column {
            if index < queue.count {
                let m = queue[index]
                ProgressView(value: Double(index), total: Double(queue.count))
                Text("You wrote or said this. Fix the red part.").foregroundStyle(.secondary)
                Text(marked(m.sentence, m.original, Theme.red)).french(23).fixedSize(horizontal: false, vertical: true)
                TextField("Type the red part correctly", text: $typed).textFieldStyle(.plain).font(.system(size: 20, design: .serif)).focused($focused)
                    .padding(14).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10)).disabled(verdict != nil).onSubmit { check(m) }
                    .accessibilityIdentifier("answer")
                AccentBar(text: $typed).disabled(verdict != nil)
                if let v = verdict {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(v ? "Fixed" : "Not yet", systemImage: v ? "checkmark.circle.fill" : "xmark.circle.fill").font(.headline).foregroundStyle(v ? Theme.green : Theme.red)
                        Text(marked(m.fixed, m.corrected, Theme.green)).french(20).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Text(m.why)
                        Text(Library.name(m.skill)).font(.callout).foregroundStyle(.secondary)
                        HStack {
                            if !v { Button("Mine is right too") { verdict = true } }
                            AskClaude(about: "« \(m.sentence) » → « \(m.fixed) ». Reason given: \(m.why)")
                            Button("This correction is wrong: delete it") { coach.discard(m); step(nil) }.buttonStyle(.link)
                        }
                    }.panel(v ? Theme.green : Theme.red)
                    BigButton("Next") { step(m) }.accessibilityIdentifier("next")
                } else {
                    HStack { BigButton("Check") { check(m) }.disabled(typed.isEmpty); Button("I don't know") { verdict = false }.accessibilityIdentifier("dont-know") }
                }
            } else if queue.isEmpty {
                Title(text: "Nothing to fix right now", sub: "Mistakes from your writing and speaking show up here the day after.")
                BigButton("Continue", action: done)
            } else {
                Title(text: "\(fixed) of \(queue.count) fixed", sub: "Fix one on 3 different days and it's cleared. Make it again in a new text and it comes back.")
                BigButton("Continue", action: done)
            }
        }
        .timed()
        .onAppear { if queue.isEmpty { queue = Engine.due(coach.saved, now: coach.now) }; focused = true }
    }

    private func check(_ m: Mistake) {
        guard verdict == nil, !typed.isEmpty else { return }
        let v = Engine.check(typed, against: [m.corrected, m.fixed])
        verdict = v == .right
        focused = false
    }

    private func step(_ m: Mistake?) {
        if let m, let v = verdict {
            coach.answer(m, right: v)
            if v { fixed += 1 }
        }
        index += 1
        typed = ""
        verdict = nil
        focused = true
    }
}

func marked(_ s: String, _ part: String, _ color: Color) -> AttributedString {
    var a = AttributedString(s)
    if !part.isEmpty, let r = a.range(of: part) ?? a.range(of: part, options: .caseInsensitive) {
        a[r].foregroundColor = color
        a[r].underlineStyle = .single
    }
    return a
}

struct MistakesView: View {
    @EnvironmentObject var coach: Coach
    @State private var fixing = false

    var body: some View {
        if fixing { FixView { fixing = false } } else {
            Column(width: 860) {
                let active = coach.saved.mistakes.filter { $0.status == .active }, cleared = coach.saved.mistakes.count - active.count
                Title(text: "My mistakes", sub: "Every correction from your writing and speaking. Three dots = fixed on three different days.")
                let due = Engine.due(coach.saved, now: coach.now).count
                HStack(spacing: 16) {
                    if due > 0 { BigButton("Fix \(due) now") { fixing = true } }
                    Text("\(active.count) to clear · \(cleared) cleared").foregroundStyle(.secondary)
                }
                if coach.saved.mistakes.isEmpty { Text("Write or speak once, and your corrections appear here.").panel() }
                ForEach(coach.saved.mistakes.sorted { ($0.status == .active ? 0 : 1, $1.date) < ($1.status == .active ? 0 : 1, $0.date) }) { m in
                    HStack(alignment: .top, spacing: 14) {
                        HStack(spacing: 4) {
                            ForEach(0..<3, id: \.self) { i in Circle().fill(m.status == .cleared || i < m.rightDays.count ? Theme.green : Color.primary.opacity(0.15)).frame(width: 8, height: 8) }
                        }.padding(.top, 8)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(marked(m.sentence, m.original, Theme.red)).french(17)
                            Text(marked(m.fixed, m.corrected, Theme.green)).french(17)
                            Text("\(Library.name(m.skill)) · \(m.why)").font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { coach.discard(m) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Delete this correction")
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }
}

// MARK: - Placement test

struct PlacementView: View {
    @EnvironmentObject var coach: Coach
    let done: () -> Void
    @State private var step = 0
    @State private var steps: [Step] = []
    @State private var started = false
    @State private var passed: Set<String> = []

    enum Step { case question(Skill, Item, second: Bool), doc(Doc) }

    var body: some View {
        if !started {
            Column {
                Title(text: "Find your weak spots", sub: "Grammar first, then 4 short documents. About 15 minutes.")
                VStack(alignment: .leading, spacing: 8) {
                    Text("• No dictionary and no translator.")
                    Text("• If you don't know, click “I don't know”. A lucky guess only hides a weakness.")
                    Text("• You won't see the answers. You'll practise your weak points right after.")
                }.panel()
                BigButton("Begin", action: begin).accessibilityIdentifier("begin")
            }
        } else if step < steps.count {
            switch steps[step] {
            case .question(let s, let i, _):
                Column {
                    ProgressView(value: Double(step), total: Double(max(1, steps.count)))
                    QuestionView(item: i, label: "Grammar", testing: true) { ok in answer(s, i, ok) }.id(i.id)
                }.timed()
            case .doc(let d):
                DocView(doc: d, testing: true) { step += 1; if step >= steps.count { finish() } }.id(d.id)
            }
        } else { ProgressView().onAppear(perform: finish) }
    }

    private func begin() {
        steps = coach.skills.shuffled().compactMap { s in Engine.placementItems(s).first.map { .question(s, $0, second: false) } }
        let docs = Coach.builtIn
        for (m, l) in [(Module.listen, "B1"), (.listen, "B2"), (.read, "B1"), (.read, "B2")] {
            if let d = docs.first(where: { $0.module == m && $0.level == l }) { steps.append(.doc(d)) }
        }
        started = true
    }

    private func answer(_ s: Skill, _ i: Item, _ ok: Bool) {
        coach.record(s.id, item: i, right: ok, by: Engine.evidence(for: i.kind), testing: true)
        // Right? One harder question on the same point, because a choice can be a lucky guess.
        if ok, case .question(_, _, second: false) = steps[step], let j = Engine.placementItems(s).dropFirst().first {
            let at = min(steps.count, step + 2)
            let firstDoc = steps.firstIndex { if case .doc = $0 { return true } else { return false } } ?? steps.count
            steps.insert(.question(s, j, second: true), at: min(at, max(step + 1, firstDoc)))
        }
        step += 1
        if step >= steps.count { finish() }
    }

    private func finish() {
        guard !coach.saved.placed else { return }
        coach.saved.placed = true
        coach.saved.placementDate = coach.now
        done()
    }
}
