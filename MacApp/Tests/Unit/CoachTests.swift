import XCTest
@testable import ElanCoach

@MainActor
final class CoachTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_798_800_000) // January 2027, around noon in Toronto
    func at(_ days: Double) -> Date { t0.addingTimeInterval(days * Engine.day) }

    // MARK: Library

    func testContentIsBundledAndSound() {
        XCTAssertEqual(Library.skills.count, 36)
        XCTAssertGreaterThan(Library.deck.sentences.count, 1000)
        XCTAssertGreaterThan(Library.deck.words.count, 800)
        for s in Library.skills {
            XCTAssertGreaterThanOrEqual(s.items.count, 7, s.id)
            XCTAssertEqual(Engine.placementItems(s).count, 2, s.id)
            for i in s.items {
                XCTAssertFalse(i.answers.isEmpty)
                if i.kind == .choice { XCTAssertTrue(i.options.contains(i.answers[0]), i.prompt) }
                for a in i.answers { XCTAssertEqual(Engine.check(a, against: i.answers), .right, a) }
                // No wrong option may be accepted as right.
                if i.kind == .choice { for o in i.options where o != i.answers[0] { XCTAssertNotEqual(o, i.answers[0]) } }
            }
        }
        XCTAssertEqual(Set(Coach.builtIn.map(\.id)).count, Coach.builtIn.count)
        let keys = Coach.builtIn.flatMap(\.questions).map(\.answer)
        for k in 0..<4 { XCTAssertGreaterThan(keys.filter { $0 == k }.count, 3, "answers must not all be the same letter") }
    }

    func testChecking() {
        XCTAssertEqual(Engine.check("  Je l’aide. ", against: ["Je l'aide"]), .right)
        XCTAssertEqual(Engine.check("Rien n'a changé !", against: ["Rien n'a changé"]), .right)
        XCTAssertEqual(Engine.check("probleme", against: ["problème"]), .accent)
        XCTAssertEqual(Engine.check("a", against: ["à"]), .wrong)
        XCTAssertEqual(Engine.check("ou", against: ["où"]), .wrong)
        XCTAssertEqual(Engine.check("", against: ["x"]), .wrong)
        XCTAssertEqual(Engine.words("J'ai vu l’ami — hier !"), 4)
    }

    // MARK: Mastery

    func testMasteryMovesTheRightWay() {
        var s = SkillState()
        let up = Engine.update(s, right: true, by: .typed, now: t0), down = Engine.update(s, right: false, by: .typed, now: t0)
        XCTAssertGreaterThan(up.p, s.p); XCTAssertLessThan(down.p, s.p)
        // Typing it proves more than recognising it.
        XCTAssertGreaterThan(up.p, Engine.update(s, right: true, by: .choice, now: t0).p)
        s = up
        XCTAssertLessThan(Engine.mastery(s, now: at(40)), Engine.mastery(s, now: at(1)))
        // Cramming on one day doesn't make the memory last longer; coming back does.
        let crammed = (0..<5).reduce(up) { a, _ in Engine.update(a, right: true, by: .typed, now: t0) }
        XCTAssertEqual(crammed.strength, up.strength)
        XCTAssertGreaterThan(Engine.update(up, right: true, by: .typed, now: at(2)).strength, up.strength)
    }

    func testYourOwnMistakesComeFirst() {
        var saved = Saved()
        for k in Library.skills { var s = SkillState(); s.p = 0.6; s.last = at(-2); saved.skills[k.id] = s }
        for _ in 0..<3 { saved.skills["negation"] = Engine.update(saved.skills["negation"]!, right: false, by: .ownText, now: at(-1)) }
        XCTAssertEqual(Engine.ranked(saved, Library.skills, now: t0).first?.skill.id, "negation")
    }

    // MARK: Mistake notebook

    func testAMistakeNeedsThreeDifferentDays() {
        var m = Mistake(date: t0, source: .write, skill: "genre", sentence: "un solution", fixed: "une solution", original: "un", corrected: "une", why: "", due: at(1))
        m = Engine.answer(m, right: true, now: at(1)); m = Engine.answer(m, right: true, now: at(1.1))
        XCTAssertEqual(m.status, .active); XCTAssertEqual(m.rightDays.count, 1); XCTAssertGreaterThan(m.due, at(2.5))
        m = Engine.answer(m, right: true, now: at(4))
        XCTAssertEqual(m.status, .active)
        m = Engine.answer(m, right: true, now: at(12))
        XCTAssertEqual(m.status, .cleared)
        // The same kind of mistake in a new text brings it back.
        let back = Engine.reopen([m], skills: ["genre"], now: at(20))
        XCTAssertEqual(back[0].status, .active); XCTAssertEqual(back[0].rightDays.count, 0)
        // A wrong answer starts the three days again.
        var w = Engine.answer(m, right: false, now: at(20))
        XCTAssertEqual(w.rightDays.count, 0); w.status = .active
        XCTAssertLessThan(w.due, at(21.5))
    }

    func testFeedbackFlowsEverywhere() {
        let c = coach()
        c.clock = { self.t0 }
        c.saved.placed = true
        let before = c.mastery("articles")
        let w = Work(date: t0, module: .write, taskID: "tef-eb", title: "x", prompt: "p", text: Demo.sampleText, words: 40, seconds: 900)
        c.file(w)
        c.attach(Demo.sample, to: w.id)
        XCTAssertEqual(c.saved.mistakes.count, 3)
        XCTAssertLessThan(c.mastery("articles"), before)
        XCTAssertTrue(Engine.due(c.saved, now: t0).isEmpty, "not the same day")
        XCTAssertEqual(Engine.due(c.saved, now: at(1)).count, 3)
        c.clock = { self.at(1) }
        c.refreshPlan(force: true)
        XCTAssertEqual(c.saved.plan?.blocks.first?.kind, .fix)
        XCTAssertEqual(Engine.level(.write, c.saved)?.low, 5)
    }

    // MARK: Plan

    func testPlans() {
        var s = Saved()
        XCTAssertEqual(Engine.plan(s, skills: Library.skills, tasks: PracticeData.tasks, now: t0).blocks.map(\.kind), [.placement])
        s.placed = true
        for m in [30, 60, 90, 120] {
            s.prefs.minutes = m
            let p = Engine.plan(s, skills: Library.skills, tasks: PracticeData.tasks, now: t0)
            print("PLAN \(m) min ->", p.minutes, p.blocks.map { "\($0.kind.rawValue):\($0.minutes)" }.joined(separator: " "), p.blocks.compactMap(\.taskID))
            XCTAssertTrue(p.blocks.contains { $0.kind == .drill } || m == 30)
            XCTAssertTrue(p.blocks.contains { [.write, .speak].contains($0.kind) } || m == 30)
            XCTAssertTrue((m - 12...m + 8).contains(p.minutes), "\(m) min day lasts \(p.minutes)")
        }
        s.prefs.exam = "TCF Canada"
        XCTAssertTrue(Engine.plan(s, skills: Library.skills, tasks: PracticeData.tasks, now: t0).blocks.compactMap(\.taskID).allSatisfy { $0.hasPrefix("tcf") })
    }

    func testDrillsMixSkillsWithoutRepeats() {
        let k = Array(Library.skills.prefix(3))
        let d = Engine.drill(Saved(), skills: k, count: 13, now: t0)
        XCTAssertEqual(d.count, 13)
        XCTAssertEqual(Set(d.map { $0.1.id }).count, 13)
        for i in 1..<9 { XCTAssertNotEqual(d[i].0.id, d[i - 1].0.id, "skills must alternate") }
    }

    /// The first 30 days with a simulated learner: does aiming at weaknesses beat practising at random?
    func testTargetingBeatsRandom() {
        func run(targeted: Bool, seed: UInt64) -> (all: Double, weak: Double) {
            var g = Seeded(seed), saved = Saved()
            var truth: [String: Double] = [:]
            for k in Library.skills { truth[k.id] = Double.random(in: 0.1...0.9, using: &g) }
            let weak = truth.filter { $0.value < 0.35 }.map(\.key).sorted()
                        // The placement test comes first, as in the app.
            for k in Library.skills {
                for i in Engine.placementItems(k) {
                    let e = Engine.evidence(for: i.kind), ok = Double.random(in: 0...1, using: &g) < truth[k.id]! * (1 - e.slip) + (1 - truth[k.id]!) * e.guess
                    saved.skills[k.id] = Engine.update(saved.skills[k.id] ?? SkillState(), right: ok, by: e, now: at(-1), testing: true)
                    if !ok { break }
                }
            }
            for d in 0..<30 {
                let now = at(Double(d))
                let picked = targeted ? Engine.ranked(saved, Library.skills, now: now).prefix(3).map { $0.skill } : Array(Library.skills.shuffled(using: &g).prefix(3))
                for (s, i) in Engine.drill(saved, skills: picked, count: 13, now: now) {
                    let e = Engine.evidence(for: i.kind), p = truth[s.id]!
                    let ok = Double.random(in: 0...1, using: &g) < p * (1 - e.slip) + (1 - p) * e.guess
                    saved.skills[s.id] = Engine.update(saved.skills[s.id] ?? SkillState(), right: ok, by: e, now: now)
                    saved.items[i.id] = ItemState(last: now, right: ok, times: 1)
                    truth[s.id] = p + (1 - p) * 0.05
                }
                for k in truth.keys { truth[k]! *= 0.997 }
            }
            let w = Dictionary(uniqueKeysWithValues: Library.skills.map { ($0.id, Double($0.weight)) })
            let total = w.values.reduce(0, +)
            return (truth.map { $0.value * w[$0.key]! }.reduce(0, +) / total, weak.map { truth[$0]! }.reduce(0, +) / Double(max(1, weak.count)))
        }
        var a = (0.0, 0.0), b = (0.0, 0.0)
        for s in 1...30 {
            let x = run(targeted: true, seed: UInt64(s)), y = run(targeted: false, seed: UInt64(s))
            a.0 += x.all / 30; a.1 += x.weak / 30; b.0 += y.all / 30; b.1 += y.weak / 30
        }
        print(String(format: "SIM targeted all %.3f weak %.3f | random all %.3f weak %.3f", a.0, a.1, b.0, b.1))
        XCTAssertGreaterThan(a.0, b.0)
        XCTAssertGreaterThan(a.1, b.1 + 0.05, "weak spots must improve clearly faster")
    }

    func testAbilityEstimate() {
        func make(_ n: Int, right: (Int) -> Bool) -> [CompAnswer] { (0..<n).map { CompAnswer(date: t0, module: .read, docID: "\($0)", level: $0 % 2 == 0 ? "B1" : "B2", kind: "detail", right: right($0)) } }
        XCTAssertNil(Engine.ability(make(4) { _ in true }))
        let strong = Engine.ability(make(30) { _ in true })!.level, weak = Engine.ability(make(30) { $0 % 5 == 0 })!.level, b1 = Engine.ability(make(30) { $0 % 2 == 0 || $0 % 5 == 0 })!.level
        print("ABILITY all right \(strong), quarter right \(weak), B1 only \(b1)")
        XCTAssertGreaterThan(strong, 7.5); XCTAssertLessThan(weak, 4.5); XCTAssertTrue((4.5...7.5).contains(b1))
    }

    // MARK: Claude

    /// A stand-in for Claude Code that records how it was called and answers with a file.
    func fake(_ answer: String, exit code: Int = 0) throws -> (Claude, URL) {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try answer.write(to: d.appendingPathComponent("answer.json"), atomically: true, encoding: .utf8)
        let p = d.appendingPathComponent("claude")
        try "#!/bin/zsh\nprint -rl -- \"$@\" > \"\(d.path)/args\"\nenv > \"\(d.path)/env\"\ncat > \"\(d.path)/stdin\"\ncat \"\(d.path)/answer.json\"\nexit \(code)\n".write(to: p, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p.path)
        return (Claude(customPath: p.path), d)
    }

    func envelope(_ o: Any, error: Bool = false) -> String {
        let d = error ? ["type": "result", "is_error": true, "result": o] : ["type": "result", "is_error": false, "result": "ok", "structured_output": o]
        return String(decoding: try! JSONSerialization.data(withJSONObject: d), as: UTF8.self)
    }

    func testCorrectionRoundTrip() async throws {
        setenv("ANTHROPIC_API_KEY", "should-not-be-used", 1)
        let task = PracticeData.tasks.first { $0.id == "tef-eb" }!
        var f = Demo.sample
        f.mistakes.append(.init(sentence: "Cette phrase n'existe pas dans le texte.", fixed: "Autre.", original: "n'existe pas dans", corrected: "x", why: "", skill: "genre", severity: 1))
        let o = try JSONSerialization.jsonObject(with: JSONEncoder().encode(f))
        let (c, dir) = try fake(envelope(o))
        let long = Demo.sampleText + String(repeating: " Voilà encore une phrase assez longue.", count: 4000)
        let r = try await c.correct(task: task, prompt: "« Sujet »", text: long, spoken: false, seconds: 1200)
        XCTAssertEqual(r.mistakes.count, 3, "a correction of something you never wrote is dropped")
        let sent = try String(contentsOf: dir.appendingPathComponent("stdin"), encoding: .utf8)
        XCTAssertTrue(sent.contains("sont un grande problème") && sent.contains("at least 200 words"))
        let args = try String(contentsOf: dir.appendingPathComponent("args"), encoding: .utf8)
        XCTAssertTrue(args.contains("--json-schema") && args.contains("sonnet"))
        XCTAssertFalse(try String(contentsOf: dir.appendingPathComponent("env"), encoding: .utf8).contains("ANTHROPIC_API_KEY"))
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(Prompts.correctionSchema.utf8)))
        for s in [Prompts.documentSchema, Prompts.drillSchema, Prompts.solveSchema] { XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(s.utf8))) }
        // Also when Claude puts the JSON in the text instead.
        let (c2, _) = try fake(String(decoding: try JSONSerialization.data(withJSONObject: ["type": "result", "is_error": false, "result": "Voici :\n```json\n" + String(decoding: try JSONEncoder().encode(f), as: UTF8.self) + "\n```"]), as: UTF8.self))
        let r2 = try await c2.correct(task: task, prompt: "x", text: Demo.sampleText, spoken: false, seconds: 1)
        XCTAssertEqual(r2.mistakes.count, 3)
    }

    func testClaudeErrorsAreExplained() async throws {
        func error(_ s: String) async -> ClaudeError? {
            do { let (c, _) = try fake(envelope(s, error: true), exit: 1); _ = try await c.text("x", system: "y"); return nil } catch { return error as? ClaudeError }
        }
        let a = await error("Authentication error · Claude Code isn't signed in"), b = await error("You've hit your limit · resets 5pm"), d = await error("Network down")
        XCTAssertEqual(a, .notSignedIn)
        if case .limit = b {} else { XCTFail("\(String(describing: b))") }
        if case .failed = d {} else { XCTFail("\(String(describing: d))") }
        do { _ = try await Claude(customPath: "/nowhere").text("x", system: "y") } catch { XCTAssertEqual(error as? ClaudeError, .notInstalled) }
        let (yes, _) = try fake("{\"loggedIn\": true}")
        let ok = try await yes.isSignedIn()
        XCTAssertTrue(ok)
    }

    func testGeneratedQuestionsMustSurviveABlindCheck() {
        XCTAssertEqual(Claude.agreed(["a", "b", "c"], [0, -1, 2]) { ["a": 0, "b": 1, "c": 2][$0]! }, ["a", "c"])
        XCTAssertTrue(Claude.agreed(["a"], []) { _ in 0 }.isEmpty)
    }

    // MARK: Files

    func coach(_ d: URL? = nil) -> Coach { Coach(folder: d ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }

    func testSavingAndDamage() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = coach(d)
        c.saved = Demo.data(Date())
        c.saveNow()
        XCTAssertEqual(coach(d).saved.mistakes.count, 3)
        XCTAssertEqual(coach(d).saved.works.first?.feedback, Demo.sample)
        try Data("{broken".utf8).write(to: d.appendingPathComponent("coach.json"))
        let again = coach(d)
        XCTAssertEqual(again.saved.mistakes.count, 3, "restored from the daily backup")
        XCTAssertNotNil(again.problem)
        // A file from an older version, with keys missing.
        let old = try Coach.decoder.decode(Saved.self, from: Data("{\"placed\":true,\"prefs\":{\"minutes\":90}}".utf8))
        XCTAssertTrue(old.placed); XCTAssertEqual(old.prefs.minutes, 90); XCTAssertEqual(old.prefs.model, "sonnet")
    }

    func testReadsElanBackup() throws {
        let w = Library.deck.words
        let raw = "{\"states\":{\"\(w[0].id)\":{\"phase\":\"review\",\"lapses\":4,\"reps\":9,\"stability\":1.2,\"due\":700000000},\"\(w[1].id)\":{\"lapses\":0,\"reps\":9,\"stability\":60}},\"log\":[]}"
        XCTAssertEqual(Coach.weakWords(in: Data(raw.utf8)).map(\.id), [w[0].id])
        XCTAssertTrue(Coach.weakWords(in: Data("nope".utf8)).isEmpty)
    }

    func testDictation() {
        let r = Dictation.compare(right: "Il faut que tu sois prêt.", typed: "il faut que sois pret")
        XCTAssertEqual(r.map(\.mark), [.ok, .ok, .ok, .missed, .ok, .accent])
        XCTAssertEqual(Speaker.turns(in: "— Tu viens ? — Oui !"), ["Tu viens ?", "Oui !"])
    }
}

struct Seeded: RandomNumberGenerator {
    var s: UInt64
    init(_ s: UInt64) { self.s = s &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
}
