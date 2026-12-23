import SwiftUI

struct ImportSheet: View {
    @EnvironmentObject var ledger: Ledger
    var body: some View {
        NavigationStack {
            Group {
                switch ledger.importing {
                case .reading(let name): VStack(spacing: 14) { ProgressView(); Text("Reading \(name)…").foregroundStyle(.secondary) }
                case .plan(let p): PlanView(plan: p)
                case .done(let r): DoneView(r: r)
                case .failed(let s):
                    VStack(alignment: .leading, spacing: 18) {
                        Text("This file can't be imported").font(.title2.bold())
                        Text(s)
                        Text("Nothing was changed.").foregroundStyle(.secondary)
                        Button("Choose another file") { ledger.importing = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { FilePicker.shared.pick { ledger.startImport($0) } } }.buttonStyle(.borderedProminent)
                        Spacer()
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                case nil: Color.clear
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { if case .done = ledger.importing {} else { Button("Cancel") { ledger.importing = nil } } } }
        }
    }
}

private struct PlanView: View {
    @EnvironmentObject var ledger: Ledger
    @State var plan: ImportPlan
    @State private var fresh = false

    var body: some View {
        let f = plan.file, nothing = plan.nothingToDo
        VStack(spacing: 0) {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(nothing ? "Sou is already up to date" : ledger.data.txns.isEmpty ? "\(f.rows.count.formatted()) entries, ready to import" : "\(changes) change\(changes == 1 ? "" : "s") to bring in")
                            .font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                        if let a = plan.first, let b = plan.last { Text("\(plan.source.rows.count.formatted()) rows\(plan.leftOut > 0 ? ", \(plan.leftOut) left out" : ""), \(a.formatted(date: .abbreviated, time: .omitted)) to \(b.formatted(date: .abbreviated, time: .omitted))").foregroundStyle(.secondary) }
                    }.padding(.vertical, 4)
                    row("Money in", ledger.money(f.income)); row("Money out", ledger.money(f.expense))
                }
                if !plan.copies.isEmpty {
                    Section {
                        ForEach(plan.copies) { c in
                            Toggle(isOn: Binding(get: { !plan.keep.contains(c.id) }, set: { one in choose(c.id, one) })) {
                                CopyLabel(name: c.row.name, category: c.row.category, date: c.row.date, amount: c.row.cents, count: c.count)
                            }
                        }
                    } header: { Text(plan.copies.count == 1 ? "In the file more than once" : "\(plan.copies.count) are in the file more than once").textCase(nil) }
                    footer: { Text("Same minute, amount and name. On = Sou keeps only one. Turn it off if you really paid twice.") }
                }
                if !ledger.data.txns.isEmpty {
                    Section {
                        if !plan.new.isEmpty { more("New", plan.new.count, plan.new.map { f.rows[$0] }) }
                        if !plan.changed.isEmpty { more("Changed in Fin, updated here", plan.changed.count, plan.changed.map { f.rows[$0.1] }) }
                        if !plan.joined.isEmpty { more("Already here in another form, joined", plan.joined.count, plan.joined.map { f.rows[$0.1] }) }
                        row("Already in Sou", plan.same.count.formatted())
                        if plan.ownCount > 0 { row("Only in Sou, kept", plan.ownCount.formatted()) }
                    } footer: { if !plan.joined.isEmpty { Text("Joined = typed by hand or added by a repeating entry, with a different time. They won't be added twice.") } }
                    if !plan.extras.isEmpty { choice("Remove \(plan.extras.count) extra cop\(plan.extras.count == 1 ? "y" : "ies")", $plan.removeExtras, plan.extras, "Sou has more of these than the file does. Older versions of Sou made copies like this.") }
                    if !plan.gone.isEmpty { choice("Remove \(plan.gone.count) deleted in Fin", $plan.removeGone, plan.gone, "These came from an earlier file and aren't in this one any more.") }
                }
                if f.badCount > 0 {
                    Section("\(f.badCount) row\(f.badCount == 1 ? "" : "s") without a date or amount") { ForEach(f.bad, id: \.self) { Text($0).font(.footnote.monospaced()) } }
                }
                if !ledger.data.txns.isEmpty {
                    Section {
                        Button("Start over with only this file…", role: .destructive) { fresh = true }
                    } footer: { Text(plan.ownCount == 0 ? "Removes everything in Sou first, then loads the file." : "Removes everything in Sou first, including the \(plan.ownCount) entries that only exist here.") }
                }
            }
            VStack(spacing: 6) {
                Button { ledger.finishImport(plan) } label: { Text(nothing ? "Done" : ledger.data.txns.isEmpty ? "Import" : "Update Sou").font(.headline).frame(maxWidth: .infinity, minHeight: 36) }
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("confirm-import")
                if !nothing { Text("A backup is made first, and you can undo it.").font(.footnote).foregroundStyle(.secondary) }
            }.padding(16).background(.bar)
        }
        .navigationTitle(plan.fileName)
        .confirmationDialog("Remove all \(ledger.data.txns.count) entries and load only this file?", isPresented: $fresh, titleVisibility: .visible) {
            Button("Start over", role: .destructive) { ledger.finishImport(plan, fresh: true) }
        } message: { Text("Categories, budgets and repeating entries stay. A backup is made first.") }
    }

    private func choose(_ id: String, _ one: Bool) {
        var k = plan.keep
        if one { k.remove(id) } else { k.insert(id) }
        var p = Importer.plan(plan.source, name: plan.fileName, into: ledger.data, keep: k)
        p.removeGone = p.removeGone && plan.removeGone
        p.removeExtras = p.removeExtras && plan.removeExtras
        plan = p
    }
    private var changes: Int { plan.copyIDs.count + plan.new.count + plan.changed.count + plan.joined.count + (plan.removeGone ? plan.gone.count : 0) + (plan.removeExtras ? plan.extras.count : 0) }
    private func row(_ a: String, _ b: String) -> some View { HStack { Text(a); Spacer(); Text(b).monospacedDigit().foregroundStyle(.secondary) } }
    private func more(_ t: String, _ n: Int, _ rows: [ImportRow]) -> some View {
        DisclosureGroup {
            ForEach(Array(rows.sorted { $0.date > $1.date }.prefix(30).enumerated()), id: \.offset) { _, r in
                HStack { VStack(alignment: .leading) { Text(r.name.isEmpty ? r.category : r.name).lineLimit(1); Text(r.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary) }; Spacer(); Text(ledger.money(r.cents, sign: true)).monospacedDigit() }.font(.subheadline)
            }
            if rows.count > 30 { Text("and \(rows.count - 30) more").font(.footnote).foregroundStyle(.secondary) }
        } label: { row(t, n.formatted()).fontWeight(.semibold) }
    }
    private func choice(_ t: String, _ on: Binding<Bool>, _ ids: [String], _ why: String) -> some View {
        let s = Set(ids)
        return Section {
            Toggle(t, isOn: on)
            DisclosureGroup("Show them") { ForEach(ledger.all.filter { s.contains($0.id) }.prefix(60)) { TxnRow(t: $0, showDate: true) } }
        } footer: { Text(why) }
    }
}

private struct DoneView: View {
    @EnvironmentObject var ledger: Ledger
    let r: ImportResult
    @State private var tidying = false
    var body: some View {
        let tidy = ledger.tidyItems().count
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label(r.complete ? (r.leftOut == 0 ? "Every row is in Sou" : "Import complete") : "Some rows are missing", systemImage: r.complete ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.title2.bold()).foregroundStyle(r.complete ? Look.income : Look.over).accessibilityIdentifier("import-result")
                VStack(spacing: 10) {
                    head("", "File", "Sou")
                    line("Entries", r.rows.formatted(), r.storedRows.formatted(), r.rows == r.storedRows)
                    line("Money in", ledger.money(r.income), ledger.money(r.storedIncome), r.income == r.storedIncome)
                    line("Money out", ledger.money(r.expense), ledger.money(r.storedExpense), r.expense == r.storedExpense)
                }.card()
                if r.edited > 0 { Text("\(r.edited) amount\(r.edited == 1 ? "" : "s") differ because you changed them in Sou. Your version was kept.").foregroundStyle(.secondary) }
                Text(summary).foregroundStyle(.secondary)
                if r.leftOut > 0 { Text("\(r.leftOut) row\(r.leftOut == 1 ? "" : "s") left out: copies in the file, or entries you deleted in Sou.").foregroundStyle(.secondary).accessibilityIdentifier("left-out") }
                if tidy > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sou noticed \(tidy) thing\(tidy == 1 ? "" : "s") to tidy").font(.headline)
                        Text("Returns saved as 1 cent, or a name sorted into two categories. You decide each one.").font(.subheadline).foregroundStyle(.secondary)
                        Button("Have a look") { tidying = true }.buttonStyle(.bordered)
                    }.card()
                }
                Button { ledger.importing = nil; ledger.tab = 0 } label: { Text("Done").font(.headline).frame(maxWidth: .infinity, minHeight: 36) }.buttonStyle(.borderedProminent).accessibilityIdentifier("import-done")
                Button("Undo this import", role: .destructive) { ledger.undo(); ledger.importing = nil }.frame(maxWidth: .infinity)
            }.padding(20)
        }
        .background(Look.page).navigationTitle("Import")
        .navigationDestination(isPresented: $tidying) { TidyView() }
    }
    private var summary: String {
        var p: [String] = []
        if r.added > 0 { p.append("\(r.added.formatted()) added") }
        if r.updated > 0 { p.append("\(r.updated.formatted()) updated") }
        if r.removed > 0 { p.append("\(r.removed.formatted()) removed") }
        if r.own > 0 { p.append("\(r.own.formatted()) of your own kept") }
        return p.isEmpty ? "Nothing had to change." : p.joined(separator: ", ") + "."
    }
    private func head(_ a: String, _ b: String, _ c: String) -> some View { HStack { Text(a); Spacer(); Text(b).frame(width: 110, alignment: .trailing); Text(c).frame(width: 110, alignment: .trailing) }.font(.footnote).foregroundStyle(.secondary) }
    private func line(_ a: String, _ b: String, _ c: String, _ ok: Bool) -> some View {
        HStack { Text(a).lineLimit(1); Spacer(minLength: 4); Text(b).frame(width: 110, alignment: .trailing); Text(c).fontWeight(.semibold).foregroundStyle(ok ? Look.income : Look.warn).frame(width: 110, alignment: .trailing) }.font(.subheadline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }
}

/// Name, moment and "$386.80 × 2".
struct CopyLabel: View {
    @EnvironmentObject var ledger: Ledger
    let name: String, category: String, date: Date, amount: Int, count: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name.isEmpty ? category : name).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text("\(ledger.money(amount, sign: true)) × \(count)").font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 2)
    }
}

/// Entries that are in Sou more than once, down to the minute.
struct CopiesView: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    @State private var keep = Set<String>()
    /// Copies in two categories: only removed when you turn them on.
    @State private var also = Set<String>()
    private func categories(_ g: CopyGroup) -> String { g.txns.compactMap { ledger.category($0.categoryID)?.name }.joined(separator: " and ") }
    var body: some View {
        let sure = ledger.copies, maybe = ledger.maybeCopies, groups = sure + maybe
        let keep = self.keep.union(maybe.map(\.id).filter { !also.contains($0) })
        let going = groups.filter { !keep.contains($0.id) }
        let n = going.reduce(0) { $0 + $1.extra.count }, sum = going.reduce(0) { $0 + $1.txns[0].signedNet * $1.extra.count }
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    Section {
                        ForEach(sure) { g in
                            Toggle(isOn: Binding(get: { !keep.contains(g.id) }, set: { one in if one { self.keep.remove(g.id) } else { self.keep.insert(g.id) } })) {
                                CopyLabel(name: g.txns[0].name, category: ledger.category(g.txns[0].categoryID)?.name ?? "No name", date: g.txns[0].date, amount: g.txns[0].signedNet, count: g.txns.count)
                            }
                        }
                    } footer: { Text("On = keep only one. Turn it off if you really paid twice, and Sou won't ask again. Copies you remove stay away when you import again.") }
                    if !maybe.isEmpty {
                        Section {
                            ForEach(maybe) { g in
                                Toggle(isOn: Binding(get: { also.contains(g.id) }, set: { one in if one { also.insert(g.id) } else { also.remove(g.id) } })) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        CopyLabel(name: g.txns[0].name, category: "", date: g.txns[0].date, amount: g.txns[0].signedNet, count: g.txns.count)
                                        Text(categories(g)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        } header: { Text("Twice, in different categories").textCase(nil) }
                        footer: { Text("Maybe one payment, maybe two. Turn it on to keep only one\(maybe.first?.category.flatMap { ledger.category($0)?.name }.map { ", in \($0)" } ?? "").") }
                    }
                }
                VStack(spacing: 6) {
                    Button { ledger.removeCopies(groups, keep: keep); dismiss() } label: {
                        Text(n == 0 ? "Keep them all" : "Remove \(n) cop\(n == 1 ? "y" : "ies")").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                    }.buttonStyle(.borderedProminent).accessibilityIdentifier("remove-copies")
                    if n > 0 { Text("Together \(ledger.money(sum, sign: true)). You can undo it.").font(.footnote).foregroundStyle(.secondary) }
                }.padding(16).background(.bar)
            }
            .navigationTitle("In here twice").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

struct TidyView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var skipped = Set<String>()
    var body: some View {
        let items = ledger.tidyItems().filter { !skipped.contains($0.id) }
        List {
            if items.isEmpty { Text("All tidy.").foregroundStyle(.secondary) } else { Button("Fix all \(items.count)") { ledger.apply(items) } }
            ForEach(items) { i in
                VStack(alignment: .leading, spacing: 10) {
                    Text(i.txn.name.isEmpty ? "No name" : i.txn.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(text(i)).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack { Button("Fix") { ledger.apply(i) }.buttonStyle(.borderedProminent); Button("Leave it") { withAnimation { _ = skipped.insert(i.id) } }.buttonStyle(.bordered) }
                }.padding(.vertical, 6)
            }
        }.navigationTitle("Tidy up").navigationBarTitleDisplayMode(.inline)
    }
    private func text(_ i: TidyItem) -> String {
        switch i.kind {
        case .returned(let a): return "Saved as \(ledger.money(1)). Show it as a \(ledger.money(a)) purchase that was fully returned?"
        case .refund: return "\(ledger.money(i.txn.cents)) back counts as income now. Count it as a refund in \(ledger.category(i.txn.categoryID)?.name ?? "its category") instead?"
        case .mixed(let from, let to): return "Usually in \(ledger.category(to)?.name ?? ""), but \(from.count) \(from.count == 1 ? "is" : "are") somewhere else. Move \(from.count == 1 ? "it" : "them") too?"
        }
    }
}

struct DuplicatesView: View {
    @EnvironmentObject var ledger: Ledger
    var body: some View {
        let groups = Dictionary(grouping: ledger.all) { "\(Ledger.dayName($0.date))|\($0.signedNet)|\($0.name.lowercased())|\($0.categoryID)" }.values.filter { $0.count > 1 && !$0[0].name.isEmpty }.sorted { $0[0].date > $1[0].date }
        List {
            Section { Text("Same day, name, amount and category. Many are real, like two coffees. Swipe to delete the ones that aren't.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(groups, id: \.[0].id) { g in
                Section { ForEach(g) { t in TxnRow(t: t, showDate: true).swipeActions { Button("Delete", role: .destructive) { ledger.delete([t.id]) } } } } header: { Text("\(g[0].date.formatted(date: .abbreviated, time: .omitted)) · \(g.map { $0.date.formatted(date: .omitted, time: .shortened) }.joined(separator: ", "))").textCase(nil) }
            }
        }.navigationTitle("Look-alikes").navigationBarTitleDisplayMode(.inline)
    }
}
