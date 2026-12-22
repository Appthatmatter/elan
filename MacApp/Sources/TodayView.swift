import SwiftUI

struct TodayView: View {
    @EnvironmentObject var coach: Coach
    let start: () -> Void
    let open: (Page) -> Void

    private var plan: DayPlan? { coach.saved.plan }
    private var left: [Block] { plan?.blocks.filter { !$0.done } ?? [] }

    var body: some View {
        Column(width: 900) {
            HStack(alignment: .firstTextBaseline) {
                Title(text: headline, sub: sub)
                Spacer()
                if let d = coach.saved.prefs.examDate {
                    let n = max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: coach.now), to: Calendar.current.startOfDay(for: d)).day ?? 0)
                    VStack(alignment: .trailing) {
                        Text("\(n)").font(.system(size: 34, weight: .bold)).monospacedDigit()
                        Text("days to \(coach.saved.prefs.exam)").foregroundStyle(.secondary)
                    }
                }
            }

            if coach.claudeState != .ready && coach.claudeState != .checking && coach.claudeState != .unknown {
                HStack(spacing: 14) {
                    Image(systemName: "link").font(.title2).foregroundStyle(Theme.amber)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Connect Claude once").font(.headline)
                        Text("It corrects your writing and speaks with you. It uses your Claude plan, at no extra cost.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open Settings") { open(.settings) }
                }
                .panel(Theme.amber)
            }

            if left.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("That's today done.").font(.title3.bold())
                    Text("Your mistakes from today come back tomorrow, when remembering them takes effort. Want more? Pick anything on the left.").foregroundStyle(.secondary)
                }.panel(Theme.green)
            } else {
                BigButton(plan?.blocks.contains(where: \.done) == true ? "Continue" : "Start", action: start).accessibilityIdentifier("start")
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(plan?.blocks ?? []) { b in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: b.done ? "checkmark.circle.fill" : b.icon).font(.title3).frame(width: 26)
                            .foregroundStyle(b.done ? Theme.green : Theme.blue)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(b.title).font(.headline).strikethrough(b.done, color: .secondary)
                            Text(b.reason).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            if !b.skills.isEmpty { Text(b.skills.map(Library.name).joined(separator: "  ·  ")).font(.callout) }
                        }
                        Spacer()
                        Text("\(b.minutes) min").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 13)
                    if b.id != plan?.blocks.last?.id { Divider() }
                }
            }

            if coach.saved.placed {
                HStack {
                    Text("Length of my day")
                    Picker("", selection: Binding(get: { coach.saved.prefs.minutes }, set: { coach.saved.prefs.minutes = $0; coach.refreshPlan(force: true) })) {
                        ForEach([30, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 320)
                }
                LevelsPanel()
            }
        }
        .onAppear { coach.refreshPlan() }
    }

    private var headline: String {
        if !coach.saved.placed { return "First, find your weak spots" }
        if left.isEmpty { return "Done for today" }
        return "Today: \(left.map(\.minutes).reduce(0, +)) minutes"
    }

    private var sub: String {
        if !coach.saved.placed { return "About 15 minutes, once. Guessing would hide your weak spots, so use “I don't know”." }
        let s = coach.streak
        return s > 1 ? "\(s) days in a row." : "Press Start. The app decides what comes next."
    }
}

extension Block {
    var icon: String {
        switch kind {
        case .fix: return "bandage"
        case .drill: return "target"
        case .placement: return "scope"
        case .listen: return Module.listen.icon
        case .read: return Module.read.icon
        case .write: return Module.write.icon
        case .speak: return Module.speak.icon
        }
    }
}

struct LevelsPanel: View {
    @EnvironmentObject var coach: Coach
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("Where you are").font(.headline); Spacer(); Text("Target: NCLC 7 in all four").foregroundStyle(.secondary) }
            ForEach(Module.allCases) { m in
                let l = Engine.level(m, coach.saved)
                HStack(spacing: 12) {
                    Label(m.label, systemImage: m.icon).frame(width: 120, alignment: .leading)
                    GeometryReader { g in
                        let x: (Double) -> CGFloat = { g.size.width * CGFloat(min(10, max(2, $0)) - 2) / 8 }
                        ZStack(alignment: .leading) {
                            Capsule().fill(.primary.opacity(0.08)).frame(height: 10)
                            if let l {
                                Capsule().fill(l.low >= 7 ? Theme.green : Theme.blue)
                                    .frame(width: max(12, x(Double(l.high) + 0.8) - x(Double(l.low))), height: 10).offset(x: x(Double(l.low)))
                            }
                            Rectangle().fill(.primary.opacity(0.7)).frame(width: 2, height: 20).offset(x: x(7))
                        }.frame(maxHeight: .infinity)
                    }.frame(height: 22)
                    Text(l.map { $0.low == $0.high ? "about \($0.low)" : "\($0.low)–\($0.high)" } ?? "not measured").monospacedDigit()
                        .foregroundStyle(l == nil ? .secondary : .primary).frame(width: 100, alignment: .trailing)
                }
            }
            Text("Rough estimates from your practice, not official scores. Only a real practice test tells you if you're ready.").font(.callout).foregroundStyle(.secondary)
        }
        .panel()
    }
}

// MARK: - One session, one button

struct SessionView: View {
    @EnvironmentObject var coach: Coach
    let close: () -> Void

    private var blocks: [Block] { coach.saved.plan?.blocks ?? [] }
    private var current: Block? { blocks.first { !$0.done } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button(action: close) { Label("Stop for now", systemImage: "xmark") }.buttonStyle(.borderless)
                Spacer()
                HStack(spacing: 6) {
                    ForEach(blocks) { b in
                        Capsule().fill(b.done ? Theme.green : b.id == current?.id ? Theme.blue : Color.primary.opacity(0.15)).frame(width: 34, height: 6)
                    }
                }
                Spacer()
                if let c = current { Button("Skip this part") { coach.finish(c) }.buttonStyle(.borderless) }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if let c = current {
                part(c).id(c.id)
            } else {
                Column {
                    Title(text: "Done for today 🎉", sub: "What you got wrong comes back tomorrow. That's when it sticks.")
                    LevelsPanel()
                    BigButton("Finish", action: close)
                }
            }
        }
    }

    @ViewBuilder private func part(_ b: Block) -> some View {
        let done: () -> Void = { coach.finish(b); if b.kind == .placement { coach.refreshPlan(force: true) } }
        switch b.kind {
        case .placement: PlacementView(done: done)
        case .fix: FixView(done: done)
        case .drill: DrillView(skills: b.skills.compactMap { Library.skillByID[$0] }, count: max(8, min(16, b.minutes)), done: done)
        case .listen: InputView(module: .listen, done: done)
        case .read: InputView(module: .read, done: done)
        case .write, .speak:
            if let t = coach.tasks.first(where: { $0.id == b.taskID }) {
                if b.kind == .write { WriteView(task: t, done: done) } else { SpeakView(task: t, done: done) }
            } else { Text("This task isn't available.").onAppear(perform: done) }
        }
    }
}
