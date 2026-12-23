import Foundation
import SwiftUI
import UserNotifications

// MARK: - Data
// Every field added after version 1 is optional or has a default, so older files always open.

struct Category: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var emoji: String
    var isIncome: Bool
    /// Monthly budget in cents (0 = no budget).
    var budget: Int = 0
    /// Index in Palette.colors.
    var color: Int? = nil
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
    /// true = kept in history but left out of totals, budgets and insights.
    var excluded: Bool? = nil
    /// Cents that came back on this purchase (a return or partial refund).
    var returned: Int? = nil
    /// Money in that lowers spending instead of counting as income.
    var refund: Bool? = nil
    var memo: String? = nil
    var receipt: String? = nil
    /// Logged automatically (Apple Pay, Siri) with a guessed category: shown on Home until you confirm it.
    var review: Bool? = nil

    var isExcluded: Bool { excluded ?? false }
    var isRefund: Bool { isIncome && (refund ?? false) }
    /// What it really cost or brought in.
    var net: Int { max(0, cents - (returned ?? 0)) }
    var signedNet: Int { isIncome ? net : -net }
    var name: String { note.trimmingCharacters(in: .whitespaces) }
}

enum Frequency: String, Codable, CaseIterable, Identifiable {
    case none = "Never", daily = "Every day", weekly = "Every week", biweekly = "Every 2 weeks", fourWeekly = "Every 4 weeks",
         semimonthly = "1st and 15th", monthly = "Every month", quarterly = "Every 3 months", yearly = "Every year"
    var id: String { rawValue }

    /// `anchor` = the day of the month it started on, so the 31st goes 28 Feb → 31 Mar, not 28 Mar.
    func next(after d: Date, anchor: Int? = nil) -> Date {
        let cal = Calendar.current
        func months(_ n: Int) -> Date {
            let day = anchor ?? cal.component(.day, from: d)
            let time = cal.dateComponents([.hour, .minute], from: d)
            let first = cal.date(byAdding: .month, value: n, to: Ledger.monthStart(d)) ?? d
            let last = cal.range(of: .day, in: .month, for: first)?.count ?? 28
            let target = cal.date(byAdding: .day, value: min(day, last) - 1, to: first) ?? d
            return cal.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: target) ?? target
        }
        switch self {
        case .none: return d
        case .daily: return cal.date(byAdding: .day, value: 1, to: d) ?? d
        case .weekly: return cal.date(byAdding: .day, value: 7, to: d) ?? d
        case .biweekly: return cal.date(byAdding: .day, value: 14, to: d) ?? d
        case .fourWeekly: return cal.date(byAdding: .day, value: 28, to: d) ?? d
        case .semimonthly:
            let t = cal.dateComponents([.day, .hour, .minute], from: d), first = Ledger.monthStart(d)
            let target = (t.day ?? 1) < 15 ? cal.date(byAdding: .day, value: 14, to: first) : cal.date(byAdding: .month, value: 1, to: first)
            return cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: target ?? d) ?? d
        case .monthly: return months(1)
        case .quarterly: return months(3)
        case .yearly: return months(12)
        }
    }

    var perMonth: Double {
        switch self {
        case .none: return 0
        case .daily: return 30.44
        case .weekly: return 4.348
        case .biweekly: return 2.174
        case .fourWeekly: return 1.087
        case .semimonthly: return 2
        case .monthly: return 1
        case .quarterly: return 1.0 / 3
        case .yearly: return 1.0 / 12
        }
    }
    /// How far a real payment may be from the planned date and still be the same one.
    var tolerance: Int {
        switch self {
        case .none, .daily: return 0
        case .weekly: return 2
        case .biweekly, .semimonthly: return 3
        default: return 5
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
    var anchorDay: Int? = nil
}

struct SouSettings: Codable, Equatable {
    var currency: String = "CAD"
    var lock: Bool = false
    /// Daily "log your spending" reminder; nil = off.
    var reminderHour: Int? = nil
    var reminderMinute: Int? = nil
    var weekly: Bool? = nil
    /// Monthly limit for everything, in cents.
    var budget: Int? = nil
    var theme: Int? = nil
}

struct SouData: Codable {
    var version = 2
    var txns: [Txn] = []
    var categories: [Category] = SouData.defaultCategories
    var recurring: [Recurring] = []
    var settings = SouSettings()
    /// Words you follow in Insights ("Uber", a person's name…).
    var pins: [String] = []
    /// Imported rows you deleted in Sou: how many entries of that row may stay (0 = none). The next import leaves the rest out.
    var limits: [String: Int] = [:]
    /// Identical entries you looked at and wanted to keep, and how many of them.
    var kept: [String: Int] = [:]

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        // These two must be readable: if not, the file is damaged and a backup is used instead.
        txns = try c.decode([Txn].self, forKey: .txns)
        categories = try c.decode([Category].self, forKey: .categories)
        recurring = (try? c.decode([Recurring].self, forKey: .recurring)) ?? []
        settings = (try? c.decode(SouSettings.self, forKey: .settings)) ?? SouSettings()
        pins = (try? c.decode([String].self, forKey: .pins)) ?? []
        limits = (try? c.decode([String: Int].self, forKey: .limits)) ?? [:]
        kept = (try? c.decode([String: Int].self, forKey: .kept)) ?? [:]
        if version < 2 { upgradeToV2() }
    }

    /// Deletes entries and remembers it, so importing the same file again doesn't bring them back.
    mutating func remove(_ ids: Set<String>) {
        let prints = Set(txns.filter { ids.contains($0.id) }.compactMap { $0.importKey.map(Importer.rowPrint) })
        txns.removeAll { ids.contains($0.id) }
        guard !prints.isEmpty else { return }
        var n: [String: Int] = [:]
        for i in txns.indices {
            guard let k = txns[i].importKey else { continue }
            let p = Importer.rowPrint(k)
            guard prints.contains(p) else { continue }
            txns[i].importKey = "\(p)#\(n[p, default: 0])"
            n[p, default: 0] += 1
        }
        for p in prints { limits[p] = n[p] ?? 0 }
    }

    /// Version 1 counted every money-in inside a spending category as a refund, which hid settlements and rebates from
    /// income and didn't match Fin. Now only entries you marked as a refund lower spending.
    private mutating func upgradeToV2() {
        let spending = Set(categories.filter { !$0.isIncome }.map(\.id))
        for i in txns.indices where txns[i].isIncome && txns[i].importKey == nil && spending.contains(txns[i].categoryID) { txns[i].refund = true }
        for i in recurring.indices where recurring[i].anchorDay == nil { recurring[i].anchorDay = Calendar.current.component(.day, from: recurring[i].nextDate) }
        version = 2
    }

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

    func category(_ id: String) -> Category? { categories.first { $0.id == id } }

    mutating func findOrCreateCategory(_ name: String, income: Bool) -> String {
        let n = name.trimmingCharacters(in: .whitespaces), low = n.lowercased()
        if let c = categories.first(where: { $0.isIncome == income && $0.name.lowercased() == low }) { return c.id }
        if let c = categories.first(where: { $0.name.lowercased() == low }) { return c.id }
        let c = Category(name: n, emoji: Ledger.emoji(for: n, income: income), isIncome: income, color: Palette.next(categories))
        categories.append(c)
        return c.id
    }

    /// Default categories nobody ever used (they'd only sit next to the ones from your file).
    mutating func dropUnusedDefaults() {
        let used = Set(txns.map(\.categoryID) + recurring.map(\.categoryID)), names = Set(SouData.defaultCategories.map { $0.name.lowercased() })
        for income in [false, true] {
            let drop = categories.filter { $0.isIncome == income && !used.contains($0.id) && $0.budget == 0 && names.contains($0.name.lowercased()) }
            let keepOne = drop.count == categories.filter { $0.isIncome == income }.count
            let ids = Set(drop.dropFirst(keepOne ? 1 : 0).map(\.id))
            categories.removeAll { ids.contains($0.id) }
        }
    }
}

enum Palette {
    static let colors: [Color] = [
        Color(red: 0.96, green: 0.55, blue: 0.26), Color(red: 0.36, green: 0.72, blue: 0.42), Color(red: 0.30, green: 0.60, blue: 0.94),
        Color(red: 0.91, green: 0.40, blue: 0.55), Color(red: 0.58, green: 0.47, blue: 0.90), Color(red: 0.18, green: 0.69, blue: 0.70),
        Color(red: 0.90, green: 0.70, blue: 0.20), Color(red: 0.82, green: 0.38, blue: 0.30), Color(red: 0.45, green: 0.55, blue: 0.66),
        Color(red: 0.75, green: 0.42, blue: 0.80), Color(red: 0.55, green: 0.68, blue: 0.24), Color(red: 0.62, green: 0.50, blue: 0.40),
    ]
    static func next(_ cats: [Category]) -> Int {
        var n = Array(repeating: 0, count: colors.count)
        for c in cats { if let i = c.color, n.indices.contains(i) { n[i] += 1 } }
        return n.indices.min { n[$0] != n[$1] ? n[$0] < n[$1] : $0 < $1 } ?? 0
    }
    static let accents: [(name: String, color: Color)] = [
        ("Green", Color(red: 0.05, green: 0.55, blue: 0.38)), ("Blue", Color(red: 0.13, green: 0.42, blue: 0.90)),
        ("Purple", Color(red: 0.45, green: 0.33, blue: 0.85)), ("Coral", Color(red: 0.86, green: 0.33, blue: 0.28)), ("Graphite", Color(red: 0.38, green: 0.42, blue: 0.48)),
    ]
}

/// The same entry more than once: same minute, amount, name and category.
struct CopyGroup: Identifiable {
    let id: String
    let txns: [Txn]
    /// The category to keep, when the copies are in different ones.
    var category: String?
    /// Everything but one. The one that stays has your note or photo, if there is one.
    var extra: [String] {
        let stay = txns.first { $0.memo != nil || $0.receipt != nil } ?? txns.first { $0.categoryID == category } ?? txns[0]
        return txns.map(\.id).filter { $0 != stay.id }
    }
}

// MARK: - Store

@MainActor
final class Ledger: ObservableObject {
    static let shared = Ledger()

    @Published private(set) var data: SouData { didSet { cache = nil; copyCache = nil; maybeCache = nil } }
    @Published var notice: String?
    @Published var toast: Toast?
    @Published var importing: ImportStage?
    /// Set by the sou://add link, a Shortcut or the Home Screen quick action: opens the add sheet (true = income).
    @Published var quickAdd: Bool?
    @Published var tab = 0

    struct Toast: Identifiable, Equatable { let id = UUID(); let text: String; let canUndo: Bool }

    let folder: URL
    private let queue = DispatchQueue(label: "sou.save", qos: .userInitiated)
    private var undoStack: [SouData] = []
    private var cache: Cache?
    private var copyCache: [CopyGroup]?
    private var maybeCache: [CopyGroup]?
    /// The file exists but couldn't be read (rare): never write over it.
    private var readOnly = false

    init(folder: URL? = nil) {
        let env = ProcessInfo.processInfo.environment
        self.folder = folder ?? env["SOU_DIR"].map { FileManager.default.temporaryDirectory.appendingPathComponent($0) }
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: self.folder.appendingPathComponent("Backups"), withIntermediateDirectories: true)
        let r = Ledger.open(self.folder)
        data = r.data
        notice = r.note
        readOnly = r.locked
        #if TESTING
        if env["SOU_DEMO"] != nil { data = Demo.data(Date()) }
        if env["SOU_IMPORT"] != nil {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("Expense Report CSV.csv")
            try? Demo.csv.write(to: u, atomically: true, encoding: .utf8)
            FilePicker.testFile = u
        }
        #endif
        applyRecurring()
    }

    // MARK: Files

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()
    static func encode(_ d: SouData) -> Data? { try? encoder.encode(d) }
    static func decode(_ d: Data) -> SouData? { try? decoder.decode(SouData.self, from: d) }

    static func open(_ folder: URL) -> (data: SouData, note: String?, locked: Bool) {
        let file = folder.appendingPathComponent("sou-data.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return (SouData(), nil, false) }
        guard let raw = try? Data(contentsOf: file) else {
            return (SouData(), "Your data couldn't be opened, so Sou won't save anything over it. Close Sou completely and open it again.", true)
        }
        if let d = decode(raw) { return (d, nil, false) }
        try? raw.write(to: folder.appendingPathComponent("sou-data-damaged-\(Int(Date().timeIntervalSince1970)).json"))
        for b in backups(in: folder) {
            if let r = try? Data(contentsOf: b), let d = decode(r) {
                return (d, "Your data file was damaged. Sou restored the backup of \(b.deletingPathExtension().lastPathComponent).", false)
            }
        }
        return (SouData(), "Your data file was damaged and no backup was found. Sou kept a copy of it in the Files app.", false)
    }

    static func backups(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func save() {
        guard !readOnly else { return }
        let snapshot = data, folder = folder, today = Ledger.dayName(Date())
        queue.async {
            guard let p = Ledger.encodeOffMain(snapshot) else { return }
            try? p.write(to: folder.appendingPathComponent("sou-data.json"), options: .atomic)
            // One backup per day, made before the day's second change, kept for 30 days.
            let b = folder.appendingPathComponent("Backups/\(today).json")
            if !snapshot.txns.isEmpty, !FileManager.default.fileExists(atPath: b.path) {
                try? p.write(to: b, options: .atomic)
                for old in Ledger.backupsOffMain(folder).filter({ $0.lastPathComponent.count == 15 }).dropFirst(30) { try? FileManager.default.removeItem(at: old) }
            }
        }
    }
    nonisolated private static func encodeOffMain(_ d: SouData) -> Data? {
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        return try? e.encode(d)
    }
    nonisolated private static func backupsOffMain(_ folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    func waitForSaves() { queue.sync {} }

    /// A named copy, made before anything big (imports, restores, erasing).
    func safetyCopy(_ why: String) {
        guard !data.txns.isEmpty, let p = Ledger.encode(data) else { return }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm"; f.locale = Locale(identifier: "en_US_POSIX")
        try? p.write(to: folder.appendingPathComponent("Backups/\(f.string(from: Date())) \(why).json"), options: .atomic)
    }

    func restore(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let raw = try? Data(contentsOf: url), let d = Ledger.decode(raw) else {
            notice = "That file isn't a Sou backup. Nothing was changed."
            return
        }
        safetyCopy("before restore")
        readOnly = false
        change("Restored \(d.txns.count) entries") { $0 = d }
    }

    // MARK: Changing things (every change can be undone)

    /// `toast` nil = silent.
    func change(_ toast: String? = nil, _ body: (inout SouData) -> Void) {
        undoStack.append(data)
        if undoStack.count > 12 { undoStack.removeFirst() }
        var d = data
        body(&d)
        data = d
        save()
        if let toast { withAnimation(.spring(response: 0.35)) { self.toast = Toast(text: toast, canUndo: true) } }
    }

    var canUndo: Bool { !undoStack.isEmpty }
    func undo() {
        guard let d = undoStack.popLast() else { return }
        data = d
        save()
        haptic()
        withAnimation { toast = Toast(text: "Undone", canUndo: false) }
    }

    // MARK: Fast lookups, rebuilt only when something changed

    private struct Cache {
        var sorted: [Txn]
        var months: [Int: [Txn]]
        var cats: [String: Category]
        /// Latest entry for each name.
        var names: [String: Txn]
        var usage: [String: Int]
    }

    private var look: Cache {
        if let c = cache { return c }
        let cal = Calendar.current
        var c = Cache(sorted: data.txns.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }, months: [:],
                      cats: Dictionary(data.categories.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), names: [:], usage: [:])
        let recent = Date().addingTimeInterval(-120 * 86_400)
        for t in c.sorted {
            c.months[Ledger.monthKey(t.date, cal), default: []].append(t)
            let n = t.name.lowercased()
            if !n.isEmpty, c.names[n] == nil { c.names[n] = t }
            if t.date > recent { c.usage[t.categoryID, default: 0] += 1 }
        }
        cache = c
        return c
    }

    nonisolated static func monthKey(_ d: Date, _ cal: Calendar = .current) -> Int {
        let c = cal.dateComponents([.year, .month], from: d)
        return (c.year ?? 0) * 12 + (c.month ?? 1) - 1
    }
    nonisolated static func dayName(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    nonisolated static func monthStart(_ d: Date) -> Date {
        Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: d)) ?? d
    }

    /// Newest first.
    var all: [Txn] { look.sorted }
    func category(_ id: String) -> Category? { look.cats[id] }
    /// The ones you use most come first.
    func categories(income: Bool) -> [Category] {
        let u = look.usage
        return data.categories.enumerated().filter { $0.element.isIncome == income }
            .sorted { (u[$0.element.id] ?? 0, -$0.offset) > (u[$1.element.id] ?? 0, -$1.offset) }.map(\.element)
    }
    func color(_ c: Category?) -> Color {
        guard let c else { return .gray }
        if let i = c.color, Palette.colors.indices.contains(i) { return Palette.colors[i] }
        let i = data.categories.firstIndex { $0.id == c.id } ?? 0
        return Palette.colors[i % Palette.colors.count]
    }
    func txns(inMonth m: Date) -> [Txn] { look.months[Ledger.monthKey(m)] ?? [] }
    func txns(from start: Date, to end: Date) -> [Txn] {
        // Sorted newest first: skip to the range instead of filtering everything.
        let s = look.sorted
        var lo = 0, hi = s.count
        while lo < hi { let m = (lo + hi) / 2; if s[m].date >= end { lo = m + 1 } else { hi = m } }
        var out: [Txn] = []
        while lo < s.count, s[lo].date >= start { out.append(s[lo]); lo += 1 }
        return out
    }

    // MARK: Money

    private static var formatters: [String: NumberFormatter] = [:]
    private static let shortSymbols = ["CAD": "$", "USD": "$", "AUD": "$", "NZD": "$", "SGD": "$", "HKD": "$", "MXN": "$", "EUR": "€", "GBP": "£", "INR": "₹",
                                       "JPY": "¥", "CNY": "¥", "KRW": "₩", "PHP": "₱", "NGN": "₦", "TRY": "₺", "BRL": "R$"]

    func money(_ cents: Int, sign: Bool = false) -> String {
        let code = data.settings.currency
        let f: NumberFormatter
        if let c = Ledger.formatters[code] { f = c } else {
            f = NumberFormatter()
            f.numberStyle = .currency
            f.currencyCode = code
            if let s = Ledger.shortSymbols[code] { f.currencySymbol = s }
            f.minimumFractionDigits = 2
            f.maximumFractionDigits = 2
            Ledger.formatters[code] = f
        }
        let s = f.string(from: NSDecimalNumber(value: abs(cents)).dividing(by: 100)) ?? "\(Double(abs(cents)) / 100)"
        return cents < 0 ? "−" + s : (sign && cents > 0 ? "+" + s : s)
    }

    /// No cents: for big overviews.
    func round(_ cents: Int) -> String {
        let s = money(Int((Double(cents) / 100).rounded()) * 100)
        return s.replacingOccurrences(of: "[.,]00(?=\\D*$)", with: "", options: .regularExpression)
    }

    struct Totals: Equatable { var income = 0; var expense = 0 }
    struct CatSum: Identifiable { let cat: Category; let cents: Int; let count: Int; var id: String { cat.id } }

    nonisolated static func totals(_ list: [Txn]) -> Totals {
        var inc = 0, exp = 0
        for t in list where !t.isExcluded {
            if !t.isIncome { exp += t.net } else if t.isRefund { exp -= t.net } else { inc += t.net }
        }
        return Totals(income: inc, expense: exp)
    }

    /// Spending (or income) per category, biggest first.
    func byCategory(_ list: [Txn], income: Bool = false) -> [CatSum] {
        var sums: [String: (Int, Int)] = [:]
        for t in list where !t.isExcluded {
            if income {
                guard t.isIncome, !t.isRefund else { continue }
                sums[t.categoryID, default: (0, 0)].0 += t.net
            } else {
                guard !t.isIncome || t.isRefund else { continue }
                sums[t.categoryID, default: (0, 0)].0 += t.isIncome ? -t.net : t.net
            }
            sums[t.categoryID]!.1 += 1
        }
        return sums.compactMap { k, v in category(k).map { CatSum(cat: $0, cents: v.0, count: v.1) } }
            .filter { $0.cents != 0 }.sorted { $0.cents != $1.cents ? $0.cents > $1.cents : $0.cat.name < $1.cat.name }
    }
    func spent(_ cat: String, inMonth m: Date) -> Int { byCategory(txns(inMonth: m).filter { $0.categoryID == cat }).first?.cents ?? 0 }

    // MARK: Entries

    func save(_ t: Txn) {
        let isNew = !data.txns.contains { $0.id == t.id }
        change(isNew ? "Added \(money(t.signedNet, sign: true))" : "Saved") { d in
            if let i = d.txns.firstIndex(where: { $0.id == t.id }) { d.txns[i] = t } else { d.txns.append(t) }
        }
    }
    func delete(_ ids: Set<String>) {
        let n = ids.count, one = data.txns.first { ids.contains($0.id) }
        change(n == 1 ? "Deleted \(one.map { $0.name.isEmpty ? money($0.cents) : $0.name } ?? "")" : "Deleted \(n) entries") { $0.remove(ids) }
    }

    /// Entries that are the same down to the minute. Two people tapping a bus card in the same minute are left alone.
    var copies: [CopyGroup] {
        if let c = copyCache { return c }
        var g: [String: [Txn]] = [:]
        for t in data.txns {
            let p = t.importKey.map(Importer.rowPrint) ?? Importer.print(t.date, t.isIncome ? t.cents : -t.cents, t.note, category(t.categoryID)?.name ?? "")
            g[p, default: []].append(t)
        }
        let out = g.filter { p, l in l.count > max(1, data.kept[p] ?? 0) && !Importer.mayRepeat(l[0].note, l[0].cents) }
            .map { CopyGroup(id: $0.key, txns: $0.value) }.sorted { $0.txns[0].date > $1.txns[0].date }
        copyCache = out
        return out
    }

    /// Same minute, amount and name, but in different categories: often one bill that was moved to another category in Fin.
    /// Only a question, because it can be right. The category of the newest payment with that name is the one to keep.
    var maybeCopies: [CopyGroup] {
        if let c = maybeCache { return c }
        var g: [String: [Txn]] = [:], newest: [String: Txn] = [:]
        for t in data.txns where !t.note.trimmingCharacters(in: .whitespaces).isEmpty {
            let p = "any|" + Importer.print(t.date, t.isIncome ? t.cents : -t.cents, t.note, "")
            g[p, default: []].append(t)
            let n = t.note.lowercased()
            if t.date > newest[n]?.date ?? .distantPast { newest[n] = t }
        }
        let out = g.filter { p, l in l.count > max(1, data.kept[p] ?? 0) && Set(l.map(\.categoryID)).count == l.count }
            .map { CopyGroup(id: $0.key, txns: $0.value, category: newest[$0.value[0].note.lowercased()]?.categoryID) }.sorted { $0.txns[0].date > $1.txns[0].date }
        maybeCache = out
        return out
    }

    /// Keeps one entry of each group; the groups in `keep` stay as they are and aren't asked about again.
    func removeCopies(_ groups: [CopyGroup], keep: Set<String>) {
        let ids = Set(groups.filter { !keep.contains($0.id) }.flatMap(\.extra))
        change(ids.isEmpty ? "Kept them all" : "Removed \(ids.count) cop\(ids.count == 1 ? "y" : "ies")") { d in
            for g in groups where keep.contains(g.id) { d.kept[g.id] = g.txns.count }
            d.remove(ids)
        }
    }
    func edit(_ ids: Set<String>, _ toast: String, _ body: (inout Txn) -> Void) {
        change(toast) { d in for i in d.txns.indices where ids.contains(d.txns[i].id) { body(&d.txns[i]) } }
    }

    /// Past names that match what you're typing: starts-with first, then contains; newest first.
    func suggestions(_ q: String, limit: Int = 5) -> [Txn] {
        let q = q.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let hits = look.names.filter { $0.key != q && $0.key.contains(q) }
        return hits.sorted {
            let a = $0.key.hasPrefix(q), b = $1.key.hasPrefix(q)
            return a != b ? a : $0.value.date > $1.value.date
        }.prefix(limit).map(\.value)
    }

    /// One-tap repeats: the same name and amount at least 3 times in the last 4 months.
    func favourites(limit: Int = 6) -> [Txn] {
        var n: [String: (Int, Txn)] = [:]
        let since = Date().addingTimeInterval(-120 * 86_400)
        for t in look.sorted {
            if t.date < since { break }
            guard !t.isIncome, t.returned == nil else { continue }
            let k = "\(t.categoryID)|\(t.cents)|\(t.name.lowercased())"
            n[k] = ((n[k]?.0 ?? 0) + 1, n[k]?.1 ?? t)
        }
        return n.values.filter { $0.0 >= 3 }.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.id < $1.1.id }.prefix(limit).map { $0.1 }
    }

    /// Category for a name you've used before, or for one that looks like it ("TIM HORTONS #1234" → Tim Hortons).
    func guess(_ name: String) -> Txn? {
        let n = Ledger.plainName(name)
        guard !n.isEmpty else { return nil }
        if let t = look.names[name.trimmingCharacters(in: .whitespaces).lowercased()] { return t }
        var best: (score: Int, t: Txn)?
        for (k, t) in look.names {
            let p = Ledger.plainName(k)
            guard p.count >= 3 else { continue }
            let score = p == n ? 1000 : (n.hasPrefix(p + " ") || p.hasPrefix(n + " ")) ? min(p.count, n.count) : 0
            if score > 0, score > (best?.score ?? 0) || (score == best?.score && t.date > best!.t.date) { best = (score, t) }
        }
        return best?.t
    }

    /// Lowercase, no accents, no store numbers or punctuation, and nothing after " - ".
    nonisolated static func plainName(_ s: String) -> String {
        let head = s.components(separatedBy: " - ").first ?? s
        return head.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
            .replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[^a-z ]", with: " ", options: .regularExpression)
            .split(separator: " ").joined(separator: " ")
    }

    /// Used by Shortcuts, Siri and Apple Pay automations.
    @discardableResult
    func log(amount: Int, name: String, income: Bool = false, category: String? = nil, date: Date = Date()) -> Txn {
        let named = category.flatMap { c in data.categories.first { $0.name.compare(c, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame } }
        let past = guess(name).flatMap { $0.isIncome == income ? $0 : nil }
        let other = data.categories.first { $0.isIncome == income && $0.name.lowercased().hasPrefix("other") } ?? data.categories.first { $0.isIncome == income }
        var t = Txn(cents: amount, isIncome: income, categoryID: named?.id ?? past?.categoryID ?? other?.id ?? "",
                    note: past.map { Ledger.plainName($0.name) == Ledger.plainName(name) && !$0.name.contains(" - ") ? $0.name : name } ?? name, date: date)
        // No idea where it belongs? Ask later instead of interrupting you now.
        if named == nil && past == nil { t.review = true }
        change { $0.txns.append(t) }
        waitForSaves()
        return t
    }
    var toReview: [Txn] { look.sorted.filter { $0.review == true } }

    // MARK: Categories

    func save(_ c: Category) {
        change { d in if let i = d.categories.firstIndex(where: { $0.id == c.id }) { d.categories[i] = c } else { d.categories.append(c) } }
    }

    /// Moves every entry of `from` into `into`, then removes `from`.
    func merge(_ from: Category, into: Category) {
        change("Moved \(from.name) into \(into.name)") { d in
            for i in d.txns.indices where d.txns[i].categoryID == from.id { d.txns[i].categoryID = into.id }
            for i in d.recurring.indices where d.recurring[i].categoryID == from.id { d.recurring[i].categoryID = into.id }
            if let i = d.categories.firstIndex(where: { $0.id == into.id }), into.budget == 0 { d.categories[i].budget = from.budget }
            d.categories.removeAll { $0.id == from.id }
        }
    }
    func count(_ c: Category) -> Int { data.txns.filter { $0.categoryID == c.id }.count + data.recurring.filter { $0.categoryID == c.id }.count }

    // MARK: Repeating entries

    /// The entry that already stands for this payment: same rule, or same name within a few days (typed by hand or imported from Fin).
    nonisolated static func twin(of r: Recurring, on date: Date, in txns: [Txn], skipping used: Set<String> = []) -> Int? {
        let cal = Calendar.current, day = cal.startOfDay(for: date), name = plainName(r.note), raw = r.note.trimmingCharacters(in: .whitespaces).lowercased()
        var best: (Int, Int)?
        for (i, t) in txns.enumerated() where t.isIncome == r.isIncome && !used.contains(t.id) && (t.recurringID == nil || t.recurringID == r.id) {
            let gap = abs(cal.dateComponents([.day], from: day, to: cal.startOfDay(for: t.date)).day ?? 99)
            let window = t.recurringID == r.id ? min(1, r.frequency.tolerance) : r.frequency.tolerance
            guard gap <= window else { continue }
            let sameName = raw.isEmpty ? (t.name.isEmpty && t.categoryID == r.categoryID && t.cents == r.cents)
                : (t.name.lowercased() == raw || (!name.isEmpty && plainName(t.note) == name && t.cents == r.cents))
            guard t.recurringID == r.id || sameName else { continue }
            if best == nil || gap < best!.1 { best = (i, gap) }
        }
        return best?.0
    }

    /// Adds every due payment once. If it's already in your history, it's linked instead of added again.
    func applyRecurring(now: Date = Date()) {
        var d = data, changed = false
        for i in d.recurring.indices {
            var r = d.recurring[i], guardCount = 0
            while r.nextDate <= now, r.frequency != .none, guardCount < 800 {
                if let end = r.endDate, Calendar.current.startOfDay(for: r.nextDate) > Calendar.current.startOfDay(for: end) { break }
                if let j = Ledger.twin(of: r, on: r.nextDate, in: d.txns) {
                    if d.txns[j].recurringID == nil { d.txns[j].recurringID = r.id }
                } else {
                    d.txns.append(Txn(cents: r.cents, isIncome: r.isIncome, categoryID: r.categoryID, note: r.note, date: r.nextDate, recurringID: r.id))
                }
                r.nextDate = r.frequency.next(after: r.nextDate, anchor: r.anchorDay)
                guardCount += 1
                changed = true
            }
            d.recurring[i] = r
        }
        if changed { data = d; save() }
    }

    /// Saves a repeating entry. Past dates are never filled in unless you ask.
    func save(_ rule: Recurring, addPast: Bool = false) {
        var r = rule
        r.anchorDay = Calendar.current.component(.day, from: r.nextDate)
        let today = Calendar.current.startOfDay(for: Date())
        var guardCount = 0
        while !addPast, r.nextDate < today, r.frequency != .none, guardCount < 5000 { r.nextDate = r.frequency.next(after: r.nextDate, anchor: r.anchorDay); guardCount += 1 }
        change("Repeats \(r.frequency.rawValue.lowercased())") { d in
            if let i = d.recurring.firstIndex(where: { $0.id == r.id }) { d.recurring[i] = r } else { d.recurring.append(r) }
        }
        applyRecurring()
    }

    /// A new entry that repeats: this one now, then the next dates.
    func save(_ t: Txn, repeating f: Frequency, until: Date?) {
        let r0 = Recurring(cents: t.cents, isIncome: t.isIncome, categoryID: t.categoryID, note: t.note, frequency: f, nextDate: t.date, endDate: until,
                           anchorDay: Calendar.current.component(.day, from: t.date))
        var r = r0, first = t
        first.recurringID = r.id
        let today = Calendar.current.startOfDay(for: Date())
        repeat { r.nextDate = f.next(after: r.nextDate, anchor: r.anchorDay) } while r.nextDate < today
        change("Added, and repeats \(f.rawValue.lowercased())") { d in
            if let i = d.txns.firstIndex(where: { $0.id == first.id }) { d.txns[i] = first } else { d.txns.append(first) }
            d.recurring.append(r)
        }
        applyRecurring()
    }

    func stop(_ r: Recurring, removeEntries: Bool = false) {
        change("Stopped \(r.note.isEmpty ? "repeating entry" : r.note)") { d in
            d.recurring.removeAll { $0.id == r.id }
            if removeEntries { d.txns.removeAll { $0.recurringID == r.id && $0.importKey == nil } }
        }
    }

    struct Upcoming: Identifiable { let id: String; let rule: Recurring; let date: Date }
    func upcoming(days: Int) -> [Upcoming] {
        let limit = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        var out: [Upcoming] = []
        for r in data.recurring where r.frequency != .none {
            var d = r.nextDate, n = 0
            while d <= limit, n < 60 {
                if let e = r.endDate, d > e.addingTimeInterval(86_400) { break }
                // Fin files can hold future payments already: don't announce those twice.
                if d > Date(), Ledger.twin(of: r, on: d, in: data.txns) == nil { out.append(Upcoming(id: "\(r.id)\(n)", rule: r, date: d)) }
                d = r.frequency.next(after: d, anchor: r.anchorDay); n += 1
            }
        }
        return out.sorted { $0.date < $1.date }
    }

    struct Detected: Identifiable {
        var id: String { name.lowercased() + (isIncome ? "+" : "-") }
        let name: String, categoryID: String, isIncome: Bool, cents: Int, frequency: Frequency, last: Date, count: Int
    }

    /// Bills and salaries found in your history: same name, regular gaps, steady amounts, still going.
    func detected() -> [Detected] {
        let cal = Calendar.current, now = Date()
        let tracked = Set(data.recurring.map { $0.note.trimmingCharacters(in: .whitespaces).lowercased() })
        let groups = Dictionary(grouping: look.sorted.filter { !$0.isExcluded && !$0.name.isEmpty && $0.date <= now }) { "\($0.name.lowercased())|\($0.isIncome)" }
        var out: [Detected] = []
        for list in groups.values where list.count >= 3 {
            let s = Array(list.reversed()), name = s.last!.name
            if tracked.contains(name.lowercased()) { continue }
            var days: [Date] = []
            for t in s { let d = cal.startOfDay(for: t.date); if days.last != d { days.append(d) } }
            guard days.count >= 3 else { continue }
            let gaps = Array(zip(days.dropFirst(), days).map { Double(cal.dateComponents([.day], from: $1, to: $0).day ?? 0) }.suffix(6))
            let m = gaps.sorted()[gaps.count / 2]
            guard Double(gaps.filter { abs($0 - m) <= max(3, m * 0.3) }.count) >= Double(gaps.count) * 0.6 else { continue }
            let f: Frequency
            switch m {
            case 6...8: f = .weekly
            case 12...16: f = .biweekly
            case 26...35: f = .monthly
            case 84...98: f = .quarterly
            case 350...380: f = .yearly
            default: continue
            }
            if f == .quarterly && s.count < 4 { continue }
            let since = Double(cal.dateComponents([.day], from: cal.startOfDay(for: s.last!.date), to: cal.startOfDay(for: now)).day ?? 0)
            guard since <= m * 1.6 + 3 else { continue }
            let recent = s.suffix(3).map(\.cents).sorted()
            guard let lo = recent.first, let hi = recent.last, lo > 0, Double(hi) / Double(lo) <= 1.6 else { continue }
            out.append(Detected(name: name, categoryID: s.last!.categoryID, isIncome: s.last!.isIncome, cents: recent[recent.count / 2], frequency: f, last: s.last!.date, count: s.count))
        }
        return out.sorted { $0.cents != $1.cents ? $0.cents > $1.cents : $0.name < $1.name }
    }

    func track(_ d: Detected) {
        let anchor = Calendar.current.component(.day, from: d.last)
        save(Recurring(cents: d.cents, isIncome: d.isIncome, categoryID: d.categoryID, note: d.name, frequency: d.frequency, nextDate: d.frequency.next(after: d.last, anchor: anchor)))
    }

    // MARK: Budgets

    /// Your overall limit, or the sum of the category budgets.
    var budget: Int { (data.settings.budget ?? 0) > 0 ? data.settings.budget! : data.categories.filter { !$0.isIncome }.reduce(0) { $0 + $1.budget } }

    /// Average of the last 3 full months.
    func usual(_ cat: String?, before m: Date = Date()) -> Int {
        let v = (1...3).map { i -> Int in
            let month = addMonths(m, -i)
            return cat.map { spent($0, inMonth: month) } ?? Ledger.totals(txns(inMonth: month)).expense
        }
        return max(0, v.reduce(0, +) / 3)
    }

    func set(_ body: (inout SouSettings) -> Void) { change { body(&$0.settings) } }

    func eraseAll() {
        safetyCopy("before erase")
        change("Everything erased") { d in let s = d.settings; d = SouData(); d.settings = s }
    }

    // MARK: Notifications

    func scheduleNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["sou-daily", "sou-weekly"])
        let s = data.settings
        guard s.reminderHour != nil || s.weekly == true else { return }
        let week = Calendar.current.dateInterval(of: .weekOfYear, for: Date())
        let spent = week.map { Ledger.totals(txns(from: $0.start, to: $0.end)).expense } ?? 0
        let text = "You've spent \(money(spent)) this week so far. Tap to see where it went."
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            func add(_ id: String, _ title: String, _ body: String, _ c: DateComponents) {
                let n = UNMutableNotificationContent()
                n.title = title; n.body = body; n.sound = .default
                center.add(UNNotificationRequest(identifier: id, content: n, trigger: UNCalendarNotificationTrigger(dateMatching: c, repeats: true)))
            }
            if let h = s.reminderHour {
                var c = DateComponents(); c.hour = h; c.minute = s.reminderMinute ?? 0
                add("sou-daily", "Anything to add today?", "Ten seconds now saves a messy month later.", c)
            }
            if s.weekly == true {
                var c = DateComponents(); c.weekday = 1; c.hour = 18
                add("sou-weekly", "Your week in Sou", text, c)
            }
        }
    }

    // MARK: CSV out (Fin's columns)

    nonisolated static func csv(_ d: SouData) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let cats = Dictionary(d.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var lines = ["Date,Name,Category,Amount,Source Currency,Target Currency,Conversion Rate,Latitude,Longitude"]
        for t in d.txns.sorted(by: { $0.date > $1.date }) {
            let amount = String(format: "%@%d.%02d", t.isIncome ? "" : "-", t.net / 100, t.net % 100)
            lines.append([iso.string(from: t.date), t.note, cats[t.categoryID] ?? "", amount, d.settings.currency, d.settings.currency, "1.00", "-", "-"].map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }
    nonisolated private static func field(_ s: String) -> String {
        s.contains(",") || s.contains("\"") || s.contains("\n") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }
    func exportFile(json: Bool) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Sou \(json ? "backup" : "export") \(Ledger.dayName(Date())).\(json ? "json" : "csv")")
        do {
            if json { guard let p = Ledger.encode(data) else { return nil }; try p.write(to: u, options: .atomic) }
            else { try Ledger.csv(data).write(to: u, atomically: true, encoding: .utf8) }
            return u
        } catch { return nil }
    }

    nonisolated static func emoji(for name: String, income: Bool) -> String {
        let n = name.lowercased()
        let map: [(String, String)] = [
            ("food", "🍔"), ("drink", "🥤"), ("restaurant", "🍽️"), ("dining", "🍽️"), ("coffee", "☕"), ("grocer", "🛒"), ("travel", "🚌"), ("transport", "🚕"),
            ("transit", "🚇"), ("car", "🚗"), ("gas", "⛽"), ("fuel", "⛽"), ("rent", "🏠"), ("home", "🏠"), ("utilit", "💡"), ("phone", "📱"), ("internet", "🌐"),
            ("shop", "🛍️"), ("cloth", "👕"), ("book", "📚"), ("educ", "🎓"), ("school", "🎓"), ("health", "💊"), ("medic", "💊"), ("gift", "🎁"), ("sent", "💸"),
            ("transfer", "💸"), ("tax", "🧾"), ("refund", "🧾"), ("salary", "💼"), ("wage", "💼"), ("pay", "💼"), ("invest", "📈"), ("bonus", "🎉"), ("entertain", "🎬"),
            ("movie", "🎬"), ("subscri", "🔁"), ("insur", "🛡️"), ("pet", "🐾"), ("sport", "🏋️"), ("fitness", "🏋️"),
        ]
        return map.first { n.contains($0.0) }?.1 ?? (income ? "💰" : "🏷️")
    }
}

func addMonths(_ d: Date, _ n: Int) -> Date { Calendar.current.date(byAdding: .month, value: n, to: Ledger.monthStart(d)) ?? d }

func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) { UIImpactFeedbackGenerator(style: style).impactOccurred() }
