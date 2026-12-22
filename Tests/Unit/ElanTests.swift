import AVFoundation
import XCTest
@testable import Elan

@MainActor
final class ElanTests: XCTestCase {
    private func folder() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: ElanTests.self).url(forResource: name, withExtension: "apkg"))
        return try Data(contentsOf: url)
    }

    /// 10:00 on a fixed summer-free day, so results never depend on when the test runs.
    private func day(_ n: Int, hour: Int = 10) -> Date {
        let base = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: hour))!
        return Calendar.current.date(byAdding: .day, value: n, to: base)!
    }

    // MARK: Scheduling

    func testButtonsMatchAnki() {
        let sch = Store(directory: folder()).scheduler
        let now = day(0)
        let new = CardState()
        XCTAssertEqual([Rating.again, .hard, .good, .easy].map { sch.preview(new, rating: $0, cardID: "x", now: now) }.prefix(3), ["1m", "6m", "10m"])
        let s1 = sch.schedule(new, rating: .good, cardID: "x", now: now)
        XCTAssertEqual(s1.phase, .learning)
        let s2 = sch.schedule(s1, rating: .good, cardID: "x", now: now.addingTimeInterval(600))
        XCTAssertEqual(s2.phase, .review)
        let lapse = sch.schedule(s2, rating: .again, cardID: "x", now: day(4))
        XCTAssertEqual(lapse.phase, .relearning)
        XCTAssertEqual(lapse.due.timeIntervalSince(day(4)), 600, accuracy: 1)
    }

    func testIntervalsAreOrdered() {
        let sch = Store(directory: folder()).scheduler
        var rng = SeededRNG(state: 3)
        for i in 0..<3000 {
            var s = CardState()
            s.phase = .review
            s.stability = Double.random(in: 0.2...300, using: &rng)
            s.difficulty = Double.random(in: 1...10, using: &rng)
            s.lastReview = day(0)
            let now = day(Int.random(in: 1...200, using: &rng))
            let d = [Rating.hard, .good, .easy].map { sch.daysBetween(now, sch.schedule(s, rating: $0, cardID: "c\(i)", now: now).due) }
            XCTAssertTrue(d[0] >= 1 && d[0] <= d[1] && d[1] < d[2], "\(d)")
        }
    }

    // MARK: Queue

    func testGuideComesFirstAndIsFree() {
        let store = Store(directory: folder())
        let q = store.currentQueue(now: day(0))
        let guide = store.cards.filter { $0.deck == "00" }.count
        XCTAssertGreaterThan(guide, 5)
        XCTAssertTrue(q.new.prefix(guide).allSatisfy { store.cardsByID[$0]?.deck == "00" })
        XCTAssertEqual(q.new.count, guide + store.settings.newPerDay)
        XCTAssertEqual(store.nextCard(deck: nil, reviewsSinceNew: 0, now: day(0)), q.new.first)
    }

    /// Everything right the first time: new cards must come in exactly the planned order, one section after the other.
    func testStaircaseOrder() {
        let store = Store(directory: folder())
        let home = Dictionary(store.cards.filter { !$0.isReverse }.map { ($0.note, $0.deck) }, uniquingKeysWith: { a, _ in a })
        var seen: [String] = []
        var dayOf: [String: Int] = [:]
        for d in 0..<205 {
            var now = day(d)
            var sinceNew = 0
            for _ in 0..<3000 {
                guard let id = store.nextCard(deck: nil, reviewsSinceNew: sinceNew, now: now) else {
                    guard let due = store.nextLearningDue(deck: nil, now: now), due.timeIntervalSince(now) < 1800 else { break }
                    now = due
                    continue
                }
                if store.kind(of: id) == .new { seen.append(id); dayOf[id] = d; sinceNew = 0 } else { sinceNew += 1 }
                if store.cardsByID[id]!.isLesson { store.completeLesson(id, now: now) } else { _ = store.answer(id, rating: .good, seconds: 5, now: now) }
                now = now.addingTimeInterval(5)
            }
        }
        var blocks: [String] = []
        for id in seen {
            let c = store.cardsByID[id]!
            let s = (home[c.note] ?? "?") + (c.isReverse ? "r" : "")
            if blocks.last != s { blocks.append(s) }
        }
        print("YEAR staircase \(blocks.joined(separator: " "))")
        XCTAssertEqual(blocks.prefix(38).map { $0 }, ["00", "B0", "29", "30", "35", "03", "04", "36", "25", "22", "22r", "05", "05r",
                                                     "06", "06r", "31", "31r", "28", "01", "02", "07", "07r", "34", "27", "34r",
                                                     "37", "33", "37r", "10", "10r", "11", "11r", "12", "12r", "13", "17", "17r", "13r"])
        XCTAssertEqual(Set(blocks).count, blocks.count, "a section was interrupted")
        XCTAssertEqual(seen.count, store.cards.count)
        for id in seen {
            let c = store.cardsByID[id]!
            guard c.isReverse, let f = store.cards.first(where: { $0.note == c.note && !$0.isReverse }) else { continue }
            XCTAssertGreaterThanOrEqual(dayOf[id]! - dayOf[f.id]!, 2)
        }
    }

    /// With mistakes, missed days and a fast pace: one section at a time, always.
    func testStaircaseInRealLife() {
        for (pace, success) in [(15, 0.85), (35, 0.9)] {
            let store = Store(directory: folder())
            store.updateSettings { $0.newPerDay = pace }
            let home = Dictionary(store.cards.filter { !$0.isReverse }.map { ($0.note, $0.deck) }, uniquingKeysWith: { a, _ in a })
            var rng = SeededRNG(state: 11)
            for d in 0..<150 where Double.random(in: 0..<1, using: &rng) > 0.1 {
                store.simulateSession(at: day(d), success: success, rng: &rng)
            }
            var seen = Set<String>(), blocks: [String] = []
            for e in store.data.log where seen.insert(e.cardID).inserted {
                let c = store.cardsByID[e.cardID]!
                let s = home[c.note]! + (c.isReverse ? "r" : "")
                if blocks.last != s { blocks.append(s) }
            }
            print("YEAR \(pace) a day: \(seen.count) cards, \(blocks.count) blocks, \(blocks.count - Set(blocks).count) interrupted")
            XCTAssertLessThanOrEqual(blocks.count - Set(blocks).count, 2)
            XCTAssertGreaterThan(seen.count, 1200)
        }
    }

    /// Progress made with the old mixed order is kept, and the Base still comes first.
    func testOldProgressKeepsItsPlace() {
        let store = Store(directory: folder())
        let old = store.cards.filter { $0.kind == "rec" }.enumerated().filter { $0.offset % 9 == 0 }.map { $0.element }
        for c in old {
            _ = store.answer(c.id, rating: .good, seconds: 4, now: day(0))
            _ = store.answer(c.id, rating: .good, seconds: 4, now: day(0).addingTimeInterval(700))
        }
        for c in store.cards where c.deck == "00" { store.completeLesson(c.id, now: day(0)) }
        store.updateSettings { $0.maxReviewsPerDay = 9999 }
        let q = store.currentQueue(now: day(1))
        XCTAssertEqual(q.new.count, 15)
        XCTAssertTrue(q.new.allSatisfy { store.cardsByID[$0]?.deck == "B0" })
        XCTAssertEqual(store.data.states.count, old.count)
        XCTAssertEqual(store.currentStep, 1)
    }

    // MARK: Audio

    /// Every card of the two listening sections is read aloud on the question side, in clean French.
    func testListeningSectionsHaveAudio() throws {
        let store = Store(directory: folder())
        for deck in ["27", "37"] {
            let list = store.cards.filter { $0.deck == deck && !$0.isLesson }
            XCTAssertGreaterThan(list.count, 20)
            for c in list {
                XCTAssertTrue(c.speakFront, c.front)
                let said = Speaker.clean(c.spokenFront)
                XCTAssertFalse(said.isEmpty, c.front)
                XCTAssertNil(said.range(of: "[=_*\\[\\]()]|spoken|after|the ", options: .regularExpression), said)
            }
        }
        // The same cards read from the .apkg file.
        let r = try ApkgImporter.parseAny(data: fixture("ElanCLB7"), fileName: "x.apkg")
        for name in ["27 ", "37 "] {
            let ids = Set(r.decks.filter { $0.name.contains("· " + name) }.map { $0.id })
            let list = r.cards.filter { ids.contains($0.deck) && !$0.front.hasPrefix("📘") && r.guids[$0.id]?.ord == 0 }
            XCTAssertGreaterThan(list.count, 20)
            XCTAssertTrue(list.allSatisfy { $0.speakFront }, name)
        }
        XCTAssertEqual(Speaker.clean("Je n'en veux plus. / J'en veux plus."), "Je n'en veux plus. J'en veux plusse.")
    }

    /// The voice really produces sound for those sentences.
    func testVoiceProducesSound() {
        let voice = Speaker.bestVoice(for: "fr-CA")
        print("POOL voice \(voice?.identifier ?? "none")")
        for text in ["C'est pas grave.", "le livre, les livres"] {
            let synth = AVSpeechSynthesizer()
            let u = AVSpeechUtterance(string: text)
            u.voice = voice
            var frames = 0
            let done = expectation(description: text)
            done.assertForOverFulfill = false
            synth.write(u) { buffer in
                guard let b = buffer as? AVAudioPCMBuffer else { return }
                if b.frameLength == 0 { done.fulfill() } else { frames += Int(b.frameLength) }
            }
            wait(for: [done], timeout: 40)
            print("POOL sound \(frames) samples for \(text)")
            XCTAssertGreaterThan(frames, 5000)
        }
    }

    func testBacklogPausesNewCards() {
        let store = Store(directory: folder())
        var rng = SeededRNG(state: 2)
        for d in 0..<25 { store.simulateSession(at: day(d), success: 0.9, rng: &rng) }
        XCTAssertGreaterThan(store.currentQueue(now: day(25)).new.count, 0)
        let q = store.currentQueue(now: day(60))
        XCTAssertGreaterThan(q.reviews.count, 100)
        XCTAssertEqual(q.new.count, 0)
    }

    func testUndoAnswerAndLesson() {
        let store = Store(directory: folder())
        let now = Date()
        let lesson = store.currentQueue(now: now).new[0]
        store.completeLesson(lesson)
        XCTAssertTrue(store.isLessonSeen(lesson))
        XCTAssertEqual(store.undo(), lesson)
        XCTAssertFalse(store.isLessonSeen(lesson))
        let card = store.currentQueue(now: now).new.first { store.cardsByID[$0]?.isLesson == false }!
        _ = store.answer(card, rating: .good, seconds: 3, now: now)
        XCTAssertEqual(store.undo(), card)
        XCTAssertNil(store.data.states[card])
        XCTAssertEqual(store.today.reviews, 0)
    }

    func testForecastPutsTomorrowsCardsTomorrow() {
        let store = Store(directory: folder())
        let id = store.cards.first { $0.deck == "13" && !$0.isLesson }!.id
        var s = CardState()
        s.phase = .review
        s.stability = 1
        s.difficulty = 5
        s.reps = 2
        s.due = store.scheduler.dueInDays(1, from: Date())
        store.data.states[id] = s
        let f = store.forecast(days: 4)
        XCTAssertEqual(f[0], 0)
        XCTAssertEqual(f[1], 1)
    }

    /// A whole year with missed days: nothing may get stuck, explode or slow down.
    func testOneYear() {
        let store = Store(directory: folder())
        var rng = SeededRNG(state: 42)
        var perDay: [Int] = []
        var finished: Int?
        let real = store.cards.filter { !$0.isLesson }.count
        for d in 0..<365 {
            if Double.random(in: 0..<1, using: &rng) < 0.12 { continue }   // a lazy day
            perDay.append(store.simulateSession(at: day(d), success: 0.88, rng: &rng))
            let end = day(d).addingTimeInterval(6 * 3600)
            let left = store.currentQueue(now: end)
            XCTAssertEqual(left.reviews.count + left.learning.count, 0, "day \(d)")
            if finished == nil && store.data.states.count >= real { finished = d }
        }
        for (_, s) in store.data.states {
            XCTAssertTrue(s.stability.isFinite && s.stability > 0 && s.difficulty >= 1 && s.difficulty <= 10)
        }
        let sorted = perDay.sorted()
        print("YEAR answers/day median \(sorted[sorted.count / 2]) p90 \(sorted[sorted.count * 9 / 10]) max \(sorted.last!) | all cards seen on day \(finished ?? -1) | log \(store.data.log.count)")
        XCTAssertNotNil(finished)
        let t0 = Date()
        for _ in 0..<20 { _ = store.queuesByDeck(now: day(364)) }
        let ms = Date().timeIntervalSince(t0) / 20 * 1000
        let t1 = Date()
        let size = store.encodedBackup()?.count ?? 0
        print("YEAR deck list \(String(format: "%.1f", ms)) ms | backup \(size / 1024) KB in \(Int(Date().timeIntervalSince(t1) * 1000)) ms")
        XCTAssertLessThan(ms, 60)
    }

    // MARK: Import

    func testNewFormatPackage() throws {
        let r = try ApkgImporter.parseAny(data: fixture("modern"), fileName: "modern.apkg")
        XCTAssertEqual(r.cards.count, 4)
        XCTAssertEqual(r.cards[0].front, "la **maison**")
        XCTAssertEqual(r.cards[1].front, "the house")
        XCTAssertEqual(r.cards[2].front, "Je […] à Paris.")
        XCTAssertEqual(r.cards[3].front, "Je vais à [ville].")
        XCTAssertEqual(r.cards[0].frontAudio, ["maison.mp3"])
        XCTAssertEqual(r.mediaCount, 1)
        XCTAssertEqual(r.states[r.cards[0].id]?.stability ?? 0, 27.5, accuracy: 0.01)
        XCTAssertEqual(r.states[r.cards[2].id]?.suspended, true)
        XCTAssertEqual(r.decks.map { $0.name }, ["French › Vocab"])
    }

    func testGarbageIsRefused() {
        XCTAssertThrowsError(try ApkgImporter.parseAny(data: Data([0, 1, 2, 3, 0, 9]), fileName: "x.apkg"))
        XCTAssertThrowsError(try ApkgImporter.parseAny(data: Data([0x50, 0x4B, 3, 4, 0, 0, 0, 0]), fileName: "x.apkg"))
    }

    func testOwnDeckIsNotDoubled() throws {
        let store = Store(directory: folder())
        let total = store.cards.count
        store.updateSettings { s in s.disabledDecks = store.decks.map { $0.id }.filter { $0 != "99" } }
        let r = try ApkgImporter.parseAny(data: fixture("ElanCLB7"), fileName: "Elan CLB 7.apkg")
        XCTAssertEqual(r.cards.count, total)
        let (added, own) = store.addImported(r)
        XCTAssertEqual(added, 0)
        XCTAssertEqual(own, total)
        XCTAssertEqual(store.cards.count, total)
        XCTAssertTrue(store.isDeckEnabled("01"))
        XCTAssertTrue(store.isDeckEnabled("99"))
    }

    /// The previous version imported the deck as a second copy: it must merge without losing progress.
    func testOldDoubleImportIsMerged() throws {
        let dir = folder()
        var r = try ApkgImporter.parseAny(data: fixture("ElanCLB7"), fileName: "Elan CLB 7.apkg")
        r.guids = [:]
        let old = Store(directory: dir)
        let total = old.cards.count
        XCTAssertEqual(old.addImported(r).added, total)
        old.updateSettings { s in s.disabledDecks = old.decks.filter { $0.kind != "imported" && $0.id != "99" }.map { $0.id }; s.reverseEnabled = false }
        let studied = r.cards.filter { !$0.front.hasPrefix("📘") }.enumerated().filter { $0.offset % 7 == 0 }.map { $0.element }
        for c in studied { _ = old.answer(c.id, rating: .good, seconds: 4) }
        old.waitForSaves()

        let new = Store(directory: dir)
        XCTAssertEqual(new.cards.count, total)
        XCTAssertTrue(new.imported.cards.isEmpty)
        XCTAssertEqual(new.data.states.filter { $0.value.reps > 0 }.count, studied.count)
        XCTAssertTrue(new.data.states.keys.allSatisfy { new.cardsByID[$0] != nil })
        XCTAssertTrue(new.isDeckEnabled("01") && new.isDeckEnabled("99"))
        XCTAssertNotNil(new.importMessage)
        XCTAssertEqual(new.data.log.count, studied.count)
        new.waitForSaves()
        XCTAssertNil(Store(directory: dir).importMessage)
    }

    /// The Base was first available as an import into Élan 2.0: what was learned there moves to the built-in Base.
    func testImportedBaseIsMerged() throws {
        let dir = folder()
        let r = try ApkgImporter.parseAny(data: fixture("ElanCLB7"), fileName: "Elan CLB 7.apkg")
        let base = Set(r.decks.filter { $0.name.contains("Base") }.map { $0.id })
        var only = r
        only.guids = [:]
        only.decks = r.decks.filter { base.contains($0.id) }
        only.cards = r.cards.filter { base.contains($0.deck) }
        XCTAssertEqual(only.cards.count, 132)
        let old = Store(directory: dir)
        let total = old.cards.count
        XCTAssertEqual(old.addImported(only).added, 132)
        for c in only.cards.prefix(30) { _ = old.answer(c.id, rating: .good, seconds: 4) }
        old.waitForSaves()
        let new = Store(directory: dir)
        XCTAssertEqual(new.cards.count, total)
        let first = new.cards.filter { $0.deck == "B0" }.prefix(30)
        XCTAssertTrue(first.allSatisfy { $0.isLesson ? new.isLessonSeen($0.id) : new.state($0.id).reps == 1 })
    }

    // MARK: Safety

    func testBackupRoundTrip() throws {
        let a = Store(directory: folder())
        var rng = SeededRNG(state: 5)
        for d in 0..<4 { a.simulateSession(at: day(d), success: 0.9, rng: &rng) }
        a.addCustomCard(front: "se débrouiller", back: "to manage", reverse: true)
        a.addImported(try ApkgImporter.parseAny(data: fixture("modern"), fileName: "modern.apkg"))
        a.logPractice(.write, id: "tcf-e1", words: 70, text: "Bonjour", prompt: "Sujet")
        let file = try XCTUnwrap(a.encodedBackup())
        let b = Store(directory: folder())
        XCTAssertTrue(b.importProgress(from: file))
        XCTAssertEqual(b.data.states, a.data.states)
        XCTAssertEqual(b.imported.cards, a.imported.cards)
        XCTAssertEqual(b.data.practice.count, 1)
        XCTAssertEqual(b.cards.count, a.cards.count)
        XCTAssertFalse(b.importProgress(from: Data("{}".utf8)))
    }

    func testDamagedProgressFileIsRestored() throws {
        let dir = folder()
        let a = Store(directory: dir)
        var rng = SeededRNG(state: 6)
        a.simulateSession(at: Date(), success: 0.9, rng: &rng)
        a.waitForSaves()
        try Data("{ broken".utf8).write(to: dir.appendingPathComponent("elan-progress.json"))
        let b = Store(directory: dir)
        XCTAssertEqual(b.data.states.count, a.data.states.count)
        XCTAssertNotNil(b.importMessage)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(files.contains { $0.contains("unreadable") })
    }

    func testSigningDateIsRead() throws {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": end], format: .xml, options: 0)
        XCTAssertEqual(Signing.expiry(in: Data([0x30, 0x82, 1, 2]) + plist + Data([0, 1, 2])), end)
    }

    // MARK: Exam tab

    func testDrillsHaveEnoughGoodSentences() {
        let store = Store(directory: folder())
        let pool = SentencePool.sentences(from: store.cards, length: 25...130)
        print("POOL quiz \(pool.count) dictation \(SentencePool.sentences(from: store.cards, length: 20...75).count)")
        XCTAssertGreaterThan(pool.count, 500)
        for s in pool.prefix(150) {
            let d = SentencePool.distractors(for: s, in: pool)
            XCTAssertEqual(Set(d).count, 3)
            XCTAssertFalse(d.contains(s.en))
        }
    }

    func testDictationMarks() {
        let r = DictationCheck.compare(right: "Je suis allé à l'école hier.", typed: "je suis alle a l’école")
        XCTAssertEqual(r.map { $0.0 }, ["Je", "suis", "allé", "à", "l'école", "hier."])
        XCTAssertEqual(r.map { $0.1 }, [.ok, .ok, .accent, .accent, .ok, .missed])
    }

    func testComprehensionAnswersAreValid() {
        for item in ComprehensionData.items {
            for q in item.questions {
                XCTAssertEqual(q.options.count, 4, item.id)
                XCTAssertEqual(Set(q.options).count, 4, item.id)
                XCTAssertTrue(q.options.indices.contains(q.answer))
            }
        }
    }

    func testDialogueTurns() {
        XCTAssertEqual(Speaker.turns(in: "— Tu viens ? — Oui !").count, 2)
        XCTAssertEqual(Speaker.turns(in: "Une phrase — avec incise.").count, 1)
    }
}
