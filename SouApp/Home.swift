import SwiftUI
import Charts

// MARK: - Periods

enum PeriodKind: String, CaseIterable, Identifiable {
    case day = "Day", week = "Week", month = "Month", year = "Year"
    var id: String { rawValue }
}

struct PeriodRange {
    let kind: PeriodKind
    let start: Date
    let end: Date

    init(kind: PeriodKind, offset: Int) {
        self.kind = kind
        let cal = Calendar.current
        let now = Date()
        let s: Date
        let e: Date
        switch kind {
        case .day:
            s = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)) ?? now
            e = cal.date(byAdding: .day, value: 1, to: s) ?? s
        case .week:
            let w = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)
            s = cal.date(byAdding: .day, value: 7 * offset, to: w) ?? w
            e = cal.date(byAdding: .day, value: 7, to: s) ?? s
        case .month:
            s = cal.date(byAdding: .month, value: offset, to: Ledger.monthStart(now)) ?? now
            e = cal.date(byAdding: .month, value: 1, to: s) ?? s
        case .year:
            let y = cal.dateInterval(of: .year, for: now)?.start ?? now
            s = cal.date(byAdding: .year, value: offset, to: y) ?? y
            e = cal.date(byAdding: .year, value: 1, to: s) ?? s
        }
        start = s
        end = e
    }

    var title: String {
        let cal = Calendar.current
        let f = DateFormatter()
        let thisYear = cal.isDate(start, equalTo: Date(), toGranularity: .year)
        switch kind {
        case .day:
            if cal.isDateInToday(start) { return "Today" }
            if cal.isDateInYesterday(start) { return "Yesterday" }
            if cal.isDateInTomorrow(start) { return "Tomorrow" }
            f.dateFormat = thisYear ? "EEEE d MMMM" : "EEE d MMM yyyy"
            return f.string(from: start)
        case .week:
            f.dateFormat = thisYear ? "d MMM" : "d MMM yy"
            let last = cal.date(byAdding: .day, value: -1, to: end) ?? end
            return "\(f.string(from: start)) – \(f.string(from: last))"
        case .month:
            return monthTitle(start)
        case .year:
            f.dateFormat = "yyyy"
            return f.string(from: start)
        }
    }

    var subtitle: String? {
        guard kind == .day else { return nil }
        let cal = Calendar.current
        if cal.isDateInToday(start) || cal.isDateInYesterday(start) || cal.isDateInTomorrow(start) {
            let f = DateFormatter()
            f.dateFormat = "EEEE d MMMM"
            return f.string(from: start)
        }
        return nil
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var ledger: Ledger
    @AppStorage("homePeriod") private var kindRaw = PeriodKind.day.rawValue
    @State private var offset = 0
    @State private var forward = true
    @State private var adding = false
    @State private var editing: Txn?
    @State private var search = ""
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var confirmBulkDelete = false
    @State private var addIncome = false

    private var kind: PeriodKind { PeriodKind(rawValue: kindRaw) ?? .day }
    private var range: PeriodRange { PeriodRange(kind: kind, offset: offset) }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                VStack(spacing: 8) {
                    if search.isEmpty {
                        Picker("View", selection: Binding(get: { kind }, set: { k in
                            withAnimation { kindRaw = k.rawValue; offset = 0 }
                        })) {
                            ForEach(PeriodKind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)

                        header
                    }

                    ZStack {
                        content
                            .id("\(kindRaw)|\(offset)|\(search.isEmpty)")
                            .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                    }
                    .clipped()
                }

                if selecting {
                    bulkBar
                } else {
                HStack(alignment: .bottom) {
                    if let d = ledger.lastDeleted {
                        UndoToast(t: d)
                    }
                    Spacer()
                    Button {
                        haptic(.medium)
                        addIncome = false
                        adding = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.title.weight(.semibold))
                            .foregroundColor(.white)
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(Color.accentColor))
                            .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                }
            }
            .navigationTitle("Sou")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(selecting ? "Done" : "Select") {
                        withAnimation { selecting.toggle(); selected.removeAll() }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if selecting {
                        Button(selected.count == list.count && !list.isEmpty ? "None" : "All") {
                            selected = selected.count == list.count ? [] : Set(list.map { $0.id })
                        }
                    }
                }
            }
            .confirmationDialog("Delete \(selected.count) entries? This can't be undone.", isPresented: $confirmBulkDelete, titleVisibility: .visible) {
                Button("Delete \(selected.count)", role: .destructive) {
                    ledger.deleteMany(selected)
                    selected.removeAll()
                    selecting = false
                }
            }
            .onChange(of: ledger.quickAdd) { _ in openQuickAdd() }
            .onAppear { openQuickAdd() }
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Search all entries")
            .sheet(isPresented: $adding) {
                EntrySheet(existing: nil, defaultDate: kind == .day ? range.start : nil, startIncome: addIncome)
            }
            .sheet(item: $editing) { t in EntrySheet(existing: t) }
        }
    }

    private var header: some View {
        HStack {
            Button { step(-1) } label: { Image(systemName: "chevron.left").font(.headline).padding(10) }
            Spacer()
            VStack(spacing: 1) {
                Text(range.title).font(.headline)
                if let sub = range.subtitle { Text(sub).font(.caption).foregroundColor(.secondary) }
            }
            .onTapGesture { if offset != 0 { forward = offset < 0; withAnimation(.easeInOut(duration: 0.25)) { offset = 0 } } }
            Spacer()
            Button { step(1) } label: { Image(systemName: "chevron.right").font(.headline).padding(10) }
        }
        .padding(.horizontal, 6)
        .overlay(alignment: .trailing) {
            if offset != 0 {
                Button("Today") { forward = offset < 0; withAnimation(.easeInOut(duration: 0.25)) { offset = 0 } }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    .offset(x: -44)
            }
        }
    }

    private func openQuickAdd() {
        guard let income = ledger.quickAdd else { return }
        ledger.quickAdd = nil
        addIncome = income
        editing = nil
        adding = true
    }

    private var bulkBar: some View {
        HStack(spacing: 18) {
            Text("\(selected.count) selected").font(.subheadline.weight(.semibold))
            Spacer()
            Menu {
                ForEach(ledger.data.categories) { c in
                    Button("\(c.emoji) \(c.name)") { ledger.setCategory(selected, to: c.id); haptic() }
                }
            } label: { Label("Category", systemImage: "tag") }
            Menu {
                Button { ledger.setExcluded(selected, true); haptic() } label: { Label("Don't count in totals", systemImage: "eye.slash") }
                Button { ledger.setExcluded(selected, false); haptic() } label: { Label("Count in totals", systemImage: "eye") }
            } label: { Image(systemName: "eye.slash") }
            Button(role: .destructive) { confirmBulkDelete = true } label: { Image(systemName: "trash") }
        }
        .disabled(selected.isEmpty)
        .labelStyle(.iconOnly)
        .font(.title3)
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    private func step(_ n: Int) {
        haptic(.soft)
        forward = n > 0
        withAnimation(.easeInOut(duration: 0.25)) { offset += n }
    }

    private var list: [Txn] {
        if !search.isEmpty {
            let q = search.lowercased()
            return ledger.data.txns.filter { t in
                t.note.lowercased().contains(q)
                    || (ledger.category(t.categoryID)?.name.lowercased().contains(q) ?? false)
                    || String(format: "%.2f", Double(t.cents) / 100).contains(q)
            }
            .sorted { $0.date > $1.date }
        }
        return ledger.txns(from: range.start, to: range.end)
    }

    private var groups: [DayGroup] {
        Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.date) }
            .map { DayGroup(day: $0.key, items: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }
    }

    private var content: some View {
        let items = list
        return ScrollView {
            LazyVStack(spacing: 12) {
                if search.isEmpty {
                    PeriodSummary(range: range, items: items)
                    if offset == 0 && kind != .year { UpcomingCard() }
                    if kind == .month { SpendingPace(month: range.start) }
                    if kind == .month {
                        MonthCalendar(month: range.start, items: items) { day in jump(toDay: day) }
                    }
                    if kind == .year {
                        YearMonths(year: range.start) { m in jump(toMonth: m) }
                    }
                } else {
                    Text("\(items.count) results · \(ledger.money(items.reduce(0) { $0 + ($1.isIncome ? $1.cents : -$1.cents) }))")
                        .font(.caption).foregroundColor(.secondary)
                }

                if kind != .year || !search.isEmpty {
                    ForEach(kind == .day && search.isEmpty ? [] : groups) { g in
                        VStack(alignment: .leading, spacing: 0) {
                            DayHeader(day: g.day, items: g.items)
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)
                            rows(g.items)
                        }
                        .background(RoundedRectangle(cornerRadius: 16).fill(Color(uiColor: .secondarySystemGroupedBackground)))
                    }
                    if kind == .day && search.isEmpty && !items.isEmpty {
                        VStack(spacing: 0) { rows(items) }
                            .padding(.top, 4)
                            .background(RoundedRectangle(cornerRadius: 16).fill(Color(uiColor: .secondarySystemGroupedBackground)))
                    }
                    if items.isEmpty {
                        VStack(spacing: 6) {
                            Text(search.isEmpty ? "No entries" : "No results").font(.headline)
                            if search.isEmpty {
                                Text(kind == .day ? "Tap + to add one to this day. Swipe left or right to change day." :
                                        "Swipe left or right to move through \(kind.rawValue.lowercased())s.")
                                    .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                            }
                        }
                        .padding(.vertical, 30)
                    }
                }
                Color.clear.frame(height: 90)
            }
            .padding(.horizontal)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .simultaneousGesture(
            DragGesture(minimumDistance: 25).onEnded { v in
                guard search.isEmpty else { return }
                let dx = v.translation.width, dy = v.translation.height
                guard abs(dx) > 60, abs(dx) > abs(dy) * 1.6 else { return }
                step(dx < 0 ? 1 : -1)
            }
        )
    }

    private func rows(_ items: [Txn]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { i, t in
            VStack(spacing: 0) {
                if i > 0 { Divider().padding(.leading, 66) }
                HStack(spacing: 10) {
                    if selecting {
                        Image(systemName: selected.contains(t.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundColor(selected.contains(t.id) ? .accentColor : .secondary)
                    }
                    TxnRow(t: t)
                }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if selecting {
                            if selected.contains(t.id) { selected.remove(t.id) } else { selected.insert(t.id) }
                            haptic(.soft)
                        } else {
                            editing = t
                        }
                    }
                    .contextMenu {
                        Button { editing = t } label: { Label("Edit", systemImage: "pencil") }
                        Button { duplicate(t, sameDay: false) } label: { Label("Add again today", systemImage: "plus.square.on.square") }
                        Button { duplicate(t, sameDay: true) } label: { Label("Duplicate on this day", systemImage: "doc.on.doc") }
                        Button(role: .destructive) { withAnimation { ledger.delete(t) } } label: { Label("Delete", systemImage: "trash") }
                    }
            }
        }
    }

    private func duplicate(_ t: Txn, sameDay: Bool) {
        var c = t
        c.id = UUID().uuidString
        c.date = sameDay ? t.date : Date()
        c.recurringID = nil
        ledger.upsert(c)
        haptic()
    }

    private func jump(toDay day: Date) {
        let cal = Calendar.current
        let n = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: day)).day ?? 0
        forward = true
        withAnimation(.easeInOut(duration: 0.25)) { kindRaw = PeriodKind.day.rawValue; offset = n }
    }

    private func jump(toMonth m: Date) {
        let n = Calendar.current.dateComponents([.month], from: Ledger.monthStart(Date()), to: Ledger.monthStart(m)).month ?? 0
        forward = true
        withAnimation(.easeInOut(duration: 0.25)) { kindRaw = PeriodKind.month.rawValue; offset = n }
    }
}

struct UndoToast: View {
    @EnvironmentObject var ledger: Ledger
    let t: Txn
    var body: some View {
        HStack(spacing: 12) {
            Text("Deleted \(ledger.money(t.cents))").font(.subheadline)
            Button("Undo") {
                ledger.upsert(t)
                ledger.lastDeleted = nil
                haptic()
            }
            .font(.subheadline.weight(.bold))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Capsule().fill(Color(uiColor: .label).opacity(0.9)))
        .foregroundColor(Color(uiColor: .systemBackground))
        .padding(.bottom, 10)
        .task(id: t.id) {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if ledger.lastDeleted?.id == t.id { withAnimation { ledger.lastDeleted = nil } }
        }
    }
}

// MARK: - Summary

struct PeriodSummary: View {
    @EnvironmentObject var ledger: Ledger
    let range: PeriodRange
    let items: [Txn]

    var body: some View {
        let tot = ledger.totals(items)
        let net = tot.income - tot.expense
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(range.kind == .day ? "Spent" : "Balance").font(.caption).foregroundColor(.secondary)
                    Text(range.kind == .day ? ledger.money(tot.expense) : ledger.money(net))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(range.kind == .day ? .primary : (net >= 0 ? incomeColor : expenseColor))
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Label(ledger.money(tot.income), systemImage: "arrow.down.circle.fill")
                        .foregroundColor(incomeColor)
                    Label(ledger.money(tot.expense), systemImage: "arrow.up.circle.fill")
                        .foregroundColor(expenseColor)
                }
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            }
            budgetLine
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemGroupedBackground)))
    }

    @ViewBuilder private var budgetLine: some View {
        let budget = ledger.totalBudget
        if budget > 0 && (range.kind == .day || range.kind == .month) {
            let month = Ledger.monthStart(range.start)
            let spent = ledger.totals(ledger.txns(inMonth: month)).expense
            let frac = min(Double(spent) / Double(budget), 1)
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: frac)
                    .tint(frac >= 1 ? expenseColor : (frac > 0.8 ? .orange : incomeColor))
                HStack {
                    Text("\(monthTitle(month)): \(ledger.money(max(budget - spent, 0))) left of \(ledger.money(budget))")
                    Spacer()
                    if let safe = safePerDay(budget: budget, spent: spent, month: month) {
                        Text("≈ \(ledger.money(safe))/day")
                    }
                }
                .font(.caption).foregroundColor(.secondary)
            }
        }
    }

    private func safePerDay(budget: Int, spent: Int, month: Date) -> Int? {
        let cal = Calendar.current
        guard cal.isDate(month, equalTo: Date(), toGranularity: .month),
              let r = cal.range(of: .day, in: .month, for: Date()) else { return nil }
        let left = r.count - cal.component(.day, from: Date()) + 1
        guard left > 0, budget > spent else { return nil }
        return (budget - spent) / left
    }
}

// MARK: - Month calendar

struct MonthCalendar: View {
    @EnvironmentObject var ledger: Ledger
    let month: Date
    let items: [Txn]
    let onTap: (Date) -> Void

    var body: some View {
        let cal = Calendar.current
        let days = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        let firstWeekday = cal.component(.weekday, from: month)
        let lead = (firstWeekday - cal.firstWeekday + 7) % 7
        var spent: [Int: Int] = [:]
        var earned: [Int: Int] = [:]
        for t in items {
            let d = cal.component(.day, from: t.date)
            if t.isIncome { earned[d, default: 0] += t.cents } else { spent[d, default: 0] += t.cents }
        }
        let maxSpent = max(spent.values.max() ?? 1, 1)
        let symbols = Array(cal.veryShortWeekdaySymbols[(cal.firstWeekday - 1)...] + cal.veryShortWeekdaySymbols[..<(cal.firstWeekday - 1)])
        let cols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

        return VStack(spacing: 6) {
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    Text(symbols[i]).font(.caption2.weight(.semibold)).foregroundColor(.secondary)
                }
                ForEach(0..<(lead + days), id: \.self) { i in
                    if i < lead {
                        Color.clear.frame(height: 44)
                    } else {
                        let d = i - lead + 1
                        let date = cal.date(byAdding: .day, value: d - 1, to: month) ?? month
                        let s = spent[d] ?? 0
                        Button { onTap(date) } label: {
                            VStack(spacing: 1) {
                                Text("\(d)")
                                    .font(.caption.weight(cal.isDateInToday(date) ? .heavy : .regular))
                                    .foregroundColor(cal.isDateInToday(date) ? .accentColor : .primary)
                                Text(s > 0 ? compact(s) : (earned[d] != nil ? "+" : " "))
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(s > 0 ? expenseColor : incomeColor)
                                    .lineLimit(1).minimumScaleFactor(0.6)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 8)
                                .fill(expenseColor.opacity(s > 0 ? 0.08 + 0.35 * Double(s) / Double(maxSpent) : 0.0)))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .stroke(cal.isDateInToday(date) ? Color.accentColor : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text("Tap a day to open it. Darker = more spent.").font(.caption2).foregroundColor(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemGroupedBackground)))
    }

    private func compact(_ cents: Int) -> String {
        let v = Double(cents) / 100
        if v >= 1000 { return String(format: "%.1fk", v / 1000) }
        return String(format: "%.0f", v)
    }
}

// MARK: - Year by month

struct YearMonths: View {
    @EnvironmentObject var ledger: Ledger
    let year: Date
    let onTap: (Date) -> Void

    var body: some View {
        let cal = Calendar.current
        let months = (0..<12).compactMap { cal.date(byAdding: .month, value: $0, to: year) }
        let totals = months.map { ledger.totals(ledger.txns(inMonth: $0)) }
        let maxV = max(totals.map { max($0.income, $0.expense) }.max() ?? 1, 1)
        let f = DateFormatter()
        f.dateFormat = "MMMM"
        return VStack(spacing: 0) {
            ForEach(0..<12, id: \.self) { i in
                let t = totals[i]
                Button { onTap(months[i]) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(f.string(from: months[i])).font(.subheadline.weight(.medium))
                            Spacer()
                            Text(ledger.money(t.income - t.expense))
                                .font(.subheadline.weight(.semibold)).monospacedDigit()
                                .foregroundColor(t.income - t.expense >= 0 ? incomeColor : expenseColor)
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                        GeometryReader { g in
                            VStack(alignment: .leading, spacing: 2) {
                                Capsule().fill(incomeColor).frame(width: max(2, g.size.width * CGFloat(t.income) / CGFloat(maxV)), height: 4)
                                Capsule().fill(expenseColor).frame(width: max(2, g.size.width * CGFloat(t.expense) / CGFloat(maxV)), height: 4)
                            }
                        }
                        .frame(height: 10)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if i < 11 { Divider().padding(.leading, 14) }
            }
        }
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemGroupedBackground)))
    }
}

// MARK: - Recurring

struct RecurringView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var editing: Recurring?
    @State private var creating = false

    var body: some View {
        List {
            Section {
                Text("Rent, salary, subscriptions, phone bill… Sou adds each one automatically on its date, so you never have to type it again.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            if !ledger.data.recurring.isEmpty {
                let monthly = ledger.data.recurring.reduce(0) { (sum: Int, r: Recurring) -> Int in
                    let perMonth: Double
                    switch r.frequency {
                    case .daily: perMonth = 30.4
                    case .weekly: perMonth = 4.35
                    case .biweekly: perMonth = 2.17
                    case .monthly: perMonth = 1
                    case .quarterly: perMonth = 1.0 / 3
                    case .yearly: perMonth = 1.0 / 12
                    case .none: perMonth = 0
                    }
                    return sum + Int(Double(r.isIncome ? r.cents : -r.cents) * perMonth)
                }
                Section {
                    HStack {
                        Text("Net per month (approx.)")
                        Spacer()
                        Text(ledger.money(monthly)).monospacedDigit().foregroundColor(monthly >= 0 ? incomeColor : expenseColor)
                    }
                }
            }
            let found = ledger.detectedRecurring()
            if !found.isEmpty {
                Section {
                    ForEach(found) { d in
                        HStack {
                            Text(ledger.category(d.categoryID)?.emoji ?? "🔁").font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).lineLimit(1)
                                Text("\(d.frequency.rawValue) · \(d.count)× · last \(d.last.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(ledger.money(d.cents, signed: true, isIncome: d.isIncome)).monospacedDigit()
                                Button("Track") { withAnimation { ledger.track(d) }; haptic() }
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                } header: {
                    Text("Spotted in your history")
                } footer: {
                    Text("Regular payments found by name and timing. Tap Track to have Sou add them on their own from the next date. Past dates are never added.")
                }
            }
            Section {
                ForEach(ledger.data.recurring.sorted { $0.nextDate < $1.nextDate }) { r in
                    Button { editing = r } label: {
                        HStack {
                            Text(ledger.category(r.categoryID)?.emoji ?? "🔁").font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.note.isEmpty ? (ledger.category(r.categoryID)?.name ?? "") : r.note)
                                Text("\(r.frequency.rawValue) · next \(r.nextDate.formatted(date: .abbreviated, time: .omitted))"
                                     + (r.endDate.map { " · until \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(ledger.money(r.cents, signed: true, isIncome: r.isIncome))
                                .monospacedDigit().foregroundColor(r.isIncome ? incomeColor : .primary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { idx in
                    let sorted = ledger.data.recurring.sorted { $0.nextDate < $1.nextDate }
                    idx.map { sorted[$0] }.forEach { ledger.deleteRecurring($0) }
                }
                Button { creating = true } label: { Label("Add recurring entry", systemImage: "plus.circle.fill") }
            } footer: {
                Text("Swipe left to stop one; entries already added stay in your history.")
            }
        }
        .navigationTitle("Recurring")
        .sheet(item: $editing) { r in RecurringEditor(rec: r, isNew: false) }
        .sheet(isPresented: $creating) {
            RecurringEditor(rec: Recurring(cents: 0, isIncome: false,
                                           categoryID: ledger.categories(income: false).first?.id ?? "",
                                           note: "", frequency: .monthly, nextDate: Date()), isNew: true)
        }
    }
}

struct RecurringEditor: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    @State var rec: Recurring
    let isNew: Bool
    @State private var amountText = ""
    @State private var hasEnd = false
    @State private var end = Date()
    @State private var backfill = false
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Type", selection: $rec.isIncome) {
                    Text("Expense").tag(false)
                    Text("Income").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: rec.isIncome) { inc in
                    if ledger.category(rec.categoryID)?.isIncome != inc {
                        rec.categoryID = ledger.categories(income: inc).first?.id ?? ""
                    }
                }
                Section("Amount") {
                    TextField("0.00", text: $amountText).keyboardType(.decimalPad).font(.title2.weight(.semibold))
                }
                Section {
                    Picker("Category", selection: $rec.categoryID) {
                        ForEach(ledger.categories(income: rec.isIncome)) { c in Text("\(c.emoji) \(c.name)").tag(c.id) }
                    }
                    TextField("Note (e.g. Netflix, Rent)", text: $rec.note)
                }
                Section {
                    Picker("Repeats", selection: $rec.frequency) {
                        ForEach(Frequency.allCases.filter { $0 != .none }) { f in Text(f.rawValue).tag(f) }
                    }
                    DatePicker(isNew ? "First date" : "Next date", selection: $rec.nextDate, displayedComponents: .date)
                    if rec.nextDate < Calendar.current.startOfDay(for: Date()) {
                        Toggle("Also add the past dates", isOn: $backfill)
                    }
                    Toggle("Ends", isOn: $hasEnd)
                    if hasEnd {
                        DatePicker("Last date", selection: $end, in: rec.nextDate..., displayedComponents: .date)
                    }
                } footer: {
                    Text(rec.nextDate < Calendar.current.startOfDay(for: Date())
                         ? (backfill ? "Every date from \(rec.nextDate.formatted(date: .abbreviated, time: .omitted)) until today will be added now." :
                            "Past dates are skipped (they're probably already in your history); it starts from the next date after today.")
                         : "It's added automatically on each date.")
                }
                if !isNew {
                    Section {
                        Button("Stop this recurring entry", role: .destructive) { confirmStop = true }
                    }
                }
            }
            .navigationTitle(isNew ? "New recurring" : "Edit recurring")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        rec.cents = max(0, Int(((Ledger.parseAmount(amountText) ?? 0) * 100).rounded()))
                        rec.endDate = hasEnd ? end : nil
                        ledger.upsertRecurring(rec, backfill: backfill)
                        dismiss()
                    }
                    .disabled((Ledger.parseAmount(amountText) ?? 0) <= 0 || rec.categoryID.isEmpty)
                }
            }
            .confirmationDialog("Stop “\(rec.note.isEmpty ? (ledger.category(rec.categoryID)?.name ?? "") : rec.note)”?",
                                isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop, keep its \(ledger.entriesCount(of: rec)) entries") { ledger.deleteRecurring(rec); dismiss() }
                Button("Stop and delete its \(ledger.entriesCount(of: rec)) entries", role: .destructive) {
                    ledger.deleteRecurring(rec, removeEntries: true); dismiss()
                }
            }
            .onAppear {
                if rec.cents > 0 { amountText = String(format: "%.2f", Double(rec.cents) / 100) }
                if let e = rec.endDate { hasEnd = true; end = e }
                if rec.frequency == .none { rec.frequency = .monthly }
            }
        }
    }
}

// MARK: - Reminder settings row

struct ReminderRow: View {
    @EnvironmentObject var ledger: Ledger

    var body: some View {
        let on = Binding<Bool>(
            get: { ledger.data.settings.reminderHour != nil },
            set: { v in
                ledger.data.settings.reminderHour = v ? 21 : nil
                ledger.data.settings.reminderMinute = v ? 0 : nil
                ledger.save()
                ledger.scheduleReminder()
            })
        let time = Binding<Date>(
            get: {
                Calendar.current.date(bySettingHour: ledger.data.settings.reminderHour ?? 21,
                                      minute: ledger.data.settings.reminderMinute ?? 0, second: 0, of: Date()) ?? Date()
            },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                ledger.data.settings.reminderHour = c.hour
                ledger.data.settings.reminderMinute = c.minute
                ledger.save()
                ledger.scheduleReminder()
            })
        Toggle("Daily reminder to log spending", isOn: on)
        if ledger.data.settings.reminderHour != nil {
            DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
        }
    }
}

// MARK: - Category detail (from Insights)

struct CategoryDetail: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    let category: Category
    let month: Date
    @State private var editing: Txn?

    struct Point: Identifiable { let id = UUID(); let label: String; let amount: Double }

    var body: some View {
        let items = ledger.txns(inMonth: month).filter { $0.categoryID == category.id }
        let net = ledger.spentByCategory(items).first?.1 ?? 0
        List {
            Section {
                HStack {
                    Text("\(monthTitle(month)) total")
                    Spacer()
                    Text(ledger.money(net)).font(.headline).monospacedDigit()
                }
                if category.budget > 0 {
                    ProgressView(value: min(Double(net) / Double(category.budget), 1))
                        .tint(net > category.budget ? expenseColor : incomeColor)
                    Text("Budget \(ledger.money(category.budget))").font(.caption).foregroundColor(.secondary)
                }
                Chart(trend) { p in
                    BarMark(x: .value("Month", p.label), y: .value("Amount", p.amount))
                        .foregroundStyle(Color.accentColor.gradient)
                        .cornerRadius(4)
                }
                .frame(height: 140)
            }
            Section("\(items.count) entries") {
                ForEach(items) { t in
                    TxnRow(t: t, showDate: true)
                        .contentShape(Rectangle())
                        .onTapGesture { editing = t }
                }
            }
        }
        .navigationTitle("\(category.emoji) \(category.name)")
        .sheet(item: $editing) { t in EntrySheet(existing: t) }
    }

    private var trend: [Point] {
        let f = DateFormatter()
        f.dateFormat = "MMM"
        return stride(from: 5, through: 0, by: -1).map { i in
            let m = addMonths(month, -i)
            let v = ledger.spentByCategory(ledger.txns(inMonth: m).filter { $0.categoryID == category.id }).first?.1 ?? 0
            return Point(label: f.string(from: m), amount: Double(v) / 100)
        }
    }
}

// MARK: - Upcoming bills (Home)

struct UpcomingCard: View {
    @EnvironmentObject var ledger: Ledger

    var body: some View {
        let items = ledger.upcoming(days: 7)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Coming up this week").font(.subheadline.weight(.semibold))
                    Spacer()
                    let out = items.filter { !$0.isIncome }.reduce(0) { $0 + $1.cents }
                    if out > 0 { Text("−\(ledger.money(out))").font(.subheadline).monospacedDigit().foregroundColor(.secondary) }
                }
                ForEach(items) { r in
                    HStack {
                        Text(ledger.category(r.categoryID)?.emoji ?? "🔁")
                        Text(r.note.isEmpty ? (ledger.category(r.categoryID)?.name ?? "") : r.note).lineLimit(1)
                        Spacer()
                        Text(r.nextDate.formatted(.dateTime.weekday(.abbreviated).day())).font(.caption).foregroundColor(.secondary)
                        Text(ledger.money(r.cents, signed: true, isIncome: r.isIncome)).monospacedDigit()
                            .foregroundColor(r.isIncome ? incomeColor : .primary)
                    }
                    .font(.subheadline)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemGroupedBackground)))
        }
    }
}

// MARK: - Spending pace (Month view): this month vs last month, day by day

struct SpendingPace: View {
    @EnvironmentObject var ledger: Ledger
    let month: Date

    struct P: Identifiable {
        let id = UUID()
        let day: Int
        let amount: Double
        let series: String
    }

    var body: some View {
        let cal = Calendar.current
        let isCurrent = cal.isDate(month, equalTo: Date(), toGranularity: .month)
        let today = cal.component(.day, from: Date())
        let this = cumulative(month, upTo: isCurrent ? today : nil)
        let last = cumulative(addMonths(month, -1), upTo: nil)
        let pts = this.enumerated().map { P(day: $0.offset + 1, amount: Double($0.element) / 100, series: "This month") }
            + last.enumerated().map { P(day: $0.offset + 1, amount: Double($0.element) / 100, series: "Last month") }
        let at = min(this.count, last.count)
        let diff = at > 0 ? this[at - 1] - last[at - 1] : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Spending pace").font(.subheadline.weight(.semibold))
                Spacer()
                if at > 0 && last.contains(where: { $0 > 0 }) {
                    Text(diff > 0 ? "\(ledger.money(diff)) more than last month" : "\(ledger.money(-diff)) less than last month")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(diff > 0 ? expenseColor : incomeColor)
                }
            }
            Chart(pts) { p in
                LineMark(x: .value("Day", p.day), y: .value("Spent", p.amount))
                    .foregroundStyle(by: .value("Month", p.series))
                    .interpolationMethod(.monotone)
            }
            .chartForegroundStyleScale(["This month": Color.accentColor, "Last month": Color.gray.opacity(0.5)])
            .chartLegend(position: .bottom)
            .frame(height: 150)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemGroupedBackground)))
    }

    /// Running total of spending (refunds subtracted, excluded entries ignored) for each day of a month.
    private func cumulative(_ m: Date, upTo: Int?) -> [Int] {
        let cal = Calendar.current
        let days = upTo ?? (cal.range(of: .day, in: .month, for: m)?.count ?? 30)
        let items = ledger.txns(inMonth: m)
        var perDay = Array(repeating: 0, count: days + 1)
        for t in items {
            let d = cal.component(.day, from: t.date)
            guard d <= days else { continue }
            perDay[d] += ledger.totals([t]).expense
        }
        var run = 0
        return (1...max(days, 1)).map { d in run += perDay[min(d, days)]; return run }
    }
}
