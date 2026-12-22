import Foundation

// MARK: - Bundled content

struct Deck: Codable, Identifiable, Hashable {
    let id: String
    let emoji: String
    let name: String
    let order: Int
    let kind: String?
    /// Which step of the staircase the deck belongs to (built-in decks only).
    var step: Int? = nil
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
    /// Imported Anki media (files in Documents/media).
    var frontAudio: [String]? = nil
    var backAudio: [String]? = nil
    var frontImage: String? = nil
    /// What the voice reads instead of the front, when the front isn't clean French.
    var say: String? = nil

    /// French read aloud on the question side.
    var spokenFront: String { say ?? front }

    var isRecognition: Bool { kind == "rec" }
    var isReverse: Bool { kind == "rev" }
    var isProduction: Bool { kind == "prod" }
    var isLesson: Bool { kind == "lesson" }

    func with(front f: String, back b: String) -> Card {
        var c = Card(id: id, note: note, deck: deck, kind: kind, emoji: emoji, front: f, back: b, exFR: exFR, exEN: exEN,
                     notes: notes, gender: gender, image: image, hint: hint, speakFront: speakFront)
        c.frontAudio = frontAudio
        c.backAudio = backAudio
        c.frontImage = frontImage
        c.say = f == front ? say : nil
        return c
    }

    /// The French text of this card (what the voice should read).
    var frenchText: String {
        switch kind {
        case "prod": return back
        default: return spokenFront
        }
    }
}

struct ContentFile: Codable {
    let version: Int
    let decks: [Deck]
    let cards: [Card]
    /// Every card id in the order new cards are introduced (written by tools/build_cards.py).
    var order: [String]? = nil
    var steps: [StepName]? = nil
}

struct StepName: Codable, Hashable {
    let fr: String
    let en: String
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
    /// Index of the current (re)learning step.
    var step: Int = 0
    /// Day key on which the card was buried (hidden until the next study day).
    var buriedOn: String? = nil
    /// Anki "leech": failed again and again (8 lapses).
    var leech: Bool = false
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
    /// Every answer given that day (all phases).
    var reviews: Int = 0
    var newCards: Int = 0
    var seconds: Double = 0
    /// Review cards answered (counts against the review limit, like Anki).
    var reviewCards: Int = 0
    /// "Custom study: more new cards today".
    var extraNew: Int = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reviews = (try? c.decodeIfPresent(Int.self, forKey: .reviews)) ?? 0
        newCards = (try? c.decodeIfPresent(Int.self, forKey: .newCards)) ?? 0
        seconds = (try? c.decodeIfPresent(Double.self, forKey: .seconds)) ?? 0
        reviewCards = (try? c.decodeIfPresent(Int.self, forKey: .reviewCards)) ?? max(0, reviews - newCards)
        extraNew = (try? c.decodeIfPresent(Int.self, forKey: .extraNew)) ?? 0
    }
}

/// Your own correction of a card's text (Edit in the study screen).
struct CardOverride: Codable, Equatable {
    var front: String
    var back: String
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
    var reverseEnabled: Bool = true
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
    var layoutVersion: Int = 3
    /// Anki deck options (one preset for all decks).
    var learningSteps: [Double] = [1, 10]      // minutes
    var relearningSteps: [Double] = [10]       // minutes
    var dayStartHour: Int = 4                  // "Next day starts at"
    var learnAheadMinutes: Double = 20
    var newIgnoresReviewLimit: Bool = false
    var burySiblings: Bool = true
    /// Keep intervals/due dates from Anki when importing a deck.
    var importKeepsProgress: Bool = true
    /// Weekly nudge to renew the app in AltStore (free Apple IDs: 7 days).
    var renewReminder: Bool = true
}

/// Everything we persist to disk, in one JSON file.
struct SavedData: Codable {
    var states: [String: CardState] = [:]
    var log: [ReviewEntry] = []
    var days: [String: DayStat] = [:]
    var settings: Settings = Settings()
    var practiceDrafts: [String: String] = [:]
    var lessonsSeen: [String] = []
    var overrides: [String: CardOverride] = [:]
    var practice: [PracticeEntry] = []
}

/// One finished exercise in the exam tab.
struct PracticeEntry: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var date: Date
    var skill: String
    var taskID: String
    var score: Int? = nil
    var total: Int? = nil
    var words: Int? = nil
    /// Written answers (and transcripts) are kept so you can compare months later.
    var text: String? = nil
    var prompt: String? = nil
}

/// Backup file = the progress JSON plus imported decks and your own cards under "imported".
struct FullBackup: Encodable {
    let data: SavedData
    let imported: ImportedContent
    private enum Keys: String, CodingKey { case imported }
    func encode(to encoder: Encoder) throws {
        try data.encode(to: encoder)
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(imported, forKey: .imported)
    }
}

struct BackupExtras: Decodable { let imported: ImportedContent? }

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
        learningSteps = (try? c.decodeIfPresent([Double].self, forKey: .learningSteps)) ?? d.learningSteps
        relearningSteps = (try? c.decodeIfPresent([Double].self, forKey: .relearningSteps)) ?? d.relearningSteps
        dayStartHour = (try? c.decodeIfPresent(Int.self, forKey: .dayStartHour)) ?? d.dayStartHour
        learnAheadMinutes = (try? c.decodeIfPresent(Double.self, forKey: .learnAheadMinutes)) ?? d.learnAheadMinutes
        newIgnoresReviewLimit = (try? c.decodeIfPresent(Bool.self, forKey: .newIgnoresReviewLimit)) ?? d.newIgnoresReviewLimit
        burySiblings = (try? c.decodeIfPresent(Bool.self, forKey: .burySiblings)) ?? d.burySiblings
        importKeepsProgress = (try? c.decodeIfPresent(Bool.self, forKey: .importKeepsProgress)) ?? d.importKeepsProgress
        renewReminder = (try? c.decodeIfPresent(Bool.self, forKey: .renewReminder)) ?? d.renewReminder
        if learningSteps.isEmpty { learningSteps = d.learningSteps }
        if layoutVersion < 2 {
            // v1.1: Anki-style 4 answer buttons with times become the default.
            fourButtons = true
            showIntervals = true
        }
        if layoutVersion < 3 {
            // EN → FR cards were off by default, so they never appeared: speaking and writing need them.
            reverseEnabled = true
            layoutVersion = 3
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
        step = (try? c.decodeIfPresent(Int.self, forKey: .step)) ?? 0
        buriedOn = try? c.decodeIfPresent(String.self, forKey: .buriedOn)
        leech = (try? c.decodeIfPresent(Bool.self, forKey: .leech)) ?? false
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
        overrides = (try? c.decodeIfPresent([String: CardOverride].self, forKey: .overrides)) ?? [:]
        practice = (try? c.decodeIfPresent([PracticeEntry].self, forKey: .practice)) ?? []
    }
}
