import Foundation

// MARK: - Bundled content

struct Skill: Codable, Identifiable, Hashable {
    let id, fr, en, level: String
    /// How much this costs you in TEF/TCF writing and speaking (1–5).
    let weight: Int
    let lesson: [String]
    let examples: [Example]
    let items: [Item]

    struct Example: Codable, Hashable { let fr, en: String }
}

struct Item: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case choice, type, translate }
    let id: String
    let kind: Kind
    let prompt: String
    let options: [String]
    let answers: [String]
    let why: String
}

struct DeckSentence: Codable, Identifiable, Hashable { let id, fr, en: String }
struct DeckFile: Codable { let sentences: [DeckSentence]; let words: [DeckSentence] }

enum Library {
    static let skills: [Skill] = load("skills") ?? []
    static let deck: DeckFile = load("deck") ?? DeckFile(sentences: [], words: [])
    static let skillByID = Dictionary(uniqueKeysWithValues: skills.map { ($0.id, $0) })
    static let itemByID = Dictionary(uniqueKeysWithValues: skills.flatMap(\.items).map { ($0.id, $0) })

    static func name(_ id: String) -> String { skillByID[id]?.en ?? extraSkills[id] ?? id }

    /// Not grammar, so no drills: they only change through writing and speaking.
    static let extraSkills = ["structure": "Organisation of the text", "consigne": "Answering the whole task",
                              "arguments": "Strength of the arguments", "autre": "Other"]

    private static func load<T: Decodable>(_ name: String) -> T? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
}

// MARK: - What we remember about you

enum Module: String, Codable, CaseIterable, Identifiable {
    case write, speak, listen, read
    var id: String { rawValue }
    var label: String {
        switch self {
        case .write: return "Writing"
        case .speak: return "Speaking"
        case .listen: return "Listening"
        case .read: return "Reading"
        }
    }
    var icon: String {
        switch self {
        case .write: return "pencil.line"
        case .speak: return "waveform"
        case .listen: return "headphones"
        case .read: return "book"
        }
    }
}

struct SkillState: Codable, Equatable {
    /// Probability that you master the skill.
    var p: Double = 0.4
    var seen: Int = 0
    var right: Int = 0
    var last: Date? = nil
    /// How many days the memory holds before it needs a refresh.
    var strength: Double = 4
    var lastRightDay: String? = nil
    var lastLesson: Date? = nil
    /// Dates of mistakes made in your own writing and speaking.
    var textErrors: [Date] = []
}

struct ItemState: Codable, Equatable {
    var last: Date
    var right: Bool
    var times: Int
}

struct Mistake: Codable, Identifiable, Equatable {
    enum Status: String, Codable { case active, cleared }
    var id = UUID().uuidString
    var date: Date
    var source: Module
    var skill: String
    /// Your sentence, and the same sentence corrected.
    var sentence: String
    var fixed: String
    /// Only the wrong words, and their correction.
    var original: String
    var corrected: String
    var why: String
    var status: Status = .active
    var due: Date
    /// Days (yyyy-MM-dd) on which you fixed it from memory.
    var rightDays: [String] = []
    var lapses: Int = 0
    var clearedOn: Date? = nil
}

struct Work: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var date: Date
    var module: Module
    var taskID: String
    var title: String
    var prompt: String
    var text: String
    var words: Int
    var seconds: Int
    var feedback: Feedback? = nil
}

/// One answered listening or reading question.
struct CompAnswer: Codable, Equatable {
    var date: Date
    var module: Module
    var docID: String
    var level: String
    var kind: String
    var right: Bool
}

struct DayPlan: Codable, Equatable {
    var day: String
    var minutes: Int
    var blocks: [Block]
}

struct Block: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case fix, drill, listen, read, write, speak, placement }
    var id = UUID().uuidString
    var kind: Kind
    var minutes: Int
    var title: String
    var reason: String
    var skills: [String] = []
    var taskID: String? = nil
    var done = false
}

struct Prefs: Codable, Equatable {
    var exam = "TEF Canada"
    var examDate: Date? = Calendar.current.date(from: DateComponents(year: 2027, month: 4, day: 3))
    var minutes = 60
    var voice = "fr-CA"
    var rate = 0.5
    var model = "sonnet"
    var claudePath = ""
    var elanBackupPath = ""

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), x = Prefs()
        exam = (try? c.decode(String.self, forKey: .exam)) ?? x.exam
        examDate = try? c.decode(Date.self, forKey: .examDate)
        minutes = (try? c.decode(Int.self, forKey: .minutes)) ?? x.minutes
        voice = (try? c.decode(String.self, forKey: .voice)) ?? x.voice
        rate = (try? c.decode(Double.self, forKey: .rate)) ?? x.rate
        model = (try? c.decode(String.self, forKey: .model)) ?? x.model
        claudePath = (try? c.decode(String.self, forKey: .claudePath)) ?? ""
        elanBackupPath = (try? c.decode(String.self, forKey: .elanBackupPath)) ?? ""
    }
}

struct Saved: Codable {
    var skills: [String: SkillState] = [:]
    var items: [String: ItemState] = [:]
    var mistakes: [Mistake] = []
    var works: [Work] = []
    var answers: [CompAnswer] = []
    var docs: [Doc] = []
    var secondsByDay: [String: Double] = [:]
    var plan: DayPlan? = nil
    var placed = false
    var placementDate: Date? = nil
    var prefs = Prefs()
    var drafts: [String: String] = [:]

    init() {}
    /// Every key is optional, so a newer version never throws your history away.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        skills = (try? c.decode([String: SkillState].self, forKey: .skills)) ?? [:]
        items = (try? c.decode([String: ItemState].self, forKey: .items)) ?? [:]
        mistakes = (try? c.decode([Mistake].self, forKey: .mistakes)) ?? []
        works = (try? c.decode([Work].self, forKey: .works)) ?? []
        answers = (try? c.decode([CompAnswer].self, forKey: .answers)) ?? []
        docs = (try? c.decode([Doc].self, forKey: .docs)) ?? []
        secondsByDay = (try? c.decode([String: Double].self, forKey: .secondsByDay)) ?? [:]
        plan = try? c.decode(DayPlan.self, forKey: .plan)
        placed = (try? c.decode(Bool.self, forKey: .placed)) ?? false
        placementDate = try? c.decode(Date.self, forKey: .placementDate)
        prefs = (try? c.decode(Prefs.self, forKey: .prefs)) ?? Prefs()
        drafts = (try? c.decode([String: String].self, forKey: .drafts)) ?? [:]
    }
}

// MARK: - Listening and reading documents

struct Doc: Codable, Identifiable, Equatable, Hashable {
    struct Question: Codable, Equatable, Hashable {
        var prompt: String
        var options: [String]
        var answer: Int
        var why: String
        /// detail, main, inference, vocabulary, attitude
        var type: String
    }
    var id: String
    var module: Module
    var level: String
    var title: String
    var context: String
    var text: String
    var questions: [Question]
    var generated = false
}

// MARK: - What Claude sends back

struct Feedback: Codable, Equatable {
    struct Fix: Codable, Equatable, Hashable {
        var sentence, fixed, original, corrected, why, skill: String
        var severity: Int
    }
    struct Upgrade: Codable, Equatable, Hashable { var yours, better, why: String }
    var corrected: String
    var mistakes: [Fix]
    var usedWell: [String]
    var strengths: [String]
    var topFixes: [String]
    var upgrades: [Upgrade]
    var nclcLow: Int
    var nclcHigh: Int
    var verdict: String
}
