import Foundation

// MARK: - Bundled content

struct Deck: Codable, Identifiable, Hashable {
    let id: String
    let emoji: String
    let name: String
    let order: Int
    let kind: String?
}

struct Card: Codable, Identifiable, Hashable {
    let id: String
    let note: String
    let deck: String
    /// "rec" = French → English, "rev" = English → French, "prod" = English sentence → say it in French
    let kind: String
    let emoji: String
    let front: String
    let back: String
    let exFR: String
    let exEN: String
    let notes: [String]
    /// "m", "f" or ""
    let gender: String
    let image: String
    let hint: String
    let speakFront: Bool

    var isRecognition: Bool { kind == "rec" }
    var isReverse: Bool { kind == "rev" }
    var isProduction: Bool { kind == "prod" }
    var isLesson: Bool { kind == "lesson" }

    /// The French text of this card (what the voice should read).
    var frenchText: String {
        switch kind {
        case "prod": return back
        default: return front
        }
    }
}

struct ContentFile: Codable {
    let version: Int
    let decks: [Deck]
    let cards: [Card]
}

// MARK: - Learning state

enum Rating: Int, Codable, CaseIterable {
    case again = 1, hard = 2, good = 3, easy = 4

    var label: String {
        switch self {
        case .again: return L("Encore", "Again")
        case .hard: return L("Difficile", "Hard")
        case .good: return L("Bien", "Good")
        case .easy: return L("Facile", "Easy")
        }
    }
}

enum Phase: String, Codable {
    case new, learning, review, relearning
}

struct CardState: Codable, Equatable {
    var phase: Phase = .new
    var stability: Double = 0
    var difficulty: Double = 0
    var due: Date = .distantPast
    var lastReview: Date? = nil
    var reps: Int = 0
    var lapses: Int = 0
    var suspended: Bool = false
    /// Day key (yyyy-MM-dd) when the card was first studied.
    var introducedOn: String? = nil
}

struct ReviewEntry: Codable {
    let cardID: String
    let date: Date
    let rating: Int
    /// Phase of the card BEFORE this answer.
    let phase: Phase
    let seconds: Double
}

struct DayStat: Codable, Equatable {
    var reviews: Int = 0
    var newCards: Int = 0
    var seconds: Double = 0
}

enum ExamType: String, Codable, CaseIterable, Identifiable {
    case tcf = "TCF Canada"
    case tef = "TEF Canada"
    case unsure = "Pas encore décidé"
    var id: String { rawValue }
    /// Name shown in pickers.
    var label: String { self == .unsure ? L("Pas encore décidé", "Not decided yet") : rawValue }
    /// Short name shown in badges ("Examen" when not decided).
    var shortName: String { self == .unsure ? L("Examen", "Exam") : rawValue }
}

struct Settings: Codable, Equatable {
    var onboarded: Bool = false
    var newPerDay: Int = 15
    var maxReviewsPerDay: Int = 250
    var desiredRetention: Double = 0.90
    var maxIntervalDays: Int = 365
    var fourButtons: Bool = true
    var autoSpeak: Bool = true
    var voiceLanguage: String = "fr-CA"
    var speechRate: Double = 0.45
    var reverseEnabled: Bool = false
    var disabledDecks: [String] = []
    var autoStart: Bool = true
    var remindersOn: Bool = true
    var reminderHour: Int = 19
    var reminderMinute: Int = 0
    var eveningNudge: Bool = true
    var examType: ExamType = .unsure
    var examDate: Date? = nil
    var showIntervals: Bool = true
    var shakeToUndo: Bool = true
    var expandDetails: Bool = false
    var layoutVersion: Int = 2
}

/// Everything we persist to disk, in one JSON file.
struct SavedData: Codable {
    var states: [String: CardState] = [:]
    var log: [ReviewEntry] = []
    var days: [String: DayStat] = [:]
    var settings: Settings = Settings()
    var practiceDrafts: [String: String] = [:]
    var lessonsSeen: [String] = []
}

/// Decks imported from Anki (.apkg), saved next to the progress file.
struct ImportedContent: Codable {
    var decks: [Deck] = []
    var cards: [Card] = []
}

// MARK: - Tolerant decoding
// Missing keys fall back to defaults, so adding settings in a future version never wipes progress.

extension Settings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        onboarded = try c.decodeIfPresent(Bool.self, forKey: .onboarded) ?? d.onboarded
        newPerDay = try c.decodeIfPresent(Int.self, forKey: .newPerDay) ?? d.newPerDay
        maxReviewsPerDay = try c.decodeIfPresent(Int.self, forKey: .maxReviewsPerDay) ?? d.maxReviewsPerDay
        desiredRetention = try c.decodeIfPresent(Double.self, forKey: .desiredRetention) ?? d.desiredRetention
        maxIntervalDays = try c.decodeIfPresent(Int.self, forKey: .maxIntervalDays) ?? d.maxIntervalDays
        fourButtons = try c.decodeIfPresent(Bool.self, forKey: .fourButtons) ?? d.fourButtons
        autoSpeak = try c.decodeIfPresent(Bool.self, forKey: .autoSpeak) ?? d.autoSpeak
        voiceLanguage = try c.decodeIfPresent(String.self, forKey: .voiceLanguage) ?? d.voiceLanguage
        speechRate = try c.decodeIfPresent(Double.self, forKey: .speechRate) ?? d.speechRate
        reverseEnabled = try c.decodeIfPresent(Bool.self, forKey: .reverseEnabled) ?? d.reverseEnabled
        disabledDecks = try c.decodeIfPresent([String].self, forKey: .disabledDecks) ?? d.disabledDecks
        autoStart = try c.decodeIfPresent(Bool.self, forKey: .autoStart) ?? d.autoStart
        remindersOn = try c.decodeIfPresent(Bool.self, forKey: .remindersOn) ?? d.remindersOn
        reminderHour = try c.decodeIfPresent(Int.self, forKey: .reminderHour) ?? d.reminderHour
        reminderMinute = try c.decodeIfPresent(Int.self, forKey: .reminderMinute) ?? d.reminderMinute
        eveningNudge = try c.decodeIfPresent(Bool.self, forKey: .eveningNudge) ?? d.eveningNudge
        examType = (try? c.decodeIfPresent(ExamType.self, forKey: .examType)) ?? d.examType
        examDate = try c.decodeIfPresent(Date.self, forKey: .examDate) ?? d.examDate
        showIntervals = try c.decodeIfPresent(Bool.self, forKey: .showIntervals) ?? d.showIntervals
        shakeToUndo = (try? c.decodeIfPresent(Bool.self, forKey: .shakeToUndo)) ?? d.shakeToUndo
        expandDetails = (try? c.decodeIfPresent(Bool.self, forKey: .expandDetails)) ?? d.expandDetails
        layoutVersion = (try? c.decodeIfPresent(Int.self, forKey: .layoutVersion)) ?? 0
        if layoutVersion < 2 {
            // v1.1: Anki-style 4 answer buttons with times become the default.
            fourButtons = true
            showIntervals = true
            layoutVersion = 2
        }
    }
}

extension CardState {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        phase = (try? c.decodeIfPresent(Phase.self, forKey: .phase)) ?? .new
        stability = try c.decodeIfPresent(Double.self, forKey: .stability) ?? 0
        difficulty = try c.decodeIfPresent(Double.self, forKey: .difficulty) ?? 0
        due = try c.decodeIfPresent(Date.self, forKey: .due) ?? .distantPast
        lastReview = try c.decodeIfPresent(Date.self, forKey: .lastReview)
        reps = try c.decodeIfPresent(Int.self, forKey: .reps) ?? 0
        lapses = try c.decodeIfPresent(Int.self, forKey: .lapses) ?? 0
        suspended = try c.decodeIfPresent(Bool.self, forKey: .suspended) ?? false
        introducedOn = try c.decodeIfPresent(String.self, forKey: .introducedOn)
    }
}

extension SavedData {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        states = try c.decodeIfPresent([String: CardState].self, forKey: .states) ?? [:]
        log = try c.decodeIfPresent([ReviewEntry].self, forKey: .log) ?? []
        days = try c.decodeIfPresent([String: DayStat].self, forKey: .days) ?? [:]
        settings = try c.decodeIfPresent(Settings.self, forKey: .settings) ?? Settings()
        practiceDrafts = try c.decodeIfPresent([String: String].self, forKey: .practiceDrafts) ?? [:]
        lessonsSeen = (try? c.decodeIfPresent([String].self, forKey: .lessonsSeen)) ?? []
    }
}
