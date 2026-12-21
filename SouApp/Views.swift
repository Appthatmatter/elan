import SwiftUI
import Charts
import LocalAuthentication
import UniformTypeIdentifiers

// MARK: - App

@main
struct SouApp: App {
    @StateObject private var ledger = Ledger()
    @Environment(\.scenePhase) private var phase
    @State private var locked = false
    @State private var didStart = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                MainTabs()
                if locked {
                    LockView { unlock() }
                }
            }
            .environmentObject(ledger)
            .onOpenURL { url in ledger.importFile(url) }
            .alert("CSV import", isPresented: Binding(get: { ledger.notice != nil }, set: { if !$0 { ledger.notice = nil } })) {
                Button("OK") { ledger.notice = nil }
            } message: {
                Text(ledger.notice ?? "")
            }
            .onAppear {
                if !didStart {
                    didStart = true
                    if ledger.data.settings.lock { locked = true; unlock() }
                }
            }
            .onChange(of: phase) { p in
                if p == .background && ledger.data.settings.lock { locked = true }
                if p == .active {
                    ledger.applyRecurring()
                    if locked { unlock() }
                }
            }
        }
    }

    private func unlock() {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { locked = false; return }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your finances") { ok, _ in
            DispatchQueue.main.async { if ok { locked = false } }
        }
    }
}

struct LockView: View {
    let unlock: () -> Void
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.system(size: 44)).foregroundColor(.accentColor)
                Text("Sou is locked").font(.title3.bold())
                Button("Unlock", action: unlock).buttonStyle(.borderedProminent)
            }
        }
    }
}

struct MainTabs: View {
    var body: some View {
        TabView {
            HomeView().tabItem { Label("Home", systemImage: "house.fill") }
            StatsView().tabItem { Label("Insights", systemImage: "chart.bar.fill") }
            BudgetsView().tabItem { Label("Budgets", systemImage: "target") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
    }
}

// MARK: - Shared bits

let incomeColor = Color(red: 0.09, green: 0.64, blue: 0.45)
let expenseColor = Color(red: 0.90, green: 0.30, blue: 0.30)

func monthTitle(_ d: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "LLLL" : "LLLL yyyy"
    return f.string(from: d)
}

func addMonths(_ d: Date, _ n: Int) -> Date {
    Ledger.monthStart(Calendar.current.date(byAdding: .month, value: n, to: d) ?? d)
}

struct MonthSwitcher: View {
    @Binding var month: Date
    var body: some View {
        HStack {
            Button { withAnimation { month = addMonths(month, -1) } } label: {
                Image(systemName: "chevron.left").padding(8)
            }
            Spacer()
            Text(monthTitle(month)).font(.headline)
            Spacer()
            Button { withAnimation { month = addMonths(month, 1) } } label: {
                Image(systemName: "chevron.right").padding(8)
            }
            .disabled(month >= Ledger.monthStart(Date()))
        }
        .buttonStyle(.plain)
    }
}

func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
    UIImpactFeedbackGenerator(style: style).impactOccurred()
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var month = Ledger.monthStart(Date())
    @State private var adding = false
    @State private var editing: Txn?
    @State private var search = ""

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                List {
                    if search.isEmpty {
                        Section {
                            MonthSwitcher(month: $month)
                            SummaryCard(month: month)
                        }
                    }
                    ForEach(groups) { g in
                        Section {
                            ForEach(g.items) { t in
                                TxnRow(t: t)
                                    .contentShape(Rectangle())
                                    .onTapGesture { editing = t }
                                    .swipeActions {
                                        Button(role: .destructive) { ledger.delete(t) } label: { Label("Delete", systemImage: "trash") }
                                    }
                                    .contextMenu {
                                        Button { duplicate(t) } label: { Label("Add again today", systemImage: "plus.square.on.square") }
                                        Button(role: .destructive) { ledger.delete(t) } label: { Label("Delete", systemImage: "trash") }
                                    }
                            }
                        } header: {
                            DayHeader(day: g.day, items: g.items)
                        }
                    }
                    if groups.isEmpty {
                        Text(search.isEmpty ? "Nothing here yet. Tap + to add your first expense or income." : "No results.")
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 30)
                            .listRowBackground(Color.clear)
                    }
                    Color.clear.frame(height: 70).listRowBackground(Color.clear)
                }
                .searchable(text: $search, prompt: "Search notes, categories, amounts")

                Button {
                    haptic(.medium)
                    adding = true
                } label: {
                    Image(systemName: "plus")
                        .font(.title.weight(.semibold))
                        .foregroundColor(.white)
                        .frame(width: 64, height: 64)
                        .background(Circle().fill(Color.accentColor))
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                }
                .padding(22)
            }
            .navigationTitle("Sou")
            .sheet(isPresented: $adding) { EntrySheet(existing: nil) }
            .sheet(item: $editing) { t in EntrySheet(existing: t) }
        }
    }

    private var filtered: [Txn] {
        if search.isEmpty { return ledger.txns(inMonth: month) }
        let q = search.lowercased()
        return ledger.data.txns.filter { t in
            t.note.lowercased().contains(q)
                || (ledger.category(t.categoryID)?.name.lowercased().contains(q) ?? false)
                || String(format: "%.2f", Double(t.cents) / 100).contains(q)
        }
        .sorted { $0.date > $1.date }
    }

    private var groups: [DayGroup] {
        Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.date) }
            .map { DayGroup(day: $0.key, items: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }
    }

    private func duplicate(_ t: Txn) {
        var c = t
        c.id = UUID().uuidString
        c.date = Date()
        c.recurringID = nil
        ledger.upsert(c)
        haptic()
    }
}

struct DayGroup: Identifiable {
    let day: Date
    let items: [Txn]
    var id: Date { day }
}

struct CatSum: Identifiable {
    let cat: Category
    let cents: Int
    var id: String { cat.id }
}

struct DayHeader: View {
    @EnvironmentObject var ledger: Ledger
    let day: Date
    let items: [Txn]
    var body: some View {
        let net = items.reduce(0) { $0 + ($1.isIncome ? $1.cents : -$1.cents) }
        HStack {
            Text(label)
            Spacer()
            Text(ledger.money(net)).monospacedDigit()
        }
        .font(.caption.weight(.semibold))
    }
    private var label: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        let f = DateFormatter()
        f.dateFormat = cal.isDate(day, equalTo: Date(), toGranularity: .year) ? "EEEE d MMMM" : "EEE d MMM yyyy"
        return f.string(from: day)
    }
}

struct TxnRow: View {
    @EnvironmentObject var ledger: Ledger
    let t: Txn
    var body: some View {
        let cat = ledger.category(t.categoryID)
        HStack(spacing: 12) {
            Text(cat?.emoji ?? "💸")
                .font(.title3)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color(uiColor: .secondarySystemFill)))
            VStack(alignment: .leading, spacing: 2) {
                Text(cat?.name ?? "Uncategorized").font(.body.weight(.medium))
                if !t.note.isEmpty {
                    Text(t.note).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if t.recurringID != nil {
                Image(systemName: "repeat").font(.caption).foregroundColor(.secondary)
            }
            Text(ledger.money(t.cents, signed: true, isIncome: t.isIncome))
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundColor(t.isIncome ? incomeColor : .primary)
        }
    }
}

struct SummaryCard: View {
    @EnvironmentObject var ledger: Ledger
    let month: Date

    var body: some View {
        let list = ledger.txns(inMonth: month)
        let tot = ledger.totals(list)
        let budget = ledger.totalBudget
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Balance this month").font(.caption).foregroundColor(.secondary)
                Text(ledger.money(tot.income - tot.expense))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(tot.income - tot.expense >= 0 ? incomeColor : expenseColor)
            }
            HStack {
                stat("Income", ledger.money(tot.income), incomeColor, "arrow.down.circle.fill")
                Spacer()
                stat("Spent", ledger.money(tot.expense), expenseColor, "arrow.up.circle.fill")
            }
            if budget > 0 {
                let frac = min(Double(tot.expense) / Double(budget), 1)
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: frac)
                        .tint(frac >= 1 ? expenseColor : (frac > 0.8 ? .orange : incomeColor))
                    HStack {
                        Text("\(ledger.money(max(budget - tot.expense, 0))) left of \(ledger.money(budget))")
                        Spacer()
                        if let safe = safePerDay(budget: budget, spent: tot.expense) {
                            Text("≈ \(ledger.money(safe))/day")
                        }
                    }
                    .font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func stat(_ title: String, _ value: String, _ color: Color, _ icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundColor(color)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption).foregroundColor(.secondary)
                Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
            }
        }
    }

    /// Safe-to-spend per day for the rest of the current month.
    private func safePerDay(budget: Int, spent: Int) -> Int? {
        let cal = Calendar.current
        guard cal.isDate(month, equalTo: Date(), toGranularity: .month),
              let range = cal.range(of: .day, in: .month, for: Date()) else { return nil }
        let daysLeft = range.count - cal.component(.day, from: Date()) + 1
        guard daysLeft > 0, budget > spent else { return nil }
        return (budget - spent) / daysLeft
    }
}

// MARK: - Entry (add / edit)

struct EntrySheet: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    let existing: Txn?

    @State private var isIncome = false
    @State private var expr = ""
    @State private var categoryID = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var repeatFreq: Frequency = .none
    @State private var loaded = false
    @FocusState private var noteFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("", selection: $isIncome) {
                    Text("Expense").tag(false)
                    Text("Income").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: isIncome) { _ in pickDefaultCategory() }

                VStack(spacing: 0) {
                    Text(amountDisplay)
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(isIncome ? incomeColor : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                    if expr.contains("+") || expr.contains("-") {
                        Text(expr).font(.caption).foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ledger.categories(income: isIncome)) { c in
                            Button {
                                categoryID = c.id
                                haptic()
                            } label: {
                                VStack(spacing: 2) {
                                    Text(c.emoji).font(.title2)
                                    Text(c.name).font(.caption2).lineLimit(1)
                                }
                                .frame(width: 74, height: 60)
                                .background(
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(categoryID == c.id ? Color.accentColor.opacity(0.22) : Color(uiColor: .secondarySystemFill))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(categoryID == c.id ? Color.accentColor : .clear, lineWidth: 2)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }

                HStack {
                    TextField("Note (optional)", text: $note)
                        .focused($noteFocused)
                        .submitLabel(.done)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemFill)))
                    DatePicker("", selection: $date, displayedComponents: .date)
                        .labelsHidden()
                }

                if existing == nil {
                    HStack {
                        Image(systemName: "repeat").foregroundColor(.secondary)
                        Text("Repeat").foregroundColor(.secondary)
                        Spacer()
                        Picker("Repeat", selection: $repeatFreq) {
                            ForEach(Frequency.allCases) { f in Text(f.rawValue).tag(f) }
                        }
                    }
                    .font(.subheadline)
                }

                if !noteFocused {
                    Keypad(expr: $expr)
                }

                Button(action: save) {
                    Text(existing == nil ? "Save" : "Save changes")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(cents <= 0 || categoryID.isEmpty)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
            .navigationTitle(existing == nil ? "New entry" : "Edit entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if let e = existing {
                    ToolbarItem(placement: .destructiveAction) {
                        Button(role: .destructive) {
                            ledger.delete(e)
                            dismiss()
                        } label: { Image(systemName: "trash") }
                    }
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.large])
    }

    private var cents: Int {
        // Supports quick sums like 12.50+8-3
        var total = 0.0
        var current = ""
        var sign = 1.0
        for ch in expr + "+" {
            if ch == "+" || ch == "-" {
                total += sign * (Double(current) ?? 0)
                current = ""
                sign = ch == "+" ? 1 : -1
            } else {
                current.append(ch)
            }
        }
        return Int((total * 100).rounded())
    }

    private var amountDisplay: String {
        ledger.money(max(cents, 0))
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let e = existing {
            isIncome = e.isIncome
            categoryID = e.categoryID
            note = e.note
            date = e.date
            let v = Double(e.cents) / 100
            expr = e.cents % 100 == 0 ? String(Int(v)) : String(format: "%.2f", v)
        } else {
            pickDefaultCategory()
        }
    }

    private func pickDefaultCategory() {
        if let e = existing, e.isIncome == isIncome { categoryID = e.categoryID; return }
        let key = isIncome ? "lastIncomeCat" : "lastExpenseCat"
        let cats = ledger.categories(income: isIncome)
        if let last = UserDefaults.standard.string(forKey: key), cats.contains(where: { $0.id == last }) {
            categoryID = last
        } else {
            categoryID = cats.first?.id ?? ""
        }
    }

    private func save() {
        guard cents > 0, !categoryID.isEmpty else { return }
        UserDefaults.standard.set(categoryID, forKey: isIncome ? "lastIncomeCat" : "lastExpenseCat")
        let trimmed = note.trimmingCharacters(in: .whitespaces)
        if var e = existing {
            e.cents = cents
            e.isIncome = isIncome
            e.categoryID = categoryID
            e.note = trimmed
            e.date = date
            ledger.upsert(e)
        } else if repeatFreq != .none {
            // The first occurrence is added now (or on its date); the next ones appear automatically.
            ledger.addRecurring(Recurring(cents: cents, isIncome: isIncome, categoryID: categoryID, note: trimmed,
                                          frequency: repeatFreq, nextDate: date))
        } else {
            ledger.upsert(Txn(cents: cents, isIncome: isIncome, categoryID: categoryID, note: trimmed, date: date))
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}

struct Keypad: View {
    @Binding var expr: String
    private let keys = [["1", "2", "3", "+"], ["4", "5", "6", "-"], ["7", "8", "9", "C"], [".", "0", "00", "⌫"]]

    var body: some View {
        VStack(spacing: 8) {
            ForEach(keys, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row, id: \.self) { k in
                        Button { tap(k) } label: {
                            Group {
                                if k == "⌫" { Image(systemName: "delete.left") } else { Text(k) }
                            }
                            .font(.title2.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(["+", "-", "C", "⌫"].contains(k) ? Color(uiColor: .tertiarySystemFill) : Color(uiColor: .secondarySystemFill))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func tap(_ k: String) {
        haptic(.soft)
        switch k {
        case "C": expr = ""
        case "⌫": if !expr.isEmpty { expr.removeLast() }
        case "+", "-":
            if expr.isEmpty { return }
            if let last = expr.last, last == "+" || last == "-" { expr.removeLast() }
            expr.append(k)
        case ".":
            let lastNumber = expr.split(whereSeparator: { $0 == "+" || $0 == "-" }).last.map(String.init) ?? ""
            if expr.last == "+" || expr.last == "-" || expr.isEmpty { expr.append("0.") }
            else if !lastNumber.contains(".") { expr.append(".") }
        default:
            let lastNumber = expr.split(whereSeparator: { $0 == "+" || $0 == "-" }).last.map(String.init) ?? ""
            let endsWithOp = expr.last == "+" || expr.last == "-"
            if !endsWithOp, let dot = lastNumber.firstIndex(of: "."), lastNumber[dot...].count > 2 { return }
            if expr.count < 24 { expr.append(k) }
        }
    }
}

// MARK: - Insights

struct StatsView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var month = Ledger.monthStart(Date())

    struct MonthPoint: Identifiable {
        let id = UUID()
        let month: String
        let kind: String
        let amount: Double
    }

    var body: some View {
        NavigationStack {
            List {
                Section { MonthSwitcher(month: $month) }

                let list = ledger.txns(inMonth: month)
                let byCat = ledger.spentByCategory(list).map { CatSum(cat: $0.0, cents: $0.1) }
                let tot = ledger.totals(list)

                Section("Where the money went") {
                    if byCat.isEmpty {
                        Text("No expenses this month.").foregroundColor(.secondary)
                    } else {
                        Chart(Array(byCat.prefix(8))) { item in
                            BarMark(x: .value("Amount", Double(item.cents) / 100),
                                    y: .value("Category", "\(item.cat.emoji) \(item.cat.name)"))
                                .foregroundStyle(Color.accentColor.gradient)
                                .cornerRadius(5)
                        }
                        .chartXAxis(.hidden)
                        .frame(height: CGFloat(min(byCat.count, 8)) * 36 + 10)

                        ForEach(byCat) { item in
                            HStack {
                                Text("\(item.cat.emoji) \(item.cat.name)")
                                Spacer()
                                Text(pct(item.cents, of: tot.expense)).foregroundColor(.secondary).font(.caption)
                                Text(ledger.money(item.cents)).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
                            }
                        }
                    }
                }

                Section("Last 6 months") {
                    Chart(history) { p in
                        BarMark(x: .value("Month", p.month), y: .value("Amount", p.amount))
                            .foregroundStyle(by: .value("Type", p.kind))
                            .position(by: .value("Type", p.kind))
                            .cornerRadius(4)
                    }
                    .chartForegroundStyleScale(["Income": incomeColor, "Spent": expenseColor])
                    .frame(height: 200)
                }

                Section("Numbers") {
                    row("Average spent per day", ledger.money(avgPerDay(tot.expense)))
                    row("Savings rate", tot.income > 0 ? pct(tot.income - tot.expense, of: tot.income) : "—")
                    if let big = list.filter({ !$0.isIncome }).max(by: { $0.cents < $1.cents }) {
                        row("Biggest expense", "\(ledger.category(big.categoryID)?.emoji ?? "") \(ledger.money(big.cents))")
                    }
                    row("Entries", "\(list.count)")
                    let prev = ledger.totals(ledger.txns(inMonth: addMonths(month, -1))).expense
                    if prev > 0 {
                        let change = Double(tot.expense - prev) / Double(prev) * 100
                        row("Spending vs last month", String(format: "%@%.0f%%", change >= 0 ? "+" : "", change))
                    }
                }
            }
            .navigationTitle("Insights")
        }
    }

    private var history: [MonthPoint] {
        let f = DateFormatter()
        f.dateFormat = "MMM"
        var out: [MonthPoint] = []
        for i in stride(from: 5, through: 0, by: -1) {
            let m = addMonths(month, -i)
            let t = ledger.totals(ledger.txns(inMonth: m))
            let label = f.string(from: m)
            out.append(MonthPoint(month: label, kind: "Income", amount: Double(t.income) / 100))
            out.append(MonthPoint(month: label, kind: "Spent", amount: Double(t.expense) / 100))
        }
        return out
    }

    private func avgPerDay(_ spent: Int) -> Int {
        let cal = Calendar.current
        let days: Int
        if cal.isDate(month, equalTo: Date(), toGranularity: .month) {
            days = cal.component(.day, from: Date())
        } else {
            days = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        }
        return days > 0 ? spent / days : spent
    }

    private func pct(_ part: Int, of whole: Int) -> String {
        guard whole > 0 else { return "—" }
        return String(format: "%.0f%%", Double(part) / Double(whole) * 100)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).monospacedDigit().foregroundColor(.secondary)
        }
    }
}

// MARK: - Budgets & categories

struct BudgetsView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var editing: Category?
    @State private var newIsIncome: Bool?

    var body: some View {
        NavigationStack {
            let list = ledger.txns(inMonth: Date())
            let spent = Dictionary(grouping: list.filter { !$0.isIncome }, by: { $0.categoryID }).mapValues { $0.reduce(0) { $0 + $1.cents } }
            List {
                Section {
                    Text("Tap a category to set a monthly budget, rename it or change its emoji. Your total budget powers the “left this month” bar and the safe-to-spend-per-day figure on Home.")
                        .font(.footnote).foregroundColor(.secondary)
                }
                Section("Expenses · \(monthTitle(Date()))") {
                    ForEach(ledger.categories(income: false)) { c in
                        Button { editing = c } label: { BudgetRow(c: c, spent: spent[c.id] ?? 0) }
                            .buttonStyle(.plain)
                    }
                    .onDelete { idx in delete(idx, income: false) }
                    Button { newIsIncome = false } label: { Label("Add expense category", systemImage: "plus") }
                }
                Section("Income") {
                    ForEach(ledger.categories(income: true)) { c in
                        Button { editing = c } label: { BudgetRow(c: c, spent: 0) }
                            .buttonStyle(.plain)
                    }
                    .onDelete { idx in delete(idx, income: true) }
                    Button { newIsIncome = true } label: { Label("Add income category", systemImage: "plus") }
                }
            }
            .navigationTitle("Budgets")
            .sheet(item: $editing) { c in CategoryEditor(category: c) }
            .sheet(isPresented: Binding(get: { newIsIncome != nil }, set: { if !$0 { newIsIncome = nil } })) {
                CategoryEditor(category: Category(name: "", emoji: newIsIncome == true ? "💰" : "🏷️", isIncome: newIsIncome ?? false))
            }
        }
    }

    private func delete(_ idx: IndexSet, income: Bool) {
        let cats = ledger.categories(income: income)
        guard cats.count > 1 else { return }
        for i in idx where i < cats.count { ledger.delete(cats[i]) }
    }
}

struct BudgetRow: View {
    @EnvironmentObject var ledger: Ledger
    let c: Category
    let spent: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(c.emoji)  \(c.name)")
                Spacer()
                if c.isIncome {
                    EmptyView()
                } else if c.budget > 0 {
                    Text("\(ledger.money(spent)) / \(ledger.money(c.budget))").font(.subheadline).monospacedDigit()
                        .foregroundColor(spent > c.budget ? expenseColor : .secondary)
                } else {
                    Text(spent > 0 ? ledger.money(spent) : "No budget").font(.subheadline).foregroundColor(.secondary)
                }
            }
            if !c.isIncome && c.budget > 0 {
                let frac = min(Double(spent) / Double(c.budget), 1)
                ProgressView(value: frac).tint(frac >= 1 ? expenseColor : (frac > 0.8 ? .orange : incomeColor))
            }
        }
        .contentShape(Rectangle())
    }
}

struct CategoryEditor: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    @State var category: Category
    @State private var budgetText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Category name", text: $category.name)
                }
                Section("Emoji") {
                    TextField("Emoji", text: $category.emoji)
                        .onChange(of: category.emoji) { v in
                            if v.count > 1, let last = v.last { category.emoji = String(last) }
                        }
                }
                if !category.isIncome {
                    Section {
                        TextField("0 = no budget", text: $budgetText).keyboardType(.decimalPad)
                    } header: {
                        Text("Monthly budget")
                    } footer: {
                        Text("Leave empty or 0 for no budget.")
                    }
                }
            }
            .navigationTitle(category.name.isEmpty ? "New category" : category.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        category.name = category.name.trimmingCharacters(in: .whitespaces)
                        if category.emoji.isEmpty { category.emoji = "🏷️" }
                        let v = Ledger.parseAmount(budgetText) ?? 0
                        category.budget = max(Int((v * 100).rounded()), 0)
                        ledger.upsert(category)
                        dismiss()
                    }
                    .disabled(category.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if category.budget > 0 { budgetText = String(format: "%.2f", Double(category.budget) / 100) }
            }
        }
    }
}

// MARK: - Settings

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct SettingsView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var exportFile: ExportFile?
    @State private var message: String?
    @State private var confirmErase = false

    private func importCSV(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let raw = try? Data(contentsOf: url) else { message = "Couldn't read “\(url.lastPathComponent)”."; return }
        importText(String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1) ?? "", name: url.lastPathComponent)
    }

    private func importClipboard() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            message = "The clipboard is empty. Open the CSV somewhere (Files, Numbers, Notes), select all, copy, then tap this again."
            return
        }
        importText(text, name: "clipboard")
    }

    private func importText(_ text: String, name: String) {
        let (added, skipped) = ledger.importCSV(text.replacingOccurrences(of: "\u{FEFF}", with: ""))
        message = added == 0 && skipped == 0
            ? "No rows found in \(name). The file needs a header row with at least Date and Amount columns."
            : "Imported \(added) entries from \(name)" + (skipped > 0 ? ", skipped \(skipped) (duplicates or unreadable rows)." : ".")
    }

    private let currencies = ["CAD", "USD", "EUR", "GBP", "INR", "AUD", "NZD", "CHF", "JPY", "CNY", "PKR", "BDT", "NGN", "PHP", "MXN", "BRL", "AED", "SAR", "ZAR", "SGD", "HKD", "KRW", "TRY", "SEK", "NOK", "DKK", "PLN"]

    var body: some View {
        NavigationStack {
            Form {
                Section("General") {
                    Picker("Currency", selection: Binding(get: { ledger.data.settings.currency },
                                                          set: { ledger.data.settings.currency = $0; ledger.save() })) {
                        ForEach(currencies, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Lock with Face ID / passcode", isOn: Binding(get: { ledger.data.settings.lock },
                                                                         set: { ledger.data.settings.lock = $0; ledger.save() }))
                }

                Section {
                    if ledger.data.recurring.isEmpty {
                        Text("None yet. When adding an entry, set “Repeat” for rent, salary, subscriptions…")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    ForEach(ledger.data.recurring) { r in
                        HStack {
                            Text(ledger.category(r.categoryID)?.emoji ?? "🔁")
                            VStack(alignment: .leading) {
                                Text(r.note.isEmpty ? (ledger.category(r.categoryID)?.name ?? "") : r.note)
                                Text("\(r.frequency.rawValue) · next \(r.nextDate.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(ledger.money(r.cents, signed: true, isIncome: r.isIncome)).monospacedDigit()
                        }
                    }
                    .onDelete { idx in
                        let items = idx.map { ledger.data.recurring[$0] }
                        items.forEach { ledger.deleteRecurring($0) }
                    }
                } header: {
                    Text("Repeating entries")
                } footer: {
                    Text("Swipe left to stop one. Entries already added stay.")
                }

                Section {
                    Button {
                        if let u = ledger.exportCSV() { exportFile = ExportFile(url: u) }
                    } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }
                    Button { FilePicker.shared.pick { url in importCSV(from: url) } } label: { Label("Import CSV", systemImage: "square.and.arrow.down") }
                    Button { importClipboard() } label: { Label("Paste CSV from clipboard", systemImage: "doc.on.clipboard") }
                } header: {
                    Text("Backup & CSV")
                } footer: {
                    Text("Export columns: Date, Type, Category, Amount, Note. Import accepts this format and most bank or app exports with a Date and Amount column (negative = expense). Duplicates are skipped, so importing twice is safe.")
                }

                Section {
                    Button("Erase all data", role: .destructive) { confirmErase = true }
                } footer: {
                    Text("Sou \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · no ads, no account, everything stays on this iPhone.")
                }
            }
            .navigationTitle("Settings")
            .sheet(item: $exportFile) { f in ShareSheet(url: f.url) }
            .alert("CSV import", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: {
                Text(message ?? "")
            }
            .confirmationDialog("Erase every entry, category and repeating entry? This can't be undone. Export a CSV first if unsure.",
                                isPresented: $confirmErase, titleVisibility: .visible) {
                Button("Erase everything", role: .destructive) { ledger.eraseAll() }
            }
        }
    }
}
