import Foundation

/// FSRS-5 (Free Spaced Repetition Scheduler) with its published default parameters.
/// Formulas: open-spaced-repetition / FSRS-5. Desired retention is configurable.
enum FSRS {
    static let w: [Double] = [
        0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192,
        1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621,
    ]
    static let decay: Double = -0.5
    static let factor: Double = 19.0 / 81.0

    static func retrievability(elapsedDays t: Double, stability s: Double) -> Double {
        guard s > 0 else { return 0 }
        return pow(1 + factor * max(t, 0) / s, decay)
    }

    /// Days until retrievability falls to `retention`.
    static func interval(stability s: Double, retention r: Double) -> Double {
        return s / factor * (pow(r, 1 / decay) - 1)
    }

    static func initialStability(_ g: Rating) -> Double {
        return max(w[g.rawValue - 1], 0.1)
    }

    static func initialDifficulty(_ g: Rating) -> Double {
        return clampD(w[4] - exp(w[5] * Double(g.rawValue - 1)) + 1)
    }

    static func nextDifficulty(_ d: Double, _ g: Rating) -> Double {
        let delta = -w[6] * Double(g.rawValue - 3)
        let damped = d + delta * (10 - d) / 9
        let reverted = w[7] * initialDifficulty(.easy) + (1 - w[7]) * damped
        return clampD(reverted)
    }

    static func stabilityAfterSuccess(d: Double, s: Double, r: Double, g: Rating) -> Double {
        let hardPenalty = g == .hard ? w[15] : 1
        let easyBonus = g == .easy ? w[16] : 1
        let alpha = 1 + exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp(w[10] * (1 - r)) - 1) * hardPenalty * easyBonus
        return s * alpha
    }

    static func stabilityAfterLapse(d: Double, s: Double, r: Double) -> Double {
        let sf = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp(w[14] * (1 - r))
        return max(min(sf, s), 0.1)
    }

    /// Same-day (short-term) review, FSRS-5.
    static func shortTermStability(s: Double, g: Rating) -> Double {
        return max(s * exp(w[17] * (Double(g.rawValue - 3) + w[18])), 0.1)
    }

    private static func clampD(_ d: Double) -> Double { min(max(d, 1), 10) }
}

/// Turns an answer into the next card state. Short learning steps happen inside the session.
struct Scheduler {
    var retention: Double
    var maxIntervalDays: Int

    /// Minutes before a card in a learning step comes back.
    static func stepMinutes(_ g: Rating) -> Double {
        switch g {
        case .again: return 1
        case .hard: return 6
        case .good: return 10
        case .easy: return 0
        }
    }

    func days(for stability: Double, cardID: String, reps: Int) -> Int {
        var ivl = FSRS.interval(stability: stability, retention: retention)
        // Small deterministic fuzz (±5 %) so cards learned together don't all come back on the same day.
        if ivl >= 3 {
            var h: UInt64 = 1469598103934665603
            for b in (cardID + "\(reps)").utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
            let unit = Double(h % 1000) / 1000.0 // 0..1
            ivl *= 0.95 + 0.10 * unit
        }
        return min(max(Int(ivl.rounded()), 1), maxIntervalDays)
    }

    func schedule(_ old: CardState, rating g: Rating, cardID: String, now: Date) -> CardState {
        var s = old
        let elapsed: Double = old.lastReview.map { now.timeIntervalSince($0) / 86_400 } ?? 0

        switch old.phase {
        case .new:
            s.stability = FSRS.initialStability(g)
            s.difficulty = FSRS.initialDifficulty(g)
            if g == .easy {
                s.phase = .review
                s.due = now.addingTimeInterval(Double(days(for: s.stability, cardID: cardID, reps: 1)) * 86_400)
            } else {
                s.phase = .learning
                s.due = now.addingTimeInterval(Scheduler.stepMinutes(g) * 60)
            }

        case .learning, .relearning:
            // Same-day repetition: short-term stability update.
            s.stability = FSRS.shortTermStability(s: max(old.stability, 0.1), g: g)
            s.difficulty = FSRS.nextDifficulty(old.difficulty, g)
            if g == .good || g == .easy {
                s.phase = .review
                s.due = now.addingTimeInterval(Double(days(for: s.stability, cardID: cardID, reps: old.reps + 1)) * 86_400)
            } else {
                s.due = now.addingTimeInterval(Scheduler.stepMinutes(g) * 60)
            }

        case .review:
            if elapsed < 1 {
                // Reviewed again on the same day (e.g. "study ahead"): short-term update.
                s.stability = FSRS.shortTermStability(s: max(old.stability, 0.1), g: g)
            } else {
                let r = FSRS.retrievability(elapsedDays: elapsed, stability: old.stability)
                if g == .again {
                    s.stability = FSRS.stabilityAfterLapse(d: old.difficulty, s: old.stability, r: r)
                } else {
                    s.stability = FSRS.stabilityAfterSuccess(d: old.difficulty, s: old.stability, r: r, g: g)
                }
            }
            s.difficulty = FSRS.nextDifficulty(old.difficulty, g)
            if g == .again {
                s.phase = .relearning
                s.lapses += 1
                s.due = now.addingTimeInterval(Scheduler.stepMinutes(.again) * 60)
            } else {
                s.phase = .review
                s.due = now.addingTimeInterval(Double(days(for: s.stability, cardID: cardID, reps: old.reps + 1)) * 86_400)
            }
        }

        s.reps = old.reps + 1
        s.lastReview = now
        return s
    }

    /// Human-readable preview of what each button would do.
    func preview(_ old: CardState, rating: Rating, cardID: String, now: Date) -> String {
        let next = schedule(old, rating: rating, cardID: cardID, now: now)
        let secs = next.due.timeIntervalSince(now)
        return Scheduler.format(seconds: secs)
    }

    static func format(seconds: Double) -> String {
        if seconds < 3600 { return "\(max(1, Int((seconds / 60).rounded()))) min" }
        if seconds < 86_400 { return "\(Int((seconds / 3600).rounded())) h" }
        let d = Int((seconds / 86_400).rounded())
        if d < 31 { return "\(d) j" }
        if d < 365 { return String(format: "%.1f mois", Double(d) / 30.4) }
        return String(format: "%.1f an", Double(d) / 365)
    }
}
