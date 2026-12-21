import Foundation
import SwiftUI
import UserNotifications

// MARK: - Data

struct Category: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var emoji: String
    var isIncome: Bool
    /// Monthly budget in cents (0 = no budget).
    var budget: Int = 0
}

struct Txn: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var cents: Int
    var isIncome: Bool
    var categoryID: String
    var note: String = ""
    var date: Date = Date()
    var recurringID: String? = nil
    /// Identity of the CSV row this entry came from (see Import.swift). nil = made in Sou.
    var importKey: String? = nil
    /// true = kept in history but left out of totals, budgets and insights (transfers, settlements, one-offs).
    var excluded: Bool? = nil
    var isExcluded: Bool { excluded ?? false }
}

enum Frequency: String, Codable, CaseIterable, Identifiable {
    case none = "Never", daily = "Every day", weekly = "Every week", biweekly = "Every 2 weeks", monthly = "Every month",
         quarterly = "Every 3 months", yearly = "Every year"
    var id: String { rawValue }

    func next(after d: Date) -> Date {
        let cal = Calendar.current
        switch self {
        case .none: return d
        case .daily: return cal.date(byAdding: .day, value: 1, to: d) ?? d
        case .weekly: return cal.date(byAdding: .day, value: 7, to: d) ?? d
        case .quarterly: return cal.date(byAdding: .month, value: 3, to: d) ?? d
        case .biweekly: return cal.date(byAdding: .day, value: 14, to: d) ?? d
        case .monthly: return cal.date(byAdding: .month, value: 1, to: d) ?? d
        case .yearly: return cal.date(byAdding: .year, value: 1, to: d) ?? d
        }
    }
}

struct Recurring: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var cents: Int
    var isIncome: Bool
    var categoryID: String
    var note: String
    var frequency: Frequency
    var nextDate: Date
    /// Optional last date (inclusive).
    var endDate: Date? = nil
}

struct SouSettings: Codable, Equatable {
    var currency: String = "CAD"
    var lock: Bool = false
    /// Daily "log your spending" reminder; nil = off. Optional so older saved files still load.
    var reminderHour: Int? = nil
    var reminderMinute: Int? = nil
}

struct SouData: Codable {
    var txns: [Txn] = []
    var categories: [Category] = SouData.defaultCategories
    var recurring: [Recurring] = []
    var settings = SouSettings()

    static let defaultCategories: [Category] = [
        Category(name: "Groceries", emoji: "🛒", isIncome: false),
        Category(name: "Dining out", emoji: "🍽️", isIncome: false),
        Category(name: "Rent", emoji: "🏠", isIncome: false),
        Category(name: "Transport", emoji: "🚌", isIncome: false),
        Category(name: "Bills", emoji: "⚡", isIncome: false),
        Category(name: "Phone & Internet", emoji: "📱", isIncome: false),
        Category(name: "Shopping", emoji: "🛍️", isIncome: false),
        Category(name: "Entertainment", emoji: "🎬", isIncome: false),
        Category(name: "Health", emoji: "💊", isIncome: false),
        Category(name: "Travel", emoji: "✈️", isIncome: false),
        Category(name: "Education", emoji: "🎓", isIncome: false),
        Category(name: "Gifts", emoji: "🎁", isIncome: false),
        Category(name: "Other", emoji: "💸", isIncome: false),
        Category(name: "Salary", emoji: "💼", isIncome: true),
        Category(name: "Freelance", emoji: "💻", isIncome: true),
        Category(name: "Investments", emoji: "📈", isIncome: true),
        Category(name: "Other income", emoji: "💰", isIncome: true),
    ]
}

// MARK: - Store

@MainActor
final class Ledger: ObservableObject {
    @Published var data = SouData()
    /// Result of an "Open in Sou" import, shown as an alert.
    @Published var notice: String?
    /// Last deleted entry, for the Undo toast.
    @Published var lastDeleted: Txn?
    /// Parsed file waiting for confirmation in the import preview.
    @Published var pendingImport: ImportPlan?
    /// Set by the sou://add link or the Home Screen quick action: opens the add sheet (true = income).
    @Published var quickAdd: Bool?
    @Published var tab = 0

    private let url: URL
    private let queue = DispatchQueue(label: "sou.save", qos: .utility)

    init() {
        url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("sou-data.json")
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        if let raw = try? Data(contentsOf: url) {
            if let d = try? dec.decode(SouData.self, from: raw) {
                data = d
            } else {
                // Never lose data silently: keep the unreadable file.
                let bak = url.deletingLastPathComponent().appendingPathComponent("sou-data-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.copyItem(at: url, to: bak)
            }
        }
        applyRecurring()
    }

    func save() {
        let snapshot = data
        let target = url
        queue.async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .secondsSince1970
            if let p = try? enc.encode(snapshot) { try? p.write(to: target, options: .atomic) }
        }
    }

    // MARK: Lookups

    func category(_ id: String) -> Category? { data.categories.first { $0.id == id } }
    func categories(income: Bool) -> [Category] { data.categories.filter { $0.isIncome == income } }

    private static var formatters: [String: NumberFormatter] = [:]

    func money(_ cents: Int, signed: Bool = false, isIncome: Bool = false) -> String {
        let code = data.settings.currency
        let f: NumberFormatter
        if let cached = Ledger.formatters[code] {
            f = cached
        } else {
            f = NumberFormatter()
            f.numberStyle = .currency
            f.currencyCode = code
            Ledger.formatters[code] = f
        }
        let s = f.string(from: NSNumber(value: Double(abs(cents)) / 100)) ?? "\(Double(cents) / 100)"
        if signed { return (isIncome ? "+" : "−") + s }
        return cents < 0 ? "−" + s : s
    }

    // MARK: Editing

    func upsert(_ t: Txn) {
        if let i = data.txns.firstIndex(where: { $0.id == t.id }) { data.txns[i] = t } else { data.txns.append(t) }
        save()
    }

    func delete(_ t: Txn) {
        data.txns.removeAll { $0.id == t.id }
        lastDeleted = t
        save()
    }

    func upsert(_ c: Category) {
        if let i = data.categories.firstIndex(where: { $0.id == c.id }) { data.categories[i] = c } else { data.categories.append(c) }
        save()
    }

    func delete(_ c: Category) {
        // Move its transactions to "Other" so nothing disappears.
        let fallback = data.categories.first { $0.isIncome == c.isIncome && $0.id != c.id && $0.name.lowercased().hasPrefix("other") }
            ?? data.categories.first { $0.isIncome == c.isIncome && $0.id != c.id }
        guard let fb = fallback else { return }
        for i in data.txns.indices where data.txns[i].categoryID == c.id { data.txns[i].categoryID = fb.id }
        data.categories.removeAll { $0.id == c.id }
        save()
    }

    /// backfill = false: a start date in the past does NOT add every missed occurrence (that duplicated
    /// imported rent/bills). includeFirst adds just the occurrence on the start date (the entry being typed).
    func addRecurring(_ r: Recurring, backfill: Bool = false, includeFirst: Bool = true) {
        var r = r
        let today = Calendar.current.startOfDay(for: Date())
        if !backfill && r.nextDate < today && r.frequency != .none {
            if includeFirst {
                data.txns.append(Txn(cents: r.cents, isIncome: r.isIncome, categoryID: r.categoryID, note: r.note,
                                     date: r.nextDate, recurringID: r.id))
                r.nextDate = r.frequency.next(after: r.nextDate)
            }
            var guardCount = 0
            while r.nextDate < today && guardCount < 2000 { r.nextDate = r.frequency.next(after: r.nextDate); guardCount += 1 }
        }
        data.recurring.append(r)
        applyRecurring()
        save()
    }

    func upsertRecurring(_ r: Recurring, backfill: Bool = false) {
        guard let i = data.recurring.firstIndex(where: { $0.id == r.id }) else {
            addRecurring(r, backfill: backfill, includeFirst: false)
            return
        }
        var r = r
        let today = Calendar.current.startOfDay(for: Date())
        var guardCount = 0
        while !backfill && r.nextDate < today && r.frequency != .none && guardCount < 2000 {
            r.nextDate = r.frequency.next(after: r.nextDate); guardCount += 1
        }
        data.recurring[i] = r
        applyRecurring()
        save()
    }

    func entriesCount(of r: Recurring) -> Int { data.txns.filter { $0.recurringID == r.id }.count }

    func deleteRecurring(_ r: Recurring, removeEntries: Bool) {
        if removeEntries { data.txns.removeAll { $0.recurringID == r.id } }
        deleteRecurring(r)
    }

    func deleteRecurring(_ r: Recurring) {
        data.recurring.removeAll { $0.id == r.id }
        save()
    }

    /// Adds every occurrence of repeating items that is due up to today.
    func applyRecurring() {
        let now = Date()
        var changed = false
        for i in data.recurring.indices {
            var guardCount = 0
            while data.recurring[i].nextDate <= now && guardCount < 400 {
                let r = data.recurring[i]
                if let end = r.endDate, r.nextDate > Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end)) ?? end { break }
                if r.frequency == .none { break }
                data.txns.append(Txn(cents: r.cents, isIncome: r.isIncome, categoryID: r.categoryID, note: r.note,
                                     date: r.nextDate, recurringID: r.id))
                data.recurring[i].nextDate = r.frequency.next(after: r.nextDate)
                guardCount += 1
                changed = true
            }
        }
        if changed { save() }
    }

    // MARK: Reminder

    func scheduleReminder() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["sou-daily"])
        guard let h = data.settings.reminderHour else { return }
        let m = data.settings.reminderMinute ?? 0
        center.requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
            guard ok else { return }
            let content = UNMutableNotificationContent()
            content.title = "Log today's spending"
            content.body = "10 seconds now saves a messy month later. Tap to add."
            content.sound = .default
            var dc = DateComponents()
            dc.hour = h
            dc.minute = m
            let req = UNNotificationRequest(identifier: "sou-daily", content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: true))
            center.add(req)
        }
    }

    // MARK: Ranges

    func txns(from start: Date, to end: Date) -> [Txn] {
        data.txns.filter { $0.date >= start && $0.date < end }.sorted { $0.date > $1.date }
    }

    /// Most frequent (category, amount, note) combos — one-tap quick fills when adding.
    func frequent(income: Bool, limit: Int = 6) -> [Txn] {
        var counts: [String: (Int, Txn)] = [:]
        for t in data.txns.suffix(400) where t.isIncome == income {
            let k = "\(t.categoryID)|\(t.cents)|\(t.note)"
            counts[k] = ((counts[k]?.0 ?? 0) + 1, t)
        }
        return counts.values.filter { $0.0 >= 2 }.sorted { $0.0 > $1.0 }.prefix(limit).map { $0.1 }
    }

    // MARK: Months

    nonisolated static func monthStart(_ d: Date) -> Date {
        Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: d)) ?? d
    }

    func txns(inMonth m: Date) -> [Txn] {
        let start = Ledger.monthStart(m)
        let end = Calendar.current.date(byAdding: .month, value: 1, to: start) ?? start
        return data.txns.filter { $0.date >= start && $0.date < end }.sorted { $0.date > $1.date }
    }

    /// Money back in an expense category (a refund / return) — lowers spending instead of counting as income.
    func isRefund(_ t: Txn) -> Bool {
        t.isIncome && !(category(t.categoryID)?.isIncome ?? true)
    }

    func totals(_ list: [Txn]) -> (income: Int, expense: Int) {
        let expenseCats = Set(data.categories.filter { !$0.isIncome }.map { $0.id })
        var inc = 0, exp = 0
        for t in list where !t.isExcluded {
            if !t.isIncome { exp += t.cents }
            else if expenseCats.contains(t.categoryID) { exp -= t.cents }
            else { inc += t.cents }
        }
        return (inc, exp)
    }

    /// Net spending per expense category (refunds subtracted).
    func spentByCategory(_ list: [Txn]) -> [(Category, Int)] {
        var sums: [String: Int] = [:]
        for t in list where !t.isExcluded {
            guard let c = category(t.categoryID), !c.isIncome else { continue }
            sums[c.id, default: 0] += t.isIncome ? -t.cents : t.cents
        }
        return sums.filter { $0.value != 0 }.compactMap { k, v in category(k).map { ($0, v) } }.sorted { $0.1 > $1.1 }
    }

    /// Past names matching what's typed — tap one to fill name, category and type.
    func nameSuggestions(_ q: String, limit: Int = 4) -> [Txn] {
        let query = q.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return [] }
        var seen = Set<String>()
        var out: [Txn] = []
        for t in data.txns.sorted(by: { $0.date > $1.date }) {
            let n = t.note.trimmingCharacters(in: .whitespaces)
            let key = n.lowercased()
            guard !n.isEmpty, key != query, key.contains(query), !seen.contains(key) else { continue }
            seen.insert(key)
            out.append(t)
            if out.count >= limit { break }
        }
        return out.sorted { a, b in
            a.note.lowercased().hasPrefix(query) && !b.note.lowercased().hasPrefix(query)
        }
    }

    /// Removes categories with no entries, no repeating entries and no budget (keeps one of each type).
    @discardableResult
    func removeUnusedCategories() -> Int {
        let used = Set(data.txns.map { $0.categoryID } + data.recurring.map { $0.categoryID })
        var removed = 0
        for income in [false, true] {
            let cats = data.categories.filter { $0.isIncome == income }
            let unused = cats.filter { !used.contains($0.id) && $0.budget == 0 }
            let keepOne = unused.count == cats.count
            for c in unused.dropFirst(keepOne ? 1 : 0) {
                data.categories.removeAll { $0.id == c.id }
                removed += 1
            }
        }
        save()
        return removed
    }

    // MARK: Bulk edits

    func setCategory(_ ids: Set<String>, to catID: String) {
        for i in data.txns.indices where ids.contains(data.txns[i].id) { data.txns[i].categoryID = catID }
        save()
    }

    func setExcluded(_ ids: Set<String>, _ value: Bool) {
        for i in data.txns.indices where ids.contains(data.txns[i].id) { data.txns[i].excluded = value ? true : nil }
        save()
    }

    func deleteMany(_ ids: Set<String>) {
        data.txns.removeAll { ids.contains($0.id) }
        save()
    }

    /// Moves every entry and repeating entry of `from` into `into`, then deletes `from`.
    func merge(_ from: Category, into: Category) {
        for i in data.txns.indices where data.txns[i].categoryID == from.id { data.txns[i].categoryID = into.id }
        for i in data.recurring.indices where data.recurring[i].categoryID == from.id { data.recurring[i].categoryID = into.id }
        if let i = data.categories.firstIndex(where: { $0.id == into.id }), into.budget == 0 {
            data.categories[i].budget = from.budget
        }
        data.categories.removeAll { $0.id == from.id }
        save()
    }

    // MARK: Spotting bills & subscriptions in the history

    struct Detected: Identifiable {
        var id: String { name.lowercased() + (isIncome ? "+" : "-") }
        let name: String
        let categoryID: String
        let isIncome: Bool
        let cents: Int
        let frequency: Frequency
        let last: Date
        let count: Int
    }

    /// Same name, regular gaps (weekly … yearly), still active, not already tracked.
    func detectedRecurring() -> [Detected] {
        let tracked = Set(data.recurring.map { $0.note.trimmingCharacters(in: .whitespaces).lowercased() })
        let cal = Calendar.current
        let groups = Dictionary(grouping: data.txns.filter { !$0.isExcluded && !$0.note.trimmingCharacters(in: .whitespaces).isEmpty }) {
            "\($0.note.trimmingCharacters(in: .whitespaces).lowercased())|\($0.isIncome)"
        }
        var out: [Detected] = []
        for (_, list) in groups where list.count >= 3 {
            let sorted = list.sorted { $0.date < $1.date }
            let name = sorted.last!.note.trimmingCharacters(in: .whitespaces)
            if tracked.contains(name.lowercased()) { continue }
            var days: [Date] = []
            for t in sorted {
                let d = cal.startOfDay(for: t.date)
                if days.last != d { days.append(d) }
            }
            guard days.count >= 3 else { continue }
            let gaps = zip(days.dropFirst(), days).map { Double(cal.dateComponents([.day], from: $1, to: $0).day ?? 0) }.suffix(6)
            let m = gaps.sorted()[gaps.count / 2]
            let regular = gaps.filter { abs($0 - m) <= max(3, m * 0.3) }.count
            guard Double(regular) >= Double(gaps.count) * 0.6 else { continue }
            let freq: Frequency
            switch m {
            case 6...8: freq = .weekly
            case 12...16: freq = .biweekly
            case 26...35: freq = .monthly
            case 84...98: freq = .quarterly
            case 350...380: freq = .yearly
            default: continue
            }
            let last = sorted.last!.date
            let sinceLast = Double(cal.dateComponents([.day], from: cal.startOfDay(for: last), to: cal.startOfDay(for: Date())).day ?? 0)
            guard sinceLast <= m * 1.6 + 3 else { continue }
            if freq == .quarterly && sorted.count < 4 { continue }
            let recent = sorted.suffix(3).map { $0.cents }.sorted()
            // Bills and salaries have steady amounts; snacks don't.
            guard let lo = recent.first, let hi = recent.last, lo > 0, Double(hi) / Double(lo) <= 1.6 else { continue }
            out.append(Detected(name: name, categoryID: sorted.last!.categoryID, isIncome: sorted.last!.isIncome,
                                cents: recent[recent.count / 2], frequency: freq, last: last, count: sorted.count))
        }
        return out.sorted { $0.cents > $1.cents }
    }

    func track(_ d: Detected) {
        let r = Recurring(cents: d.cents, isIncome: d.isIncome, categoryID: d.categoryID, note: d.name,
                          frequency: d.frequency, nextDate: d.frequency.next(after: d.last))
        addRecurring(r, backfill: false, includeFirst: false)
    }

    /// Repeating entries due in the next `days` days.
    func upcoming(days: Int = 7) -> [Recurring] {
        let limit = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        return data.recurring.filter { $0.nextDate <= limit }.sorted { $0.nextDate < $1.nextDate }
    }

    var totalBudget: Int { data.categories.filter { !$0.isIncome }.reduce(0) { $0 + $1.budget } }

    // MARK: CSV

    static let csvHeader = "Date,Name,Category,Amount,Currency"

    func exportCSV() -> URL? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        var lines = [Ledger.csvHeader]
        for t in data.txns.sorted(by: { $0.date > $1.date }) {
            let cat = category(t.categoryID)?.name ?? ""
            let amount = String(format: "%.2f", Double(t.isIncome ? t.cents : -t.cents) / 100)
            lines.append([iso.string(from: t.date), t.note, cat, amount, data.settings.currency].map(Ledger.csvField).joined(separator: ","))
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("Sou export \(day.string(from: Date())).csv")
        do {
            try lines.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8)
            return out
        } catch { return nil }
    }

    nonisolated static func csvField(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    func findOrCreateCategory(_ name: String, income: Bool) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        // Same name, preferably same type; otherwise the same-named category of the other type (refunds etc.).
        if let c = data.categories.first(where: { $0.isIncome == income && $0.name.lowercased() == n.lowercased() }) { return c.id }
        if let c = data.categories.first(where: { $0.name.lowercased() == n.lowercased() }) { return c.id }
        let c = Category(name: n, emoji: Ledger.emoji(for: n, income: income), isIncome: income)
        data.categories.append(c)
        return c.id
    }

    nonisolated static func emoji(for name: String, income: Bool) -> String {
        let n = name.lowercased()
        let map: [(String, String)] = [
            ("food", "🍔"), ("drink", "🍔"), ("restaurant", "🍽️"), ("dining", "🍽️"), ("coffee", "☕"),
            ("grocer", "🛒"), ("travel", "🚌"), ("transport", "🚕"), ("transit", "🚇"), ("car", "🚗"), ("gas", "⛽"),
            ("fuel", "⛽"), ("rent", "🏠"), ("home", "🏠"), ("utilit", "💡"), ("phone", "📱"), ("internet", "🌐"),
            ("shop", "🛍️"), ("cloth", "👕"), ("book", "📚"), ("educ", "🎓"), ("school", "🎓"), ("health", "💊"),
            ("medic", "💊"), ("gift", "🎁"), ("sent", "💸"), ("transfer", "💸"), ("tax", "🧾"), ("refund", "🧾"),
            ("salary", "💼"), ("wage", "💼"), ("pay", "💼"), ("invest", "📈"), ("bonus", "🎉"), ("entertain", "🎬"),
            ("movie", "🎬"), ("subscri", "🔁"), ("insur", "🛡️"), ("pet", "🐾"), ("sport", "🏋️"), ("fitness", "🏋️"),
        ]
        for (k, e) in map where n.contains(k) { return e }
        return income ? "💰" : "🏷️"
    }

    nonisolated static func parseAmount(_ s: String) -> Double? {
        var t = s.replacingOccurrences(of: "[^0-9,.\\-−()]", with: "", options: .regularExpression)
        var negative = t.hasPrefix("-") || t.hasPrefix("−") || (t.hasPrefix("(") && t.hasSuffix(")"))
        t = t.replacingOccurrences(of: "[−\\-()]", with: "", options: .regularExpression)
        if t.contains(",") && t.contains(".") {
            // 1,234.56 or 1.234,56
            if let lc = t.lastIndex(of: ","), let ld = t.lastIndex(of: "."), lc > ld {
                t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                t = t.replacingOccurrences(of: ",", with: "")
            }
        } else if t.contains(",") {
            // "1,300" / "11,200" = thousands; "12,50" = decimal comma.
            let parts = t.split(separator: ",", omittingEmptySubsequences: false)
            if parts.count > 1 && parts.dropFirst().allSatisfy({ $0.count == 3 }) && !(parts.first ?? "").isEmpty {
                t = t.replacingOccurrences(of: ",", with: "")
            } else {
                t = t.replacingOccurrences(of: ",", with: ".")
            }
        }
        guard let v = Double(t) else { return nil }
        if v == 0 { negative = false }
        return negative ? -v : v
    }

    nonisolated static func parseDate(_ s: String) -> Date? {
        let raw = s.trimmingCharacters(in: .whitespaces)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) { return d }
        let formats = ["yyyy-MM-dd", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ss",
                       "dd/MM/yyyy HH:mm", "MM/dd/yyyy HH:mm", "MM/dd/yyyy h:mm a", "MMM d, yyyy h:mm a", "d MMM yyyy HH:mm", "dd-MM-yyyy", "MM-dd-yyyy", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy/MM/dd", "MM/dd/yyyy", "dd/MM/yyyy",
                       "M/d/yyyy", "d/M/yyyy", "dd.MM.yyyy", "MMM d, yyyy", "d MMM yyyy"]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            f.dateFormat = fmt
            if let d = f.date(from: s.trimmingCharacters(in: .whitespaces)) { return d }
        }
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.count > 10 {
            f.dateFormat = "yyyy-MM-dd"
            if let d = f.date(from: String(t.prefix(10))) { return d }
        }
        return nil
    }

    func eraseAll() {
        let keep = data.settings
        data = SouData()
        data.settings = keep
        save()
    }
}
