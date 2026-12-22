import Foundation

/// The brain. Pure functions, so every rule here is covered by tests.
enum Engine {
    static let day: TimeInterval = 86_400

    // MARK: Days (a study day ends at 4 a.m., so a late night still counts)

    static func dayKey(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d.addingTimeInterval(-4 * 3600))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// 4 a.m. on the study day that is `n` days after `d`.
    static func startOfDay(_ d: Date, plus n: Int, calendar: Calendar = .current) -> Date {
        let midnight = calendar.startOfDay(for: d.addingTimeInterval(-4 * 3600))
        let target = calendar.date(byAdding: .day, value: n, to: midnight) ?? midnight
        return calendar.date(bySettingHour: 4, minute: 0, second: 0, of: target) ?? target
    }

    // MARK: Mastery (Bayesian knowledge tracing + forgetting)

    enum Evidence {
        case choice, typed, translated
        /// Used in your own text or speech.
        case ownText

        /// Chance of being right by luck, and of slipping when you do know it.
        var guess: Double { switch self { case .choice: return 0.33; case .typed: return 0.10; case .translated: return 0.05; case .ownText: return 0.15 } }
        var slip: Double { switch self { case .choice: return 0.06; case .typed: return 0.10; case .translated: return 0.18; case .ownText: return 0.12 } }
        /// How much practising in this form teaches.
        var learn: Double { switch self { case .choice: return 0.05; case .typed: return 0.09; case .translated: return 0.11; case .ownText: return 0.05 } }
    }

    static func evidence(for kind: Item.Kind) -> Evidence {
        switch kind { case .choice: return .choice; case .type: return .typed; case .translate: return .translated }
    }

    static func update(_ s: SkillState, right: Bool, by e: Evidence, now: Date, testing: Bool = false) -> SkillState {
        var s = s
        let p = min(0.98, max(0.02, mastery(s, now: now)))
        let post = right
            ? p * (1 - e.slip) / (p * (1 - e.slip) + (1 - p) * e.guess)
            : p * e.slip / (p * e.slip + (1 - p) * (1 - e.guess))
        s.p = min(0.98, testing ? post : post + (1 - post) * e.learn)
        s.seen += 1
        if right { s.right += 1 }
        s.last = now
        let key = dayKey(now)
        if right {
            // Only a success on a NEW day makes the memory last longer: cramming doesn't.
            if s.lastRightDay != key {
                if s.lastRightDay != nil { s.strength = min(60, s.strength * 1.7) }
                s.lastRightDay = key
            }
        } else {
            s.strength = max(2, s.strength * 0.6)
        }
        if case .ownText = e, !right { s.textErrors = Array((s.textErrors + [now]).suffix(40)) }
        return s
    }

    /// Mastery today: it fades when you don't use it.
    static func mastery(_ s: SkillState, now: Date) -> Double {
        guard let last = s.last else { return s.p }
        let days = max(0, now.timeIntervalSince(last) / day)
        return s.p * exp(-0.008 * days * (4 / max(1, s.strength)).squareRoot())
    }

    static func recentErrors(_ s: SkillState, now: Date, days: Double = 21) -> Int {
        s.textErrors.filter { now.timeIntervalSince($0) < days * day }.count
    }

    /// What working on this skill is worth today.
    static func priority(_ skill: Skill, _ s: SkillState, now: Date, basics: Double) -> Double {
        let gap = 1 - mastery(s, now: now)
        var v = gap * Double(skill.weight) / 5
        // Mistakes you really make when you write or speak beat everything else.
        v *= 1 + min(1.5, Double(recentErrors(s, now: now)) * 0.3)
        // No fancy B2 grammar while the basics are shaky.
        if skill.level == "B2" { v *= basics < 0.55 ? 0.45 : 0.85 }
        if skill.level == "A2" { v *= 1.1 }
        // Barely tested? Look closer: the estimate may be wrong.
        v += 0.12 / Double(1 + s.seen).squareRoot()
        // Already worked on today: move on.
        if let last = s.last, dayKey(last) == dayKey(now), s.seen > 1 { v *= 0.5 }
        return v
    }

    struct Ranked: Identifiable { let skill: Skill; let value: Double; var id: String { skill.id } }

    static func basics(_ saved: Saved, _ skills: [Skill], now: Date) -> Double {
        let b = skills.filter { $0.level != "B2" }
        guard !b.isEmpty else { return 0 }
        return b.map { mastery(saved.skills[$0.id] ?? SkillState(), now: now) }.reduce(0, +) / Double(b.count)
    }

    static func ranked(_ saved: Saved, _ skills: [Skill], now: Date) -> [Ranked] {
        let b = basics(saved, skills, now: now)
        let all = skills.map { Ranked(skill: $0, value: priority($0, saved.skills[$0.id] ?? SkillState(), now: now, basics: b)) }
        return all.sorted { $0.value != $1.value ? $0.value > $1.value : $0.skill.id < $1.skill.id }
    }

    // MARK: Drills

    /// Questions for these skills, mixed together (mixing beats blocks of the same rule).
    static func drill(_ saved: Saved, skills: [Skill], count: Int, now: Date) -> [(Skill, Item)] {
        guard !skills.isEmpty else { return [] }
        let share = max(1, Int((Double(count) / Double(skills.count)).rounded(.up)))
        var lanes: [[(Skill, Item)]] = skills.map { sk in
            let m = mastery(saved.skills[sk.id] ?? SkillState(), now: now)
            let sorted = sk.items.sorted { a, b in
                let x = need(saved.items[a.id], a, mastery: m, now: now), y = need(saved.items[b.id], b, mastery: m, now: now)
                return x != y ? x > y : a.id < b.id
            }
            // Easy form first, so you warm up before producing the answer yourself.
            let picked = sorted.prefix(share).sorted { order($0.kind) < order($1.kind) }
            return picked.map { (sk, $0) }
        }
        var out: [(Skill, Item)] = []
        while out.count < count, lanes.contains(where: { !$0.isEmpty }) {
            for i in lanes.indices where !lanes[i].isEmpty && out.count < count { out.append(lanes[i].removeFirst()) }
        }
        return out
    }

    private static func order(_ k: Item.Kind) -> Int { k == .choice ? 0 : k == .type ? 1 : 2 }

    private static func need(_ st: ItemState?, _ item: Item, mastery m: Double, now: Date) -> Double {
        // Weak: recognise first. Stronger: produce it.
        let fit: Double
        switch item.kind {
        case .choice: fit = m < 0.5 ? 1.0 : 0.4
        case .type: fit = 0.8
        case .translate: fit = m < 0.35 ? 0.35 : 0.95
        }
        guard let st else { return 2 + fit }
        let days = now.timeIntervalSince(st.last) / day
        return min(1.5, days / (st.right ? 14 : 2)) + fit * 0.5 + (st.right ? 0 : 0.6)
    }

    // MARK: Checking answers

    static func normal(_ s: String) -> String {
        var t = s.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "œ", with: "oe")
        t = t.replacingOccurrences(of: "[.,!?;:«»\"…]", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "' ", with: "'")
        return t.trimmingCharacters(in: .whitespaces)
    }

    enum Verdict: Equatable { case right, accent, wrong }

    static func check(_ typed: String, against answers: [String]) -> Verdict {
        let t = normal(typed)
        guard !t.isEmpty else { return .wrong }
        let ok = answers.map(normal)
        if ok.contains(t) { return .right }
        let bare: (String) -> String = { $0.folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr")) }
        // Only whole sentences and longer words get the "right, but fix the accent" answer: "a / à" is a real mistake.
        if ok.contains(where: { $0.count > 3 && bare($0) == bare(t) }) { return .accent }
        return .wrong
    }

    // MARK: The mistake notebook

    static let waits = [1, 3, 7]

    static func answer(_ m: Mistake, right: Bool, now: Date) -> Mistake {
        var m = m
        let key = dayKey(now)
        if right {
            if !m.rightDays.contains(key) { m.rightDays.append(key) }
            if m.rightDays.count >= 3 {
                m.status = .cleared
                m.clearedOn = now
            } else {
                m.due = startOfDay(now, plus: waits[min(m.rightDays.count, waits.count - 1)])
            }
        } else {
            m.lapses += 1
            m.rightDays = []
            m.due = startOfDay(now, plus: 1)
        }
        return m
    }

    /// Making the same kind of mistake again in a new text reopens the last one you had cleared.
    static func reopen(_ all: [Mistake], skills: Set<String>, now: Date) -> [Mistake] {
        var all = all
        for s in skills {
            if let i = all.indices.filter({ all[$0].skill == s && all[$0].status == .cleared })
                .max(by: { (all[$0].clearedOn ?? .distantPast) < (all[$1].clearedOn ?? .distantPast) }) {
                all[i].status = .active
                all[i].rightDays = []
                all[i].lapses += 1
                all[i].due = startOfDay(now, plus: 1)
            }
        }
        return all
    }

    /// Due mistakes: the most expensive skills first, and at most 3 of the same kind.
    static func due(_ saved: Saved, now: Date, limit: Int = 14) -> [Mistake] {
        var perSkill: [String: Int] = [:]
        return saved.mistakes.filter { $0.status == .active && $0.due <= now }
            .sorted {
                let a = Library.skillByID[$0.skill]?.weight ?? 2, b = Library.skillByID[$1.skill]?.weight ?? 2
                if a != b { return a > b }
                return $0.due != $1.due ? $0.due < $1.due : $0.id < $1.id
            }
            .filter { perSkill[$0.skill, default: 0] += 1; return perSkill[$0.skill]! <= 3 }
            .prefix(limit).map { $0 }
    }

    // MARK: Rough level for each module (NCLC scale)

    static func difficulty(_ level: String) -> Double {
        switch level { case "A2": return 4; case "B1": return 5.6; case "B2": return 7.6; default: return 9.4 }
    }

    /// Listening/reading: which ability explains your answers best (4 options, so 25% by luck).
    static func ability(_ answers: [CompAnswer]) -> (level: Double, count: Int)? {
        let a = answers.suffix(60)
        guard a.count >= 6 else { return nil }
        var best = (0.0, -Double.infinity)
        for t in stride(from: 2.0, through: 11.0, by: 0.1) {
            var ll = -pow(t - 5.5, 2) / (2 * 2.2 * 2.2)
            for x in a {
                let p = 0.25 + 0.72 / (1 + exp(-1.1 * (t - difficulty(x.level))))
                ll += log(x.right ? p : 1 - p)
            }
            if ll > best.1 { best = (t, ll) }
        }
        return (best.0, a.count)
    }

    static func level(_ m: Module, _ saved: Saved) -> (low: Int, high: Int)? {
        switch m {
        case .write, .speak:
            let f = saved.works.filter { $0.module == m }.compactMap(\.feedback).suffix(3)
            guard !f.isEmpty else { return nil }
            let n = Double(f.count)
            return (Int((Double(f.map(\.nclcLow).reduce(0, +)) / n).rounded()), Int((Double(f.map(\.nclcHigh).reduce(0, +)) / n).rounded()))
        case .listen, .read:
            guard let a = ability(saved.answers.filter { $0.module == m }) else { return nil }
            let spread = a.count < 15 ? 1.0 : 0.5
            return (max(1, Int((a.level - spread).rounded(.down))), Int((a.level + spread).rounded(.down)))
        }
    }

    // MARK: Today's plan

    static func lastDone(_ m: Module, _ saved: Saved) -> Date? {
        switch m {
        case .write, .speak: return saved.works.filter { $0.module == m }.map(\.date).max()
        case .listen, .read: return saved.answers.filter { $0.module == m }.map(\.date).max()
        }
    }

    /// The further from NCLC 7 and the longer ago, the more urgent.
    static func urgency(_ m: Module, _ saved: Saved, now: Date) -> Double {
        let l = level(m, saved).map { Double($0.low + $0.high) / 2 } ?? 5
        let days = lastDone(m, saved).map { now.timeIntervalSince($0) / day } ?? 5
        return max(0.5, 8 - l) + min(5, days) * 0.9
    }

    private static func input(_ s: Saved, _ now: Date) -> [Module] { [.listen, .read].sorted { urgency($0, s, now: now) > urgency($1, s, now: now) } }
    private static func output(_ s: Saved, _ now: Date) -> [Module] { [.write, .speak].sorted { urgency($0, s, now: now) > urgency($1, s, now: now) } }

    static func plan(_ saved: Saved, skills: [Skill], tasks: [PracticeTask], now: Date) -> DayPlan {
        let key = dayKey(now)
        if !saved.placed {
            return DayPlan(day: key, minutes: 15, blocks: [Block(kind: .placement, minutes: 15, title: "Placement test",
                reason: "Finds your weak spots, so nothing is wasted on what you already know.")])
        }
        let total = saved.prefs.minutes
        var blocks: [Block] = []
        var left = total

        let dueNow = due(saved, now: now)
        if !dueNow.isEmpty {
            let m = min(max(4, dueNow.count * 2 / 3), max(5, total / 6))
            let names = Dictionary(grouping: dueNow, by: \.skill).sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
            blocks.append(Block(kind: .fix, minutes: m, title: "Fix your own mistakes",
                                reason: "\(dueNow.count) due" + (names[0].value.count > 1 ? ", mostly \(Library.name(names[0].key).lowercased())." : ".")))
            left -= m
        }

        let top = ranked(saved, skills, now: now).prefix(total >= 60 ? 3 : 2).map(\.skill)
        let short = total <= 30
        // A short day holds one real thing: sometimes that's a text, and the grammar waits.
        let textToday = short && (nextTask(output(saved, now)[0], saved, tasks)?.skill == .ecrit)
            && urgency(output(saved, now)[0], saved, now: now) + 0.5 >= urgency(input(saved, now)[0], saved, now: now)
        if let first = top.first, !textToday {
            let m = total >= 90 ? 18 : total >= 60 ? 13 : 9
            let st = saved.skills[first.id] ?? SkillState()
            let n = recentErrors(st, now: now)
            let why = n > 0 ? "You got “\(first.en.lowercased())” wrong \(n) time\(n == 1 ? "" : "s") in your own French lately."
                : "Your weakest points right now, by how much they cost in the exam."
            blocks.append(Block(kind: .drill, minutes: m, title: "Attack your weak spots", reason: why, skills: top.map(\.id)))
            left -= m
        }

        let ins = Self.input(saved, now), outs = Self.output(saved, now)

        func reason(_ m: Module) -> String {
            guard let l = level(m, saved) else { return "Not measured yet." }
            let n = l.low == l.high ? "\(l.low)" : "\(l.low)–\(l.high)"
            return "Around NCLC \(n): " + (l.high < 7 ? "below your target." : "keep it warm.")
        }
        func addInput(_ m: Module) {
            let mins = 12
            blocks.append(Block(kind: m == .listen ? .listen : .read, minutes: mins, title: m == .listen ? "Listen" : "Read", reason: reason(m)))
            left -= mins
        }
        func addOutput(_ m: Module, onlyIfItFits: Bool = false) {
            guard let t = nextTask(m, saved, tasks) else { return }
            let mins = m == .write ? t.suggestedMinutes + 8 : max(10, t.talkSeconds / 60 + 6)
            if onlyIfItFits, mins > left + 6 { return }
            blocks.append(Block(kind: m == .write ? .write : .speak, minutes: mins, title: (m == .write ? "Write: " : "Speak: ") + t.title,
                                reason: reason(m), taskID: t.id))
            left -= mins
        }

        if short {
            if urgency(outs[0], saved, now: now) + 0.5 >= urgency(ins[0], saved, now: now) { addOutput(outs[0]) } else { addInput(ins[0]) }
        } else {
            addOutput(outs[0])
            if left >= 8 { addInput(ins[0]) }
            if left >= 8 { addOutput(outs[1], onlyIfItFits: true) }
            if left >= 10 { addInput(ins[1]) }
            // Long day: a second document, then the next weak spots.
            if left >= 20 { addInput(ins[0]) }
            let more = ranked(saved, skills, now: now).dropFirst(3).prefix(3).map(\.skill)
            if left >= 10, !more.isEmpty {
                blocks.append(Block(kind: .drill, minutes: min(18, left), title: "A second round", reason: "The next three on your list, while you still have energy.", skills: more.map(\.id)))
            }
        }
        return DayPlan(day: key, minutes: blocks.map(\.minutes).reduce(0, +), blocks: blocks)
    }

    /// The task of your exam you have done least (then longest ago).
    static func nextTask(_ m: Module, _ saved: Saved, _ tasks: [PracticeTask]) -> PracticeTask? {
        let exam = saved.prefs.exam
        let skill: PracticeTask.Skill = m == .write ? .ecrit : .oral
        let pool = tasks.filter { $0.skill == skill && $0.exam == exam }
        return pool.min { a, b in
            let x = saved.works.filter { $0.taskID == a.id }, y = saved.works.filter { $0.taskID == b.id }
            if x.count != y.count { return x.count < y.count }
            return (x.map(\.date).max() ?? .distantPast) < (y.map(\.date).max() ?? .distantPast)
        }
    }

    /// A subject you haven't done yet (then the oldest one).
    static func nextPrompt(_ t: PracticeTask, _ saved: Saved) -> String {
        let done = saved.works.filter { $0.taskID == t.id }.map(\.prompt)
        return t.prompts.first { !done.contains($0) } ?? t.prompts.min { a, b in
            (done.lastIndex(of: a) ?? -1) < (done.lastIndex(of: b) ?? -1)
        } ?? t.prompts[0]
    }

    // MARK: Placement

    /// Two questions per skill at most: the second one only if the first was right.
    static func placementItems(_ s: Skill) -> [Item] {
        let c = s.items.filter { $0.kind == .choice }, t = s.items.filter { $0.kind == .type }
        return [c.dropFirst().first ?? c.first, t.first].compactMap { $0 }
    }

    static func words(_ s: String) -> Int {
        s.replacingOccurrences(of: "’", with: "'").components(separatedBy: .whitespacesAndNewlines)
            .filter { $0.rangeOfCharacter(from: .alphanumerics) != nil }.count
    }
}

/// Marks each word of the right sentence as heard or missed (longest common subsequence).
enum Dictation {
    enum Mark { case ok, accent, missed }

    static func split(_ s: String) -> [String] {
        s.replacingOccurrences(of: "’", with: "'").components(separatedBy: .whitespacesAndNewlines)
            .filter { $0.rangeOfCharacter(from: .alphanumerics) != nil }
    }
    static func norm(_ w: String) -> String { w.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
    static func bare(_ w: String) -> String {
        norm(w).folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr")).replacingOccurrences(of: "œ", with: "oe")
    }

    static func compare(right: String, typed: String) -> [(word: String, mark: Mark)] {
        let a = split(right), b = split(typed), an = a.map(bare), bn = b.map(bare)
        var t = Array(repeating: Array(repeating: 0, count: bn.count + 1), count: an.count + 1)
        for i in stride(from: an.count - 1, through: 0, by: -1) {
            for j in stride(from: bn.count - 1, through: 0, by: -1) {
                t[i][j] = an[i] == bn[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
            }
        }
        var out: [(word: String, mark: Mark)] = []
        var i = 0, j = 0
        while i < an.count {
            if j < bn.count, an[i] == bn[j] {
                out.append((word: a[i], mark: norm(a[i]) == norm(b[j]) ? .ok : .accent)); i += 1; j += 1
            } else if j < bn.count, t[i][j + 1] >= t[i + 1][j] { j += 1 } else { out.append((word: a[i], mark: .missed)); i += 1 }
        }
        return out
    }
}
