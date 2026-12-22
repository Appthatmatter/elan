import AppKit
import SwiftUI

/// Everything the screens share: your data, saving, and the jobs that change it.
@MainActor
final class Coach: ObservableObject {
    @Published var saved: Saved { didSet { if saved != oldValue { scheduleSave() } } }
    @Published var claudeState: ClaudeState = .unknown
    @Published var weakWords: [DeckSentence] = []
    @Published var problem: String?

    enum ClaudeState: Equatable { case unknown, checking, ready, notInstalled, notSignedIn, failed(String) }

    let folder: URL
    let tasks = PracticeData.tasks
    let skills = Library.skills
    var clock: () -> Date = Date.init
    private var saveJob: Task<Void, Never>?
    private var readOnly = false

    init(folder: URL? = nil) {
        let env = ProcessInfo.processInfo.environment
        let base = folder ?? env["ELAN_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ElanCoach", isDirectory: true)
        self.folder = base
        try? FileManager.default.createDirectory(at: base.appendingPathComponent("Backups"), withIntermediateDirectories: true)
        let (data, note, locked) = Self.open(base)
        saved = data
        problem = note
        readOnly = locked
        #if DEBUG || TESTING
        if env["ELAN_DEMO"] != nil { saved = Demo.data(Date()) }
        if env["ELAN_DARK"] != nil { DispatchQueue.main.async { NSApp.appearance = NSAppearance(named: .darkAqua) } }
        if env["ELAN_FAKE"] != nil { saved.prefs.claudePath = Demo.fakeClaude(in: base) }
        #endif
        refreshPlan()
        loadElanBackup()
    }

    var now: Date { clock() }
    var claude: Claude { Claude(customPath: saved.prefs.claudePath, model: saved.prefs.model) }
    var ready: Bool { claudeState == .ready }

    // MARK: Saving

    static func open(_ folder: URL) -> (Saved, String?, Bool) {
        let file = folder.appendingPathComponent("coach.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return (Saved(), nil, false) }
        guard let raw = try? Data(contentsOf: file) else {
            return (Saved(), "Your progress file couldn't be opened, so nothing will be saved over it. Quit and open the app again.", true)
        }
        if let s = try? decoder.decode(Saved.self, from: raw) { return (s, nil, false) }
        // Damaged: keep a copy, then use the newest backup that opens.
        try? raw.write(to: folder.appendingPathComponent("coach-damaged-\(Int(Date().timeIntervalSince1970)).json"))
        let backups = ((try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for b in backups {
            if let d = try? Data(contentsOf: b), let s = try? decoder.decode(Saved.self, from: d) {
                return (s, "Your progress file was damaged. The backup from \(b.deletingPathExtension().lastPathComponent) was restored.", false)
            }
        }
        return (Saved(), "Your progress file was damaged and there was no backup. A copy was kept in the app's folder.", false)
    }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    private func scheduleSave() {
        saveJob?.cancel()
        saveJob = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    func saveNow() {
        guard !readOnly else { return }
        do {
            let d = try Self.encoder.encode(saved)
            try d.write(to: folder.appendingPathComponent("coach.json"), options: .atomic)
            let dir = folder.appendingPathComponent("Backups"), today = dir.appendingPathComponent(Engine.dayKey(now) + ".json")
            if !FileManager.default.fileExists(atPath: today.path) {
                try d.write(to: today, options: .atomic)
                let old = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent > $1.lastPathComponent }
                for u in old.dropFirst(30) { try? FileManager.default.removeItem(at: u) }
            }
        } catch { problem = "Your progress couldn't be saved: \(error.localizedDescription)" }
    }

    func restore(from url: URL) {
        guard let d = try? Data(contentsOf: url), let s = try? Self.decoder.decode(Saved.self, from: d), s.placed || !s.skills.isEmpty || !s.works.isEmpty else {
            problem = "That file isn't an Élan Coach backup. Nothing was changed."
            return
        }
        try? Self.encoder.encode(saved).write(to: folder.appendingPathComponent("before-restore.json"))
        readOnly = false
        saved = s
        refreshPlan(force: true)
    }

    // MARK: Plan

    func refreshPlan(force: Bool = false) {
        let key = Engine.dayKey(now)
        if !force, let p = saved.plan, p.day == key, !(p.blocks.first?.kind == .placement && saved.placed) { return }
        let old = saved.plan?.day == key ? (saved.plan?.blocks.filter { $0.done && $0.kind != .placement } ?? []) : []
        var new = Engine.plan(saved, skills: skills, tasks: tasks, now: now)
        if !old.isEmpty {
            // Changing the length of the day never erases what you've already done.
            let kinds = Set(old.map(\.kind))
            new.blocks = old + new.blocks.filter { !kinds.contains($0.kind) }
        }
        saved.plan = new
    }

    func finish(_ block: Block?) {
        guard let block, let i = saved.plan?.blocks.firstIndex(where: { $0.id == block.id }) else { return }
        saved.plan?.blocks[i].done = true
    }

    func addTime(_ seconds: Double) {
        guard seconds > 1 else { return }
        saved.secondsByDay[Engine.dayKey(now), default: 0] += min(seconds, 3 * 3600)
    }

    var streak: Int {
        var n = 0, d = now
        if (saved.secondsByDay[Engine.dayKey(d)] ?? 0) < 60 { d = d.addingTimeInterval(-Engine.day) }
        while (saved.secondsByDay[Engine.dayKey(d)] ?? 0) >= 60 { n += 1; d = d.addingTimeInterval(-Engine.day) }
        return n
    }

    // MARK: Learning

    func mastery(_ id: String) -> Double { Engine.mastery(saved.skills[id] ?? SkillState(), now: now) }

    func record(_ skill: String, item: Item?, right: Bool, by e: Engine.Evidence, testing: Bool = false) {
        guard Library.skillByID[skill] != nil else { return }
        saved.skills[skill] = Engine.update(saved.skills[skill] ?? SkillState(), right: right, by: e, now: now, testing: testing)
        if let item, Library.itemByID[item.id] != nil {
            saved.items[item.id] = ItemState(last: now, right: right, times: (saved.items[item.id]?.times ?? 0) + 1)
        }
    }

    func lessonRead(_ skill: String) { saved.skills[skill, default: SkillState()].lastLesson = now }

    func answer(_ m: Mistake, right: Bool) {
        guard let i = saved.mistakes.firstIndex(where: { $0.id == m.id }) else { return }
        saved.mistakes[i] = Engine.answer(saved.mistakes[i], right: right, now: now)
        record(m.skill, item: nil, right: right, by: .typed)
    }

    /// A finished text: every mistake goes to the notebook and to the skill it belongs to.
    func file(_ work: Work) {
        saved.works.append(work)
        guard let f = work.feedback else { return }
        absorb(f, module: work.module, workID: work.id)
    }

    func attach(_ f: Feedback, to workID: String) {
        guard let i = saved.works.firstIndex(where: { $0.id == workID }) else { return }
        saved.works[i].feedback = f
        absorb(f, module: saved.works[i].module, workID: workID)
    }

    private func absorb(_ f: Feedback, module: Module, workID: String) {
        let wrong = Set(f.mistakes.map(\.skill))
        saved.mistakes = Engine.reopen(saved.mistakes, skills: wrong, now: now)
        for m in f.mistakes {
            saved.mistakes.append(Mistake(date: now, source: module, skill: m.skill, sentence: m.sentence, fixed: m.fixed,
                                          original: m.original, corrected: m.corrected, why: m.why, due: Engine.startOfDay(now, plus: 1)))
        }
        // One update per skill and per text, plus one more when the same mistake keeps coming back.
        for s in wrong {
            record(s, item: nil, right: false, by: .ownText)
            if f.mistakes.filter({ $0.skill == s }).count >= 3 { record(s, item: nil, right: false, by: .ownText) }
        }
        for s in Set(f.usedWell).subtracting(wrong) { record(s, item: nil, right: true, by: .ownText) }
    }

    /// "This correction is wrong": forget it.
    func discard(_ m: Mistake) { saved.mistakes.removeAll { $0.id == m.id } }

    func answered(_ doc: Doc, _ q: Doc.Question, right: Bool) {
        saved.answers.append(CompAnswer(date: now, module: doc.module, docID: doc.id, level: doc.level, kind: q.type, right: right))
    }

    // MARK: Documents

    static let builtIn: [Doc] = ComprehensionData.items.map { c in
        Doc(id: c.id, module: c.kind == .listen ? .listen : .read, level: c.level, title: c.title, context: c.context, text: c.text,
            questions: c.questions.map { q in
                // The key is spread over A–D, always in the same way for the same question.
                let right = q.options[q.answer]
                let o = q.options.sorted { a, b in stable(q.prompt + a) < stable(q.prompt + b) }
                return Doc.Question(prompt: q.prompt, options: o, answer: o.firstIndex(of: right) ?? 0, why: q.why, type: "detail")
            })
    }

    nonisolated static func stable(_ s: String) -> UInt64 { s.utf8.reduce(14695981039346656037) { ($0 ^ UInt64($1)) &* 1099511628211 } }

    var allDocs: [Doc] { Self.builtIn + saved.docs }

    /// A document you haven't answered yet, nearest to your level.
    func nextDoc(_ m: Module) -> Doc? {
        let done = Set(saved.answers.map(\.docID))
        let l = Engine.level(m, saved).map { Double($0.low + $0.high) / 2 } ?? 5.6
        return allDocs.filter { $0.module == m && !done.contains($0.id) }
            .min { a, b in
                let x = abs(Engine.difficulty(a.level) - l), y = abs(Engine.difficulty(b.level) - l)
                return x != y ? x < y : (a.generated && !b.generated)
            }
    }

    func levelToMake(_ m: Module) -> String {
        guard let l = Engine.level(m, saved) else { return "B1" }
        return l.high >= 9 ? "C1" : l.high >= 6 ? "B2" : "B1"
    }

    static let topics = ["housing and neighbours", "work and remote work", "public transport", "health and the medical system", "school and training", "the environment in the city",
                         "volunteering and community life", "technology and privacy", "food and shopping habits", "culture and festivals", "immigration and settling in", "sport and leisure",
                         "personal finance", "winter and the weather", "family life", "small businesses", "travel in Canada", "media and the news", "science for the public", "city planning"]

    func makeDoc(_ m: Module, topic: String? = nil) async throws -> Doc {
        let used = saved.docs.count
        let d = try await claude.document(m, level: levelToMake(m), topic: topic ?? Self.topics[(used * 7 + (m == .read ? 3 : 0)) % Self.topics.count],
                                          words: weakWords.shuffled().prefix(6).map(\.fr))
        saved.docs.append(d)
        return d
    }

    // MARK: Claude

    func checkClaude() async {
        claudeState = .checking
        do { claudeState = try await claude.isSignedIn() ? .ready : .notSignedIn } catch ClaudeError.notInstalled { claudeState = .notInstalled } catch {
            claudeState = .failed(error.localizedDescription)
        }
    }

    /// Opens Terminal with the official installer (if needed) and the official sign-in. Nothing goes through this app.
    func connectClaude() {
        let script = """
        #!/bin/zsh
        clear
        echo "Élan Coach: connecting your Claude plan"
        echo
        export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
        if ! command -v claude >/dev/null; then
          echo "Step 1 of 2: installing Claude Code (official installer from claude.ai)…"
          curl -fsSL https://claude.ai/install.sh | bash || { echo; echo "The installation failed. Check your internet and click Connect again."; exit 1; }
        fi
        echo
        echo "Step 2 of 2: sign in with your Claude account in the browser window that opens."
        echo
        claude auth login && echo && echo "✅ Done. Go back to Élan Coach. You can close this window."
        """
        let url = folder.appendingPathComponent("Connect Claude.command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            NSWorkspace.shared.open(url)
        } catch { problem = "Terminal couldn't be opened: \(error.localizedDescription)" }
    }

    // MARK: Élan on the iPhone

    private struct PhoneBackup: Decodable {
        struct State: Decodable { var lapses: Int?; var reps: Int?; var stability: Double?; var suspended: Bool? }
        var states: [String: State]
        struct Prefs: Decodable { var examDate: Date? }
    }

    /// Reads the backup Élan writes to iCloud Drive and picks the words you keep forgetting. Never writes to it.
    func loadElanBackup() {
        weakWords = []
        guard !saved.prefs.elanBackupPath.isEmpty else { return }
        guard let raw = try? Data(contentsOf: URL(fileURLWithPath: saved.prefs.elanBackupPath)) else { return }
        weakWords = Self.weakWords(in: raw)
    }

    static func weakWords(in raw: Data) -> [DeckSentence] {
        guard let b = try? JSONDecoder().decode(PhoneBackup.self, from: raw) else { return [] }
        let score: [(DeckSentence, Double)] = Library.deck.words.compactMap { w in
            guard let s = b.states[w.id], (s.reps ?? 0) > 1, !(s.suspended ?? false) else { return nil }
            let v = Double(s.lapses ?? 0) * 2 + max(0, 3 - (s.stability ?? 0)) * 0.5
            return v >= 2 ? (w, v) : nil
        }
        return score.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }.prefix(60).map { $0.0 }
    }
}

extension Saved: Equatable {
    static func == (a: Saved, b: Saved) -> Bool {
        a.skills == b.skills && a.items == b.items && a.mistakes == b.mistakes && a.works == b.works && a.answers == b.answers && a.docs == b.docs
            && a.secondsByDay == b.secondsByDay && a.plan == b.plan && a.placed == b.placed && a.placementDate == b.placementDate && a.prefs == b.prefs && a.drafts == b.drafts
    }
}

#if DEBUG || TESTING
/// Made-up progress for the screenshots in the tests.
enum Demo {
    static func data(_ now: Date) -> Saved {
        var s = Saved()
        s.placed = true
        s.placementDate = now.addingTimeInterval(-6 * Engine.day)
        s.prefs.examDate = now.addingTimeInterval(102 * Engine.day)
        for (i, k) in Library.skills.enumerated() {
            var st = SkillState()
            st.p = [0.25, 0.7, 0.5, 0.85, 0.4, 0.6][i % 6]; st.seen = 4; st.right = 3; st.last = now.addingTimeInterval(-Double(i % 5 + 1) * Engine.day); st.strength = 8
            if i % 6 == 0 { st.textErrors = [now.addingTimeInterval(-Engine.day), now.addingTimeInterval(-2 * Engine.day)] }
            s.skills[k.id] = st
        }
        let f = sample
        s.works = [Work(date: now.addingTimeInterval(-Engine.day), module: .write, taskID: "tef-eb", title: "Section B · Lettre d'opinion",
                        prompt: "« Les réseaux sociaux font plus de mal que de bien. »", text: sampleText, words: 40, seconds: 1500, feedback: f)]
        s.mistakes = f.mistakes.map { Mistake(date: now.addingTimeInterval(-Engine.day), source: .write, skill: $0.skill, sentence: $0.sentence, fixed: $0.fixed, original: $0.original, corrected: $0.corrected, why: $0.why, due: now.addingTimeInterval(-3600)) }
        for i in 0..<7 where i != 3 { s.secondsByDay[Engine.dayKey(now.addingTimeInterval(-Double(i) * Engine.day))] = Double(1800 + i * 300) }
        for i in 0..<16 { s.answers.append(CompAnswer(date: now.addingTimeInterval(-Double(i) * 7200), module: i % 2 == 0 ? .listen : .read, docID: "x\(i)", level: i % 3 == 0 ? "B2" : "B1", kind: "detail", right: i % 4 != 0)) }
        return s
    }
    /// Answers like Claude Code would, without the internet.
    static func fakeClaude(in dir: URL) -> String {
        func wrap(_ key: String, _ v: Any) -> Data {
            var d: [String: Any] = ["type": "result", "is_error": false, "result": "ok"]
            d[key] = v
            return (try? JSONSerialization.data(withJSONObject: d)) ?? Data()
        }
        let f = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(sample))) ?? [:]
        try? wrap("structured_output", f).write(to: dir.appendingPathComponent("f.json"))
        try? wrap("result", "Bonjour ! Oui, bien sûr. Le cours a lieu le mardi soir, de dix-huit heures à vingt heures. Qu'est-ce que vous aimeriez savoir ?").write(to: dir.appendingPathComponent("t.json"))
        let p = dir.appendingPathComponent("claude")
        try? """
        #!/bin/zsh
        if [[ "$1" == auth ]]; then echo '{"loggedIn": true}'; exit 0; fi
        cat > /dev/null
        sleep 0.6
        if [[ "$*" == *'"corrected"'* ]]; then cat "\(dir.path)/f.json"; else cat "\(dir.path)/t.json"; fi
        """.write(to: p, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p.path)
        return p.path
    }
    static let sampleText = "Madame, Monsieur,\nJe pense que les réseaux sociaux sont un grande problème. Les jeunes passe beaucoup des heures sur son téléphone. Mais il permet de rester en contact avec la famille."
    static let sample = Feedback(corrected: "Madame, Monsieur,\nJe pense que les réseaux sociaux sont un grand problème. Les jeunes passent beaucoup d'heures sur leur téléphone. Mais ils permettent de rester en contact avec la famille.",
        mistakes: [
            .init(sentence: "Je pense que les réseaux sociaux sont un grande problème.", fixed: "Je pense que les réseaux sociaux sont un grand problème.", original: "un grande problème", corrected: "un grand problème", why: "Problème is masculine.", skill: "accord_adj", severity: 2),
            .init(sentence: "Les jeunes passe beaucoup des heures sur son téléphone.", fixed: "Les jeunes passent beaucoup d'heures sur leur téléphone.", original: "beaucoup des heures", corrected: "beaucoup d'heures", why: "After beaucoup, use de or d'.", skill: "articles", severity: 2),
            .init(sentence: "Les jeunes passe beaucoup des heures sur son téléphone.", fixed: "Les jeunes passent beaucoup d'heures sur leur téléphone.", original: "passe", corrected: "passent", why: "Les jeunes is plural.", skill: "present", severity: 2)],
        usedWell: ["registre"], strengths: ["Your opinion is clear from the first sentence.", "Correct formal opening."],
        topFixes: ["Reach 200 words: this text stops after one argument.", "Give an example for each argument."],
        upgrades: [.init(yours: "un grand problème", better: "un enjeu majeur", why: "More precise and typical of B2 writing.")],
        nclcLow: 5, nclcHigh: 5, verdict: "The message is clear, but the text is far too short and basic agreements are often wrong.")
}
#endif
