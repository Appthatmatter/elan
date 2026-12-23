import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var share: ShareItem?
    @State private var erase = false
    @State private var folderOn = BackupFolder.isSet
    struct ShareItem: Identifiable { let id = UUID(); let url: URL }

    private let currencies = ["CAD", "USD", "EUR", "GBP", "INR", "AUD", "NZD", "CHF", "JPY", "CNY", "PKR", "BDT", "NGN", "PHP", "MXN", "BRL", "AED", "SAR", "ZAR", "SGD", "HKD", "KRW", "TRY", "SEK", "NOK", "DKK", "PLN"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { FilePicker.shared.pick { ledger.startImport($0) } } label: { Label("Import from Fin or a bank (CSV)", systemImage: "square.and.arrow.down") }.accessibilityIdentifier("settings-import")
                    Button {
                        if let t = UIPasteboard.general.string, !t.isEmpty { ledger.startImport(text: t, name: "Clipboard") } else { ledger.notice = "Nothing is copied. Open the CSV, select all, copy, then come back." }
                    } label: { Label("Paste a CSV", systemImage: "doc.on.clipboard") }
                } footer: { Text("Shortcut: in Fin, export the CSV and choose Sou in the share sheet. Importing again only brings in what changed.") }

                Section("Log without typing") {
                    NavigationLink { ApplePayGuide() } label: { Label("Apple Pay, Siri and Back Tap", systemImage: "wave.3.right.circle") }
                    NavigationLink { RecurringView() } label: { HStack { Label("Repeating entries", systemImage: "repeat"); Spacer(); Text("\(ledger.data.recurring.count)").foregroundStyle(.secondary) } }
                }

                Section("Clean up") {
                    NavigationLink { TidyView() } label: { let n = ledger.tidyItems().count; HStack { Label("Tidy up", systemImage: "sparkles"); Spacer(); if n > 0 { Text("\(n)").foregroundStyle(.secondary) } } }
                    NavigationLink { DuplicatesView() } label: { Label("Look-alikes", systemImage: "square.on.square") }
                }

                Section("Reminders") {
                    Toggle("Every evening", isOn: Binding(get: { ledger.data.settings.reminderHour != nil }, set: { on in ledger.set { $0.reminderHour = on ? 21 : nil; $0.reminderMinute = 0 }; ledger.scheduleNotifications() }))
                    if ledger.data.settings.reminderHour != nil {
                        DatePicker("Time", selection: Binding(
                            get: { Calendar.current.date(bySettingHour: ledger.data.settings.reminderHour ?? 21, minute: ledger.data.settings.reminderMinute ?? 0, second: 0, of: Date()) ?? Date() },
                            set: { d in let c = Calendar.current.dateComponents([.hour, .minute], from: d); ledger.set { $0.reminderHour = c.hour; $0.reminderMinute = c.minute }; ledger.scheduleNotifications() }), displayedComponents: .hourAndMinute)
                    }
                    Toggle("Weekly summary, Sunday 6 p.m.", isOn: Binding(get: { ledger.data.settings.weekly ?? false }, set: { on in ledger.set { $0.weekly = on }; ledger.scheduleNotifications() }))
                }

                Section("Look and privacy") {
                    HStack {
                        Text("Colour")
                        Spacer()
                        ForEach(Palette.accents.indices, id: \.self) { i in
                            Button { ledger.set { $0.theme = i } } label: { Circle().fill(Palette.accents[i].color).frame(width: 26, height: 26).overlay(Circle().stroke(Color.primary, lineWidth: (ledger.data.settings.theme ?? 0) == i ? 2.5 : 0).padding(-3)) }
                                .buttonStyle(.plain).padding(.leading, 8).accessibilityLabel(Palette.accents[i].name)
                        }
                    }
                    Picker("Currency", selection: Binding(get: { ledger.data.settings.currency }, set: { c in ledger.set { $0.currency = c } })) { ForEach(currencies, id: \.self) { Text($0) } }
                    Toggle("Lock with Face ID", isOn: Binding(get: { ledger.data.settings.lock }, set: { v in ledger.set { $0.lock = v } }))
                }

                Section {
                    if folderOn {
                        HStack { Label("Automatic backup", systemImage: BackupFolder.failed ? "exclamationmark.icloud" : "checkmark.icloud"); Spacer(); Text(BackupFolder.failed ? "Failed" : BackupFolder.lastBackup.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "").font(.footnote).foregroundStyle(BackupFolder.failed ? Look.over : .secondary) }
                        Button("Stop automatic backup") { BackupFolder.forget(); folderOn = false }
                    } else { Button { pickFolder() } label: { Label("Back up to iCloud Drive automatically…", systemImage: "icloud") } }
                    NavigationLink { BackupsView() } label: { Label("Go back to an earlier day", systemImage: "clock.arrow.circlepath") }
                    Button { if let u = ledger.exportFile(json: true) { share = ShareItem(url: u) } } label: { Label("Save a full backup", systemImage: "externaldrive") }
                    Button { if let u = ledger.exportFile(json: false) { share = ShareItem(url: u) } } label: { Label("Export CSV (Fin's format)", systemImage: "square.and.arrow.up") }
                } header: { Text("Backups") } footer: { Text("Sou keeps the last 30 days by itself, but only on this iPhone. Pick an iCloud Drive folder once, and your data survives a lost phone or a deleted app. Photos aren't included.") }

                Section { Button("Erase everything", role: .destructive) { erase = true } } footer: { Text("Sou \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""). No account, no ads. Nothing leaves this iPhone except the backups you choose.") }
            }
            .navigationTitle("Settings")
            .sheet(item: $share) { ShareSheet(url: $0.url) }
            .confirmationDialog("Erase every entry, category and repeating entry?", isPresented: $erase, titleVisibility: .visible) { Button("Erase everything", role: .destructive) { ledger.eraseAll() } } message: { Text("A backup is made first, under “Go back to an earlier day”.") }
        }
    }

    private func pickFolder() {
        FilePicker.shared.pickFolder { u in
            guard BackupFolder.remember(u) else { ledger.notice = "Sou can't write in that folder. Pick one in iCloud Drive or On My iPhone."; return }
            if let d = Ledger.encode(ledger.data) { BackupFolder.write(d) }
            folderOn = true
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}

struct BackupsView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var pick: URL?
    var body: some View {
        let l = Ledger.backups(in: ledger.folder)
        List {
            Section {
                if l.isEmpty { Text("The first backup is made the first time you add something each day.").foregroundStyle(.secondary) }
                ForEach(l, id: \.self) { u in Button { pick = u } label: { HStack { Text(u.deletingPathExtension().lastPathComponent).foregroundStyle(Color.primary); Spacer(); Image(systemName: "arrow.counterclockwise") } } }
            }
            Section { Button("Open a backup file…") { FilePicker.shared.pick { ledger.restore($0) } } }
        }
        .navigationTitle("Earlier days").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Go back to \(pick?.deletingPathExtension().lastPathComponent ?? "")?", isPresented: Binding(get: { pick != nil }, set: { if !$0 { pick = nil } }), titleVisibility: .visible) {
            Button("Go back") { if let p = pick { ledger.restore(p) } }
        } message: { Text("What you have now is backed up first, so you can return to it.") }
    }
}

struct ApplePayGuide: View {
    @State private var copied = false
    var body: some View {
        List {
            Section {
                step(1, "Open the Shortcuts app, then the Automation tab, and tap +.")
                step(2, "Choose Wallet (called Transaction on iOS 17 to 18). Select your cards and Run Immediately.")
                step(3, "Choose New Blank Automation, search for Sou and add “Log an expense”.")
                step(4, "Tap Amount, pick Shortcut Input, tap it again and choose Amount. Do the same for Store with Merchant.")
                Button { if let u = URL(string: "shortcuts://") { UIApplication.shared.open(u) } } label: { Label("Open Shortcuts", systemImage: "arrow.up.forward.app") }
            } header: { Text("Every Apple Pay purchase, by itself").textCase(nil) } footer: { Text("Needs iOS 17 or later. Sou sorts stores it knows from your history; for a new one it asks once on the Home screen. Apple's automation sometimes runs late or misses a payment, so glance at your list now and then. Card payments without your phone aren't seen.") }
            Section("Siri") { Text("“Log an expense in Sou”"); Text("“How much did I spend in Sou”") }
            Section {
                Text("Settings › Accessibility › Touch › Back Tap › Double Tap, then pick a shortcut that opens this link:")
                Button { UIPasteboard.general.string = "sou://add"; copied = true } label: { HStack { Text("sou://add").font(.body.monospaced()); Spacer(); Text(copied ? "Copied" : "Copy") } }
            } header: { Text("Tap the back of your iPhone").textCase(nil) } footer: { Text("Also works from the Action button. Pressing and holding the Sou icon opens a new entry too.") }
        }.navigationTitle("Without typing").navigationBarTitleDisplayMode(.inline)
    }
    private func step(_ n: Int, _ t: String) -> some View { HStack(alignment: .top, spacing: 12) { Text("\(n)").font(.headline).monospacedDigit().foregroundStyle(.tint); Text(t) } }
}

// MARK: - Repeating entries

struct RecurringView: View {
    @EnvironmentObject var ledger: Ledger
    @State private var editing: Recurring?

    var body: some View {
        let rules = ledger.data.recurring.sorted { $0.nextDate < $1.nextDate }, found = ledger.detected()
        let inn = rules.filter(\.isIncome).reduce(0.0) { $0 + Double($1.cents) * $1.frequency.perMonth }, out = rules.filter { !$0.isIncome }.reduce(0.0) { $0 + Double($1.cents) * $1.frequency.perMonth }
        List {
            if !rules.isEmpty {
                Section("About every month") {
                    HStack { Text("Comes in"); Spacer(); Text(ledger.round(Int(inn))).monospacedDigit().foregroundStyle(Look.income) }
                    HStack { Text("Goes out"); Spacer(); Text(ledger.round(Int(out))).monospacedDigit() }
                }
            }
            Section {
                ForEach(rules) { r in
                    Button { editing = r } label: { line(ledger.category(r.categoryID), r.note.isEmpty ? (ledger.category(r.categoryID)?.name ?? "") : r.note, "\(r.frequency.rawValue), next \(dayTitle(r.nextDate))", r.isIncome ? r.cents : -r.cents) }.buttonStyle(.plain)
                        .swipeActions { Button("Stop", role: .destructive) { ledger.stop(r) } }
                }
                Button { editing = Recurring(cents: 0, isIncome: false, categoryID: ledger.categories(income: false).first?.id ?? "", note: "", frequency: .monthly, nextDate: Date()) } label: { Label("Add a repeating entry", systemImage: "plus") }
            } footer: { Text("Sou adds each one on its day. If the payment is already in your history (typed or imported from Fin), it's linked instead of added twice.") }
            if !found.isEmpty {
                Section {
                    ForEach(found) { d in
                        HStack { line(ledger.category(d.categoryID), d.name, "\(d.frequency.rawValue), seen \(d.count) times", d.isIncome ? d.cents : -d.cents); Button("Add") { ledger.track(d); haptic() }.buttonStyle(.bordered) }
                    }
                } header: { Text("Found in your history") } footer: { Text("Still recording these in Fin? Then leave them there, and import. Add them here once Sou is your only app.") }
            }
        }
        .navigationTitle("Repeating").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { RecurringEditor(rule: $0) }
    }
    private func line(_ c: Category?, _ a: String, _ b: String, _ cents: Int) -> some View {
        HStack(spacing: 12) { Badge(category: c, size: 34); VStack(alignment: .leading, spacing: 2) { Text(a).lineLimit(1); Text(b).font(.caption).foregroundStyle(.secondary) }; Spacer(minLength: 4); Text(ledger.money(cents, sign: true)).monospacedDigit().lineLimit(1).fixedSize() }.contentShape(Rectangle())
    }
}

struct RecurringEditor: View {
    @EnvironmentObject var ledger: Ledger
    @Environment(\.dismiss) private var dismiss
    @State var rule: Recurring
    @State private var amount = ""
    @State private var ends = false
    @State private var end = Date()
    @State private var past = false
    @State private var stop = false

    var body: some View {
        let old = ledger.data.recurring.contains { $0.id == rule.id }, late = rule.nextDate < Calendar.current.startOfDay(for: Date())
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $rule.isIncome) { Text("Expense").tag(false); Text("Income").tag(true) }.pickerStyle(.segmented)
                        .onChange(of: rule.isIncome) { v in if ledger.category(rule.categoryID)?.isIncome != v { rule.categoryID = ledger.categories(income: v).first?.id ?? "" } }
                    TextField("0.00", text: $amount).keyboardType(.decimalPad).font(.title.bold())
                    TextField("Name (Rent, Netflix…)", text: $rule.note)
                    Picker("Category", selection: $rule.categoryID) { ForEach(ledger.categories(income: rule.isIncome)) { Text("\($0.emoji) \($0.name)").tag($0.id) } }
                }
                Section {
                    Picker("Repeats", selection: $rule.frequency) { ForEach(Frequency.allCases.filter { $0 != .none }) { Text($0.rawValue).tag($0) } }
                    DatePicker(old ? "Next date" : "First date", selection: $rule.nextDate, displayedComponents: .date)
                    if late { Toggle("Also add the dates already past", isOn: $past) }
                    Toggle("Has an end date", isOn: $ends)
                    if ends { DatePicker("Last date", selection: $end, in: rule.nextDate..., displayedComponents: .date) }
                } footer: { if late, !past { Text("Starts at the next date from today.") } }
                if old { Section { Button("Stop repeating", role: .destructive) { stop = true } } }
            }
            .navigationTitle(old ? "Repeating entry" : "New repeating entry").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { rule.cents = Importer.amount(amount) ?? 0; rule.endDate = ends ? end : nil; ledger.save(rule, addPast: past); dismiss() }.disabled((Importer.amount(amount) ?? 0) <= 0 || rule.categoryID.isEmpty)
                }
            }
            .confirmationDialog("Stop “\(rule.note)”?", isPresented: $stop, titleVisibility: .visible) {
                Button("Stop, keep past entries") { ledger.stop(rule); dismiss() }
                Button("Stop and remove what it added", role: .destructive) { ledger.stop(rule, removeEntries: true); dismiss() }
            }
            .onAppear { if rule.cents > 0 { amount = Keypad.plain(rule.cents) }; if let e = rule.endDate { ends = true; end = e } }
        }
    }
}
