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
    private var bonusNew: [String: Int] = [:]
    private var lastUndo: UndoInfo? = nil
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
        cards = bundleCards + imported.cards
        var map: [String: Card] = [:]
        var rec: [String: String] = [:]
        for c in cards {
            map[c.id] = c
            if c.isRecognition { rec[c.note] = c.id }
        }
        cardsByID = map
        recByNote = rec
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

    /// Adds decks parsed from an .apkg file. Returns the number of cards added.
    func addImported(_ result: ApkgImporter.Result) -> Int {
        var known = Set(cardsByID.keys)
        let fresh = result.cards.filter { known.insert($0.id).inserted }
        let usedDecks = Set(fresh.map { $0.deck })
        let freshDecks = result.decks.filter { usedDecks.contains($0.id) && !imported.decks.contains($0) }
        imported.decks += freshDecks
        imported.cards += fresh
        saveImported()
        rebuildContent()
        return fresh.count
    }

    /// Imports an Anki deck (.apkg) or a text export (.txt / .csv / .tsv) — from Settings or "Open in Élan".
    func importFile(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        let raw = try? Data(contentsOf: url)
        if scoped { url.stopAccessingSecurityScopedResource() }
        guard let fileData = raw, !fileData.isEmpty else {
            importMessage = L("Impossible d'ouvrir ce fichier.", "Could not open this file.")
            return
        }
        let name = url.lastPathComponent
        importBusy = true
        Task {
            let outcome: Swift.Result<ApkgImporter.Result, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    return .success(try ApkgImporter.parseAny(data: fileData, fileName: name))
                } catch {
                    return .failure(error)
                }
            }.value
            importBusy = false
            switch outcome {
            case .success(let parsed):
                let n = addImported(parsed)
                importMessage = n > 0
                    ? L("✅ \(n) cartes importées depuis « \(name) ». Elles apparaissent sur l'écran d'accueil.",
                        "✅ \(n) cards imported from \"\(name)\". They're on the home screen.")
                    : L("Ces cartes sont déjà dans Élan.", "These cards are already in Élan.")
                refreshReminders()
            case .failure(let error):
                importMessage = error.localizedDescription
            }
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
        saveQueue.async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .secondsSince1970
            if let payload = try? enc.encode(snapshot) { try? payload.write(to: url, options: .atomic) }
        }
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
        lastUndo = nil
        rebuildNewOrder()
        save()
        return true
    }

    func resetAllProgress() {
        let keep = data.settings
        data = SavedData()
        data.settings = keep
        lastUndo = nil
        save()
    }

    // MARK: Settings

    func updateSettings(_ change: (inout Settings) -> Void) {
        let oldOrderKey = data.settings.disabledDecks
        change(&data.settings)
        if oldOrderKey != data.settings.disabledDecks { rebuildNewOrder() }
        save()
    }

    var settings: Settings { data.settings }

    var scheduler: Scheduler {
        Scheduler(retention: data.settings.desiredRetention, maxIntervalDays: data.settings.maxIntervalDays)
    }

    // MARK: Days

    /// A study "day" starts at 4 a.m., like Anki, so late-night sessions count for the same day.
    static func dayKey(_ date: Date) -> String {
        let shifted = date.addingTimeInterval(-4 * 3600)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The moment the current study day ends (next 4 a.m.).
    static func endOfStudyDay(_ date: Date) -> Date {
        let cal = Calendar.current
        let shifted = date.addingTimeInterval(-4 * 3600)
        let start = cal.startOfDay(for: shifted)
        let next = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return next.addingTimeInterval(4 * 3600)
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

    private func reviewedToday(_ s: CardState, now: Date) -> Bool {
        guard let last = s.lastReview else { return false }
        return Store.dayKey(last) == Store.dayKey(now)
    }

    /// Notes that already had a card studied today (so its sibling waits until tomorrow).
    private func notesTouchedToday(now: Date) -> Set<String> {
        var set = Set<String>()
        let key = Store.dayKey(now)
        for (id, s) in data.states {
            if let last = s.lastReview, Store.dayKey(last) == key, let c = cardsByID[id] { set.insert(c.note) }
        }
        return set
    }

    // MARK: Queues

    struct Queue {
        var learning: [String] = []
        var reviews: [String] = []
        var new: [String] = []
        var total: Int { learning.count + reviews.count + new.count }
    }

    func currentQueue(now: Date = Date(), extraNew: Int = 0, deck: String? = nil) -> Queue {
        var q = Queue()
        let end = Store.endOfStudyDay(now)
        let touched = notesTouchedToday(now: now)
        var reviews: [(String, Date)] = []
        var learning: [(String, Date)] = []
        for c in cards {
            guard isDeckEnabled(c.deck), !c.isLesson, deck == nil || c.deck == deck else { continue }
            let s = state(c.id)
            if s.suspended { continue }
            switch s.phase {
            case .learning, .relearning:
                learning.append((c.id, s.due))
            case .review:
                if s.due <= end {
                    if !reviewedToday(s, now: now) && touched.contains(c.note) {
                        // sibling studied today → wait
                        continue
                    }
                    reviews.append((c.id, s.due))
                }
            case .new:
                break
            }
        }
        q.learning = learning.sorted { $0.1 < $1.1 }.map { $0.0 }
        let reviewRoom = max(0, data.settings.maxReviewsPerDay - today.reviews)
        q.reviews = Array(reviews.sorted { $0.1 < $1.1 }.prefix(reviewRoom)).map { $0.0 }

        let bonus = (bonusNew[Store.dayKey(now)] ?? 0) + extraNew
        let room = max(0, data.settings.newPerDay + bonus - today.newCards)
        if room > 0 {
            var picked: [String] = []
            let candidates = cards
                .filter { isDeckEnabled($0.deck) && (deck == nil || $0.deck == deck) && state($0.id).phase == .new && !state($0.id).suspended
                    && !($0.isLesson && isLessonSeen($0.id)) }
                .sorted { (orderIndex[$0.id] ?? 0) < (orderIndex[$1.id] ?? 0) }
            var usedNotes = touched
            for c in candidates {
                if picked.count >= room { break }
                if c.isLesson {
                    picked.append(c.id)
                    continue
                }
                if usedNotes.contains(c.note) { continue }
                if c.isReverse {
                    // Only produce a word after you've learned to recognise it.
                    if let sibID = recByNote[c.note], state(sibID).phase != .review { continue }
                }
                picked.append(c.id)
                usedNotes.insert(c.note)
            }
            q.new = picked
        }
        return q
    }

    /// Builds an ordered session: learning first, then reviews with a new card every 4th slot.
    func buildSession(limit: Int? = nil, extraNew: Int = 0, deck: String? = nil) -> [String] {
        if extraNew > 0 {
            bonusNew[todayKey, default: 0] += extraNew
        }
        let q = currentQueue(deck: deck)
        var out: [String] = q.learning
        var r = q.reviews[...]
        var n = q.new[...]
        var slot = 0
        while !r.isEmpty || !n.isEmpty {
            slot += 1
            if slot % 4 == 0, let x = n.popFirst() {
                out.append(x)
            } else if let x = r.popFirst() {
                out.append(x)
            } else if let x = n.popFirst() {
                out.append(x)
            }
        }
        if let l = limit { return Array(out.prefix(l)) }
        return out
    }

    // MARK: Answering

    func answer(_ cardID: String, rating: Rating, seconds: Double, now: Date = Date()) -> CardState {
        let key = Store.dayKey(now)
        let oldState = data.states[cardID]
        let old = oldState ?? CardState()
        lastUndo = UndoInfo(cardID: cardID, oldState: oldState, dayKey: key, oldDay: data.days[key] ?? DayStat(),
                            logCount: data.log.count)
        var next = scheduler.schedule(old, rating: rating, cardID: cardID, now: now)
        var day = data.days[key] ?? DayStat()
        day.reviews += 1
        day.seconds += min(seconds, 120)
        if old.phase == .new {
            day.newCards += 1
            next.introducedOn = key
        }
        data.days[key] = day
        data.states[cardID] = next
        data.log.append(ReviewEntry(cardID: cardID, date: now, rating: rating.rawValue, phase: old.phase,
                                    seconds: min(seconds, 120)))
        if data.log.count > 40_000 { data.log.removeFirst(data.log.count - 40_000) }
        save()
        return next
    }

    var canUndo: Bool { lastUndo != nil }

    func clearUndo() { lastUndo = nil }

    /// Reverts the last answer. Returns the card id so the session can show it again.
    func undo() -> String? {
        guard let u = lastUndo else { return nil }
        if let s = u.oldState { data.states[u.cardID] = s } else { data.states.removeValue(forKey: u.cardID) }
        data.days[u.dayKey] = u.oldDay
        if let last = data.log.last, last.cardID == u.cardID { data.log.removeLast() }
        lastUndo = nil
        save()
        return u.cardID
    }

    func setSuspended(_ id: String, _ value: Bool) {
        var s = state(id)
        s.suspended = value
        data.states[id] = s
        save()
    }

    func resetCard(_ id: String) {
        data.states.removeValue(forKey: id)
        save()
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
