import PhotosUI
import SwiftUI

/// Add or edit an entry. Amount first, then a name: the category fills itself in.
struct EntrySheet: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    var existing: Txn? = nil
    var day: Date? = nil
    var income = false
    /// Filled in from another entry or a scanned receipt.
    var template: Txn? = nil

    @State private var isIncome = false
    @State private var expr = ""
    @State private var name = ""
    @State private var categoryID = ""
    @State private var picked = false
    @State private var date = Date()
    @State private var more = false
    @State private var repeats = Frequency.none
    @State private var ends = false
    @State private var until = Date()
    @State private var excluded = false
    @State private var refund = false
    @State private var returned = ""
    @State private var memo = ""
    @State private var receipt: String?
    @State private var ready = false
    @State private var allCats = false
    @State private var scanning = false
    @State private var photo: PhotosPickerItem?
    @State private var reading = false
    @State private var viewReceipt = false
    @State private var newCategory = false
    @State private var confirmDelete = false
    @FocusState private var focus: Field?
    enum Field { case name, memo, returned }

    private var cents: Int { Keypad.total(expr) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 16) {
                        Picker("Type", selection: $isIncome) { Text("Expense").tag(false); Text("Income").tag(true) }
                            .pickerStyle(.segmented)
                            .onChange(of: isIncome) { v in if ready, ledger.category(categoryID)?.isIncome != (v && !refund) { pickDefault() } }
                        amount
                        if existing == nil, expr.isEmpty, focus == nil, !isIncome { favourites }
                        nameField
                        categories
                        dateRow
                        options
                    }
                    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                if focus == nil {
                    VStack(spacing: 10) {
                        Keypad(expr: $expr)
                        HStack(spacing: 10) {
                            if existing == nil {
                                Button { save(another: true) } label: { Text("Save + another").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34) }
                                    .buttonStyle(.bordered)
                            }
                            Button { save() } label: { Text("Save").font(.headline).frame(maxWidth: .infinity, minHeight: 34) }
                                .buttonStyle(.borderedProminent).accessibilityIdentifier("save")
                        }
                        .disabled(cents <= 0 || categoryID.isEmpty)
                    }
                    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8)
                    .background(.bar)
                }
            }
            .navigationTitle(existing == nil ? "New entry" : "Edit entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if existing != nil { Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }.accessibilityLabel("Delete") }
                    else {
                        Menu {
                            Button { scanning = true } label: { Label("Scan a receipt", systemImage: "doc.text.viewfinder") }.disabled(!Scanner.available)
                        } label: { Image(systemName: "doc.text.viewfinder") }.accessibilityLabel("Receipt")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil }.fontWeight(.semibold) }
            }
            .confirmationDialog("Delete this entry?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { if let e = existing { ledger.delete([e.id]) }; dismiss() }
            }
            .fullScreenCover(isPresented: $scanning) { Scanner { image in scanning = false; if let image { use(image) } }.ignoresSafeArea() }
            .sheet(isPresented: $viewReceipt) { if let r = receipt { ReceiptView(name: r) } }
            .sheet(isPresented: $newCategory) { CategoryEditor(category: Category(name: "", emoji: "🏷️", isIncome: isIncome, color: Palette.next(ledger.data.categories))) { categoryID = $0.id; picked = true } }
            .onChange(of: photo) { p in Task { if let d = try? await p?.loadTransferable(type: Data.self), let i = UIImage(data: d) { use(i) }; photo = nil } }
            .onAppear(perform: load)
        }
        .interactiveDismissDisabled(existing == nil && cents > 0)
    }

    // MARK: Parts

    private var amount: some View {
        VStack(spacing: 2) {
            Text(ledger.money(cents)).font(.system(size: 50, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                .foregroundStyle(cents == 0 ? Color.secondary : isIncome ? Look.income : Color.primary).accessibilityIdentifier("amount")
            if expr.dropFirst().contains(where: { "+-×".contains($0) }) { Text(expr).font(.callout).foregroundStyle(.secondary) }
            if reading { HStack { ProgressView(); Text("Reading the receipt…") }.font(.callout).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle()).onTapGesture { focus = nil }
    }

    @ViewBuilder private var favourites: some View {
        let f = ledger.favourites()
        if !f.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(f) { t in
                        Button { fill(t, amount: true); haptic() } label: {
                            Text("\(ledger.category(t.categoryID)?.emoji ?? "") \(t.name.isEmpty ? (ledger.category(t.categoryID)?.name ?? "") : t.name) \(ledger.money(t.cents))")
                                .font(.footnote.weight(.medium)).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Look.card, in: Capsule()).overlay(Capsule().stroke(Color.primary.opacity(0.10)))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Name (Tim Hortons, Rent…)", text: $name).focused($focus, equals: .name).submitLabel(.done).autocorrectionDisabled()
                .padding(13).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("name")
                .onChange(of: name) { _ in autoCategory() }
            if focus == .name {
                ForEach(ledger.suggestions(name)) { t in
                    Button { fill(t, amount: expr.isEmpty); focus = nil; haptic() } label: {
                        HStack {
                            Badge(category: ledger.category(t.categoryID), size: 30)
                            Text(t.name).lineLimit(1)
                            Spacer()
                            Text(ledger.money(t.cents)).monospacedDigit().foregroundStyle(.secondary)
                        }.contentShape(Rectangle()).padding(.vertical, 3)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var categories: some View {
        let cats = ledger.categories(income: isIncome && !refund)
        // The one selected is always visible, even if you rarely use it.
        var shown = allCats || cats.count <= 8 ? cats : Array(cats.prefix(7))
        if let c = cats.first(where: { $0.id == categoryID }), !shown.contains(c) { shown[shown.count - 1] = c }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(shown) { c in
                let on = c.id == categoryID
                Button { categoryID = c.id; picked = true; haptic() } label: {
                    VStack(spacing: 3) {
                        Text(c.emoji).font(.title2)
                        Text(c.name).font(.caption2.weight(on ? .bold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 58)
                    .background(ledger.color(c).opacity(on ? 0.30 : 0.10), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(on ? ledger.color(c) : .clear, lineWidth: 2))
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("cat-\(c.name)")
            }
            if !allCats && cats.count > 8 { tile("ellipsis", "All") { withAnimation { allCats = true } } } else { tile("plus", "New") { newCategory = true } }
        }
    }
    private func tile(_ icon: String, _ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            VStack(spacing: 5) { Image(systemName: icon).font(.title3).frame(height: 24); Text(t).font(.caption2) }
                .frame(maxWidth: .infinity, minHeight: 58).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain).foregroundStyle(.secondary)
    }

    private var dateRow: some View {
        HStack(spacing: 8) {
            // Only the useful shortcut: both next to the picker are wider than the screen.
            if Calendar.current.isDateInToday(date) { chip("Yesterday", false) { move(to: Date().addingTimeInterval(-86_400)) } }
            else { chip("Today", false) { move(to: Date()) } }
            Spacer(minLength: 0)
            DatePicker("Date", selection: $date).labelsHidden()
        }
    }
    private func chip(_ t: String, _ on: Bool, _ a: @escaping () -> Void) -> some View {
        Button { a(); haptic() } label: { Text(t).font(.footnote.weight(.semibold)).lineLimit(1).fixedSize().padding(.horizontal, 11).padding(.vertical, 8).background(on ? Color.primary.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule()) }.buttonStyle(.plain)
    }
    /// Another day, same time.
    private func move(to d: Date) {
        let c = Calendar.current, t = c.dateComponents([.hour, .minute], from: date)
        date = c.date(bySettingHour: t.hour ?? 12, minute: t.minute ?? 0, second: 0, of: d) ?? d
    }

    private var options: some View {
        VStack(spacing: 0) {
            Button { withAnimation { more.toggle() } } label: {
                HStack { Text("Repeat, return, note, photo").font(.subheadline); Spacer(); Image(systemName: more ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)) }
                    .foregroundStyle(.secondary).contentShape(Rectangle()).padding(.vertical, 10)
            }.buttonStyle(.plain).accessibilityIdentifier("more")
            if more {
                VStack(spacing: 14) {
                    if existing == nil {
                        HStack { Label("Repeats", systemImage: "repeat"); Spacer(); Picker("Repeats", selection: $repeats) { ForEach(Frequency.allCases) { Text($0.rawValue).tag($0) } } }
                        if repeats != .none {
                            Toggle("Has an end date", isOn: $ends)
                            if ends { DatePicker("Last date", selection: $until, in: date..., displayedComponents: .date) }
                        }
                    }
                    if !isIncome {
                        HStack {
                            Label("Money back", systemImage: "arrow.uturn.left")
                            Spacer()
                            TextField("0.00", text: $returned).keyboardType(.decimalPad).focused($focus, equals: .returned).multilineTextAlignment(.trailing).frame(width: 90)
                                .accessibilityIdentifier("returned")
                            Button("All") { returned = Keypad.plain(cents) }.font(.subheadline.weight(.semibold)).disabled(cents == 0)
                        }
                        if returnedCents > 0 { note("Counts as \(ledger.money(max(0, cents - returnedCents))). The original price stays visible.") }
                    } else {
                        Toggle(isOn: $refund) { Label("It's a refund", systemImage: "arrow.uturn.left") }.onChange(of: refund) { _ in if ready, ledger.category(categoryID)?.isIncome != (isIncome && !refund) { pickDefault() } }
                        note(refund ? "Lowers your spending in that category instead of counting as income." : "Turn on for a store refund, so it isn't counted as income.")
                    }
                    Toggle(isOn: $excluded) { Label("Don't count it", systemImage: "eye.slash") }
                    if excluded { note("Stays in your history, but not in totals or budgets. Good for transfers.") }
                    TextField("Note", text: $memo, axis: .vertical).focused($focus, equals: .memo).lineLimit(1...4).padding(11).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    HStack {
                        Label("Photo", systemImage: "paperclip")
                        Spacer()
                        if receipt != nil { Button("View") { viewReceipt = true }; Button("Remove", role: .destructive) { receipt = nil } }
                        else { PhotosPicker(selection: $photo, matching: .images) { Text("Choose") } }
                    }
                }
                .font(.subheadline).padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 14).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
    }
    private func note(_ s: String) -> some View { Text(s).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
    private var returnedCents: Int { min(max(0, Importer.amount(returned) ?? 0), cents) }

    // MARK: Logic

    private func load() {
        guard !ready else { return }
        if let e = existing {
            isIncome = e.isIncome; refund = e.isRefund; categoryID = e.categoryID; name = e.note; date = e.date; expr = Keypad.plain(e.cents)
            excluded = e.isExcluded; memo = e.memo ?? ""; receipt = e.receipt; returned = (e.returned ?? 0) > 0 ? Keypad.plain(e.returned!) : ""; picked = true
            more = e.isExcluded || e.isRefund || (e.returned ?? 0) > 0 || !memo.isEmpty || receipt != nil
        } else {
            isIncome = income
            pickDefault()
            if let t = template { isIncome = t.isIncome; fill(t, amount: true); receipt = t.receipt; if t.receipt != nil { date = t.date } }
            if let d = day, !Calendar.current.isDateInToday(d) { move(to: d) }
        }
        // onChange handlers of this first fill must not pick another category.
        DispatchQueue.main.async { ready = true }
    }

    private func fill(_ t: Txn, amount: Bool) {
        isIncome = t.isIncome; refund = t.isRefund
        name = t.note; categoryID = t.categoryID; picked = true
        if amount, t.cents > 0 { expr = Keypad.plain(t.cents) }
    }
    private func autoCategory() {
        guard ready, existing == nil, !picked, let t = ledger.guess(name), t.isIncome == isIncome else { return }
        categoryID = t.categoryID
    }
    private func pickDefault() {
        picked = false
        categoryID = ledger.categories(income: isIncome && !refund).first?.id ?? ""
    }

    private func save(another: Bool = false) {
        guard cents > 0, !categoryID.isEmpty else { return }
        var t = existing ?? Txn(cents: 0, isIncome: isIncome, categoryID: categoryID)
        t.cents = cents; t.isIncome = isIncome; t.categoryID = categoryID; t.note = name.trimmingCharacters(in: .whitespaces); t.date = date
        t.excluded = excluded ? true : nil
        t.refund = isIncome ? (refund ? true : (existing?.importKey != nil ? false : nil)) : nil
        t.returned = !isIncome && returnedCents > 0 ? returnedCents : nil
        let m = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        t.memo = m.isEmpty ? nil : m
        t.receipt = receipt
        t.review = nil
        if existing == nil, repeats != .none { ledger.save(t, repeating: repeats, until: ends ? until : nil) } else { ledger.save(t) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        guard another else { dismiss(); return }
        expr = ""; name = ""; memo = ""; returned = ""; receipt = nil; excluded = false; repeats = .none; more = false
        pickDefault()
    }

    private func use(_ image: UIImage) {
        receipt = Receipts.store(image)
        reading = true
        Task {
            let r = await Receipts.read(image)
            reading = false
            guard let r else { return }
            if expr.isEmpty, let a = r.total { expr = Keypad.plain(a) }
            if name.isEmpty, let n = r.store { name = n }
            if existing == nil, let d = r.date { date = d }
        }
    }
}

struct Keypad: View {
    @Binding var expr: String
    private let keys = [["1", "2", "3", "+"], ["4", "5", "6", "-"], ["7", "8", "9", "×"], [".", "0", "00", "⌫"]]

    var body: some View {
        VStack(spacing: 7) {
            ForEach(keys, id: \.self) { row in
                HStack(spacing: 7) {
                    ForEach(row, id: \.self) { k in
                        Button { expr = Keypad.press(k, expr); haptic(.soft) } label: {
                            Group { if k == "⌫" { Image(systemName: "delete.left") } else { Text(k) } }
                                .font(.title2.weight(.medium)).frame(maxWidth: .infinity, minHeight: 46)
                                .background(Color.primary.opacity("+-×⌫".contains(k) ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("key-\(k)")
                        .simultaneousGesture(LongPressGesture().onEnded { _ in if k == "⌫" { expr = ""; haptic(.medium) } })
                    }
                }
            }
        }
    }

    static func press(_ k: String, _ e: String) -> String {
        var e = e
        let last = e.split(whereSeparator: { "+-×".contains($0) }).last.map(String.init) ?? "", endsOp = e.last.map { "+-×".contains($0) } ?? true
        switch k {
        case "⌫": if !e.isEmpty { e.removeLast() }
        case "+", "-", "×":
            guard !e.isEmpty else { return e }
            if endsOp { e.removeLast() }
            e += k
        case ".": e += endsOp ? "0." : last.contains(".") ? "" : "."
        default:
            if !endsOp, let d = last.firstIndex(of: "."), last.distance(from: d, to: last.endIndex) + k.count > 3 { return e }
            if !endsOp, !last.contains("."), last.count + k.count > 8 { return e }
            if endsOp, k == "00" { return e + "0" }
            e += k
        }
        return e
    }

    /// Exact cents of "12.50+8-3" or "4×3.25". × is worked out first.
    static func total(_ e: String) -> Int {
        var sum = 0, term = 1.0, num = "", sign = 1, any = false
        func value() -> Double { Double(num) ?? (num.isEmpty ? 1 : 0) }
        for ch in e + "+" {
            if "+-×".contains(ch) {
                if !num.isEmpty { any = true }
                term *= value()
                if ch != "×" { if any { sum += sign * Int((term * 100).rounded()) }; term = 1; any = false; sign = ch == "-" ? -1 : 1 }
                num = ""
            } else { num.append(ch) }
        }
        return max(0, sum)
    }
    static func plain(_ cents: Int) -> String { cents % 100 == 0 ? "\(cents / 100)" : String(format: "%d.%02d", cents / 100, cents % 100) }
}
