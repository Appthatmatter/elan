#if TESTING
import Foundation

/// Only compiled for automated tests: plays a learner through the real queue and scheduler.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

extension Store {
    @discardableResult
    func simulateSession(at start: Date, success: Double, rng: inout SeededRNG, limit: Int = 5000) -> Int {
        var now = start
        var answers = 0
        var sinceNew = 0
        while answers < limit {
            guard let id = nextCard(deck: nil, reviewsSinceNew: sinceNew, now: now) else {
                if let due = nextLearningDue(deck: nil, now: now), due.timeIntervalSince(now) < 1800 {
                    now = due
                    continue
                }
                break
            }
            if cardsByID[id]?.isLesson == true {
                completeLesson(id, now: now)
                sinceNew = 0
            } else {
                let kind = self.kind(of: id)
                let r = Double.random(in: 0..<1, using: &rng)
                let rating: Rating = r > success ? .again : (r < 0.08 ? .hard : (r > success - 0.05 ? .easy : .good))
                _ = answer(id, rating: rating, seconds: 8, now: now)
                sinceNew = kind == .new ? 0 : (kind == .review ? sinceNew + 1 : sinceNew)
            }
            answers += 1
            now = now.addingTimeInterval(8)
        }
        return answers
    }

    static func demo() -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let s = Store(directory: dir)
        s.updateSettings {
            $0.onboarded = true
            $0.remindersOn = false
            $0.autoStart = false
            $0.autoSpeak = false
            $0.examType = .tcf
            $0.examDate = Date().addingTimeInterval(120 * 86_400)
        }
        var rng = SeededRNG(state: 7)
        for d in stride(from: 9, to: 0, by: -1) {
            s.simulateSession(at: Date().addingTimeInterval(-Double(d) * 86_400), success: 0.88, rng: &rng)
        }
        return s
    }
}
#endif
