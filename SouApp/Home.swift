import SwiftUI

enum PeriodKind: String, CaseIterable, Identifiable {
    case day = "Day", week = "Week", month = "Month", year = "Year"
    var id: String { rawValue }
}

struct Period: Equatable {
    let kind: PeriodKind
    let start: Date
    let end: Date

    init(_ kind: PeriodKind, containing d: Date) {
        let c = Calendar.current
        self.kind = kind
        let unit: Calendar.Component = kind == .day ? .day : kind == .week ? .weekOfYear : kind == .month ? .month : .year
        let i = c.dateInterval(of: unit, for: d) ?? DateInterval(start: d, duration: 86_400)
        start = i.start; end = i.end
    }
    func moved(_ n: Int) -> Period {
        let c = Calendar.current
        let mid = kind == .day ? c.date(byAdding: .day, value: n, to: start) : kind == .week ? c.date(byAdding: .day, value: 7 * n, to: start)
            : kind == .month ? c.date(byAdding: .month, value: n, to: start) : c.date(byAdding: .year, value: n, to: start)
        return Period(kind, containing: (mid ?? start).addingTimeInterval(7200))
    }
    var isNow: Bool { start <= Date() && Date() < end }

    var title: String {
        let c = Calendar.current, f = DateFormatter(), thisYear = c.isDate(start, equalTo: Date(), toGranularity: .year)
        switch kind {
        case .day: return dayTitle(start)
        case .week:
            if isNow { return "This week" }
            f.setLocalizedDateFormatFromTemplate(thisYear ? "d MMM" : "d MMM yy")
            return "\(f.string(from: start)) – \(f.string(from: end.addingTimeInterval(-3600)))"
        case .month: return monthTitle(start)
        case .year: f.dateFormat = "yyyy"; return f.string(from: start)
        }
    }
    var subtitle: String? {
        let f = DateFormatter()
        switch kind {
        case .day where Calendar.current.isDateInToday(start) || Calendar.current.isDateInYesterday(start): f.setLocalizedDateFormatFromTemplate("EEEE d MMMM"); return f.string(from: start)
        case .week where isNow: f.setLocalizedDateFormatFromTemplate("d MMM"); return "\(f.string(from: start)) – \(f.string(from: end.addingTimeInterval(-3600)))"
        default: return nil
        }
    }
}

struct DayGroup: Identifiable { let day: Date; let items: [Txn]; var id: Date { day } }

func byDay(_ list: [Txn]) -> [DayGroup] {
    var out: [DayGroup] = [], cur: [Txn] = [], day: Date?
    for t in list {
        let d = Calendar.current.startOfDay(for: t.date)
        if d != day { if let day { out.append(DayGroup(day: day, items: cur)) }; cur = []; day = d }
        cur.append(t)
    }
    if let day { out.append(DayGroup(day: day, items: cur)) }
    return out
}

struct HomeView: View {
    @EnvironmentObject var ledger: Ledger
    @AppStorage("homePeriod2") private var kindRaw = PeriodKind.month.rawValue
    @State private var anchor = Date()
    @State private var forward = true
    @State private var sheet: EntryRequest?
    @State private var show = Show.all
    @State private var calendar = false
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var confirmDelete = false
    @State private var searching = false
    @State private var showCopies = false
    /// Tapping a category shows only its entries.
    @State private var onlyCategory: String?
    @State private var allCategories = false

    enum Show { case all, out, `in` }
    struct EntryRequest: Identifiable { let id = UUID(); var existing: Txn?; var day: Date?; var income = false; var template: Txn? }

    private var kind: PeriodKind { PeriodKind(rawValue: kindRaw) ?? .month }
    private var period: Period { Period(kind, containing: anchor) }

    var body: some View {
        NavigationStack {
            Group { if ledger.data.txns.isEmpty { Welcome { sheet = EntryRequest() } } else { main } }
                .background(Look.page.ignoresSafeArea())
                .navigationTitle("Sou").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        if !ledger.data.txns.isEmpty { Button(selecting ? "Done" : "Select") { withAnimation { selecting.toggle(); selected = [] } } }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        if selecting { Button("All") { let ids = Set(list.map(\.id)); selected = selected == ids ? [] : ids } }
                        else if !ledger.data.txns.isEmpty { Button { searching = true } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel("Search").accessibilityIdentifier("search") }
                    }
                }
                .navigationDestination(isPresented: $searching) { SearchView() }
        }
        .sheet(item: $sheet) { r in EntrySheet(existing: r.existing, day: r.day, income: r.income, template: r.template) }
        .confirmationDialog("Delete \(selected.count) entries?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete \(selected.count)", role: .destructive) { ledger.delete(selected); selected = []; selecting = false }
        }
        .sheet(isPresented: $showCopies) { CopiesView() }
        .task(id: ledger.quickAdd) { await openQuick() }
    }

    /// Runs when Home appears and each time a link, a shortcut or a quick action asks for a new entry.
    private func openQuick() async {
        guard let i = ledger.quickAdd else { return }
        Incoming.trace("home sees it")
        searching = false
        if sheet != nil { sheet = nil; try? await Task.sleep(nanoseconds: 600_000_000) }
        sheet = EntryRequest(income: i)
        ledger.quickAdd = nil
    }

    private var list: [Txn] {
        let l = ledger.txns(from: period.start, to: period.end)
        switch show { case .all: return l; case .out: return l.filter { !$0.isIncome || $0.isRefund }; case .in: return l.filter { $0.isIncome && !$0.isRefund } }
    }

    private var main: some View {
        VStack(spacing: 6) {
            Picker("Period", selection: Binding(get: { kind }, set: { k in if period.isNow { anchor = Date() }; kindRaw = k.rawValue })) {
                ForEach(PeriodKind.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 4)
            Stepper2(title: period.title, sub: period.subtitle ?? (period.isNow ? nil : "Tap to go back to now"), canGoOn: period.moved(1).start < Date().addingTimeInterval(400 * 86_400), step: step) { go(to: Date()) }
                .padding(.horizontal, 6)
            ZStack(alignment: .bottom) {
                page.id("\(kindRaw)\(period.start.timeIntervalSince1970)")
                    .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading), removal: .move(edge: forward ? .leading : .trailing)))
                if selecting { bulkBar }
            }.clipped()
            // Its own row, so it never covers a name or an amount.
            if !selecting {
                Button { haptic(.medium); sheet = EntryRequest(day: kind == .day ? period.start : nil) } label: {
                    Label("Add", systemImage: "plus").font(.headline).foregroundColor(.white).frame(maxWidth: .infinity, minHeight: 48)
                        .background(Look.accent(ledger), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(.horizontal, 16).padding(.bottom, 8).accessibilityLabel("Add entry").accessibilityIdentifier("add")
            }
        }
    }

    private var page: some View {
        let all = ledger.txns(from: period.start, to: period.end)
        let picked = onlyCategory.flatMap { id in all.contains { $0.categoryID == id } ? id : nil }
        let items = picked == nil ? list : list.filter { $0.categoryID == picked }
        return ScrollView {
            LazyVStack(spacing: 12) {
                summary(all)
                copiesCard
                ReviewCard { sheet = EntryRequest(existing: $0) }
                categoriesCard(all, picked)
                if period.isNow, show == .all, picked == nil { UpcomingCard() }
                if kind == .month { calendarCard(all) }
                if kind == .year {
                    YearMonths(year: period.start) { m in kindRaw = PeriodKind.month.rawValue; go(to: m) }
                } else if items.isEmpty {
                    Text(show == .all ? "Nothing here. Tap Add to start." : "None in this period.").foregroundStyle(.secondary).padding(.vertical, 40)
                } else {
                    ForEach(byDay(items)) { g in group(g) }
                }
                Color.clear.frame(height: selecting ? 84 : 8)
            }.padding(.horizontal, 16).padding(.top, 4)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            let x = v.translation.width, y = v.translation.height
            if abs(x) > 70, abs(x) > abs(y) * 1.8 { step(x < 0 ? 1 : -1) }
        })
    }

    private func step(_ n: Int) { let p = period.moved(n); forward = n > 0; haptic(.soft); withAnimation(.easeOut(duration: 0.22)) { anchor = p.isNow ? Date() : p.start.addingTimeInterval(3600) } }
    private func go(to d: Date) { forward = d > anchor; withAnimation(.easeOut(duration: 0.22)) { anchor = d } }

    @ViewBuilder private var copiesCard: some View {
        let g = ledger.copies + ledger.maybeCopies
        if !g.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(g.count == 1 ? "1 payment may be in here twice" : "\(g.count) payments may be in here twice").font(.headline)
                Text("Same minute, same amount, same name.").font(.subheadline).foregroundStyle(.secondary)
                Button { showCopies = true } label: { Text("Check and remove").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 28) }.buttonStyle(.borderedProminent).accessibilityIdentifier("copies")
            }.frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }

    // MARK: Categories

    /// Where the money went, biggest first, as in Fin.
    @ViewBuilder private func categoriesCard(_ all: [Txn], _ picked: String?) -> some View {
        let sums = ledger.byCategory(all, income: show == .in), top = max(1, sums.first?.cents ?? 1)
        let shown = sums.filter { picked == nil || $0.cat.id == picked }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Categories").font(.headline)
                    Spacer()
                    if picked != nil { Button("Show all") { withAnimation { onlyCategory = nil } }.font(.subheadline) }
                    else if shown.count > 3 { Button(allCategories ? "Less" : "All \(shown.count)") { withAnimation { allCategories.toggle() } }.font(.subheadline) }
                }
                ForEach(allCategories || picked != nil ? shown : Array(shown.prefix(3))) { s in
                    Button { haptic(.soft); withAnimation { onlyCategory = picked == nil ? s.cat.id : nil } } label: {
                        HStack(spacing: 12) {
                            Text(s.cat.emoji).font(.title3).frame(width: 38, height: 38).background(ledger.color(s.cat).opacity(0.22), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            VStack(spacing: 6) {
                                HStack { Text(s.cat.name).lineLimit(1); Spacer(minLength: 6); Text(ledger.money(s.cents)).monospacedDigit().fixedSize() }.font(.subheadline.weight(.medium))
                                Bar(value: Double(s.cents) / Double(top), color: ledger.color(s.cat))
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("home-category").accessibilityHint(picked == nil ? "Shows only this category" : "Shows everything again")
                }
            }.card()
        }
    }

    // MARK: Summary

    private func summary(_ all: [Txn]) -> some View {
        let t = Ledger.totals(all), net = t.income - t.expense, day = kind == .day
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day ? "Spent" : "Balance").font(.subheadline).foregroundStyle(.secondary)
                Text(ledger.money(day ? t.expense : net, sign: !day)).font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(day ? Color.primary : net < 0 ? Look.over : Look.income).accessibilityIdentifier("headline")
            }
            HStack(spacing: 10) {
                side("In", t.income, "arrow.down.left", Look.income, .in)
                side("Out", t.expense, "arrow.up.right", .primary, .out)
            }
            budgetLine
        }.card()
    }

    private func side(_ title: String, _ cents: Int, _ icon: String, _ color: Color, _ s: Show) -> some View {
        let on = show == s
        return Button { withAnimation { show = on ? .all : s }; haptic(.soft) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.footnote.weight(.bold)).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Text(ledger.money(cents)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.primary.opacity(on ? 0.13 : 0.05), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain).accessibilityHint(on ? "Shows everything again" : "Shows only these")
    }

    @ViewBuilder private var budgetLine: some View {
        let b = ledger.budget
        if b > 0, kind == .month || (kind == .day && period.isNow) {
            let spent = Ledger.totals(ledger.txns(inMonth: period.start)).expense, left = b - spent, c = Calendar.current
            VStack(alignment: .leading, spacing: 6) {
                Bar(value: Double(spent) / Double(b), color: left < 0 ? Look.over : spent > b * 85 / 100 ? Look.warn : Look.accent(ledger))
                HStack {
                    Text(left < 0 ? "\(ledger.money(-left)) over budget" : "\(ledger.money(left)) left of \(ledger.round(b))")
                    Spacer()
                    if left > 0, Period(.month, containing: Date()).start == Period(.month, containing: period.start).start {
                        let days = (c.range(of: .day, in: .month, for: Date())?.count ?? 30) - c.component(.day, from: Date()) + 1
                        Text("\(ledger.money(left / max(1, days))) a day")
                    }
                }.font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    // MARK: Calendar

    private func calendarCard(_ all: [Txn]) -> some View {
        VStack(spacing: 10) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { calendar.toggle() } } label: {
                HStack { Label("Calendar", systemImage: "calendar").font(.subheadline.weight(.medium)); Spacer(); Image(systemName: calendar ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("calendar")
            if calendar { MonthGrid(month: period.start, items: all) { d in kindRaw = PeriodKind.day.rawValue; go(to: d.addingTimeInterval(3600)) } }
        }.card(14)
    }

    // MARK: Rows

    private func group(_ g: DayGroup) -> some View {
        let t = Ledger.totals(g.items)
        return VStack(alignment: .leading, spacing: 0) {
            if kind != .day {
                HStack {
                    Text(dayTitle(g.day))
                    Spacer()
                    Text(ledger.money(t.income - t.expense, sign: true)).monospacedDigit()
                }.font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 2)
            }
            ForEach(g.items) { x in
                HStack(spacing: 10) {
                    if selecting { Image(systemName: selected.contains(x.id) ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(selected.contains(x.id) ? Look.accent(ledger) : .secondary) }
                    TxnRow(t: x)
                }
                .padding(.horizontal, 14).padding(.vertical, 9).contentShape(Rectangle())
                .onTapGesture {
                    if selecting { if selected.remove(x.id) == nil { selected.insert(x.id) }; haptic(.soft) } else { sheet = EntryRequest(existing: x) }
                }
                .contextMenu { if !selecting { RowMenu(t: x, edit: { sheet = EntryRequest(existing: x) }) } }
                .accessibilityAddTraits(.isButton).accessibilityIdentifier("row")
                if x.id != g.items.last?.id { Divider().padding(.leading, 66) }
            }
        }
        .padding(.bottom, 3).background(Look.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var bulkBar: some View {
        HStack(spacing: 22) {
            Text("\(selected.count)").font(.headline).monospacedDigit()
            Spacer()
            Menu { ForEach(ledger.data.categories) { c in Button("\(c.emoji) \(c.name)") { ledger.edit(selected, "Moved \(selected.count) to \(c.name)") { $0.categoryID = c.id }; selecting = false } } } label: { Image(systemName: "tag") }.accessibilityLabel("Category")
            Menu {
                Button("Don't count") { ledger.edit(selected, "\(selected.count) not counted") { $0.excluded = true }; selecting = false }
                Button("Count") { ledger.edit(selected, "\(selected.count) counted") { $0.excluded = nil }; selecting = false }
            } label: { Image(systemName: "eye.slash") }.accessibilityLabel("Counting")
            Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }.accessibilityLabel("Delete")
        }
        .font(.title3).disabled(selected.isEmpty).padding(.horizontal, 22).padding(.vertical, 15).background(.regularMaterial, in: Capsule()).padding(16)
    }
}

/// Long-press on any entry.
struct RowMenu: View {
    @EnvironmentObject var ledger: Ledger
    let t: Txn
    let edit: () -> Void
    var body: some View {
        Button(action: edit) { Label("Edit", systemImage: "pencil") }
        Button { var c = t; c.id = UUID().uuidString; c.date = Date(); c.recurringID = nil; c.importKey = nil; c.receipt = nil; c.returned = nil; c.review = nil; ledger.save(c) } label: { Label("Add again today", systemImage: "plus.square.on.square") }
        if !t.isIncome {
            if (t.returned ?? 0) >= t.cents { Button { ledger.edit([t.id], "Return removed") { $0.returned = nil } } label: { Label("Not returned", systemImage: "arrow.uturn.right") } }
            else { Button { ledger.edit([t.id], "Marked as returned") { $0.returned = $0.cents } } label: { Label("I returned it", systemImage: "arrow.uturn.left") } }
        }
        Menu { ForEach(ledger.categories(income: t.isIncome && !t.isRefund)) { c in Button("\(c.emoji) \(c.name)") { ledger.edit([t.id], "Moved to \(c.name)") { $0.categoryID = c.id; $0.review = nil } } } } label: { Label("Change category", systemImage: "tag") }
        Button { ledger.edit([t.id], t.isExcluded ? "Counted" : "Not counted") { $0.excluded = t.isExcluded ? nil : true } } label: { Label(t.isExcluded ? "Count it" : "Don't count it", systemImage: t.isExcluded ? "eye" : "eye.slash") }
        Button(role: .destructive) { ledger.delete([t.id]) } label: { Label("Delete", systemImage: "trash") }
    }
}

struct Welcome: View {
    @EnvironmentObject var ledger: Ledger
    let add: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text("Bring your history over").font(.largeTitle.bold())
            Text("In Fin: Settings › Export › CSV. Then pick the file here. Every row comes across, and importing again later only adds what's new.").foregroundStyle(.secondary)
            Button { FilePicker.shared.pick { ledger.startImport($0) } } label: { Label("Import a CSV", systemImage: "square.and.arrow.down").font(.headline).frame(maxWidth: .infinity, minHeight: 40) }
                .buttonStyle(.borderedProminent).accessibilityIdentifier("import")
            Button(action: add) { Text("Start with a first entry").font(.headline).frame(maxWidth: .infinity, minHeight: 40) }.buttonStyle(.bordered).accessibilityIdentifier("add")
            Spacer(); Spacer()
        }.padding(26)
    }
}

/// Entries logged by Apple Pay or Siri that Sou couldn't sort by itself.
struct ReviewCard: View {
    @EnvironmentObject var ledger: Ledger
    let edit: (Txn) -> Void
    var body: some View {
        let l = ledger.toReview
        if let t = l.first {
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text(l.count == 1 ? "Which category?" : "Which category? (\(l.count))").font(.subheadline.weight(.semibold)); Spacer(); Button("Edit") { edit(t) }.font(.subheadline) }
                HStack { Text(t.name.isEmpty ? "New entry" : t.name).font(.headline).lineLimit(1); Spacer(); Text(ledger.money(t.signedNet, sign: true)).font(.headline).monospacedDigit() }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ledger.categories(income: t.isIncome)) { c in
                            Button { ledger.edit([t.id], "\(t.name.isEmpty ? "Entry" : t.name) is \(c.name)") { $0.categoryID = c.id; $0.review = nil }; haptic() } label: {
                                Text("\(c.emoji) \(c.name)").font(.footnote.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 8).background(ledger.color(c).opacity(0.18), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.card(14)
        }
    }
}

struct UpcomingCard: View {
    @EnvironmentObject var ledger: Ledger
    @State private var open = false
    var body: some View {
        let l = ledger.upcoming(days: 7)
        if !l.isEmpty {
            let out = l.filter { !$0.rule.isIncome }.reduce(0) { $0 + $1.rule.cents }
            VStack(spacing: 8) {
                Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
                    HStack {
                        Label("\(l.count) coming this week", systemImage: "repeat").font(.subheadline.weight(.medium))
                        Spacer()
                        if out > 0 { Text(ledger.money(-out)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary) }
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if open {
                    ForEach(l) { u in
                        HStack {
                            Text(ledger.category(u.rule.categoryID)?.emoji ?? "🔁")
                            Text(u.rule.note.isEmpty ? (ledger.category(u.rule.categoryID)?.name ?? "") : u.rule.note).lineLimit(1)
                            Spacer()
                            Text(dayTitle(u.date)).foregroundStyle(.secondary)
                            Text(ledger.money(u.rule.isIncome ? u.rule.cents : -u.rule.cents, sign: true)).monospacedDigit()
                        }.font(.subheadline)
                    }
                }
            }.card(14)
        }
    }
}

struct MonthGrid: View {
    @EnvironmentObject var ledger: Ledger
    let month: Date
    let items: [Txn]
    let tap: (Date) -> Void
    var body: some View {
        let c = Calendar.current, n = c.range(of: .day, in: .month, for: month)?.count ?? 30, lead = (c.component(.weekday, from: month) - c.firstWeekday + 7) % 7
        let days = Dictionary(grouping: items) { c.component(.day, from: $0.date) }.mapValues { Ledger.totals($0) }
        let top = max(1, days.values.map(\.expense).max() ?? 1), sym = c.veryShortWeekdaySymbols
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(0..<7, id: \.self) { Text(sym[($0 + c.firstWeekday - 1) % 7]).font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
            ForEach(0..<(lead + n), id: \.self) { i in
                if i < lead { Color.clear.frame(height: 44) } else {
                    let d = i - lead + 1, date = c.date(byAdding: .day, value: d - 1, to: month) ?? month, t = days[d], out = max(0, t?.expense ?? 0), today = c.isDateInToday(date)
                    Button { tap(date) } label: {
                        VStack(spacing: 1) {
                            Text("\(d)").font(.footnote.weight(today ? .bold : .regular))
                            Text(out > 0 ? short(out) : (t?.income ?? 0) > 0 ? "+" + short(t!.income) : " ").font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                                .foregroundStyle(out > 0 ? Color.primary : Look.income)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Look.over.opacity(out > 0 ? 0.08 + 0.34 * Double(out) / Double(top) : 0), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(today ? Look.accent(ledger) : .clear, lineWidth: 2))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    private func short(_ c: Int) -> String { c >= 100_000 ? String(format: "%.1fk", Double(c) / 100_000) : "\(Int((Double(c) / 100).rounded()))" }
}

struct YearMonths: View {
    @EnvironmentObject var ledger: Ledger
    let year: Date
    let tap: (Date) -> Void
    var body: some View {
        let months = (0..<12).map { addMonths(year, $0) }, t = months.map { Ledger.totals(ledger.txns(inMonth: $0)) }, top = Double(max(1, t.map { max($0.income, $0.expense) }.max() ?? 1))
        VStack(spacing: 0) {
            ForEach(0..<12, id: \.self) { i in
                if t[i] != Ledger.Totals() {
                    Button { tap(months[i].addingTimeInterval(3600)) } label: {
                        VStack(spacing: 6) {
                            HStack {
                                Text(monthTitle(months[i]).components(separatedBy: " ")[0]).font(.subheadline.weight(.medium))
                                Spacer()
                                Text(ledger.money(t[i].income - t[i].expense, sign: true)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(t[i].income >= t[i].expense ? Look.income : Look.over)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            Bar(value: Double(t[i].income) / top, color: Look.income)
                            Bar(value: Double(t[i].expense) / top, color: Color.primary.opacity(0.45))
                        }.padding(.vertical, 11).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
            HStack(spacing: 14) { Label("In", systemImage: "circle.fill").foregroundStyle(Look.income); Label("Out", systemImage: "circle.fill").foregroundStyle(Color.primary.opacity(0.45)) }.font(.caption).padding(.top, 10)
        }.card()
    }
}

// MARK: - Search

struct SearchView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var q: String
    @State private var type = 0
    @State private var cat = ""
    @State private var editing: Txn?
    @State private var limit = 100
    @FocusState private var focus: Bool
    init(_ start: String = "") { _q = State(initialValue: start) }

    private var hits: [Txn] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        return ledger.all.filter { t in
            if type == 1, t.isIncome { return false }
            if type == 2, !t.isIncome { return false }
            if !cat.isEmpty, t.categoryID != cat { return false }
            guard !words.isEmpty else { return true }
            let hay = "\(t.note) \(t.memo ?? "") \(ledger.category(t.categoryID)?.name ?? "") \(Keypad.plain(t.cents))".lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    var body: some View {
        let h = hits, t = Ledger.totals(h), word = q.trimmingCharacters(in: .whitespaces)
        List {
            Section {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Name, category, amount", text: $q).focused($focus).autocorrectionDisabled().submitLabel(.search).accessibilityIdentifier("search-field")
                    if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("Clear") }
                }
                HStack {
                    Picker("Type", selection: $type) { Text("All").tag(0); Text("Out").tag(1); Text("In").tag(2) }.pickerStyle(.segmented)
                    Picker("Category", selection: $cat) { Text("Any category").tag(""); ForEach(ledger.data.categories) { Text("\($0.emoji) \($0.name)").tag($0.id) } }.labelsHidden()
                }
            }
            if !word.isEmpty || type > 0 || !cat.isEmpty {
                Section {
                    HStack { Text("\(h.count) entries"); Spacer(); Text(ledger.money(t.income - t.expense, sign: true)).monospacedDigit().fontWeight(.semibold) }
                    if !h.isEmpty { MonthBars(items: h, months: 12) }
                    if !word.isEmpty, !h.isEmpty {
                        let on = ledger.data.pins.contains { $0.lowercased() == word.lowercased() }
                        Button { ledger.change(on ? "Unfollowed “\(word)”" : "“\(word)” is in Insights now") { d in if on { d.pins.removeAll { $0.lowercased() == word.lowercased() } } else { d.pins.append(word) } } } label: {
                            Label(on ? "Stop following “\(word)”" : "Follow “\(word)” in Insights", systemImage: on ? "pin.slash" : "pin")
                        }
                    }
                }
            }
            Section {
                ForEach(h.prefix(limit)) { x in
                    TxnRow(t: x, showDate: true).contentShape(Rectangle()).onTapGesture { focus = false; editing = x }
                        .swipeActions { Button("Delete", role: .destructive) { ledger.delete([x.id]) } }
                }
                if h.count > limit { Button("Show more (\(h.count - limit))") { limit += 200 } }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Search").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { EntrySheet(existing: $0) }
        .onAppear { if q.isEmpty { focus = true } }
    }
}

/// Monthly spending of any list of entries.
struct MonthBars: View {
    @EnvironmentObject var ledger: Ledger
    let items: [Txn]
    let months: Int
    var end = Date()
    private struct Month: Identifiable { let id: Int; let cents: Int }
    var body: some View {
        let now = Ledger.monthKey(end), sums = Dictionary(grouping: items) { Ledger.monthKey($0.date) }.mapValues { l -> Int in let t = Ledger.totals(l); return t.expense != 0 ? t.expense : t.income }
        let v = (0..<months).map { now - months + 1 + $0 }.map { Month(id: $0, cents: max(0, sums[$0] ?? 0)) }, top = max(1, v.map(\.cents).max() ?? 1)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(v) { x in
                VStack(spacing: 4) {
                    Text(x.cents > 0 ? short(x.cents) : " ").font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
                    RoundedRectangle(cornerRadius: 3).fill(x.id == now ? Look.accent(ledger) : Look.accent(ledger).opacity(0.45)).frame(height: max(2, 74 * Double(x.cents) / Double(top)))
                    Text(Calendar.current.veryShortMonthSymbols[x.id % 12]).font(.system(size: 10)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
            }
        }.frame(height: 104, alignment: .bottom).accessibilityElement(children: .ignore).accessibilityLabel("Spending in the last \(months) months")
    }
    private func short(_ c: Int) -> String { c >= 100_000 ? String(format: "%.1fk", Double(c) / 100_000) : "\(Int((Double(c) / 100).rounded()))" }
}
