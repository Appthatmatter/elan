import Foundation
import SwiftUI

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
}

enum Frequency: String, Codable, CaseIterable, Identifiable {
    case none = "Never", weekly = "Every week", biweekly = "Every 2 weeks", monthly = "Every month", yearly = "Every year"
    var id: String { rawValue }

    func next(after d: Date) -> Date {
        let cal = Calendar.current
        switch self {
        case .none: return d
        case .weekly: return cal.date(byAdding: .day, value: 7, to: d) ?? d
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
}

struct SouSettings: Codable, Equatable {
    var currency: String = "CAD"
    var lock: Bool = false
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

    func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let raw = try? Data(contentsOf: url) else { notice = "Couldn't read “\(url.lastPathComponent)”."; return }
        let text = (String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1) ?? "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        let (added, skipped) = importCSV(text)
        notice = added == 0 && skipped == 0
            ? "No rows found. The file needs a header row with at least Date and Amount columns."
            : "Imported \(added) entries" + (skipped > 0 ? ", skipped \(skipped) (duplicates or unreadable rows)." : ".")
    }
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

    func money(_ cents: Int, signed: Bool = false, isIncome: Bool = false) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = data.settings.currency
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

    func addRecurring(_ r: Recurring) {
        data.recurring.append(r)
        applyRecurring()
        save()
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
                data.txns.append(Txn(cents: r.cents, isIncome: r.isIncome, categoryID: r.categoryID, note: r.note,
                                     date: r.nextDate, recurringID: r.id))
                data.recurring[i].nextDate = r.frequency.next(after: r.nextDate)
                guardCount += 1
                changed = true
            }
        }
        if changed { save() }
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

    func totals(_ list: [Txn]) -> (income: Int, expense: Int) {
        var inc = 0, exp = 0
        for t in list { if t.isIncome { inc += t.cents } else { exp += t.cents } }
        return (inc, exp)
    }

    func spentByCategory(_ list: [Txn]) -> [(Category, Int)] {
        var sums: [String: Int] = [:]
        for t in list where !t.isIncome { sums[t.categoryID, default: 0] += t.cents }
        return sums.compactMap { k, v in category(k).map { ($0, v) } }.sorted { $0.1 > $1.1 }
    }

    var totalBudget: Int { data.categories.filter { !$0.isIncome }.reduce(0) { $0 + $1.budget } }

    // MARK: CSV

    static let csvHeader = "Date,Type,Category,Amount,Note"

    func exportCSV() -> URL? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        var lines = [Ledger.csvHeader]
        for t in data.txns.sorted(by: { $0.date < $1.date }) {
            let cat = category(t.categoryID)?.name ?? ""
            let amount = String(format: "%.2f", Double(t.cents) / 100)
            lines.append([f.string(from: t.date), t.isIncome ? "Income" : "Expense", cat, amount, t.note].map(Ledger.csvField).joined(separator: ","))
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("Sou-export-\(f.string(from: Date())).csv")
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

    nonisolated static func splitCSV(_ line: String, sep: Character) -> [String] {
        var out: [String] = [], cur = "", quoted = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                if quoted && i + 1 < chars.count && chars[i + 1] == "\"" { cur.append("\""); i += 1 } else { quoted.toggle() }
            } else if ch == sep && !quoted {
                out.append(cur); cur = ""
            } else {
                cur.append(ch)
            }
            i += 1
        }
        out.append(cur)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Imports a CSV (this app's format, or most bank / Fin-style exports with Date + Amount columns).
    /// Returns (imported, skipped duplicates or unreadable rows).
    func importCSV(_ text: String) -> (Int, Int) {
        let rows = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let headerLine = rows.first else { return (0, 0) }
        let sep: Character = headerLine.contains(";") && !headerLine.contains(",") ? ";" : (headerLine.contains("\t") ? "\t" : ",")
        let header = Ledger.splitCSV(headerLine, sep: sep).map { $0.lowercased() }
        func col(_ names: [String]) -> Int? { header.firstIndex { h in names.contains { h.contains($0) } } }
        let hasHeader = col(["date"]) != nil
        let dIdx = col(["date"]) ?? 0
        let aIdx = col(["amount", "montant", "value", "sum"]) ?? 3
        let tIdx = col(["type"])
        let cIdx = col(["category", "catégorie", "categorie"])
        let nIdx = col(["note", "description", "memo", "payee", "name"])
        let body = hasHeader ? Array(rows.dropFirst()) : rows

        // Files with no Type column: if no amount is negative, every row is an expense; otherwise the sign decides.
        let anyNegative = body.contains { line in
            let f = Ledger.splitCSV(line, sep: sep)
            return aIdx < f.count && (Ledger.parseAmount(f[aIdx]) ?? 0) < 0
        }
        var existing = Set(data.txns.map { "\(Int($0.date.timeIntervalSince1970 / 86_400))|\($0.cents)|\($0.isIncome)|\($0.note)" })
        var added = 0, skipped = 0
        for line in body {
            let f = Ledger.splitCSV(line, sep: sep)
            guard dIdx < f.count, aIdx < f.count, let date = Ledger.parseDate(f[dIdx]),
                  let value = Ledger.parseAmount(f[aIdx]) else { skipped += 1; continue }
            var isIncome = anyNegative ? value > 0 : false
            if let ti = tIdx, ti < f.count {
                let t = f[ti].lowercased()
                isIncome = t.hasPrefix("inc") || t.hasPrefix("rev") || t.contains("credit") || t.contains("deposit")
            }
            let cents = Int((abs(value) * 100).rounded())
            let catName = (cIdx.flatMap { $0 < f.count ? f[$0] : nil } ?? "").trimmingCharacters(in: .whitespaces)
            let note = nIdx.flatMap { $0 < f.count ? f[$0] : nil } ?? ""
            let catID = findOrCreateCategory(catName.isEmpty ? (isIncome ? "Other income" : "Other") : catName, income: isIncome)
            let key = "\(Int(date.timeIntervalSince1970 / 86_400))|\(cents)|\(isIncome)|\(note)"
            if existing.contains(key) { skipped += 1; continue }
            existing.insert(key)
            data.txns.append(Txn(cents: cents, isIncome: isIncome, categoryID: catID, note: note, date: date))
            added += 1
        }
        save()
        return (added, skipped)
    }

    private func findOrCreateCategory(_ name: String, income: Bool) -> String {
        if let c = data.categories.first(where: { $0.isIncome == income && $0.name.lowercased() == name.lowercased() }) { return c.id }
        let c = Category(name: name, emoji: income ? "💰" : "🏷️", isIncome: income)
        data.categories.append(c)
        return c.id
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
            t = t.replacingOccurrences(of: ",", with: ".")
        }
        guard let v = Double(t) else { return nil }
        if v == 0 { negative = false }
        return negative ? -v : v
    }

    nonisolated static func parseDate(_ s: String) -> Date? {
        let formats = ["yyyy-MM-dd", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy/MM/dd", "MM/dd/yyyy", "dd/MM/yyyy",
                       "M/d/yyyy", "d/M/yyyy", "dd.MM.yyyy", "MMM d, yyyy", "d MMM yyyy"]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            f.dateFormat = fmt
            if let d = f.date(from: s.trimmingCharacters(in: .whitespaces)) { return d }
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
