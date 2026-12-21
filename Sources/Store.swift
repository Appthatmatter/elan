import Foundation
import SwiftUI

extension Notification.Name {
    static let elanOpenStudy = Notification.Name("elanOpenStudy")
}

/// Single source of truth: bundled cards + the learner's progress (saved as one JSON file).
@MainActor
final class Store: ObservableObject {
    @Published private(set) var decks: [Deck] = []
    @Published private(set) var cards: [Card] = []
    @Published var data = SavedData()
    @Published var loadError: String? = nil
    /// Set to true to ask the root view to open a study session (notification tap, auto-start…).
    @Published var studyRequest: StudyRequest? = nil

    private(set) var cardsByID: [String: Card] = [:]
    private var orderIndex: [String: Int] = [:]
    private var recByNote: [String: String] = [:]
    private var firstOfNote: [String: String] = [:]
    private var undoStack: [UndoInfo] = []
    private let fileURL: URL
    private let importedURL: URL
    private var bundleDecks: [Deck] = []
    private var bundleCards: [Card] = []
    @Published private(set) var imported = ImportedContent()
    @Published var importBusy = false
    @Published var importMessage: String? = nil
    private let saveQueue = DispatchQueue(label: "elan.save", qos: .utility)

    struct StudyRequest: Identifiable, Equatable {
        let id = UUID()
        var limit: Int? = nil
        var extraNew: Int = 0
        /// Study only this deck (nil = all decks).
        var deck: String? = nil
    }

    private struct UndoInfo {
        let cardID: String
        let oldState: CardState?
        let dayKey: String
        let oldDay: DayStat
        let logCount: Int
    }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("elan-progress.json")
        importedURL = docs.appendingPathComponent("elan-imported-decks.json")
        loadContent()
        loadImported()
        loadProgress()
        Store.dayStartHour = data.settings.dayStartHour
        rebuildContent()
    }

    // MARK: Loading & saving

    private func loadContent() {
        guard let url = Bundle.main.url(forResource: "cards", withExtension: "json") else {
            loadError = "cards.json introuvable dans l'application."
            return
        }
        do {
            let raw = try Data(contentsOf: url)
            let content = try JSONDecoder().decode(ContentFile.self, from: raw)
            bundleDecks = content.decks
            bundleCards = content.cards
            rebuildContent()
        } catch {
            loadError = "Impossible de lire les cartes : \(error.localizedDescription)"
        }
    }

    /// Bundled cards + imported Anki decks.
    private func rebuildContent() {
        decks = (bundleDecks + imported.decks).sorted { $0.order < $1.order }
        cards = (bundleCards + imported.cards).map { c in
            if let o = data.overrides[c.id] { return c.with(front: o.front, back: o.back) }
            return c
        }
        var map: [String: Card] = [:]
        var rec: [String: String] = [:]
        for c in cards {
            map[c.id] = c
            if c.isRecognition { rec[c.note] = c.id }
        }
        cardsByID = map
        recByNote = rec
        var first: [String: String] = [:]
        for c in cards where !c.isLesson && first[c.note] == nil { first[c.note] = c.id }
        firstOfNote = first
        rebuildNewOrder()
    }

    private func loadImported() {
        guard let raw = try? Data(contentsOf: importedURL),
              let content = try? JSONDecoder().decode(ImportedContent.self, from: raw) else { return }
        imported = content
        rebuildContent()
    }

    private func saveImported() {
        guard let payload = try? JSONEncoder().encode(imported) else { return }
        try? payload.write(to: importedURL, options: .atomic)
    }

    /// Adds decks parsed from an .apkg file (with Anki progress if kept). Returns the number of cards added.
    func addImported(_ result: ApkgImporter.Result) -> Int {
        var known = Set(cardsByID.keys)
        let fresh = result.cards.filter { known.insert($0.id).inserted }
        let usedDecks = Set(fresh.map { $0.deck })
        let freshDecks = result.decks.filter { usedDecks.contains($0.id) && !imported.decks.contains($0) }
        imported.decks += freshDecks
        imported.cards += fresh
        for c in fresh {
            if let st = result.states[c.id], data.states[c.id] == nil { data.states[c.id] = st }
        }
        saveImported()
        rebuildContent()
        save()
        return fresh.count
    }

    @Published var importProgress: String? = nil
    private var importQueue: [(name: String, data: Data)] = []
    private var importLines: [String] = []

    /// Imports one or many files (.apkg, .colpkg, .txt, .csv), one after another, then shows one summary.
    func importFiles(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            let raw = try? Data(contentsOf: url)
            if scoped { url.stopAccessingSecurityScopedResource() }
            if let d = raw, !d.isEmpty {
                importQueue.append((url.lastPathComponent, d))
            } else {
                importLines.append("❌ \(url.lastPathComponent): " + L("impossible d'ouvrir ce fichier", "could not open this file"))
            }
        }
        if !importBusy { processImportQueue(total: importQueue.count) }
    }

    func importFile(url: URL) { importFiles([url]) }

    private func processImportQueue(total: Int) {
        guard !importQueue.isEmpty else {
            importBusy = false
            importProgress = nil
            if !importLines.isEmpty {
                importMessage = importLines.joined(separator: "\n")
                importLines.removeAll()
            }
            refreshReminders()
            return
        }
        importBusy = true
        let item = importQueue.removeFirst()
        let index = total - importQueue.count
        importProgress = total > 1 ? "\(index)/\(total) · \(item.name)" : item.name
        let keep = data.settings.importKeepsProgress
        Task {
            let outcome: Swift.Result<ApkgImporter.Result, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    return .success(try ApkgImporter.parseAny(data: item.data, fileName: item.name, keepProgress: keep))
                } catch {
                    return .failure(error)
                }
            }.value
            switch outcome {
            case .success(let parsed):
                let n = addImported(parsed)
                let reviewed = parsed.states.values.filter { $0.phase != .new }.count
                var line = n > 0 ? "✅ \(item.name): \(n) " + L("cartes", "cards") : "ℹ️ \(item.name): " + L("déjà dans Élan", "already in Élan")
                if n > 0 && reviewed > 0 { line += L(" (\(reviewed) avec ta progression Anki)", " (\(reviewed) with your Anki progress)") }
                if parsed.mediaCount > 0 { line += L(", \(parsed.mediaCount) médias", ", \(parsed.mediaCount) media files") }
                importLines.append(line)
            case .failure(let error):
                importLines.append("❌ \(item.name): \(error.localizedDescription)")
            }
            processImportQueue(total: total)
        }
    }

    func deleteImportedDeck(_ id: String) {
        let ids = Set(imported.cards.filter { $0.deck == id }.map { $0.id })
        imported.cards.removeAll { $0.deck == id }
        imported.decks.removeAll { $0.id == id }
        for i in ids { data.states.removeValue(forKey: i) }
        saveImported()
        rebuildContent()
        save()
    }

    // MARK: Lessons

    func isLessonSeen(_ id: String) -> Bool { data.lessonsSeen.contains(id) }

    func markLessonSeen(_ id: String) {
        guard !data.lessonsSeen.contains(id) else { return }
        data.lessonsSeen.append(id)
        save()
    }

    private func loadProgress() {
        guard let raw = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        do {
            data = try dec.decode(SavedData.self, from: raw)
        } catch {
            // Never silently lose progress: keep a copy of the unreadable file next to it.
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("elan-progress-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
        }
    }

    func encodedProgress() -> Data? {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        return try? enc.encode(data)
    }

    func save() {
        let snapshot = data
        let url = fileURL
        let key = todayKey
        saveQueue.async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .secondsSince1970
            guard let payload = try? enc.encode(snapshot) else { return }
            try? payload.write(to: url, options: .atomic)
            Store.dailyBackup(payload, key: key, next: url)
        }
    }

    /// One automatic copy per day in Documents/Backups (last 14 kept), so a year of progress can't vanish.
    nonisolated static func dailyBackup(_ payload: Data, key: String, next url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("elan-progress-\(key).json")
        guard !fm.fileExists(atPath: file.path) else { return }
        try? payload.write(to: file, options: .atomic)
        let all = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("elan-progress-") }.sorted()
        for old in all.dropLast(14) { try? fm.removeItem(at: dir.appendingPathComponent(old)) }
    }

    /// Replace all progress with an exported backup. Returns false if the file is not a valid backup.
    func importProgress(from raw: Data) -> Bool {
        guard let top = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              top["states"] is [String: Any], top["settings"] is [String: Any] else { return false }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard var saved = try? dec.decode(SavedData.self, from: raw) else { return false }
        saved.settings.desiredRetention = min(max(saved.settings.desiredRetention, 0.70), 0.97)
        saved.settings.maxIntervalDays = max(saved.settings.maxIntervalDays, 1)
        data = saved
        undoStack.removeAll()
        Store.dayStartHour = data.settings.dayStartHour
        rebuildNewOrder()
        save()
        return true
    }

    func resetAllProgress() {
        let keep = data.settings
        data = SavedData()
        data.settings = keep
        undoStack.removeAll()
        save()
    }

    // MARK: Settings

    func updateSettings(_ change: (inout Settings) -> Void) {
        let oldOrderKey = data.settings.disabledDecks
        change(&data.settings)
        Store.dayStartHour = data.settings.dayStartHour
        if oldOrderKey != data.settings.disabledDecks { rebuildNewOrder() }
        save()
    }

    var settings: Settings { data.settings }

    var scheduler: Scheduler {
        Scheduler(retention: data.settings.desiredRetention, maxIntervalDays: data.settings.maxIntervalDays,
                  learningSteps: data.settings.learningSteps, relearningSteps: data.settings.relearningSteps,
                  dayStartHour: data.settings.dayStartHour)
    }

    // MARK: Days

    /// "Next day starts at" (Anki default 4 a.m.), mirrored from settings for the static helpers.
    static var dayStartHour = 4

    static func dayKey(_ date: Date) -> String {
        let shifted = date.addingTimeInterval(-Double(dayStartHour) * 3600)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The moment the current study day ends (next day-start hour).
    static func endOfStudyDay(_ date: Date) -> Date {
        let cal = Calendar.current
        let shifted = date.addingTimeInterval(-Double(dayStartHour) * 3600)
        let start = cal.startOfDay(for: shifted)
        let next = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return cal.date(byAdding: .hour, value: dayStartHour, to: next) ?? next.addingTimeInterval(Double(dayStartHour) * 3600)
    }

    var todayKey: String { Store.dayKey(Date()) }
    var today: DayStat { data.days[todayKey] ?? DayStat() }

    // MARK: Card helpers

    func state(_ id: String) -> CardState { data.states[id] ?? CardState() }

    func isDeckEnabled(_ deckID: String) -> Bool {
        if deckID == "99" && !data.settings.reverseEnabled { return false }
        return !data.settings.disabledDecks.contains(deckID)
    }

    func deck(_ id: String) -> Deck? { decks.first { $0.id == id } }

    /// New cards are mixed across decks (1st card of each deck, then the 2nd of each…) for variety.
    private func rebuildNewOrder() {
        var perDeckIndex: [String: Int] = [:]
        var keyed: [(String, Int, Int)] = []
        let deckOrder = Dictionary(decks.map { ($0.id, $0.order) }, uniquingKeysWith: { first, _ in first })
        for c in cards {
            let i = perDeckIndex[c.deck, default: 0]
            perDeckIndex[c.deck] = i + 1
            keyed.append((c.id, i, deckOrder[c.deck] ?? 999))
        }
        keyed.sort { a, b in a.1 != b.1 ? a.1 < b.1 : a.2 < b.2 }
        var idx: [String: Int] = [:]
        for (n, k) in keyed.enumerated() { idx[k.0] = n }
        orderIndex = idx
    }

    /// Notes with a card answered today: their other cards wait until tomorrow (Anki "bury siblings").
    private func notesTouchedToday(now: Date) -> Set<String> {
        guard data.settings.burySiblings else { return [] }
        var set = Set<String>()
        let key = Store.dayKey(now)
        for (id, s) in data.states {
            if let last = s.lastReview, Store.dayKey(last) == key, let c = cardsByID[id] { set.insert(c.note) }
        }
        return set
    }

    // MARK: Queue (Anki v3 rules)

    struct Queue {
        /// (Re)learning cards due today, earliest first.
        var learning: [String] = []
        var learningDue: [Date] = []
        var reviews: [String] = []
        var new: [String] = []
        /// Learning cards that are ready now or within the learn-ahead window (what Anki's red number shows).
        var learnCount = 0
        var total: Int { learnCount + reviews.count + new.count }
    }

    func currentQueue(now: Date = Date(), deck: String? = nil) -> Queue {
        var q = Queue()
        let end = Store.endOfStudyDay(now)
        let key = Store.dayKey(now)
        let touched = notesTouchedToday(now: now)
        let ahead = now.addingTimeInterval(data.settings.learnAheadMinutes * 60)
        var reviews: [(String, Date)] = []
        var learning: [(String, Date)] = []
        for c in cards {
            guard isDeckEnabled(c.deck), !c.isLesson, deck == nil || c.deck == deck else { continue }
            let s = state(c.id)
            if s.suspended || s.buriedOn == key { continue }
            switch s.phase {
            case .learning, .relearning:
                if s.due < end { learning.append((c.id, s.due)) }
            case .review:
                guard s.due < end else { continue }
                let answeredToday = s.lastReview.map { Store.dayKey($0) == key } ?? false
                if !answeredToday && touched.contains(c.note) { continue }
                reviews.append((c.id, s.due))
            case .new:
                break
            }
        }
        learning.sort { $0.1 < $1.1 }
        q.learning = learning.map { $0.0 }
        q.learningDue = learning.map { $0.1 }
        q.learnCount = learning.filter { $0.1 <= ahead }.count

        let day = data.days[key] ?? DayStat()
        let reviewRoom = max(0, data.settings.maxReviewsPerDay - day.reviewCards)
        // Most overdue first, then a stable shuffle so the order isn't always the same.
        q.reviews = Array(reviews.sorted { a, b in
            let da = Store.dayKey(a.1), db = Store.dayKey(b.1)
            return da != db ? da < db : a.0.hashValueStable < b.0.hashValueStable
        }.prefix(reviewRoom)).map { $0.0 }

        var newRoom = max(0, data.settings.newPerDay + day.extraNew - day.newCards)
        if !data.settings.newIgnoresReviewLimit {
            // Anki v3 default: the review limit also caps new cards, so a backlog pauses new ones.
            newRoom = min(newRoom, max(0, reviewRoom - q.reviews.count))
        }
        if newRoom > 0 {
            var picked: [String] = []
            var usedNotes = touched
            let candidates = cards
                .filter { isDeckEnabled($0.deck) && (deck == nil || $0.deck == deck) && state($0.id).phase == .new
                    && !state($0.id).suspended && state($0.id).buriedOn != key && !($0.isLesson && isLessonSeen($0.id)) }
                .sorted { (orderIndex[$0.id] ?? 0) < (orderIndex[$1.id] ?? 0) }
            for c in candidates {
                if picked.count >= newRoom { break }
                if !c.isLesson {
                    if usedNotes.contains(c.note) { continue }
                    // A note's later cards (EN → FR, reversed Anki cards) wait until its first card is learned:
                    // you produce a word only after you can recognise it.
                    if let first = firstOfNote[c.note], first != c.id, state(first).phase != .review { continue }
                    usedNotes.insert(c.note)
                }
                picked.append(c.id)
            }
            q.new = picked
        }
        return q
    }

    enum Kind { case new, learning, review }

    func kind(of id: String) -> Kind {
        switch state(id).phase {
        case .new: return .new
        case .learning, .relearning: return .learning
        case .review: return .review
        }
    }

    /// The next card to show, decided live after every answer (like Anki):
    /// 1) learning cards that are due now, 2) reviews with new cards spread evenly among them,
    /// 3) learning cards due within the learn-ahead window (20 min), 4) nothing.
    func nextCard(deck: String?, reviewsSinceNew: Int, now: Date = Date()) -> String? {
        let q = currentQueue(now: now, deck: deck)
        if let i = q.learningDue.firstIndex(where: { $0 <= now }) { return q.learning[i] }
        if !q.reviews.isEmpty || !q.new.isEmpty {
            if q.new.isEmpty { return q.reviews.first }
            if q.reviews.isEmpty { return q.new.first }
            let every = max(1, q.reviews.count / (q.new.count + 1))
            return reviewsSinceNew >= every ? q.new.first : q.reviews.first
        }
        let ahead = now.addingTimeInterval(data.settings.learnAheadMinutes * 60)
        if let first = q.learningDue.first, first <= ahead { return q.learning.first }
        return nil
    }

    /// When the next (re)learning card of today becomes due, if any.
    func nextLearningDue(deck: String?, now: Date = Date()) -> Date? {
        currentQueue(now: now, deck: deck).learningDue.first
    }

    // MARK: Answering

    func answer(_ cardID: String, rating: Rating, seconds: Double, now: Date = Date()) -> CardState {
        let key = Store.dayKey(now)
        let oldState = data.states[cardID]
        let old = oldState ?? CardState()
        undoStack.append(UndoInfo(cardID: cardID, oldState: oldState, dayKey: key, oldDay: data.days[key] ?? DayStat(),
                                  logCount: data.log.count))
        if undoStack.count > 50 { undoStack.removeFirst() }
        var next = scheduler.schedule(old, rating: rating, cardID: cardID, now: now)
        var day = data.days[key] ?? DayStat()
        day.reviews += 1
        day.seconds += min(seconds, 120)
        switch old.phase {
        case .new:
            day.newCards += 1
            next.introducedOn = key
        case .review:
            day.reviewCards += 1
        default:
            break
        }
        data.days[key] = day
        data.states[cardID] = next
        data.log.append(ReviewEntry(cardID: cardID, date: now, rating: rating.rawValue, phase: old.phase,
                                    seconds: min(seconds, 120)))
        if data.log.count > 60_000 { data.log.removeFirst(data.log.count - 60_000) }
        save()
        return next
    }

    /// "Got it" on a lesson: counts as one new card, like any other.
    func completeLesson(_ id: String) {
        undoStack.removeAll()
        var day = today
        day.newCards += 1
        day.reviews += 1
        data.days[todayKey] = day
        if !data.lessonsSeen.contains(id) { data.lessonsSeen.append(id) }
        save()
    }

    var canUndo: Bool { !undoStack.isEmpty }

    func clearUndo() { undoStack.removeAll() }

    /// Reverts the last answer (repeatable). Returns the card id so the session shows it again.
    func undo() -> String? {
        guard let u = undoStack.popLast() else { return nil }
        if let s = u.oldState { data.states[u.cardID] = s } else { data.states.removeValue(forKey: u.cardID) }
        data.days[u.dayKey] = u.oldDay
        if data.log.count > u.logCount { data.log.removeLast(data.log.count - u.logCount) }
        save()
        return u.cardID
    }

    func setSuspended(_ id: String, _ value: Bool) {
        var s = state(id)
        s.suspended = value
        if value { s.buriedOn = nil }
        data.states[id] = s
        save()
    }

    /// Hide until tomorrow (Anki "Bury").
    func bury(_ id: String) {
        var s = state(id)
        s.buriedOn = todayKey
        data.states[id] = s
        save()
    }

    func resetCard(_ id: String) {
        data.states.removeValue(forKey: id)
        save()
    }

    /// Custom study: more new cards today (saved, so it survives closing the app).
    func addExtraNew(_ n: Int) {
        var day = today
        day.extraNew += n
        data.days[todayKey] = day
        save()
    }

    // MARK: Editing & adding cards

    func editCard(_ id: String, front: String, back: String) {
        data.overrides[id] = CardOverride(front: front, back: back)
        save()
        rebuildContent()
    }

    /// Anki "Add": your own card in the "My cards" deck (optionally with its reverse).
    func addCustomCard(front: String, back: String, reverse: Bool) {
        let deckID = "mine"
        if !imported.decks.contains(where: { $0.id == deckID }) {
            imported.decks.append(Deck(id: deckID, emoji: "✍️", name: L("Mes cartes", "My cards"), order: 0, kind: "custom"))
        }
        let note = "mine-" + String(UUID().uuidString.prefix(8)).lowercased()
        func make(_ kind: String) -> Card {
            Card(id: note + "-" + kind, note: note, deck: deckID, kind: kind, emoji: "", front: front, back: back,
                 exFR: "", exEN: "", notes: [], gender: "", image: "", hint: "", speakFront: true)
        }
        imported.cards.append(make("rec"))
        if reverse { imported.cards.append(make("rev")) }
        saveImported()
        rebuildContent()
    }

    // MARK: Stats

    var streak: Int {
        var count = 0
        var date = Date()
        // Today counts if done; if not done yet, the streak is still alive from yesterday.
        if (data.days[Store.dayKey(date)]?.reviews ?? 0) < 5 {
            date = Calendar.current.date(byAdding: .day, value: -1, to: date) ?? date.addingTimeInterval(-86_400)
        }
        while (data.days[Store.dayKey(date)]?.reviews ?? 0) >= 5 {
            count += 1
            date = Calendar.current.date(byAdding: .day, value: -1, to: date) ?? date.addingTimeInterval(-86_400)
        }
        return count
    }

    var studiedToday: Bool { today.reviews >= 5 }

    var learnedCount: Int { data.states.values.filter { $0.phase != .new && $0.reps > 0 }.count }
    var matureCount: Int { data.states.values.filter { $0.phase == .review && $0.stability >= 21 }.count }

    func retention(days: Int = 30) -> Double? {
        let since = Date().addingTimeInterval(-Double(days) * 86_400)
        let rel = data.log.filter { $0.date >= since && $0.phase == .review }
        guard rel.count >= 10 else { return nil }
        let ok = rel.filter { $0.rating > 1 }.count
        return Double(ok) / Double(rel.count)
    }

    /// Reviews due on each of the next `days` study days (index 0 = today, incl. overdue).
    func forecast(days: Int = 7) -> [Int] {
        var out = Array(repeating: 0, count: days)
        let now = Date()
        let todayEnd = Store.endOfStudyDay(now)
        for c in cards where isDeckEnabled(c.deck) {
            let s = state(c.id)
            guard s.phase == .review, !s.suspended else { continue }
            if s.due <= todayEnd { out[0] += 1; continue }
            let d = Int(ceil(s.due.timeIntervalSince(todayEnd) / 86_400))
            if d >= 0 && d < days { out[d] += 1 }
        }
        return out
    }

    func history(days: Int = 14) -> [(String, Int)] {
        var out: [(String, Int)] = []
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_CA")
        f.dateFormat = "d MMM"
        for i in stride(from: days - 1, through: 0, by: -1) {
            let date = Calendar.current.date(byAdding: .day, value: -i, to: Date()) ?? Date()
            out.append((f.string(from: date.addingTimeInterval(-4 * 3600)), data.days[Store.dayKey(date)]?.reviews ?? 0))
        }
        return out
    }

    var leeches: [Card] {
        cards.filter { state($0.id).lapses >= 5 && !state($0.id).suspended }
    }

    func deckProgress(_ deckID: String) -> (learned: Int, total: Int) {
        var learned = 0, total = 0
        for c in cards where c.deck == deckID && !c.isLesson {
            total += 1
            if state(c.id).phase != .new { learned += 1 }
        }
        return (learned, total)
    }

    var daysUntilExam: Int? {
        guard let d = data.settings.examDate else { return nil }
        let cal = Calendar.current
        let n = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: d)).day ?? 0
        return n
    }

    /// Reschedules local reminders and sets the red badge on the app icon.
    func refreshReminders() {
        let q = currentQueue()
        var f = forecast(days: 7)
        f[0] = q.total
        for i in 1..<f.count { f[i] += data.settings.newPerDay }
        Reminders.reschedule(settings: data.settings, dueByDay: f, studiedToday: studiedToday, streak: streak)
        Reminders.setBadge(data.settings.remindersOn ? q.total : 0)
    }

    /// Estimated minutes for the current queue (≈ 8 s per card).
    func estimatedMinutes(_ count: Int) -> Int { max(1, Int((Double(count) * 8 / 60).rounded(.up))) }
}
