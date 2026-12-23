import SwiftUI

struct InsightsView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var kind = PeriodKind.month
    @State private var anchor = Date()
    @State private var income = false

    private var period: Period { Period(kind, containing: anchor) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Period", selection: $kind) { Text("Month").tag(PeriodKind.month); Text("Year").tag(PeriodKind.year) }.pickerStyle(.segmented)
                    Stepper2(title: period.title, canGoOn: !period.isNow, step: { let p = period.moved($0); anchor = p.isNow ? Date() : p.start.addingTimeInterval(3600) }) { anchor = Date() }
                    let list = ledger.txns(from: period.start, to: period.end), t = Ledger.totals(list)
                    where_(list, t)
                    if kind == .month, !income { Pace(month: period.start) }
                    trend
                    pins
                    names(list)
                    numbers(list, t)
                }.padding(.horizontal, 16).padding(.bottom, 80)
            }
            .background(Look.page).navigationTitle("Insights")
        }
    }

    private func where_(_ list: [Txn], _ t: Ledger.Totals) -> some View {
        let cats = ledger.byCategory(list, income: income), total = income ? t.income : t.expense
        return VStack(alignment: .leading, spacing: 14) {
            Picker("Type", selection: $income) { Text("Spending").tag(false); Text("Income").tag(true) }.pickerStyle(.segmented)
            if cats.isEmpty { Text(income ? "No income in this period." : "No spending in this period.").foregroundStyle(.secondary).padding(.vertical, 20) } else {
                Donut(parts: cats.filter { $0.cents > 0 }.map { (ledger.color($0.cat), Double($0.cents)) }, title: ledger.round(total), sub: income ? "received" : "spent").frame(height: 190).frame(maxWidth: .infinity)
                ForEach(cats) { c in
                    NavigationLink { CategoryPage(category: c.cat, anchor: anchor, kind: kind) } label: {
                        HStack(spacing: 12) {
                            Badge(category: c.cat, size: 34)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(c.cat.name).lineLimit(1)
                                    Spacer()
                                    Text(ledger.money(c.cents)).monospacedDigit().fontWeight(.semibold)
                                }
                                HStack {
                                    Bar(value: Double(c.cents) / Double(max(1, cats[0].cents)), color: ledger.color(c.cat))
                                    Text(total > 0 ? "\(Int((Double(c.cents) / Double(total) * 100).rounded()))%" : "").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                                }
                                if !income, kind == .month, let v = versus(c.cat, c.cents) { Text(v.text).font(.caption).foregroundStyle(v.up ? Look.over : Look.income) }
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.card()
    }

    /// Only when the difference is worth knowing. For the current month, nothing yet unless it's already above usual.
    private func versus(_ c: Category, _ cents: Int) -> (text: String, up: Bool)? {
        let u = ledger.usual(c.id, before: period.start)
        guard u >= 1000, abs(cents - u) >= 1000 else { return nil }
        let d = cents - u
        if d < 0, period.isNow { return nil }
        guard abs(d) * 100 / u >= 15 else { return nil }
        return ("\(ledger.round(abs(d))) \(d > 0 ? "more" : "less") than usual", d > 0)
    }

    private var trend: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Last 12 months").font(.headline)
            TwoBars(end: kind == .year ? min(Date(), period.end.addingTimeInterval(-3600)) : period.start)
        }.card()
    }

    @ViewBuilder private var pins: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Following").font(.headline); Spacer(); NavigationLink { SearchView() } label: { Image(systemName: "plus") }.accessibilityLabel("Follow a word") }
            if ledger.data.pins.isEmpty { Text("Search any word (a shop, a person, a trip) and tap Follow to see its total here.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(ledger.data.pins, id: \.self) { p in
                let hits = ledger.all.filter { $0.note.localizedCaseInsensitiveContains(p) || (ledger.category($0.categoryID)?.name.localizedCaseInsensitiveContains(p) ?? false) }
                let t = Ledger.totals(hits.filter { $0.date >= period.start && $0.date < period.end })
                NavigationLink { SearchView(p) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) { Text(p); Text("\(hits.count) entries in total").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(ledger.money(t.expense)).monospacedDigit().fontWeight(.semibold)
                            if t.income > 0 { Text(ledger.money(t.income, sign: true)).font(.caption).monospacedDigit().foregroundStyle(Look.income) }
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.card()
    }

    private struct Place: Identifiable { let name: String; let n: Int; let cents: Int; var id: String { name } }
    private func names(_ list: [Txn]) -> some View {
        var s: [String: Place] = [:]
        for t in list where !t.isIncome && !t.isExcluded && t.net > 0 {
            let base = (t.note.components(separatedBy: " - ").first ?? "").trimmingCharacters(in: .whitespaces), k = Ledger.plainName(base)
            guard !k.isEmpty else { continue }
            let c = s[k] ?? Place(name: base, n: 0, cents: 0)
            s[k] = Place(name: c.name, n: c.n + 1, cents: c.cents + t.net)
        }
        let top = s.values.sorted { $0.cents != $1.cents ? $0.cents > $1.cents : $0.name < $1.name }.prefix(8)
        return Group {
            if !top.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Top places").font(.headline)
                    ForEach(Array(top)) { n in
                        NavigationLink { SearchView(n.name) } label: {
                            HStack { Text(n.name).lineLimit(1); Text("\(n.n)×").font(.caption).foregroundStyle(.secondary); Spacer(); Text(ledger.money(n.cents)).monospacedDigit() }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.card()
            }
        }
    }

    private func numbers(_ list: [Txn], _ t: Ledger.Totals) -> some View {
        let c = Calendar.current, end = min(period.end, Date()), days = max(1, c.dateComponents([.day], from: period.start, to: c.startOfDay(for: end.addingTimeInterval(-1))).day.map { $0 + 1 } ?? 1)
        let big = list.filter { !$0.isIncome && !$0.isExcluded }.max { $0.net < $1.net }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Numbers").font(.headline)
            line("Spent per day", ledger.money(t.expense / days))
            if t.income > 0 { line("Kept from income", "\(Int((Double(t.income - t.expense) / Double(t.income) * 100).rounded()))%") }
            if let big { line("Biggest expense", "\(big.name.isEmpty ? (ledger.category(big.categoryID)?.name ?? "") : big.name), \(ledger.money(big.net))") }
            line("Entries", "\(list.count)")
        }.card()
    }
    private func line(_ a: String, _ b: String) -> some View { HStack(alignment: .top) { Text(a).foregroundStyle(.secondary); Spacer(minLength: 20); Text(b).monospacedDigit().multilineTextAlignment(.trailing) }.font(.subheadline) }
}

struct Donut: View {
    let parts: [(Color, Double)]
    let title: String, sub: String
    var body: some View {
        let total = max(1, parts.reduce(0) { $0 + $1.1 })
        var from = 0.0
        let arcs = parts.map { p -> (Color, Double, Double) in let a = from; from += p.1 / total; return (p.0, a, from) }
        ZStack {
            ForEach(arcs.indices, id: \.self) { i in
                Circle().trim(from: arcs[i].1, to: max(arcs[i].1 + 0.001, arcs[i].2 - (arcs.count > 1 ? 0.004 : 0))).stroke(arcs[i].0, lineWidth: 24).rotationEffect(.degrees(-90))
            }.padding(14)
            VStack(spacing: 2) { Text(title).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1); Text(sub).font(.caption).foregroundStyle(.secondary) }.padding(44)
        }.aspectRatio(1, contentMode: .fit).accessibilityElement(children: .combine)
    }
}

struct TwoBars: View {
    @EnvironmentObject var ledger: Ledger
    let end: Date
    var body: some View {
        let m = (0..<12).map { addMonths(end, $0 - 11) }, t = m.map { Ledger.totals(ledger.txns(inMonth: $0)) }, top = Double(max(1, t.map { max($0.income, $0.expense) }.max() ?? 1))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<12, id: \.self) { i in
                    VStack(spacing: 5) {
                        HStack(alignment: .bottom, spacing: 2) {
                            RoundedRectangle(cornerRadius: 2).fill(Look.income).frame(height: max(2, 110 * Double(t[i].income) / top))
                            RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.45)).frame(height: max(2, 110 * Double(max(0, t[i].expense)) / top))
                        }
                        Text(Calendar.current.veryShortMonthSymbols[Ledger.monthKey(m[i]) % 12]).font(.caption2).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                }
            }.frame(height: 132, alignment: .bottom)
            let inc = t.reduce(0) { $0 + $1.income } / 12, exp = t.reduce(0) { $0 + $1.expense } / 12
            HStack(spacing: 14) {
                Label("In, \(ledger.round(inc)) a month", systemImage: "circle.fill").foregroundStyle(Look.income)
                Label("Out, \(ledger.round(exp)) a month", systemImage: "circle.fill").foregroundStyle(.secondary)
            }.font(.caption)
        }.accessibilityElement(children: .combine)
    }
}

/// This month against last month, day by day.
struct Pace: View {
    @EnvironmentObject var ledger: Ledger
    let month: Date
    var body: some View {
        let c = Calendar.current, now = c.isDate(month, equalTo: Date(), toGranularity: .month), today = c.component(.day, from: Date())
        let a = running(month, now ? today : nil), b = running(addMonths(month, -1), nil), i = min(a.count, b.count) - 1
        if i >= 0, (b.last ?? 0) > 0, (a.last ?? 0) > 0 {
            let d = a[i] - b[i]
            VStack(alignment: .leading, spacing: 10) {
                Text(now ? "So far this month" : "Compared with the month before").font(.headline)
                Text("\(ledger.round(abs(d))) \(d > 0 ? "more" : "less") than \(monthTitle(addMonths(month, -1)))\(now ? " by the \(i + 1)\(suffix(i + 1))" : "")").foregroundStyle(d > 0 ? Look.over : Look.income)
                Lines(a: a, b: b, color: Look.accent(ledger)).frame(height: 120)
            }.card()
        }
    }
    private func suffix(_ n: Int) -> String { (11...13).contains(n % 100) ? "th" : ["th", "st", "nd", "rd"][n % 10 < 4 ? n % 10 : 0] }
    private func running(_ m: Date, _ upTo: Int?) -> [Int] {
        let c = Calendar.current, n = upTo ?? (c.range(of: .day, in: .month, for: m)?.count ?? 30)
        var v = Array(repeating: 0, count: n)
        for t in ledger.txns(inMonth: m) { let d = c.component(.day, from: t.date) - 1; if d < n { v[d] += Ledger.totals([t]).expense } }
        for i in 1..<max(1, n) { v[i] += v[i - 1] }
        return v
    }
    private struct Lines: View {
        let a: [Int], b: [Int]
        let color: Color
        var body: some View {
            GeometryReader { g in
                let top = Double(max(1, a.max() ?? 1, b.max() ?? 1)), n = Double(max(2, max(a.count, b.count)) - 1)
                let path: ([Int]) -> Path = { v in Path { p in for (i, x) in v.enumerated() { let q = CGPoint(x: g.size.width * Double(i) / n, y: 4 + (g.size.height - 8) * (1 - Double(max(0, x)) / top)); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } } } }
                path(b).stroke(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                path(a).stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }.accessibilityHidden(true)
        }
    }
}

struct CategoryPage: View {
    @EnvironmentObject var ledger: Ledger
    let category: Category
    let anchor: Date
    let kind: PeriodKind
    @State private var editing: Txn?
    @State private var settings = false

    var body: some View {
        let c = ledger.category(category.id) ?? category, p = Period(kind, containing: anchor)
        let items = ledger.txns(from: p.start, to: p.end).filter { $0.categoryID == c.id }, t = Ledger.totals(items), sum = c.isIncome ? t.income : t.expense
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(p.title).foregroundStyle(.secondary)
                    Text(ledger.money(sum)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    if c.budget > 0, kind == .month { Bar(value: Double(sum) / Double(c.budget), color: sum > c.budget ? Look.over : ledger.color(c)); Text(sum > c.budget ? "\(ledger.money(sum - c.budget)) over \(ledger.round(c.budget))" : "\(ledger.money(c.budget - sum)) left of \(ledger.round(c.budget))").font(.footnote).foregroundStyle(.secondary) }
                    MonthBars(items: ledger.all.filter { $0.categoryID == c.id }, months: 12, end: kind == .year ? min(Date(), p.end.addingTimeInterval(-3600)) : p.start)
                }.padding(.vertical, 4)
            }
            Section("\(items.count) entries") {
                ForEach(items) { x in
                    TxnRow(t: x, showDate: true).contentShape(Rectangle()).onTapGesture { editing = x }.swipeActions { Button("Delete", role: .destructive) { ledger.delete([x.id]) } }
                }
            }
        }
        .navigationTitle("\(c.emoji) \(c.name)").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit") { settings = true } }
        .sheet(item: $editing) { EntrySheet(existing: $0) }
        .sheet(isPresented: $settings) { CategoryEditor(category: c) }
    }
}

// MARK: - Budgets

struct BudgetsView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var editing: Category?
    @State private var total = false

    var body: some View {
        NavigationStack {
            let month = ledger.txns(inMonth: Date()), spent = Dictionary(ledger.byCategory(month).map { ($0.cat.id, $0.cents) }, uniquingKeysWith: +), all = Ledger.totals(month).expense, b = ledger.budget
            let cats = ledger.categories(income: false), with = cats.filter { $0.budget > 0 }.sorted { Double(spent[$0.id] ?? 0) / Double($0.budget) > Double(spent[$1.id] ?? 0) / Double($1.budget) }
            List {
                Section {
                    Button { total = true } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack { Text(monthTitle(Date())).font(.headline); Spacer(); Text(b > 0 ? "Change" : "Set").foregroundStyle(.tint) }
                            if b > 0 {
                                Text(all > b ? "\(ledger.money(all - b)) over" : "\(ledger.money(b - all)) left").font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(all > b ? Look.over : .primary)
                                Bar(value: Double(all) / Double(b), color: all > b ? Look.over : all > b * 85 / 100 ? Look.warn : Look.accent(ledger))
                                Text("\(ledger.money(all)) spent of \(ledger.money(b))").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                            } else { Text("Set one limit for the whole month. Sou then shows what you can still spend each day.").font(.subheadline).foregroundStyle(.secondary) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("total-budget")
                }
                if !with.isEmpty { Section("Category limits") { ForEach(with) { c in row(c, spent[c.id] ?? 0) } } }
                Section {
                    ForEach(cats.filter { $0.budget == 0 }) { c in row(c, spent[c.id] ?? 0) }
                    Button { editing = Category(name: "", emoji: "🏷️", isIncome: false, color: Palette.next(ledger.data.categories)) } label: { Label("New spending category", systemImage: "plus") }
                } header: { Text(with.isEmpty ? "Spending categories" : "No limit") } footer: { Text("Tap a category to set a limit, rename it, or merge it into another.") }
                Section("Income categories") {
                    ForEach(ledger.categories(income: true)) { c in Button { editing = c } label: { HStack { Badge(category: c, size: 32); Text(c.name); Spacer() }.contentShape(Rectangle()) }.buttonStyle(.plain) }
                    Button { editing = Category(name: "", emoji: "💰", isIncome: true, color: Palette.next(ledger.data.categories)) } label: { Label("New income category", systemImage: "plus") }
                }
            }
            .navigationTitle("Budgets")
            .sheet(item: $editing) { CategoryEditor(category: $0) }
            .sheet(isPresented: $total) { TotalBudget() }
        }
    }

    private func row(_ c: Category, _ s: Int) -> some View {
        Button { editing = c } label: {
            HStack(spacing: 12) {
                Badge(category: c, size: 34)
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text(c.name).lineLimit(1); Spacer(); Text(c.budget > 0 ? (s > c.budget ? "\(ledger.money(s - c.budget)) over" : "\(ledger.money(c.budget - s)) left") : s > 0 ? ledger.money(s) : "").font(.subheadline).monospacedDigit().foregroundStyle(c.budget > 0 && s > c.budget ? Look.over : .secondary) }
                    if c.budget > 0 { Bar(value: Double(s) / Double(c.budget), color: s > c.budget ? Look.over : s > c.budget * 85 / 100 ? Look.warn : ledger.color(c)) }
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct TotalBudget: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    var body: some View {
        let usual = ledger.usual(nil)
        NavigationStack {
            Form {
                Section {
                    TextField("0", text: $text).keyboardType(.decimalPad).font(.system(size: 34, weight: .bold, design: .rounded)).accessibilityIdentifier("budget-field")
                    if usual > 0 {
                        Button("My usual: \(ledger.round(usual))") { text = Keypad.plain(usual / 100 * 100) }
                        Button("10% less: \(ledger.round(usual * 9 / 10))") { text = Keypad.plain(usual * 9 / 1000 * 100) }
                    }
                } header: { Text("Limit per month") } footer: { Text(usual > 0 ? "Usual = the average of your last 3 full months. Leave empty to use the sum of your category limits." : "Leave empty to use the sum of your category limits.") }
            }
            .navigationTitle("Monthly budget").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { ledger.set { $0.budget = Importer.amount(text).flatMap { $0 > 0 ? $0 : nil } }; dismiss() } }
            }
            .onAppear { if let b = ledger.data.settings.budget, b > 0 { text = Keypad.plain(b) } }
        }.presentationDetents([.medium])
    }
}

struct CategoryEditor: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    @State var category: Category
    var saved: ((Category) -> Void)? = nil
    @State private var budget = ""
    @State private var target: Category?

    var body: some View {
        let old = ledger.category(category.id) != nil, usual = old ? ledger.usual(category.id) : 0
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("🏷️", text: $category.emoji).multilineTextAlignment(.center).font(.title).frame(width: 52).onChange(of: category.emoji) { v in if v.count > 1, let l = v.last { category.emoji = String(l) } }
                        TextField("Name", text: $category.name).font(.title3).accessibilityIdentifier("category-name")
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Palette.colors.indices, id: \.self) { i in
                                Button { category.color = i } label: { Circle().fill(Palette.colors[i]).frame(width: 30, height: 30).overlay(Circle().stroke(Color.primary, lineWidth: category.color == i ? 3 : 0).padding(-3)) }.buttonStyle(.plain).padding(4)
                            }
                        }
                    }
                }
                if !category.isIncome {
                    Section("Limit per month") {
                        TextField("No limit", text: $budget).keyboardType(.decimalPad)
                        if usual > 0 { Button("My usual: \(ledger.round(usual))") { budget = Keypad.plain(usual / 100 * 100) } }
                    }
                }
                if old {
                    Section {
                        Menu { ForEach(ledger.categories(income: category.isIncome).filter { $0.id != category.id }) { c in Button("\(c.emoji) \(c.name)") { target = c } } } label: { Label(ledger.count(category) == 0 ? "Remove this category…" : "Move all \(ledger.count(category)) entries and remove…", systemImage: "arrow.triangle.merge") }
                    } footer: { Text("Entries are never deleted with a category: they move to the one you choose.") }
                }
            }
            .navigationTitle(old ? "Category" : "New category").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        category.name = category.name.trimmingCharacters(in: .whitespaces)
                        if category.emoji.isEmpty { category.emoji = "🏷️" }
                        category.budget = max(0, Importer.amount(budget) ?? 0)
                        ledger.save(category); saved?(category); dismiss()
                    }.disabled(category.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("Move everything in “\(category.name)” to “\(target?.name ?? "")”?", isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }), titleVisibility: .visible) {
                Button("Move and remove “\(category.name)”") { if let t = target { ledger.merge(category, into: t) }; dismiss() }
            }
            .onAppear { if category.budget > 0 { budget = Keypad.plain(category.budget) } }
        }
    }
}
