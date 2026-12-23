import Foundation

// MARK: - Reading a file and working out what changed
//
// Rule 1: every row of the file is one entry. Rows that are identical down to the minute are shown before importing: Fin's
//         export contains repeating bills twice, so one of each is kept unless you say otherwise. Nothing is left out silently.
// Rule 2: importing again never doubles anything. Each imported entry remembers its row: minute, amount, name, category
//         and "#n" for the n-th identical row.
// Rule 3: a row that is already in Sou in another form (typed by hand, or added by a repeating entry a few hours apart)
//         is joined to that entry instead of being added a second time.
// Rule 4: what you change or delete in Sou stays that way. What you change in Fin is updated.

struct ImportRow {
    let date: Date
    /// Negative = money out.
    let cents: Int
    let name: String
    let category: String
    let categoryIsIncome: Bool
    let key: String
}

struct ParsedFile {
    var rows: [ImportRow] = []
    var bad: [String] = []
    var badCount = 0
    var income: Int { rows.reduce(0) { $0 + max(0, $1.cents) } }
    var expense: Int { rows.reduce(0) { $0 - min(0, $1.cents) } }
    var problem: String?
}

struct ImportPlan {
    let fileName: String
    /// The rows that count: without copies and without rows you deleted in Sou.
    let file: ParsedFile
    /// Everything in the file.
    let source: ParsedFile
    /// Rows the file has more than once, down to the minute.
    var copies: [RepeatedRow] = []
    /// The ones to keep as often as the file has them.
    var keep = Set<String>()
    /// Copies that are in Sou already and go away.
    var copyIDs: [String] = []
    var copyCount: Int { copies.reduce(0) { $0 + (keep.contains($1.id) ? 0 : $1.count - 1) } }
    var leftOut: Int { source.rows.count - file.rows.count }
    /// (entry id, row index)
    var same: [(String, Int)] = []
    var joined: [(String, Int)] = []
    var changed: [(String, Int)] = []
    var new: [Int] = []
    /// Imported earlier, inside the file's dates, but no longer in the file: deleted in Fin.
    var gone: [String] = []
    /// Copies left by older versions of Sou.
    var extras: [String] = []
    /// Entries that only exist in Sou. Always kept.
    var ownCount = 0
    var removeGone = true
    var removeExtras = true

    var first: Date? { file.rows.map(\.date).min() }
    var last: Date? { file.rows.map(\.date).max() }
    var nothingToDo: Bool { new.isEmpty && changed.isEmpty && joined.isEmpty && gone.isEmpty && extras.isEmpty && copyIDs.isEmpty }
}

struct RepeatedRow: Identifiable {
    let id: String
    let row: ImportRow
    let count: Int
}

struct ImportResult {
    let fileName: String
    let rows: Int, added: Int, updated: Int, removed: Int, own: Int
    let income: Int, expense: Int
    /// Read back from what Sou really stored.
    let storedRows: Int, storedIncome: Int, storedExpense: Int
    /// Amounts you changed in Sou on purpose (a marked return, for example).
    let edited: Int
    /// Rows of the file that were left out: copies, and entries you deleted in Sou.
    let leftOut: Int
    var complete: Bool { rows == storedRows }
    var matches: Bool { complete && income == storedIncome && expense == storedExpense }
}

enum ImportStage: Identifiable {
    case reading(String), plan(ImportPlan), done(ImportResult), failed(String)
    var id: String { "import" }
}

enum Importer {
    // MARK: Text

    static func decode(_ raw: Data) -> String {
        let s: String
        if raw.starts(with: [0xFF, 0xFE]) || raw.starts(with: [0xFE, 0xFF]) { s = String(data: raw, encoding: .utf16) ?? "" }
        else { s = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .windowsCP1252) ?? "" }
        return s.replacingOccurrences(of: "\u{FEFF}", with: "")
    }

    /// Splits CSV text into rows, honouring quoted fields that contain separators or line breaks.
    static func records(_ text: String, sep: Character) -> [[String]] {
        let quote = UInt8(ascii: "\""), nl = UInt8(ascii: "\n"), cr = UInt8(ascii: "\r"), s = sep.asciiValue ?? 44
        var out: [[String]] = [], row: [String] = [], field: [UInt8] = [], quoted = false
        let b = Array(text.utf8) + [nl]
        func end() { row.append(String(decoding: field, as: UTF8.self).trimmingCharacters(in: .whitespaces)); field.removeAll(keepingCapacity: true) }
        var i = 0
        while i < b.count {
            let c = b[i]
            if quoted {
                if c == quote {
                    if i + 1 < b.count, b[i + 1] == quote { field.append(quote); i += 1 } else { quoted = false }
                } else if i == b.count - 1 { end(); out.append(row) } else { field.append(c) }
            } else if c == quote { quoted = true }
            else if c == s { end() }
            else if c == nl || c == cr {
                if c == cr, i + 1 < b.count, b[i + 1] == nl { i += 1 }
                end()
                if row.contains(where: { !$0.isEmpty }) { out.append(row) }
                row = []
            } else { field.append(c) }
            i += 1
        }
        return out
    }

    // MARK: Columns

    private static func column(_ header: [String], _ exact: [String], _ contains: [String] = [], not: Set<Int> = []) -> Int? {
        for e in exact { if let i = header.firstIndex(of: e), !not.contains(i) { return i } }
        for c in contains { if let i = header.indices.first(where: { header[$0].contains(c) && !not.contains($0) }) { return i } }
        return nil
    }

    static func parse(_ text: String) -> ParsedFile {
        var out = ParsedFile()
        // The separator is read from the line with the column names (bank files start with lines about the account).
        let lines = text.prefix(4000).split(whereSeparator: \.isNewline).prefix(15)
        let head = lines.first { l in l.lowercased().contains("date") && l.contains { ",;\t".contains($0) } } ?? lines.first ?? ""
        let counts: [(Character, Int)] = [",", ";", "\t"].map { c in (c, head.filter { $0 == c }.count) }
        let recs = records(text, sep: counts.max { $0.1 < $1.1 }?.0 ?? ",")
        guard let first = recs.first else { out.problem = "The file is empty."; return out }
        // Bank files often start with a few lines about the account: find the real header.
        let headerAt = recs.prefix(15).firstIndex { r in r.contains { $0.lowercased().contains("date") } && r.count >= 2 && r.allSatisfy { parseDate($0) == nil } }
        let header = (headerAt.map { recs[$0] } ?? first).map { $0.lowercased() }
        guard let at = headerAt, let di = column(header, ["date", "transaction date", "posted date", "datetime"], ["date"]) else {
            out.problem = "This file has no “Date” column, so Sou can't tell when things happened. In Fin, use Export › CSV."
            return out
        }
        let ai = column(header, ["amount", "amount (cad)", "montant", "value", "total"], ["amount", "montant"], not: [di])
        let debit = column(header, ["debit", "withdrawal", "withdrawals", "money out", "paid out"], ["debit", "withdraw"], not: [di])
        let credit = column(header, ["credit", "deposit", "deposits", "money in", "paid in"], ["deposit"], not: [di])
        guard ai != nil || (debit != nil || credit != nil) else {
            out.problem = "This file has no “Amount” column. In Fin, use Export › CSV."
            return out
        }
        let ti = column(header, ["type", "transaction type"], [], not: [di])
        let ci = column(header, ["category", "catégorie", "categorie"], ["categor", "catégor"], not: [di])
        let ni = column(header, ["name", "note", "description", "description 1", "merchant", "payee", "memo", "title"], ["descript", "merchant", "payee", "note", "memo"], not: [di, ci ?? -1])
        let body = Array(recs[(at + 1)...])
        func f(_ r: [String], _ i: Int?) -> String { i.flatMap { $0 < r.count ? r[$0] : nil } ?? "" }

        let readDate = dateReader(body.map { f($0, di) })
        let anyNegative = ai != nil && body.contains { (amount(f($0, ai)) ?? 0) < 0 }
        var parsed: [(Date, Int, String, String)] = []
        var votes: [String: Int] = [:]
        for r in body {
            var cents: Int?
            if let ai, let v = amount(f(r, ai)) {
                cents = anyNegative ? v : -v
                if ti != nil {
                    let t = f(r, ti).lowercased()
                    if ["inc", "rev", "cred", "dep"].contains(where: { t.hasPrefix($0) }) { cents = abs(v) } else if ["exp", "deb", "with"].contains(where: { t.hasPrefix($0) }) { cents = -abs(v) }
                }
            } else if let v = amount(f(r, debit)), v != 0 { cents = -abs(v) } else if let v = amount(f(r, credit)) { cents = abs(v) }
            guard let d = readDate(f(r, di)), let c = cents else {
                out.badCount += 1
                if out.bad.count < 5 { out.bad.append(String(r.joined(separator: ", ").prefix(90))) }
                continue
            }
            let cat = f(r, ci)
            votes[cat.lowercased(), default: 0] += c.signum()
            parsed.append((d, c, f(r, ni), cat))
        }
        var seen: [String: Int] = [:]
        out.rows = parsed.map { d, c, name, cat in
            let p = print(d, c, name, cat), n = seen[p, default: 0]
            seen[p] = n + 1
            return ImportRow(date: d, cents: c, name: name, category: cat, categoryIsIncome: cat.isEmpty ? c > 0 : (votes[cat.lowercased()] ?? 0) > 0, key: p + "#\(n)")
        }
        if out.rows.isEmpty { out.problem = "No entries could be read from this file." }
        return out
    }

    /// The key without "#n": the same for identical rows.
    static func rowPrint(_ key: String) -> String { key.lastIndex(of: "#").map { String(key[..<$0]) } ?? key }
    private static func rowNumber(_ key: String) -> Int { key.lastIndex(of: "#").flatMap { Int(key[key.index(after: $0)...]) } ?? 0 }
    /// Small amounts without a name (two bus taps in the same minute) can really happen twice.
    static func mayRepeat(_ name: String, _ cents: Int) -> Bool { name.trimmingCharacters(in: .whitespaces).isEmpty && abs(cents) < 2000 }

    static func print(_ d: Date, _ cents: Int, _ name: String, _ cat: String) -> String {
        "\(Int(d.timeIntervalSince1970 / 60))|\(cents)|\(name.trimmingCharacters(in: .whitespaces).lowercased())|\(cat.trimmingCharacters(in: .whitespaces).lowercased())"
    }

    // MARK: Amounts and dates

    /// Exact cents: "1,369.03", "-3.3", "(45.10)", "1.234,56", "$12". No rounding through decimals.
    static func amount(_ s: String) -> Int? {
        var neg = false, t = ""
        for ch in s {
            switch ch {
            case "-", "−", "–", "(": if t.isEmpty { neg = true }
            case "0"..."9", ",", ".": t.append(ch)
            default: continue
            }
        }
        guard t.contains(where: \.isNumber) else { return nil }
        let seps = t.indices.filter { t[$0] == "," || t[$0] == "." }
        var whole = t, frac = ""
        if let l = seps.last {
            let after = t.distance(from: l, to: t.endIndex) - 1
            // "1,300" and "1.300.000" are thousands; "12,5", "12.50" and "1,234.567" have decimals.
            let thousands = after == 3 && seps.allSatisfy { t[$0] == t[l] } && (t[l] == "," || seps.count > 1)
            if !thousands { whole = String(t[..<l]); frac = String(t[t.index(after: l)...]) }
        }
        let w = Int(whole.filter(\.isNumber)) ?? 0
        let digits = Array(frac.filter(\.isNumber)) + ["0", "0", "0"]
        let c = w * 100 + (Int(String(digits[0...1])) ?? 0) + ((Int(String(digits[2])) ?? 0) >= 5 ? 1 : 0)
        return neg ? -c : c
    }

    /// "2026-03-10T18:18:00Z" without the slow formatter.
    static func isoDate(_ s: String) -> Date? {
        let b = Array(s.utf8)
        guard b.count >= 16, b[4] == 45, b[7] == 45, b[10] == 84 || b[10] == 32, b[13] == 58 else { return nil }
        func n(_ a: Int, _ c: Int) -> Int? {
            var v = 0
            for i in a..<(a + c) { guard b[i] >= 48, b[i] <= 57 else { return nil }; v = v * 10 + Int(b[i] - 48) }
            return v
        }
        guard let y = n(0, 4), let mo = n(5, 2), let d = n(8, 2), let h = n(11, 2), let mi = n(14, 2), (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60 else { return nil }
        var i = 16, sec = 0
        if b.count >= 19, b[16] == 58 { guard let s = n(17, 2) else { return nil }; sec = s; i = 19 }
        if i < b.count, b[i] == 46 { i += 1; while i < b.count, b[i] >= 48, b[i] <= 57 { i += 1 } }
        let zone = String(decoding: b[i...], as: UTF8.self).trimmingCharacters(in: .whitespaces)
        var c = DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: sec)
        if zone.isEmpty { return Calendar.current.date(from: c) }
        var off = 0
        if zone != "Z" && zone != "z" && zone.uppercased() != "UTC" {
            let z = zone.filter(\.isNumber)
            guard let sign = zone.first, sign == "+" || sign == "-", z.count == 4 || z.count == 2 else { return nil }
            off = (Int(z.prefix(2)) ?? 0) * 3600 + (Int(z.dropFirst(2)) ?? 0) * 60
            if sign == "-" { off = -off }
        }
        c.timeZone = TimeZone(secondsFromGMT: off)
        return utc.date(from: c)
    }
    private static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }()

    private static let formats = ["yyyy-MM-dd", "yyyy-MM-dd h:mm a", "yyyy/MM/dd HH:mm", "yyyy/MM/dd", "MM/dd/yyyy HH:mm:ss", "MM/dd/yyyy HH:mm", "MM/dd/yyyy h:mm a", "MM/dd/yyyy",
                                  "dd/MM/yyyy HH:mm:ss", "dd/MM/yyyy HH:mm", "dd/MM/yyyy", "MM/dd/yy", "dd/MM/yy", "MM-dd-yyyy", "dd-MM-yyyy", "dd.MM.yyyy HH:mm", "dd.MM.yyyy", "yyyyMMdd",
                                  "MMM d, yyyy h:mm a", "MMM d, yyyy", "MMMM d, yyyy", "d MMM yyyy HH:mm", "d MMM yyyy", "dd-MMM-yyyy"]
    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = f; d.isLenient = false
        return d
    }
    static func parseDate(_ s: String) -> Date? { isoDate(s) ?? (s.count < 6 || !s.contains(where: \.isNumber) ? nil : formats.lazy.compactMap { formatter($0).date(from: s) }.first) }

    /// One format for the whole column, the one that reads the most rows: 03/04 can't mean March in one row and April in the next.
    private static func dateReader(_ all: [String]) -> (String) -> Date? {
        if let a = all.first(where: { !$0.isEmpty }), isoDate(a) != nil { return { isoDate($0) ?? parseDate($0) } }
        let sample = all.filter { !$0.isEmpty }
        var best: (Int, DateFormatter)?
        for f in formats {
            let d = formatter(f), n = sample.reduce(0) { $0 + (d.date(from: $1) != nil ? 1 : 0) }
            if n > (best?.0 ?? 0) { best = (n, d) }
            if n == sample.count { break }
        }
        return { s in isoDate(s) ?? best?.1.date(from: s) }
    }

    // MARK: Comparing with what's in Sou (nothing is saved here)

    /// `keep` = identical rows to import as often as the file has them; nil = Sou's suggestion.
    static func plan(_ source: ParsedFile, name: String, into data: SouData, keep: Set<String>? = nil) -> ImportPlan {
        var file = source
        if !data.limits.isEmpty { file.rows.removeAll { r in data.limits[rowPrint(r.key)].map { rowNumber(r.key) >= $0 } ?? false } }
        var count: [String: Int] = [:]
        for r in file.rows where rowNumber(r.key) > 0 { let k = rowPrint(r.key); count[k] = max(count[k] ?? 0, rowNumber(r.key) + 1) }
        count = count.filter { $0.value > max(1, data.kept[$0.key] ?? 0) }
        let copies = file.rows.filter { rowNumber($0.key) == 0 && count[rowPrint($0.key)] != nil }
            .map { RepeatedRow(id: rowPrint($0.key), row: $0, count: count[rowPrint($0.key)]!) }.sorted { $0.row.date > $1.row.date }
        let keeping = keep ?? Set(copies.filter { mayRepeat($0.row.name, $0.row.cents) }.map(\.id))
        let single = Set(copies.map(\.id)).subtracting(keeping)
        if !single.isEmpty { file.rows.removeAll { rowNumber($0.key) > 0 && single.contains(rowPrint($0.key)) } }

        var p = ImportPlan(fileName: name, file: file, source: source, copies: copies, keep: keeping)
        let double = Set(data.txns.indices.filter { i in data.txns[i].importKey.map { rowNumber($0) > 0 && single.contains(rowPrint($0)) } ?? false })
        p.copyIDs = double.map { data.txns[$0].id }
        let cats = Dictionary(data.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let cal = Calendar.current
        func days(_ d: Date) -> Int { Int((d.timeIntervalSince1970 + Double(cal.timeZone.secondsFromGMT(for: d))) / 86_400) }
        func loose(_ day: Int, _ cents: Int, _ name: String) -> String { "\(day)|\(cents)|\(name.trimmingCharacters(in: .whitespaces).lowercased())" }

        var byKey: [String: Int] = [:]
        for (i, t) in data.txns.enumerated() { if let k = t.importKey { byKey[k] = i } }
        var open: [Int] = []
        // 1. The same row as last time.
        var matched = Set<Int>()
        for (r, row) in file.rows.enumerated() {
            if let i = byKey[row.key], matched.insert(i).inserted { p.same.append((data.txns[i].id, r)) } else { open.append(r) }
        }
        // 2. An entry without a row that is exactly this one.
        var exact: [String: [Int]] = [:], sameDay: [String: [Int]] = [:]
        for (i, t) in data.txns.enumerated() where t.importKey == nil {
            let signed = t.isIncome ? t.cents : -t.cents
            exact[print(t.date, signed, t.note, cats[t.categoryID] ?? ""), default: []].append(i)
            sameDay[loose(days(t.date), signed, t.note), default: []].append(i)
        }
        func take(_ dict: inout [String: [Int]], _ key: String, near d: Date) -> Int? {
            let c = (dict[key] ?? []).filter { !matched.contains($0) }
            guard let i = c.min(by: { abs(data.txns[$0].date.timeIntervalSince(d)) < abs(data.txns[$1].date.timeIntervalSince(d)) }) else { return nil }
            matched.insert(i)
            return i
        }
        open = open.filter { r in
            let row = file.rows[r]
            guard let i = take(&exact, String(row.key[..<row.key.lastIndex(of: "#")!]), near: row.date) else { return true }
            p.same.append((data.txns[i].id, r))
            return false
        }
        // 3. Same day, name and amount at another time (typed by hand, or an older import that lost the time or used the UTC day).
        open = open.filter { r in
            let row = file.rows[r], local = days(row.date), utcDay = Int(row.date.timeIntervalSince1970 / 86_400)
            for day in Set([local, utcDay]).sorted(by: { a, _ in a == local }) {
                if let i = take(&sameDay, loose(day, row.cents, row.name), near: row.date) { p.joined.append((data.txns[i].id, r)); return false }
            }
            return true
        }
        // 4. Added by one of Sou's repeating entries a few days earlier or later: it's the same payment, and the file has the real amount.
        let autos = data.txns.indices.filter { data.txns[$0].importKey == nil && data.txns[$0].recurringID != nil && !matched.contains($0) }
        if !autos.isEmpty {
            let tolerance = Dictionary(data.recurring.map { ($0.id, $0.frequency.tolerance) }, uniquingKeysWith: { a, _ in a })
            open = open.filter { r in
                let row = file.rows[r], n = row.name.lowercased()
                guard !n.isEmpty, let i = autos.filter({ i in
                    let t = data.txns[i]
                    return !matched.contains(i) && t.isIncome == (row.cents > 0) && t.name.lowercased() == n && abs(days(t.date) - days(row.date)) <= (tolerance[t.recurringID!] ?? 4)
                }).min(by: { abs(data.txns[$0].date.timeIntervalSince(row.date)) < abs(data.txns[$1].date.timeIntervalSince(row.date)) }) else { return true }
                matched.insert(i)
                p.joined.append((data.txns[i].id, r))
                return false
            }
        }
        // 5. Imported before but not in the file any more: edited in Fin (it has a close match) or deleted there.
        if let a = p.first, let b = p.last {
            var gone = data.txns.indices.filter { data.txns[$0].importKey != nil && !matched.contains($0) && !double.contains($0) && data.txns[$0].date >= a && data.txns[$0].date <= b }
            func pair(_ rule: (Txn, ImportRow, [Substring]) -> Bool) {
                open = open.filter { r in
                    guard let g = gone.firstIndex(where: { rule(data.txns[$0], file.rows[r], data.txns[$0].importKey!.split(separator: "|", omittingEmptySubsequences: false)) }) else { return true }
                    p.changed.append((data.txns[gone.remove(at: g)].id, r))
                    return false
                }
            }
            func minute(_ d: Date) -> String { "\(Int(d.timeIntervalSince1970 / 60))" }
            // Same minute with the same name, amount or category; then same name and amount within 2 days.
            pair { _, row, k in k.first.map(String.init) == minute(row.date) && k.count > 2 && (String(k[1]) == "\(row.cents)" || String(k[2]) == row.name.lowercased()) }
            pair { t, row, k in k.count > 2 && String(k[1]) == "\(row.cents)" && !row.name.isEmpty && String(k[2]) == row.name.lowercased() && abs(t.date.timeIntervalSince(row.date)) < 2 * 86_400 }
            pair { _, row, k in k.first.map(String.init) == minute(row.date) && k.last.map { $0.split(separator: "#").first.map(String.init) == row.category.lowercased() } == true }
            p.gone = gone.map { data.txns[$0].id }
            // A file with only part of your history (one category, for example) must not empty Sou.
            let known = data.txns.filter { $0.importKey != nil && $0.date >= a && $0.date <= b }.count
            p.removeGone = gone.count <= max(10, known / 10)
        }
        // 6. More copies in Sou than in the file: left by older versions.
        var inFile = Set<String>()
        for row in file.rows { inFile.insert(loose(days(row.date), row.cents, row.name)); inFile.insert(loose(Int(row.date.timeIntervalSince1970 / 86_400), row.cents, row.name)) }
        var minutes = Set(file.rows.map { Int($0.date.timeIntervalSince1970 / 60) })
        minutes.insert(-1)
        var sure = true
        for (i, t) in data.txns.enumerated() where t.importKey == nil && !matched.contains(i) {
            if inFile.contains(loose(days(t.date), t.isIncome ? t.cents : -t.cents, t.note)) {
                p.extras.append(t.id)
                let c = cal.dateComponents([.hour, .minute], from: t.date), midnight = c.hour == 0 && c.minute == 0
                if !midnight && t.recurringID == nil && !minutes.contains(Int(t.date.timeIntervalSince1970 / 60)) { sure = false }
            } else { p.ownCount += 1 }
        }
        p.removeExtras = sure
        p.new = open
        return p
    }

    // MARK: Applying it

    static func apply(_ plan: ImportPlan, to old: SouData, fresh: Bool = false) -> (data: SouData, result: ImportResult) {
        var d = old, p = plan
        if fresh {
            // Starting over also brings back what you deleted.
            var empty = SouData()
            empty.kept = old.kept
            p = Importer.plan(plan.source, name: plan.fileName, into: empty, keep: plan.keep)
            d.limits = [:]
        }
        for c in p.copies { if p.keep.contains(c.id) { d.kept[c.id] = c.count } else { d.limits[c.id] = 1 } }
        let rows = p.file.rows
        var added = 0, updated = 0
        var cache: [String: String] = [:]
        func cat(_ r: ImportRow, _ d: inout SouData) -> String {
            let name = r.category.isEmpty ? (r.cents > 0 ? "Other income" : "Other") : r.category, income = r.category.isEmpty ? r.cents > 0 : r.categoryIsIncome
            let k = "\(name.lowercased())|\(income)"
            if let c = cache[k] { return c }
            let id = d.findOrCreateCategory(name, income: income)
            cache[k] = id
            return id
        }
        func make(_ r: ImportRow, _ d: inout SouData) -> Txn {
            let c = cat(r, &d)
            return Txn(cents: abs(r.cents), isIncome: r.cents > 0, categoryID: c, note: r.name, date: r.date, importKey: r.key)
        }
        if fresh {
            let extra = d.txns.count
            d.txns.removeAll()
            for r in rows { let t = make(r, &d); d.txns.append(t) }
            d.dropUnusedDefaults()
            return (d, check(p, d, added: rows.count, updated: 0, removed: extra))
        }
        let at = Dictionary(uniqueKeysWithValues: d.txns.enumerated().map { ($0.element.id, $0.offset) })
        for (id, r) in p.same { if let i = at[id] { d.txns[i].importKey = rows[r].key } }
        for (id, r) in p.joined {
            guard let i = at[id] else { continue }
            // Your category stays; the file has the exact time and amount.
            d.txns[i].importKey = rows[r].key
            d.txns[i].date = rows[r].date
            if d.txns[i].cents != abs(rows[r].cents) { d.txns[i].cents = abs(rows[r].cents); d.txns[i].returned = nil }
            updated += 1
        }
        for (id, r) in p.changed {
            guard let i = at[id] else { continue }
            let row = rows[r], oldCat = d.txns[i].importKey?.split(separator: "|", omittingEmptySubsequences: false).last?.split(separator: "#").first.map(String.init) ?? ""
            let nowCat = d.category(d.txns[i].categoryID)?.name.lowercased() ?? ""
            // Sorted into another category in Sou? That stays.
            if nowCat == oldCat || oldCat.isEmpty { let c = cat(row, &d); d.txns[i].categoryID = c }
            if d.txns[i].cents != abs(row.cents) { d.txns[i].returned = nil }
            d.txns[i].cents = abs(row.cents); d.txns[i].isIncome = row.cents > 0; d.txns[i].note = row.name; d.txns[i].date = row.date; d.txns[i].importKey = row.key
            updated += 1
        }
        var drop = Set(p.copyIDs)
        if p.removeGone { drop.formUnion(p.gone) }
        if p.removeExtras { drop.formUnion(p.extras) }
        d.txns.removeAll { drop.contains($0.id) }
        for r in p.new { let t = make(rows[r], &d); d.txns.append(t); added += 1 }
        if p.ownCount == 0 { d.dropUnusedDefaults() }
        return (d, check(p, d, added: added, updated: updated, removed: drop.count))
    }

    /// Reads the stored entries back and compares them with the file.
    private static func check(_ p: ImportPlan, _ d: SouData, added: Int, updated: Int, removed: Int) -> ImportResult {
        let cents = Dictionary(p.file.rows.map { ($0.key, $0.cents) }, uniquingKeysWith: { a, _ in a })
        let mine = d.txns.filter { t in t.importKey.map { cents[$0] != nil } ?? false }
        let edited = mine.filter { cents[$0.importKey!] != ($0.isIncome ? $0.cents : -$0.cents) }.count
        return ImportResult(fileName: p.fileName, rows: p.file.rows.count, added: added, updated: updated, removed: removed, own: d.txns.count - mine.count,
                            income: p.file.income, expense: p.file.expense, storedRows: mine.count,
                            storedIncome: mine.reduce(0) { $0 + ($1.isIncome ? $1.cents : 0) }, storedExpense: mine.reduce(0) { $0 + ($1.isIncome ? 0 : $1.cents) }, edited: edited, leftOut: p.leftOut)
    }
}

// MARK: - From the file picker, the share sheet or the clipboard

extension Ledger {
    func startImport(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        let raw = try? Data(contentsOf: url)
        if scoped { url.stopAccessingSecurityScopedResource() }
        let name = url.lastPathComponent
        guard let raw else { importing = .failed("Sou couldn't open “\(name)”. If it's in iCloud, open it once in the Files app so it downloads, then try again."); return }
        // Sou's own backup? Then it's a restore.
        if name.lowercased().hasSuffix(".json") { restore(url); return }
        startImport(text: Importer.decode(raw), name: name)
    }

    func startImport(text: String, name: String) {
        importing = .reading(name)
        let now = data
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> ImportStage in
                let f = Importer.parse(text)
                if let p = f.problem { return .failed(p) }
                return .plan(Importer.plan(f, name: name, into: now))
            }.value
            importing = r
        }
    }

    func finishImport(_ p: ImportPlan, fresh: Bool = false) {
        safetyCopy("before import")
        let r = Importer.apply(p, to: data, fresh: fresh)
        change { $0 = r.data }
        applyRecurring()
        importing = .done(r.result)
    }
}

// MARK: - Things worth fixing after an import

struct TidyItem: Identifiable {
    enum Kind { case returned(Int), refund, mixed(from: [String], to: String) }
    let id: String
    let kind: Kind
    let txn: Txn
}

extension Ledger {
    /// Workarounds that other apps force on you, and small inconsistencies.
    func tidyItems() -> [TidyItem] {
        var out: [TidyItem] = []
        for t in all {
            let n = t.note.lowercased(), back = n.contains("return") || n.contains("refund")
            // "Jacket ($45.19 Returned)" saved as 1 cent, because the app had no way to mark a return.
            if back, !t.isIncome, t.cents == 1, t.returned == nil, let a = Self.onlyAmount(in: t.note) { out.append(TidyItem(id: "r" + t.id, kind: .returned(a), txn: t)) }
            // Store refund saved as income in a spending category.
            if back, t.isIncome, t.refund == nil, category(t.categoryID)?.isIncome == false, !n.contains("tax"), !n.contains("gst") { out.append(TidyItem(id: "f" + t.id, kind: .refund, txn: t)) }
        }
        // The same name in two categories, one of them clearly by accident.
        let groups = Dictionary(grouping: all.filter { !$0.name.isEmpty }) { $0.name.lowercased() + ($0.isIncome ? "+" : "-") }
        for (k, list) in groups.sorted(by: { $0.key < $1.key }) where list.count >= 5 {
            let c = Dictionary(grouping: list, by: \.categoryID).sorted { $0.value.count > $1.value.count }
            guard c.count > 1, c[0].value.count >= list.count * 4 / 5 else { continue }
            out.append(TidyItem(id: "m" + k, kind: .mixed(from: c.dropFirst().flatMap { $0.value.map(\.id) }, to: c[0].key), txn: list[0]))
        }
        return out
    }

    nonisolated static func onlyAmount(in s: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: "\\$ ?([0-9][0-9,]*(?:\\.[0-9]{1,2})?)") else { return nil }
        let m = re.matches(in: s, range: NSRange(s.startIndex..., in: s))
        guard m.count == 1, let r = Range(m[0].range(at: 1), in: s) else { return nil }
        return Importer.amount(String(s[r]))
    }

    func apply(_ i: TidyItem) { apply([i]) }
    func apply(_ items: [TidyItem]) {
        change(items.count == 1 ? "Fixed" : "Fixed \(items.count)") { d in
            let at = Dictionary(d.txns.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
            for i in items {
                switch i.kind {
                case .returned(let a): if let k = at[i.txn.id] { d.txns[k].cents = a; d.txns[k].returned = a }
                case .refund: if let k = at[i.txn.id] { d.txns[k].refund = true }
                case .mixed(let from, let to): for f in from { if let k = at[f] { d.txns[k].categoryID = to } }
                }
            }
        }
    }
}
