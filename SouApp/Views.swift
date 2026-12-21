import SwiftUI
import Charts
import LocalAuthentication
import UniformTypeIdentifiers

// MARK: - App

extension Notification.Name { static let souQuickAction = Notification.Name("souQuickAction") }

enum QuickAction { static var pending: String? }

/// Home Screen quick actions (long-press the app icon): "Add expense" / "Add income".
final class SouAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickAction.pending = item.type }
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SouSceneDelegate.self
        return config
    }
}

final class SouSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        NotificationCenter.default.post(name: .souQuickAction, object: shortcutItem.type)
        completionHandler(true)
    }
}

@main
struct SouApp: App {
    @UIApplicationDelegateAdaptor(SouAppDelegate.self) private var appDelegate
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
            .onOpenURL { url in
                if url.scheme == "sou" {
                    // sou://add  ·  sou://add?type=income  (for Back Tap, Shortcuts, Siri)
                    let income = url.query?.contains("income") ?? false
                    ledger.tab = 0
                    ledger.quickAdd = income
                } else {
                    ledger.prepareImport(url: url)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .souQuickAction)) { n in
                handleQuickAction(n.object as? String)
            }
            .sheet(item: $ledger.pendingImport) { plan in
                ImportPreview(plan: plan).environmentObject(ledger)
            }
            .alert("CSV import", isPresented: Binding(get: { ledger.notice != nil }, set: { if !$0 { ledger.notice = nil } })) {
                Button("OK") { ledger.notice = nil }
            } message: {
                Text(ledger.notice ?? "")
            }
            .onAppear {
                if !didStart {
                    didStart = true
                    handleQuickAction(QuickAction.pending)
                    QuickAction.pending = nil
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

    private func handleQuickAction(_ type: String?) {
        guard let type = type else { return }
        ledger.tab = 0
        ledger.quickAdd = type.hasSuffix("income")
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
    @EnvironmentObject var ledger: Ledger
    var body: some View {
        TabView(selection: $ledger.tab) {
            HomeView().tabItem { Label("Home", systemImage: "house.fill") }.tag(0)
            StatsView().tabItem { Label("Insights", systemImage: "chart.bar.fill") }.tag(1)
            BudgetsView().tabItem { Label("Budgets", systemImage: "target") }.tag(2)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(3)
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
    var showDate = false
    var body: some View {
        let cat = ledger.category(t.categoryID)
        let refund = ledger.isRefund(t)
        HStack(spacing: 12) {
            Text(cat?.emoji ?? "💸")
                .font(.title3)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color(uiColor: .secondarySystemFill)))
            VStack(alignment: .leading, spacing: 2) {
                Text(t.note.isEmpty ? (cat?.name ?? "Uncategorized") : t.note)
                    .font(.body.weight(.medium)).lineLimit(1)
                HStack(spacing: 4) {
                    Text(cat?.name ?? "")
                    Text("·")
                    Text(showDate ? t.date.formatted(.dateTime.day().month(.abbreviated).year(.twoDigits)) : t.date.formatted(date: .omitted, time: .shortened))
                    if refund { Text("· refund").foregroundColor(incomeColor) }
                    if t.isExcluded { Text("· not counted").foregroundColor(.orange) }
                    if t.recurringID != nil { Image(systemName: "repeat") }
                }
                .font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(ledger.money(t.cents, signed: true, isIncome: t.isIncome))
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundColor(t.isIncome ? incomeColor : .primary)
                .strikethrough(t.isExcluded, color: .secondary)
                .opacity(t.isExcluded ? 0.6 : 1)
        }
    }
}

// MARK: - Entry (add / edit)

struct EntrySheet: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    let existing: Txn?
    var defaultDate: Date? = nil
    var startIncome = false
    @State private var excluded = false
    @State private var categoryTouched = false

    enum Mode: String, CaseIterable { case expense = "Expense", income = "Income", refund = "Refund" }
    @State private var mode: Mode = .expense
    private var isIncome: Bool { mode != .expense }
    /// Which categories to show: refunds go back into expense categories.
    private var incomeCats: Bool { mode == .income }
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
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: mode) { _ in
                    if ledger.category(categoryID)?.isIncome != incomeCats { pickDefaultCategory() }
                }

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

                if existing == nil && expr.isEmpty {
                    let quick = mode == .refund ? [] : ledger.frequent(income: isIncome)
                    if !quick.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quick) { q in
                                    Button {
                                        categoryID = q.categoryID
                                        note = q.note
                                        let v = Double(q.cents) / 100
                                        expr = q.cents % 100 == 0 ? String(Int(v)) : String(format: "%.2f", v)
                                        haptic()
                                    } label: {
                                        Text("\(ledger.category(q.categoryID)?.emoji ?? "") \(q.note.isEmpty ? "" : q.note + " · ")\(ledger.money(q.cents))")
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ledger.categories(income: incomeCats)) { c in
                            Button {
                                categoryID = c.id
                                categoryTouched = true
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

                TextField("Name (e.g. Tim Hortons, Rent, Salary)", text: $note)
                    .focused($noteFocused)
                    .submitLabel(.done)
                    .onChange(of: noteFocused) { focused in
                        if !focused { autoCategory() }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemFill)))
                if noteFocused {
                    let sugg = ledger.nameSuggestions(note)
                    if !sugg.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(sugg) { t in
                                Button { applySuggestion(t) } label: {
                                    HStack {
                                        Text(ledger.category(t.categoryID)?.emoji ?? "")
                                        Text(t.note).lineLimit(1)
                                        Spacer()
                                        Text(ledger.category(t.categoryID)?.name ?? "").font(.caption).foregroundColor(.secondary)
                                        Text(ledger.money(t.cents)).font(.caption).monospacedDigit().foregroundColor(.secondary)
                                    }
                                    .padding(.vertical, 8).padding(.horizontal, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .tertiarySystemFill)))
                    }
                }
                HStack {
                    Image(systemName: "calendar").foregroundColor(.secondary)
                    DatePicker("", selection: $date, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                    Spacer()
                    if !Calendar.current.isDateInToday(date) {
                        Button("Today") { date = Date() }.font(.caption.weight(.semibold))
                    }
                }

                Toggle(isOn: $excluded) {
                    Label("Don't count in totals", systemImage: "eye.slash")
                        .foregroundColor(.secondary)
                }
                .font(.subheadline)
                .tint(.orange)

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
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { noteFocused = false }.font(.body.weight(.semibold))
                }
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
            mode = !e.isIncome ? .expense : (ledger.isRefund(e) ? .refund : .income)
            categoryID = e.categoryID
            excluded = e.isExcluded
            note = e.note
            date = e.date
            let v = Double(e.cents) / 100
            expr = e.cents % 100 == 0 ? String(Int(v)) : String(format: "%.2f", v)
        } else {
            if startIncome { mode = .income }
            pickDefaultCategory()
            if let d = defaultDate, !Calendar.current.isDateInToday(d) {
                // Adding from a past/future day in Day view: keep that day, with the current time.
                let cal = Calendar.current
                let t = cal.dateComponents([.hour, .minute], from: Date())
                date = cal.date(bySettingHour: t.hour ?? 12, minute: t.minute ?? 0, second: 0, of: d) ?? d
            }
        }
    }

    /// A name you've used before brings back its category (like Copilot's rules), unless you picked one yourself.
    private func autoCategory() {
        guard existing == nil, !categoryTouched else { return }
        let n = note.trimmingCharacters(in: .whitespaces).lowercased()
        guard !n.isEmpty,
              let past = ledger.data.txns.filter({ $0.note.trimmingCharacters(in: .whitespaces).lowercased() == n })
                .max(by: { $0.date < $1.date }) else { return }
        mode = !past.isIncome ? .expense : (ledger.isRefund(past) ? .refund : .income)
        categoryID = past.categoryID
    }

    private func applySuggestion(_ t: Txn) {
        let refund = ledger.isRefund(t)
        mode = !t.isIncome ? .expense : (refund ? .refund : .income)
        categoryID = t.categoryID
        note = t.note
        if expr.isEmpty {
            let v = Double(t.cents) / 100
            expr = t.cents % 100 == 0 ? String(Int(v)) : String(format: "%.2f", v)
        }
        categoryTouched = true
        noteFocused = false
        haptic()
    }

    private func pickDefaultCategory() {
        if let e = existing, ledger.category(e.categoryID)?.isIncome == incomeCats { categoryID = e.categoryID; return }
        let key = incomeCats ? "lastIncomeCat" : "lastExpenseCat"
        let cats = ledger.categories(income: incomeCats)
        if let last = UserDefaults.standard.string(forKey: key), cats.contains(where: { $0.id == last }) {
            categoryID = last
        } else {
            categoryID = cats.first?.id ?? ""
        }
    }

    private func save() {
        guard cents > 0, !categoryID.isEmpty else { return }
        UserDefaults.standard.set(categoryID, forKey: incomeCats ? "lastIncomeCat" : "lastExpenseCat")
        let trimmed = note.trimmingCharacters(in: .whitespaces)
        if var e = existing {
            e.cents = cents
            e.isIncome = isIncome
            e.categoryID = categoryID
            e.note = trimmed
            e.date = date
            e.excluded = excluded ? true : nil
            ledger.upsert(e)
        } else if repeatFreq != .none {
            // The first occurrence is added now (or on its date); the next ones appear automatically.
            ledger.addRecurring(Recurring(cents: cents, isIncome: isIncome, categoryID: categoryID, note: trimmed,
                                          frequency: repeatFreq, nextDate: date))
        } else {
            var t = Txn(cents: cents, isIncome: isIncome, categoryID: categoryID, note: trimmed, date: date)
            t.excluded = excluded ? true : nil
            ledger.upsert(t)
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
                            NavigationLink {
                                CategoryDetail(category: item.cat, month: month)
                            } label: {
                                HStack {
                                    Text("\(item.cat.emoji) \(item.cat.name)")
                                    Spacer()
                                    if let d = vsAverage(item.cat, item.cents) {
                                        Text(d.text).font(.caption2.weight(.semibold)).foregroundColor(d.up ? expenseColor : incomeColor)
                                    }
                                    Text(pct(item.cents, of: tot.expense)).foregroundColor(.secondary).font(.caption)
                                    Text(ledger.money(item.cents)).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
                                }
                            }
                        }
                    }
                }

                let names = topNames(list)
                if !names.isEmpty {
                    Section("Where you spend most (by name)") {
                        ForEach(names, id: \.name) { n in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(n.name).lineLimit(1)
                                    Text("\(n.count)×").font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(ledger.money(n.cents)).monospacedDigit()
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

    /// Change vs the average of the previous 3 months (only shown when the gap is meaningful).
    private func vsAverage(_ cat: Category, _ cents: Int) -> (text: String, up: Bool)? {
        let prev = (1...3).map { i -> Int in
            ledger.spentByCategory(ledger.txns(inMonth: addMonths(month, -i)).filter { $0.categoryID == cat.id }).first?.1 ?? 0
        }
        let avg = Double(prev.reduce(0, +)) / 3
        guard avg >= 500 else { return nil }
        let change = (Double(cents) - avg) / avg * 100
        guard abs(change) >= 15 else { return nil }
        return (String(format: "%@%.0f%% vs avg", change > 0 ? "▲" : "▼", abs(change)), change > 0)
    }

    struct NameSum { let name: String; let count: Int; let cents: Int }

    /// Groups this month's expenses by name, merging small variations ("Tims - Iram" → "Tims").
    private func topNames(_ list: [Txn]) -> [NameSum] {
        var sums: [String: (String, Int, Int)] = [:]
        for t in list where !t.isIncome {
            let base = t.note.components(separatedBy: " - ").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !base.isEmpty else { continue }
            let k = base.lowercased()
            let cur = sums[k] ?? (base, 0, 0)
            sums[k] = (cur.0, cur.1 + 1, cur.2 + t.cents)
        }
        return sums.values.map { NameSum(name: $0.0, count: $0.1, cents: $0.2) }.sorted { $0.cents > $1.cents }.prefix(8).map { $0 }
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
    @State private var cleanupMessage: String?

    var body: some View {
        NavigationStack {
            let list = ledger.txns(inMonth: Date())
            let spent = Dictionary(uniqueKeysWithValues: ledger.spentByCategory(list).map { ($0.0.id, $0.1) })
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
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            let n = ledger.removeUnusedCategories()
                            cleanupMessage = n == 0 ? "Every category is in use." : "Removed \(n) unused categories."
                        } label: { Label("Remove unused categories", systemImage: "trash.slash") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .alert(cleanupMessage ?? "", isPresented: Binding(get: { cleanupMessage != nil }, set: { if !$0 { cleanupMessage = nil } })) {
                Button("OK") { cleanupMessage = nil }
            }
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
    @State private var mergeTarget: Category?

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
                if ledger.category(category.id) != nil {
                    Section {
                        Menu {
                            ForEach(ledger.categories(income: category.isIncome).filter { $0.id != category.id }) { c in
                                Button("\(c.emoji) \(c.name)") { mergeTarget = c }
                            }
                        } label: {
                            Label("Merge into another category…", systemImage: "arrow.triangle.merge")
                        }
                    } footer: {
                        Text("Moves all of this category's entries into the one you pick, then removes this one. Handy after an import (e.g. Transport → Car).")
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
            .confirmationDialog("Move every “\(category.name)” entry into “\(mergeTarget?.name ?? "")” and remove “\(category.name)”?",
                                isPresented: Binding(get: { mergeTarget != nil }, set: { if !$0 { mergeTarget = nil } }),
                                titleVisibility: .visible) {
                Button("Merge") {
                    if let t = mergeTarget { ledger.merge(category, into: t) }
                    mergeTarget = nil
                    dismiss()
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
                    NavigationLink {
                        RecurringView()
                    } label: {
                        HStack {
                            Label("Recurring entries", systemImage: "repeat")
                            Spacer()
                            Text("\(ledger.data.recurring.count)").foregroundColor(.secondary)
                        }
                    }
                    ReminderRow()
                } header: {
                    Text("Automation")
                }

                Section {
                    Button {
                        if let u = ledger.exportCSV() { exportFile = ExportFile(url: u) }
                    } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }
                    Button { FilePicker.shared.pick { url in ledger.prepareImport(url: url) } } label: { Label("Import CSV…", systemImage: "square.and.arrow.down") }
                    Button {
                        if let t = UIPasteboard.general.string, !t.isEmpty { ledger.prepareImport(text: t, name: "clipboard") }
                        else { message = "The clipboard is empty. Open the CSV (Files, Numbers, Notes), select all, copy, then tap this again." }
                    } label: { Label("Paste CSV from clipboard", systemImage: "doc.on.clipboard") }
                    NavigationLink { DuplicatesView() } label: { Label("Find duplicates", systemImage: "square.on.square.dashed") }
                } header: {
                    Text("Backup & CSV")
                } footer: {
                    Text("Import shows a preview first: you choose to add only the new rows or to replace all entries. Every row of a file becomes one entry, so real repeats are kept, and importing the same file twice never doubles anything. Export uses Fin's columns (Date, Name, Category, Amount).")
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
