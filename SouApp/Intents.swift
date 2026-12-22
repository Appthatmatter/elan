import AppIntents

/// Runs in the background: from an Apple Pay automation, Siri, the Action button or any shortcut.
struct LogExpenseIntent: AppIntent {
    static var title: LocalizedStringResource = "Log an expense"
    static var description = IntentDescription("Adds an expense to Sou. The category comes from your history.")
    static var openAppWhenRun = false

    /// Text, because Wallet hands over "$12.34" or "12,34 $" depending on the region.
    @Parameter(title: "Amount", requestValueDialog: "How much?") var amount: String
    @Parameter(title: "Store") var store: String?
    @Parameter(title: "Category") var category: String?

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$amount) at \(\.$store)") { \.$category } }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let v = Importer.amount(amount), v != 0 else { return .result(dialog: "Sou couldn't read an amount in “\(amount)”.") }
        let t = Ledger.shared.log(amount: abs(v), name: store ?? "", category: category)
        let c = Ledger.shared.category(t.categoryID)?.name ?? "Other"
        return .result(dialog: "\(Ledger.shared.money(t.cents)) in \(c)\(t.review == true ? ". Check the category in Sou" : "").")
    }
}

struct SpentIntent: AppIntent {
    static var title: LocalizedStringResource = "How much did I spend?"
    static var description = IntentDescription("Today and this month.")
    static var openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let l = Ledger.shared, day = Period(.day, containing: Date()), m = Ledger.totals(l.txns(inMonth: Date())).expense
        let left = l.budget > 0 ? " \(l.budget >= m ? "\(l.money(l.budget - m)) left" : "\(l.money(m - l.budget)) over budget")." : ""
        return .result(dialog: "\(l.money(Ledger.totals(l.txns(from: day.start, to: day.end)).expense)) today, \(l.money(m)) this month.\(left)")
    }
}

struct SouShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogExpenseIntent(), phrases: ["Log an expense in \(.applicationName)", "Add an expense to \(.applicationName)"], shortTitle: "Log an expense", systemImageName: "plus.circle.fill")
        AppShortcut(intent: SpentIntent(), phrases: ["How much did I spend in \(.applicationName)"], shortTitle: "Spent so far", systemImageName: "chart.pie.fill")
    }
}
