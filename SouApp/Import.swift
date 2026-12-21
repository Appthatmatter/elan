import Foundation
import SwiftUI

// MARK: - Import model
//
// Rule: every row of a file becomes exactly one entry. Nothing in a file is ever merged or dropped.
// Each imported entry remembers a key = the row's exact content (minute, signed amount, name, category)
// + "#n" for the n-th identical row in that file. Importing the same file again matches those keys,
// so it adds nothing twice — while two real identical taps stay two entries (#0 and #1).

struct ImportRow {
    let date: Date
    let signedCents: Int
    let name: String
    let catName: String
    let catIsIncome: Bool
    let key: String
}

struct ImportPlan: Identifiable {
    let id = UUID()
    let fileName: String
    let rows: [ImportRow]
    let newRows: [ImportRow]
    /// Existing entries (made by hand or by an older import) that exactly match a row: they get the row's key.
    let adopt: [(String, String)]
    let alreadyCount: Int
    /// New rows that resemble an existing entry on the same day (same name and amount, different time):
    /// a sign of an older, broken import.
    let lookalikes: Int
    let badCount: Int
    let badExamples: [String]
    let income: Int
    let expense: Int
    let first: Date?
    let last: Date?
}

extension Ledger {
    nonisolated static func fingerprint(minute: Int, signedCents: Int, name: String, category: String) -> String {
        "\(minute)|\(signedCents)|\(name.trimmingCharacters(in: .whitespaces).lowercased())|\(category.trimmingCharacters(in: .whitespaces).lowercased())"
    }

    nonisolated static func decode(_ raw: Data) -> String {
        (String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1) ?? "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
    }

    // MARK: Entry points (file picker, Open in Sou, clipboard) → preview sheet

    func prepareImport(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let raw = try? Data(contentsOf: url) else {
            notice = "Couldn't read “\(url.lastPathComponent)”."
            return
        }
        prepareImport(text: Ledger.decode(raw), name: url.lastPathComponent)
    }

    func prepareImport(text: String, name: String) {
        guard let plan = makePlan(text: text, name: name) else {
            notice = "No rows found in \(name). The file needs a header row with at least a Date and an Amount column."
            return
        }
        pendingImport = plan
    }

    // MARK: Parsing

    /// Splits a CSV text into rows, honouring quoted fields that contain commas or line breaks.
    nonisolated static func csvRecords(_ text: String, sep: Character) -> [[String]] {
        var records: [[String]] = []
        var field = ""
        var record: [String] = []
        var quoted = false
        var chars = Array(text)
        chars.append("\n")
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if quoted {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else {
                    field.append(ch)
                }
            } else if ch == "\"" {
                quoted = true
            } else if ch == sep {
                record.append(field.trimmingCharacters(in: .whitespaces))
                field = ""
            } else if ch == "\n" || ch == "\r" {
                if ch == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                record.append(field.trimmingCharacters(in: .whitespaces))
                field = ""
                if !(record.count == 1 && record[0].isEmpty) { records.append(record) }
                record = []
            } else {
                field.append(ch)
            }
            i += 1
        }
        return records
    }

    nonisolated static func parseRows(_ text: String) -> (rows: [ImportRow], bad: [String], badCount: Int) {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        let sep: Character = firstLine.contains("\t") ? "\t" : (firstLine.contains(";") && !firstLine.contains(",") ? ";" : ",")
        let records = csvRecords(text, sep: sep)
        guard let header = records.first?.map({ $0.lowercased() }) else { return ([], [], 0) }

        func col(_ names: [String]) -> Int? { header.firstIndex { h in names.contains { h.contains($0) } } }
        let hasHeader = col(["date"]) != nil
        let dIdx = col(["date"]) ?? 0
        let aIdx = col(["amount", "montant", "value", "sum"]) ?? 3
        let tIdx = col(["type"])
        let cIdx = col(["category", "catégorie", "categorie"])
        let nIdx = col(["name", "note", "description", "memo", "payee", "merchant"])
        let body = hasHeader ? Array(records.dropFirst()) : records

        func field(_ f: [String], _ i: Int?) -> String {
            guard let i = i, i < f.count else { return "" }
            return f[i].trimmingCharacters(in: .whitespaces)
        }

        // Without a Type column: if no amount is negative, every row is an expense; otherwise the sign decides.
        let anyNegative = body.contains { (parseAmount(field($0, aIdx)) ?? 0) < 0 }

        // Signed amounts first, so each category's type can come from the file's majority.
        var parsed: [(Date, Int, String, String)] = []
        var bad: [String] = []
        var badCount = 0
        var catVotes: [String: Int] = [:]
        for f in body {
            guard let date = parseDate(field(f, dIdx)), let value = parseAmount(field(f, aIdx)) else {
                badCount += 1
                if bad.count < 3 { bad.append(String(f.joined(separator: ", ").prefix(90))) }
                continue
            }
            var cents = Int((abs(value) * 100).rounded())
            var income = anyNegative ? value > 0 : false
            if tIdx != nil {
                let t = field(f, tIdx).lowercased()
                income = t.hasPrefix("inc") || t.hasPrefix("rev") || t.contains("credit") || t.contains("deposit")
            }
            if !income { cents = -cents }
            let cat = field(f, cIdx)
            catVotes[cat.lowercased(), default: 0] += cents > 0 ? 1 : (cents < 0 ? -1 : 0)
            parsed.append((date, cents, field(f, nIdx), cat))
        }

        var seen: [String: Int] = [:]
        var rows: [ImportRow] = []
        rows.reserveCapacity(parsed.count)
        for (date, cents, name, cat) in parsed {
            let fp = fingerprint(minute: Int(date.timeIntervalSince1970 / 60), signedCents: cents, name: name, category: cat)
            let n = seen[fp, default: 0]
            seen[fp] = n + 1
            let catIncome = (catVotes[cat.lowercased()] ?? 0) > 0
            rows.append(ImportRow(date: date, signedCents: cents, name: name, catName: cat,
                                  catIsIncome: cat.isEmpty ? cents > 0 : catIncome, key: fp + "#\(n)"))
        }
        return (rows, bad, badCount)
    }

    // MARK: Plan (nothing is saved yet)

    func makePlan(text: String, name: String) -> ImportPlan? {
        let parsed = Ledger.parseRows(text)
        guard !parsed.rows.isEmpty || parsed.badCount > 0 else { return nil }

        let keyed = Set(data.txns.compactMap { $0.importKey })
        let cal = Calendar.current
        var exact: [String: [String]] = [:]
        var loose: [String: Int] = [:]
        func looseKey(_ d: Date, _ cents: Int, _ name: String) -> String {
            let c = cal.dateComponents([.year, .month, .day], from: d)
            return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)|\(abs(cents))|\(name.trimmingCharacters(in: .whitespaces).lowercased())"
        }
        for t in data.txns where t.importKey == nil {
            let signed = t.isIncome ? t.cents : -t.cents
            let fp = Ledger.fingerprint(minute: Int(t.date.timeIntervalSince1970 / 60), signedCents: signed,
                                        name: t.note, category: category(t.categoryID)?.name ?? "")
            exact[fp, default: []].append(t.id)
            loose[looseKey(t.date, t.cents, t.note), default: 0] += 1
        }

        var newRows: [ImportRow] = []
        var adopt: [(String, String)] = []
        var already = 0, lookalikes = 0
        for r in parsed.rows {
            if keyed.contains(r.key) { already += 1; continue }
            let fp = String(r.key[..<(r.key.lastIndex(of: "#") ?? r.key.endIndex)])
            if var ids = exact[fp], !ids.isEmpty {
                adopt.append((ids.removeFirst(), r.key))
                exact[fp] = ids
                already += 1
                continue
            }
            let lk = looseKey(r.date, r.signedCents, r.name)
            if let n = loose[lk], n > 0 {
                loose[lk] = n - 1
                lookalikes += 1
            }
            newRows.append(r)
        }

        var inc = 0, exp = 0
        for r in parsed.rows { if r.signedCents > 0 { inc += r.signedCents } else { exp -= r.signedCents } }
        let dates = parsed.rows.map { $0.date }
        return ImportPlan(fileName: name, rows: parsed.rows, newRows: newRows, adopt: adopt, alreadyCount: already,
                          lookalikes: lookalikes, badCount: parsed.badCount, badExamples: parsed.bad,
                          income: inc, expense: exp, first: dates.min(), last: dates.max())
    }

    // MARK: Commit

    /// replace = true: every current entry is removed first (categories, budgets and repeating entries stay).
    func commitImport(_ plan: ImportPlan, replace: Bool) {
        if replace {
            data.txns.removeAll()
        } else {
            for (id, key) in plan.adopt {
                if let i = data.txns.firstIndex(where: { $0.id == id }) { data.txns[i].importKey = key }
            }
        }
        let rows = replace ? plan.rows : plan.newRows
        for r in rows {
            let catName = r.catName.isEmpty ? (r.signedCents > 0 ? "Other income" : "Other") : r.catName
            let catID = findOrCreateCategory(catName, income: r.catIsIncome)
            data.txns.append(Txn(cents: abs(r.signedCents), isIncome: r.signedCents > 0, categoryID: catID,
                                 note: r.name, date: r.date, importKey: r.key))
        }
        if replace { removeUnusedCategories() }
        save()
        pendingImport = nil
        let msg = replace
            ? "Done. Sou now holds exactly the \(rows.count) entries from \(plan.fileName)."
            : (rows.isEmpty ? "Nothing new: all \(plan.alreadyCount) rows were already in Sou." :
                "Added \(rows.count) entries." + (plan.alreadyCount > 0 ? " \(plan.alreadyCount) rows were already in Sou." : ""))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.notice = msg }
    }

    // MARK: Duplicates

    /// Groups of entries that are identical: same minute (or same day), amount, type, name and category.
    func duplicateGroups(sameDay: Bool) -> [[Txn]] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: data.txns) { t -> String in
            let when: String
            if sameDay {
                let c = cal.dateComponents([.year, .month, .day], from: t.date)
                when = "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
            } else {
                when = "\(Int(t.date.timeIntervalSince1970 / 60))"
            }
            return "\(when)|\(t.cents)|\(t.isIncome)|\(t.note.trimmingCharacters(in: .whitespaces).lowercased())|\(t.categoryID)"
        }
        return groups.values.filter { $0.count > 1 }
            .map { g in
                // Best copy first: one that came from a file import, then one with a real time of day.
                g.sorted { a, b in
                    if (a.importKey != nil) != (b.importKey != nil) { return a.importKey != nil }
                    let am = cal.component(.hour, from: a.date) == 0 && cal.component(.minute, from: a.date) == 0
                    let bm = cal.component(.hour, from: b.date) == 0 && cal.component(.minute, from: b.date) == 0
                    return !am && bm
                }
            }
            .sorted { ($0.first?.date ?? Date()) > ($1.first?.date ?? Date()) }
    }

    func removeExtras(_ group: [Txn]) {
        let extra = Set(group.dropFirst().map { $0.id })
        data.txns.removeAll { extra.contains($0.id) }
        save()
    }
}

// MARK: - Preview sheet

struct ImportPreview: View {
    @EnvironmentObject var ledger: Ledger
    let plan: ImportPlan
    @State private var confirmReplace = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Rows in the file", "\(plan.rows.count + plan.badCount)")
                    row("New entries to add", "\(plan.newRows.count)", bold: true)
                    row("Already in Sou", "\(plan.alreadyCount)")
                    if plan.badCount > 0 { row("Unreadable rows", "\(plan.badCount)") }
                    if let a = plan.first, let b = plan.last {
                        row("Dates", "\(a.formatted(date: .abbreviated, time: .omitted)) – \(b.formatted(date: .abbreviated, time: .omitted))")
                    }
                    row("Money in / out in the file", "\(ledger.money(plan.income)) / \(ledger.money(plan.expense))")
                } footer: {
                    Text("Every row becomes its own entry, including identical ones (two taps, same amount, same minute). Importing this file again later adds nothing twice.")
                }

                if plan.lookalikes > 0 {
                    Section {
                        Label {
                            Text("\(plan.lookalikes) of the new rows look like entries already in Sou on the same day, with the same name and amount but a different time or category. These are probably copies from an earlier import. Adding them would create duplicates. Use **Replace all my entries** instead.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                        }
                        .font(.subheadline)
                    }
                }

                if !plan.badExamples.isEmpty {
                    Section("Rows Sou couldn't read") {
                        ForEach(plan.badExamples, id: \.self) { Text($0).font(.caption.monospaced()) }
                    }
                }

                Section("How they'll look (first rows)") {
                    ForEach(Array((plan.newRows.isEmpty ? plan.rows : plan.newRows).prefix(8).enumerated()), id: \.offset) { _, r in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name.isEmpty ? (r.catName.isEmpty ? "—" : r.catName) : r.name).lineLimit(1)
                                Text("\(r.catName) · \(r.date.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(ledger.money(abs(r.signedCents), signed: true, isIncome: r.signedCents > 0))
                                .monospacedDigit()
                                .foregroundColor(r.signedCents > 0 ? incomeColor : .primary)
                        }
                    }
                }

                Section {
                    Button {
                        ledger.commitImport(plan, replace: false)
                    } label: {
                        Label("Add \(plan.newRows.count) new entries", systemImage: "plus.circle.fill")
                    }
                    .disabled(plan.newRows.isEmpty)
                    Button(role: .destructive) {
                        confirmReplace = true
                    } label: {
                        Label("Replace all my entries with this file", systemImage: "arrow.triangle.2.circlepath")
                    }
                } footer: {
                    Text("Replace removes all \(ledger.data.txns.count) current entries and loads the \(plan.rows.count) rows of this file. Your categories, budgets and repeating entries stay.")
                }
            }
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { ledger.pendingImport = nil } }
            }
            .confirmationDialog("Remove all \(ledger.data.txns.count) current entries and load the \(plan.rows.count) rows from \(plan.fileName)?",
                                isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Replace all entries", role: .destructive) { ledger.commitImport(plan, replace: true) }
            }
        }
    }

    private func row(_ t: String, _ v: String, bold: Bool = false) -> some View {
        HStack {
            Text(t)
            Spacer()
            Text(v).monospacedDigit().fontWeight(bold ? .bold : .regular).foregroundColor(bold ? .primary : .secondary)
        }
    }
}

// MARK: - Duplicate finder

struct DuplicatesView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var sameDay = false
    @State private var confirmAll = false

    var body: some View {
        let groups = ledger.duplicateGroups(sameDay: sameDay)
        let extras = groups.reduce(0) { $0 + $1.count - 1 }
        List {
            Section {
                Picker("Match", selection: $sameDay) {
                    Text("Same minute").tag(false)
                    Text("Same day").tag(true)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(sameDay
                     ? "Same name, amount and category on the same day. This catches copies made by older Sou imports (often saved at midnight), but also real repeats like two Presto taps. Check each group."
                     : "Identical down to the minute. Your own Fin file has a few of these (e.g. Bell ×3 on Sep 13), so look before removing.")
            }
            if groups.isEmpty {
                Text("No duplicates found.").foregroundColor(.secondary)
            }
            ForEach(groups, id: \.first!.id) { g in
                Section {
                    ForEach(Array(g.enumerated()), id: \.element.id) { i, t in
                        HStack {
                            TxnRow(t: t, showDate: true)
                            if i == 0 { Text("keep").font(.caption2.bold()).foregroundColor(incomeColor) }
                        }
                    }
                    Button("Keep one, remove \(g.count - 1)", role: .destructive) {
                        withAnimation { ledger.removeExtras(g) }
                    }
                }
            }
        }
        .navigationTitle("Duplicates")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Remove all \(extras)") { confirmAll = true }.disabled(extras == 0)
            }
        }
        .confirmationDialog("Remove \(extras) extra entries across \(groups.count) groups, keeping one of each?",
                            isPresented: $confirmAll, titleVisibility: .visible) {
            Button("Remove \(extras)", role: .destructive) {
                for g in groups { ledger.removeExtras(g) }
            }
        }
    }
}
