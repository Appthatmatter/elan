import CryptoKit
import Foundation
import SwiftUI
import UIKit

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
    private var recByNote: [String: String] = [:]
    private var firstOfNote: [String: String] = [:]
    private var revOfNote: [String: String] = [:]
    private var cardsByDeck: [String: [Card]] = [:]
    /// Every card in the order new cards are introduced (see rebuildNewOrder), whole and per deck.
    private var newOrder: [Card] = []
    private var newByDeck: [String: [Card]] = [:]
    /// The progress file exists but can't be read right now: never overwrite it.
    private var saveBlocked = false
    private var saveScheduled = false
    private var undoStack: [UndoInfo] = []
    private let fileURL: URL
    private let importedURL: URL
    private var bundleDecks: [Deck] = []
    private var bundleCards: [Card] = []
    private var bundleOrder: [String] = []
    /// Built-in card → step of the staircase (an EN → FR card belongs to its section's step).
    private var stepOf: [String: Int] = [:]
    private var sectionOf: [String: String] = [:]
    private(set) var steps: [StepName] = []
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
        /// Set when the step to undo is a mini-lesson ("Got it"), not an answer.
        var lessonID: String? = nil
    }

    init(directory: URL? = nil) {
        let docs = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("elan-progress.json")
        importedURL = docs.appendingPathComponent("elan-imported-decks.json")
        loadContent()
        loadImported()
        loadProgress()
        Store.dayStartHour = data.settings.dayStartHour
        rebuildContent()
        mergeImportedCopyOfOwnDeck()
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
            bundleOrder = content.order ?? content.cards.map { $0.id }
            steps = content.steps ?? []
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
        var rev: [String: String] = [:]
        for c in cards where !c.isLesson {
            if first[c.note] == nil { first[c.note] = c.id }
            if c.isReverse { rev[c.note] = c.id }
        }
        firstOfNote = first
        revOfNote = rev
        cardsByDeck = Dictionary(grouping: cards, by: { $0.deck })
        rebuildNewOrder()
    }

    private func loadImported() {
        guard let raw = try? Data(contentsOf: importedURL) else { return }
        guard let content = try? JSONDecoder().decode(ImportedContent.self, from: raw) else {
            keepUnreadableCopy(of: importedURL)
            return
        }
        imported = content
        rebuildContent()
    }

    /// Never silently lose anything: an unreadable file is copied aside before it can be overwritten.
    private func keepUnreadableCopy(of url: URL) {
        let name = url.deletingPathExtension().lastPathComponent + "-unreadable-\(Int(Date().timeIntervalSince1970)).json"
        try? FileManager.default.copyItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(name))
    }

    private func saveImported() {
        guard let payload = try? JSONEncoder().encode(imported) else { return }
        try? payload.write(to: importedURL, options: .atomic)
    }

    /// Adds decks parsed from an .apkg file (with Anki progress if kept).
    /// Cards of Élan's own deck are recognised and matched to the built-in ones instead of being added twice.
    @discardableResult
    func addImported(_ result: ApkgImporter.Result) -> (added: Int, own: Int) {
        let own = ownCards(in: result)
        for (importedID, builtInID) in own {
            if let st = result.states[importedID] { adopt(st, for: builtInID) }
        }
        if !own.isEmpty { enableBuiltInDecks() }
        var known = Set(cardsByID.keys)
        let fresh = result.cards.filter { own[$0.id] == nil && known.insert($0.id).inserted }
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
        return (fresh.count, own.count)
    }

    // MARK: Élan's own deck (built in, and also available as "Elan CLB 7.apkg")

    /// Names the .apkg has used (the second one since the Base section was added).
    static let ownDeckPrefixes = ["Élan CLB 7", "Élan · CLB 7"]

    /// Same identifier as tools/build_apkg.py: first 10 hex digits of the SHA-1 of the card id.
    nonisolated static func guid(for cardID: String) -> String {
        let hex = Insecure.SHA1.hash(data: Data(cardID.utf8)).map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(10))
    }

    /// imported card id → built-in card id, for notes that come from Élan's own deck.
    private func ownCards(in result: ApkgImporter.Result) -> [String: String] {
        guard !result.guids.isEmpty else { return [:] }
        var byGuid: [String: Card] = [:]
        for c in bundleCards where !c.isReverse { byGuid[Store.guid(for: c.id)] = c }
        var out: [String: String] = [:]
        for (id, g) in result.guids {
            guard let base = byGuid[g.guid] else { continue }
            if g.ord == 0 { out[id] = base.id } else if let r = revOfNote[base.note] { out[id] = r }
        }
        return out
    }

    /// Gives a built-in card the progress made on its imported twin (the more advanced of the two wins).
    private func adopt(_ st: CardState, for id: String) {
        guard let card = cardsByID[id] else { return }
        if card.isLesson {
            if st.phase != .new && !data.lessonsSeen.contains(id) { data.lessonsSeen.append(id) }
            return
        }
        if let cur = data.states[id] {
            let better = st.reps != cur.reps ? st.reps > cur.reps
                                             : (st.lastReview ?? .distantPast) > (cur.lastReview ?? .distantPast)
            guard better else { return }
        }
        data.states[id] = st
    }

    /// If the whole built-in deck was switched off (because a copy was imported), switch it back on.
    private func enableBuiltInDecks() {
        let ids = Set(bundleDecks.map { $0.id }.filter { $0 != "99" })
        if ids.isSubset(of: Set(data.settings.disabledDecks)) {
            data.settings.disabledDecks.removeAll { ids.contains($0) || $0 == "99" }
        }
        data.settings.reverseEnabled = true
    }

    /// Text used to recognise the same card in both copies (bold marks, emoji and spacing don't matter).
    private static func matchKey(_ s: String) -> String {
        s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "📘", with: "")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Earlier versions imported "Elan CLB 7.apkg" as a second copy of the built-in deck. Merge it: one copy,
    /// all progress kept, and future app updates can improve the cards without touching what was learned.
    private func mergeImportedCopyOfOwnDeck() {
        let deckIDs = Set(imported.decks.filter { d in Store.ownDeckPrefixes.contains { d.name.hasPrefix($0) } }.map { $0.id })
        guard !deckIDs.isEmpty, !saveBlocked, !bundleCards.isEmpty else { return }
        let dir = fileURL.deletingLastPathComponent()
        if let safety = encodedBackup() {
            try? safety.write(to: dir.appendingPathComponent("elan-before-merge.json"), options: .atomic)
        }
        var byFront: [String: Card] = [:]
        for c in bundleCards where !c.isReverse { byFront[Store.matchKey(c.front)] = c }
        let copies = imported.cards.filter { deckIDs.contains($0.deck) }
        var map: [String: String] = [:]
        var noteMap: [String: String] = [:]
        for c in copies {
            if let b = byFront[Store.matchKey(c.front)] { map[c.id] = b.id; noteMap[c.note] = b.note }
        }
        for c in copies where map[c.id] == nil {
            if let n = noteMap[c.note], let r = revOfNote[n] { map[c.id] = r }
        }
        var moved = 0
        for (old, new) in map {
            if let st = data.states[old] {
                if st.reps > 0 { moved += 1 }
                adopt(st, for: new)
                data.states.removeValue(forKey: old)
            }
            if let o = data.overrides.removeValue(forKey: old), data.overrides[new] == nil { data.overrides[new] = o }
        }
        data.log = data.log.map { e in
            map[e.cardID].map { ReviewEntry(cardID: $0, date: e.date, rating: e.rating, phase: e.phase, seconds: e.seconds) } ?? e
        }
        // Anything that couldn't be matched but was already studied stays where it is.
        let keep = Set(copies.filter { map[$0.id] == nil && (data.states[$0.id]?.reps ?? 0) > 0 }.map { $0.id })
        imported.cards.removeAll { deckIDs.contains($0.deck) && !keep.contains($0.id) }
        let used = Set(imported.cards.map { $0.deck })
        imported.decks.removeAll { deckIDs.contains($0.id) && !used.contains($0.id) }
        enableBuiltInDecks()
        saveImported()
        rebuildContent()
        save()
        importMessage = L("Tu avais deux copies du paquet Élan. Je les ai réunies en une seule : \(moved) cartes déjà étudiées ont gardé leur progression.",
                          "You had two copies of the Élan deck. They are now one: \(moved) cards you had already studied kept their progress.")
    }

    @Published var importProgress: String? = nil
    private var importQueue: [(name: String, data: Data)] = []
    private var importLines: [String] = []

    /// True once a file was opened in Élan: don't cover the import result with an automatic study session.
    private(set) var suppressAutoStart = false

    /// Imports one or many files (.apkg, .colpkg, .txt, .csv), one after another, then shows one summary.
    func importFiles(_ urls: [URL]) {
        suppressAutoStart = true
        studyRequest = nil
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
                let text = importLines.joined(separator: "\n")
                importLines.removeAll()
                // Leave time for a closing study screen, otherwise iOS drops the alert.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    self?.importMessage = text
                    self?.suppressAutoStart = false
                }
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
                let (n, own) = addImported(parsed)
                let reviewed = parsed.states.values.filter { $0.phase != .new }.count
                var line = n > 0 ? "✅ \(item.name): \(n) " + L("cartes", "cards") : "ℹ️ \(item.name): " + L("déjà dans Élan", "already in Élan")
                if n > 0 && reviewed > 0 { line += L(" (\(reviewed) avec ta progression Anki)", " (\(reviewed) with your Anki progress)") }
                if own > 0 && n == 0 {
                    line = "✅ \(item.name): " + L("ce paquet est déjà intégré à Élan (\(own) cartes). Rien n'est en double, il est activé.",
                                                   "this deck is already built into Élan (\(own) cards). Nothing is doubled, and it's turned on.")
                }
                if parsed.mediaCount > 0 && n > 0 { line += L(", \(parsed.mediaCount) médias", ", \(parsed.mediaCount) media files") }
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
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            restoreNewestBackup()
            return
        }
        guard let raw = try? Data(contentsOf: fileURL) else {
            // Present but locked (iPhone not unlocked since restart): show it, and don't overwrite it.
            saveBlocked = true
            loadError = L("Ta progression est là mais illisible pour l'instant. Déverrouille ton iPhone, ferme Élan et rouvre-le.",
                          "Your progress is there but can't be read right now. Unlock your iPhone, close Élan and open it again.")
            return
        }
        if let saved = Store.decodeProgress(raw) {
            data = saved
        } else {
            keepUnreadableCopy(of: fileURL)
            restoreNewestBackup()
        }
    }

    nonisolated static func decodeProgress(_ raw: Data) -> SavedData? {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(SavedData.self, from: raw)
    }

    /// Falls back to the most recent automatic backup that can be read.
    private func restoreNewestBackup() {
        let dir = fileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix("elan-progress-") }.sorted().reversed()
        for name in files {
            guard let raw = try? Data(contentsOf: dir.appendingPathComponent(name)), let saved = Store.decodeProgress(raw) else { continue }
            data = saved
            importMessage = L("Le fichier de progression était abîmé. J'ai repris la sauvegarde automatique du \(name.dropFirst(14).prefix(10)).",
                              "Your progress file was damaged, so I restored the automatic backup from \(name.dropFirst(14).prefix(10)).")
            return
        }
    }

    /// Progress + imported decks + your own cards, in one file (recorded audio and images are not included).
    func encodedBackup() -> Data? { Store.encode(data, imported) }

    nonisolated static func encode(_ data: SavedData, _ imported: ImportedContent) -> Data? {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        return try? enc.encode(FullBackup(data: data, imported: imported))
    }

    /// Saves shortly after a change; several quick changes make one write.
    func save() {
        guard !saveBlocked, !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self, self.saveScheduled else { return }
            self.write()
        }
    }

    /// Writes everything right now (called when the app leaves the screen).
    func flush() {
        guard !saveBlocked else { return }
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        task = app.beginBackgroundTask { app.endBackgroundTask(task) }
        write()
        let snapshot = data
        let extra = imported
        saveQueue.async {
            if BackupFolder.isDue, let payload = Store.encode(snapshot, extra) { BackupFolder.write(payload) }
            DispatchQueue.main.async { app.endBackgroundTask(task) }
        }
    }

    private func write() {
        saveScheduled = false
        let snapshot = data
        let extra = imported
        let url = fileURL
        let key = todayKey
        saveQueue.async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .secondsSince1970
            guard let payload = try? enc.encode(snapshot) else { return }
            try? payload.write(to: url, options: .atomic)
            Store.dailyBackup(snapshot, extra, key: key, next: url)
        }
    }

    /// For tests: waits until pending writes are on disk.
    func waitForSaves() { write(); saveQueue.sync {} }

    /// One automatic copy per day in Documents/Backups (last 14 kept).
    nonisolated static func dailyBackup(_ data: SavedData, _ imported: ImportedContent, key: String, next url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        let file = dir.appendingPathComponent("elan-progress-\(key).json")
        guard !fm.fileExists(atPath: file.path), !data.states.isEmpty, let payload = encode(data, imported) else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? payload.write(to: file, options: .atomic)
        let all = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("elan-progress-") }.sorted()
        for old in all.dropLast(14) { try? fm.removeItem(at: dir.appendingPathComponent(old)) }
    }

    /// Replace all progress with an exported backup. Returns false if the file is not a valid backup.
    func importProgress(from raw: Data) -> Bool {
        guard let top = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              top["states"] is [String: Any], top["settings"] is [String: Any] else { return false }
        guard var saved = Store.decodeProgress(raw) else { return false }
        saved.settings.desiredRetention = min(max(saved.settings.desiredRetention, 0.70), 0.97)
        saved.settings.maxIntervalDays = max(saved.settings.maxIntervalDays, 1)
        data = saved
        if let extra = (try? JSONDecoder().decode(BackupExtras.self, from: raw))?.imported {
            imported = extra
            saveImported()
        }
        undoStack.removeAll()
        saveBlocked = false
        Store.dayStartHour = data.settings.dayStartHour
        rebuildContent()
        mergeImportedCopyOfOwnDeck()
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

    static let guideDeck = "00"
    static let reverseDeck = "99"
    /// EN → FR cards normally wait at least this many days after their FR → EN card.
    static let reverseDelayDays = 2

    /// The staircase: the guide, your own cards, then the built-in cards exactly in the order written by
    /// tools/build_cards.py (one section after the other), then other imported decks one by one.
    /// Only reviews mix sections.
    private func rebuildNewOrder() {
        let place = Dictionary(bundleOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let deckOrder = Dictionary(decks.map { ($0.id, $0.order) }, uniquingKeysWith: { a, _ in a })
        let stepOfDeck = Dictionary(bundleDecks.map { ($0.id, $0.step ?? 0) }, uniquingKeysWith: { a, _ in a })
        var key: [String: (Int, Int, Int)] = [:]
        stepOf = [:]
        sectionOf = [:]
        for (i, c) in cards.enumerated() {
            if c.deck == "mine" {
                key[c.id] = (1, 0, i)
            } else if let p = place[c.id] {
                key[c.id] = (c.deck == Store.guideDeck ? 0 : 2, 0, p)
                let home = c.isReverse ? recByNote[c.note].flatMap { cardsByID[$0]?.deck } ?? c.deck : c.deck
                stepOf[c.id] = stepOfDeck[home] ?? 0
                sectionOf[c.id] = home + (c.isReverse ? "r" : "")
            } else {
                key[c.id] = (3, deckOrder[c.deck] ?? 999, i)
            }
        }
        newOrder = cards.sorted { (key[$0.id] ?? (9, 0, 0)) < (key[$1.id] ?? (9, 0, 0)) }
        newByDeck = Dictionary(grouping: newOrder, by: { $0.deck })
    }

    func step(of id: String) -> Int? { stepOf[id] }

    /// The step the next unseen card belongs to (nil when everything has been seen).
    var currentStep: Int? {
        let seen = Set(data.lessonsSeen)
        for c in newOrder {
            guard let s = stepOf[c.id], isDeckEnabled(c.deck) else { continue }
            if c.isLesson ? seen.contains(c.id) : (state(c.id).phase != .new || state(c.id).suspended) { continue }
            return s
        }
        return nil
    }

    /// Everything a queue needs to know about "now", computed once and shared by all decks.
    private struct Moment {
        let now: Date
        let start: Date
        let end: Date
        let ahead: Date
        let key: String
        let states: [String: CardState]
        let enabled: Set<String>
        let seenLessons: Set<String>
        /// Notes with a card answered today: their other cards wait until tomorrow (Anki "bury siblings").
        let touched: Set<String>
        let reviewRoom: Int
        let newLeft: Int
        /// Cards first seen after this day are still fresh: their EN → FR side comes last in its section.
        let reverseCutoff: String
    }

    private func moment(_ now: Date) -> Moment {
        let states = data.states
        let end = Store.endOfStudyDay(now)
        let start = scheduler.dayStart(now)
        let key = Store.dayKey(now)
        var touched = Set<String>()
        if data.settings.burySiblings {
            for (id, s) in states {
                if let last = s.lastReview, last >= start, last < end, let c = cardsByID[id] { touched.insert(c.note) }
            }
        }
        let day = data.days[key] ?? DayStat()
        return Moment(now: now, start: start, end: end, ahead: now.addingTimeInterval(data.settings.learnAheadMinutes * 60),
                      key: key, states: states, enabled: Set(decks.map { $0.id }.filter { isDeckEnabled($0) }),
                      seenLessons: Set(data.lessonsSeen), touched: touched,
                      reviewRoom: max(0, data.settings.maxReviewsPerDay - day.reviewCards),
                      newLeft: max(0, data.settings.newPerDay + day.extraNew - day.newCards),
                      reverseCutoff: Store.dayKey(Calendar.current.date(byAdding: .day, value: -Store.reverseDelayDays, to: now) ?? now))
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

    /// New cards pause while more than this many reviews are overdue from previous days.
    static let backlogLimit = 100

    func currentQueue(now: Date = Date(), deck: String? = nil) -> Queue {
        let m = moment(now)
        if let d = deck { return queue(m, cards: cardsByDeck[d] ?? [], newCards: newByDeck[d] ?? []) }
        return queue(m, cards: cards, newCards: newOrder, strict: true)
    }

    /// Today's queue of every active deck (one pass over the cards, for the deck list).
    func queuesByDeck(now: Date = Date()) -> [String: Queue] {
        let m = moment(now)
        var out: [String: Queue] = [:]
        for d in m.enabled { out[d] = queue(m, cards: cardsByDeck[d] ?? [], newCards: newByDeck[d] ?? []) }
        return out
    }

    /// `strict`: a section is finished before the next one starts (off when you study a single deck).
    private func queue(_ m: Moment, cards pool: [Card], newCards: [Card], strict: Bool = false) -> Queue {
        var q = Queue()
        var reviews: [(id: String, day: Int, mix: UInt64)] = []
        var learning: [(String, Date)] = []
        var overdue = 0
        for c in pool {
            guard let s = m.states[c.id], s.phase != .new, !s.suspended, s.due < m.end, s.buriedOn != m.key,
                  !c.isLesson, m.enabled.contains(c.deck) else { continue }
            if s.phase == .review {
                let answeredToday = s.lastReview.map { $0 >= m.start && $0 < m.end } ?? false
                if !answeredToday && m.touched.contains(c.note) { continue }
                let day = Int((s.due.timeIntervalSince(m.start) / 86_400).rounded(.down))
                if day < 0 { overdue += 1 }
                reviews.append((c.id, day, Store.mix(c.id)))
            } else {
                learning.append((c.id, s.due))
            }
        }
        learning.sort { $0.1 < $1.1 }
        q.learning = learning.map { $0.0 }
        q.learningDue = learning.map { $0.1 }
        q.learnCount = learning.filter { $0.1 <= m.ahead }.count
        // Most overdue first, then a stable shuffle so the order isn't always the same.
        reviews.sort { $0.day != $1.day ? $0.day < $1.day : $0.mix < $1.mix }
        q.reviews = reviews.prefix(m.reviewRoom).map { $0.id }

        var newRoom = m.newLeft
        if !data.settings.newIgnoresReviewLimit {
            // Anki v3: the review limit also caps new cards. Plus: a real backlog pauses new cards completely.
            newRoom = overdue > Store.backlogLimit ? 0 : min(newRoom, max(0, m.reviewRoom - q.reviews.count))
        }
        var usedNotes = m.touched
        // EN → FR cards kept for the end of their section: the other side was already seen today, or is still fresh.
        var seenToday: [String] = []
        var fresh: [String] = []
        /// Part of this section can't be shown yet (its FR → EN card isn't learned): the next section waits.
        var hold = false
        var section: String? = nil
        /// Finishes a section with the cards kept aside. False when some didn't fit in today's new cards.
        func finishSection() -> Bool {
            let waiting = seenToday + fresh
            seenToday = []
            fresh = []
            let fits = Array(waiting.prefix(max(0, newRoom)))
            q.new += fits
            newRoom -= fits.count
            return fits.count == waiting.count
        }
        for c in newCards {
            let here = sectionOf[c.id]
            if here != section {
                let complete = finishSection()
                if strict && (hold || !complete) { return q }
                hold = false
                section = here
            }
            // The guide is free: it never uses up the daily new cards.
            let free = c.isLesson && c.deck == Store.guideDeck
            if newRoom <= 0 && !free {
                if c.deck == Store.guideDeck { continue }
                return q
            }
            guard m.enabled.contains(c.deck) else { continue }
            if c.isLesson {
                if m.seenLessons.contains(c.id) { continue }
            } else {
                if let s = m.states[c.id], s.phase != .new || s.suspended || s.buriedOn == m.key { continue }
                if c.deck == Store.reverseDeck, let first = firstOfNote[c.note], first != c.id, let f = cardsByID[first] {
                    // You produce a word only after you can recognise it, and not on the same day.
                    let s = m.states[first] ?? CardState()
                    guard m.enabled.contains(f.deck), !s.suspended, s.buriedOn != m.key else { continue }
                    switch s.phase {
                    case .new: hold = true; continue
                    case .learning, .relearning: if s.due < m.end { hold = true }; continue
                    case .review: break
                    }
                    if let day = s.introducedOn {
                        if day >= m.key { hold = true; continue }
                        if day > m.reverseCutoff { fresh.append(c.id); continue }
                    }
                    if usedNotes.contains(c.note) { seenToday.append(c.id); continue }
                } else {
                    if usedNotes.contains(c.note) { continue }
                    // A note's later cards (reversed Anki cards) wait until its first card is learned.
                    if let first = firstOfNote[c.note], first != c.id, m.states[first]?.phase != .review { continue }
                }
                usedNotes.insert(c.note)
            }
            q.new.append(c.id)
            if !free { newRoom -= 1 }
        }
        _ = finishSection()
        return q
    }

    /// Small stable hash for a shuffled but repeatable order.
    nonisolated static func mix(_ s: String) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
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

    /// "Got it" on a lesson: counts as one new card, like any other (the guide's lessons are free).
    func completeLesson(_ id: String, now: Date = Date()) {
        let key = Store.dayKey(now)
        var day = data.days[key] ?? DayStat()
        undoStack.append(UndoInfo(cardID: id, oldState: nil, dayKey: key, oldDay: day, logCount: data.log.count, lessonID: id))
        if cardsByID[id]?.deck != Store.guideDeck { day.newCards += 1 }
        day.reviews += 1
        data.days[key] = day
        if !data.lessonsSeen.contains(id) { data.lessonsSeen.append(id) }
        save()
    }

    var canUndo: Bool { !undoStack.isEmpty }

    func clearUndo() { undoStack.removeAll() }

    /// Reverts the last answer (repeatable). Returns the card id so the session shows it again.
    func undo() -> String? {
        guard let u = undoStack.popLast() else { return nil }
        if let lesson = u.lessonID {
            data.lessonsSeen.removeAll { $0 == lesson }
            data.days[u.dayKey] = u.oldDay
            save()
            return lesson
        }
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
            // Cards are due at the START of a study day, so "due exactly at todayEnd" means tomorrow.
            if s.due < todayEnd { out[0] += 1; continue }
            let d = Int((s.due.timeIntervalSince(todayEnd) / 86_400).rounded(.down)) + 1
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
            out.append((f.string(from: date.addingTimeInterval(-Double(Store.dayStartHour) * 3600)), data.days[Store.dayKey(date)]?.reviews ?? 0))
        }
        return out
    }

    var leeches: [Card] {
        cards.filter { state($0.id).lapses >= 5 && !state($0.id).suspended }
    }

    func deckProgress(_ deckID: String) -> (learned: Int, total: Int) {
        var learned = 0, total = 0
        let seen = Set(data.lessonsSeen)
        for c in cardsByDeck[deckID] ?? [] {
            total += 1
            if c.isLesson ? seen.contains(c.id) : state(c.id).phase != .new { learned += 1 }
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
        var f = forecast(days: 14)
        f[0] = q.total
        for i in 1..<f.count { f[i] += data.settings.newPerDay }
        Reminders.reschedule(settings: data.settings, dueByDay: f, studiedToday: studiedToday, streak: streak)
        Reminders.setBadge(data.settings.remindersOn ? q.total : 0)
    }

    /// Estimated minutes for a queue, from your own speed over the last two weeks (8 s per answer until known).
    func estimatedMinutes(_ q: Queue) -> Int {
        var secs = 0.0, n = 0
        for i in 0..<14 {
            let d = Calendar.current.date(byAdding: .day, value: -i, to: Date()) ?? Date()
            if let s = data.days[Store.dayKey(d)] { secs += s.seconds; n += s.reviews }
        }
        let per = n >= 50 ? min(max(secs / Double(n), 3), 30) : 8
        // A new card is answered about 2.5 times on its first day.
        let answers = Double(q.reviews.count) * 1.1 + Double(q.learnCount) * 1.5 + Double(q.new.count) * 2.5
        return max(1, Int((answers * per / 60).rounded(.up)))
    }

    // MARK: Pace until the exam

    struct Pace {
        let daysLeft: Int
        let unseen: Int
        /// New cards a day needed to see everything and still keep the last two weeks for reviews only.
        let needed: Int
        var finalStretch: Bool { daysLeft <= 14 }
    }

    var pace: Pace? {
        guard let days = daysUntilExam, days >= 0 else { return nil }
        let seen = Set(data.lessonsSeen)
        let unseen = cards.filter { c in
            guard isDeckEnabled(c.deck) else { return false }
            if c.isLesson { return !seen.contains(c.id) && c.deck != Store.guideDeck }
            let s = state(c.id)
            return s.phase == .new && !s.suspended
        }.count
        let useful = max(1, days - 14)
        return Pace(daysLeft: days, unseen: unseen, needed: Int((Double(unseen) / Double(useful)).rounded(.up)))
    }

    // MARK: Practice (exam tab)

    enum Skill: String, CaseIterable { case listen, read, speak, write }

    @discardableResult
    func logPractice(_ skill: Skill, id: String, score: Int? = nil, total: Int? = nil, words: Int? = nil,
                     text: String? = nil, prompt: String? = nil) -> String {
        let entry = PracticeEntry(date: Date(), skill: skill.rawValue, taskID: id, score: score, total: total,
                                  words: words, text: text, prompt: prompt)
        data.practice.append(entry)
        if data.practice.count > 3000 { data.practice.removeFirst(data.practice.count - 3000) }
        save()
        return entry.id
    }

    /// Adds the transcript of a spoken answer to its history entry.
    func attachTranscript(_ text: String, words: Int, to id: String?) {
        guard let id = id, let i = data.practice.firstIndex(where: { $0.id == id }) else { return }
        data.practice[i].text = text
        data.practice[i].words = words
        save()
    }

    func deletePractice(_ entry: PracticeEntry) {
        data.practice.removeAll { $0.id == entry.id }
        save()
    }

    /// Exercises done since Monday.
    func practiceThisWeek(_ skill: Skill, now: Date = Date()) -> Int {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        let start = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        return data.practice.filter { $0.skill == skill.rawValue && $0.date >= start }.count
    }
}
