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

/// Anki-style scheduling: (re)learning steps in minutes, review intervals in whole days from FSRS,
/// day rollover at `dayStartHour` (4 a.m. by default), Hard ≤ Good < Easy, deterministic fuzz.
struct Scheduler {
    var retention: Double
    var maxIntervalDays: Int
    var learningSteps: [Double] = [1, 10]
    var relearningSteps: [Double] = [10]
    var dayStartHour: Int = 4

    // MARK: Days

    /// Start of the study day containing `date` (e.g. today 4 a.m.).
    func dayStart(_ date: Date) -> Date {
        let cal = Calendar.current
        let shifted = date.addingTimeInterval(-Double(dayStartHour) * 3600)
        let midnight = cal.startOfDay(for: shifted)
        return cal.date(byAdding: .hour, value: dayStartHour, to: midnight) ?? midnight.addingTimeInterval(Double(dayStartHour) * 3600)
    }

    func dayEnd(_ date: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: 1, to: dayStart(date)) ?? dayStart(date).addingTimeInterval(86_400)
    }

    /// Whole study days between two moments (0 = same study day).
    func daysBetween(_ a: Date, _ b: Date) -> Int {
        Calendar.current.dateComponents([.day], from: dayStart(a), to: dayStart(b)).day ?? 0
    }

    /// Due at the start of the study day `n` days after `now`'s.
    func dueInDays(_ n: Int, from now: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: n, to: dayStart(now)) ?? dayStart(now).addingTimeInterval(Double(n) * 86_400)
    }

    /// A learning delay; if it would cross the day boundary it becomes whole days (Anki rule).
    func dueAfter(minutes m: Double, from now: Date) -> Date {
        let t = now.addingTimeInterval(m * 60)
        if m >= 1440 || t >= dayEnd(now) {
            return dueInDays(max(1, Int((m / 1440).rounded())), from: now)
        }
        return t
    }

    // MARK: Intervals

    func interval(for stability: Double, cardID: String, reps: Int) -> Int {
        var ivl = FSRS.interval(stability: stability, retention: retention)
        if ivl >= 2.5 {
            // Deterministic fuzz (≈ ±5 %), like Anki's, so cards learned together spread out.
            var h: UInt64 = 1469598103934665603
            for b in (cardID + "\(reps)").utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
            ivl *= 0.95 + 0.10 * Double(h % 1000) / 1000.0
        }
        return min(max(Int(ivl.rounded()), 1), max(1, maxIntervalDays))
    }

    private func hardDelay(steps: [Double], step: Int) -> Double {
        guard !steps.isEmpty else { return 1 }
        if step == 0 {
            if steps.count > 1 { return (steps[0] + steps[1]) / 2 }
            return min(steps[0] * 1.5, steps[0] + 1440)
        }
        return steps[min(step, steps.count - 1)]
    }

    /// FSRS memory state after an answer (stability, difficulty).
    private func memory(_ old: CardState, _ g: Rating, now: Date) -> (Double, Double) {
        switch old.phase {
        case .new:
            return (FSRS.initialStability(g), FSRS.initialDifficulty(g))
        case .learning, .relearning:
            return (FSRS.shortTermStability(s: max(old.stability, 0.1), g: g), FSRS.nextDifficulty(old.difficulty, g))
        case .review:
            let elapsed = old.lastReview.map { daysBetween($0, now) } ?? 0
            let s: Double
            if elapsed <= 0 {
                s = FSRS.shortTermStability(s: max(old.stability, 0.1), g: g)
            } else {
                let r = FSRS.retrievability(elapsedDays: Double(elapsed), stability: old.stability)
                s = g == .again ? FSRS.stabilityAfterLapse(d: old.difficulty, s: old.stability, r: r)
                                : FSRS.stabilityAfterSuccess(d: old.difficulty, s: old.stability, r: r, g: g)
            }
            return (s, FSRS.nextDifficulty(old.difficulty, g))
        }
    }

    /// Graduating / review intervals for Hard, Good, Easy with Anki's ordering (Hard ≤ Good < Easy).
    private func orderedIntervals(_ old: CardState, cardID: String, now: Date) -> [Rating: Int] {
        var out: [Rating: Int] = [:]
        for g in [Rating.hard, .good, .easy] {
            out[g] = interval(for: memory(old, g, now: now).0, cardID: cardID, reps: old.reps + 1)
        }
        let good = out[.good] ?? 1
        if old.phase == .review {
            let hard = min(out[.hard] ?? 1, good)
            let goodFixed = max(good, hard + 1)
            out[.hard] = hard
            out[.good] = goodFixed
            out[.easy] = max(out[.easy] ?? 1, goodFixed + 1)
        } else {
            out[.easy] = max(out[.easy] ?? 1, good + 1)
        }
        return out
    }

    // MARK: Answer → next state

    func schedule(_ old: CardState, rating g: Rating, cardID: String, now: Date) -> CardState {
        var s = old
        let mem = memory(old, g, now: now)
        s.stability = mem.0
        s.difficulty = mem.1
        s.reps = old.reps + 1
        s.lastReview = now
        s.buriedOn = nil

        func graduate(_ rating: Rating) {
            s.phase = .review
            s.step = 0
            s.due = dueInDays(orderedIntervals(old, cardID: cardID, now: now)[rating] ?? 1, from: now)
        }

        switch old.phase {
        case .new, .learning:
            let steps = learningSteps.isEmpty ? [1] : learningSteps
            let cur = old.phase == .new ? 0 : min(old.step, steps.count - 1)
            switch g {
            case .again:
                s.phase = .learning; s.step = 0
                s.due = dueAfter(minutes: steps[0], from: now)
            case .hard:
                s.phase = .learning; s.step = cur
                s.due = dueAfter(minutes: hardDelay(steps: steps, step: cur), from: now)
            case .good:
                let nextStep = old.phase == .new ? 1 : cur + 1
                if nextStep < steps.count {
                    s.phase = .learning; s.step = nextStep
                    s.due = dueAfter(minutes: steps[nextStep], from: now)
                } else {
                    graduate(.good)
                }
            case .easy:
                graduate(.easy)
            }

        case .relearning:
            let steps = relearningSteps
            let cur = steps.isEmpty ? 0 : min(old.step, steps.count - 1)
            switch g {
            case .again where !steps.isEmpty:
                s.step = 0
                s.due = dueAfter(minutes: steps[0], from: now)
            case .hard where !steps.isEmpty:
                s.step = cur
                s.due = dueAfter(minutes: hardDelay(steps: steps, step: cur), from: now)
            case .good where cur + 1 < steps.count:
                s.step = cur + 1
                s.due = dueAfter(minutes: steps[cur + 1], from: now)
            default:
                graduate(g == .easy ? .easy : .good)
            }

        case .review:
            if g == .again {
                s.lapses = old.lapses + 1
                if s.lapses >= 8 && (s.lapses - 8) % 4 == 0 { s.leech = true }
                if relearningSteps.isEmpty {
                    s.phase = .review
                    s.due = dueInDays(interval(for: s.stability, cardID: cardID, reps: s.reps), from: now)
                } else {
                    s.phase = .relearning; s.step = 0
                    s.due = dueAfter(minutes: relearningSteps[0], from: now)
                }
            } else {
                graduate(g)
            }
        }
        return s
    }

    /// Text above each answer button, Anki style: "1m", "10m", "1d", "3.2mo".
    func preview(_ old: CardState, rating: Rating, cardID: String, now: Date) -> String {
        let next = schedule(old, rating: rating, cardID: cardID, now: now)
        if next.phase == .review || next.due >= dayEnd(now) {
            return Scheduler.formatDays(max(1, daysBetween(now, next.due)))
        }
        return Scheduler.format(seconds: next.due.timeIntervalSince(now))
    }

    static func format(seconds: Double) -> String {
        if seconds < 3600 { return "\(max(1, Int((seconds / 60).rounded())))m" }
        if seconds < 86_400 { return "\(Int((seconds / 3600).rounded()))h" }
        return formatDays(Int((seconds / 86_400).rounded()))
    }

    static func formatDays(_ d: Int) -> String {
        if d < 31 { return "\(d)d" }
        if d < 365 { return String(format: "%.1fmo", Double(d) / 30.4) }
        return String(format: "%.1fy", Double(d) / 365)
    }
}
