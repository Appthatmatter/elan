import Charts
import SwiftUI

struct StatsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    summary
                    examCard
                    forecastCard
                    historyCard
                    decksCard
                    leechCard
                }
                .padding()
            }
            .navigationTitle(L("Progrès", "Progress"))
        }
        .navigationViewStyle(.stack)
    }

    private var summary: some View {
        let ret = store.retention()
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            StatBox(value: "🔥 \(store.streak)", label: L("jours de suite", "day streak"), color: Theme.amber)
            StatBox(value: "\(store.learnedCount)", label: L("cartes commencées", "cards started"), color: Theme.blue)
            StatBox(value: "\(store.matureCount)", label: L("bien ancrées (21 j +)", "well learned (21 d+)"), color: Theme.green)
            StatBox(value: ret.map { "\(Int(($0 * 100).rounded())) %" } ?? "—", label: L("réussite (30 j)", "success (30 d)"), color: Theme.purple)
        }
    }

    @ViewBuilder
    private var examCard: some View {
        if let d = store.daysUntilExam, d >= 0 {
            let enabled = store.cards.filter { store.isDeckEnabled($0.deck) && !$0.isLesson }
            let total = enabled.count
            let learned = enabled.filter { store.state($0.id).phase != .new }.count
            let left = max(0, total - learned)
            let perDay = d > 0 ? Int((Double(left) / Double(d)).rounded(.up)) : left
            VStack(alignment: .leading, spacing: 6) {
                Text(L("🎯 \(store.settings.examType.shortName) dans \(d) jour\(d > 1 ? "s" : "")", "🎯 \(store.settings.examType.shortName) in \(d) day\(d > 1 ? "s" : "")"))
                    .font(.headline)
                Text(L("Il reste \(left) cartes jamais vues dans tes paquets actifs. Pour toutes les voir avant l'examen : ~\(perDay) nouvelles par jour (actuellement \(store.settings.newPerDay)).", "\(left) cards in your active decks are still unseen. To see them all before the exam: ~\(perDay) new per day (currently \(store.settings.newPerDay))."))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            .cardBackground()
        }
    }

    private var forecastCard: some View {
        let f = store.forecast(days: 7)
        let labels = [L("Auj.", "Today"), L("Dem.", "Tmrw"), "J+2", "J+3", "J+4", "J+5", "J+6"]
        let points: [ChartPoint] = f.enumerated().map { ChartPoint(label: labels[$0.offset], value: $0.element) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("Révisions prévues (7 jours)", "Upcoming reviews (7 days)")).font(.headline)
            Chart(points) { p in
                BarMark(x: .value("Jour", p.label), y: .value("Cartes", p.value))
                    .foregroundStyle(Theme.blue)
            }
            .frame(height: 160)
            Text(L("Sans compter les nouvelles cartes.", "Not counting new cards.")).font(.caption).foregroundColor(.secondary)
        }
        .cardBackground()
    }

    private var historyCard: some View {
        let h = store.history(days: 14)
        let points: [ChartPoint] = h.map { ChartPoint(label: $0.0, value: $0.1) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("Réponses (14 derniers jours)", "Answers (last 14 days)")).font(.headline)
            Chart(points) { p in
                BarMark(x: .value("Jour", p.label), y: .value("Réponses", p.value))
                    .foregroundStyle(Theme.green)
            }
            .frame(height: 160)
        }
        .cardBackground()
    }

    private var decksCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Par paquet", "By deck")).font(.headline)
            ForEach(store.decks) { deck in
                let p = store.deckProgress(deck.id)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(deck.emoji) \(deck.name)").font(.subheadline).lineLimit(1)
                        Spacer()
                        Text("\(p.learned)/\(p.total)").font(.caption).foregroundColor(.secondary)
                    }
                    ProgressView(value: p.total == 0 ? 0 : Double(p.learned) / Double(p.total))
                        .tint(store.isDeckEnabled(deck.id) ? Theme.blue : .gray)
                }
            }
        }
        .cardBackground()
    }

    @ViewBuilder
    private var leechCard: some View {
        let l = store.leeches
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("🧲 Cartes qui résistent (\(l.count))", "🧲 Stubborn cards (\(l.count))")).font(.headline)
                Text(L("Oubliées 5 fois ou plus. Astuce : invente ta propre phrase avec le mot, ou écris-la 3 fois à la main.", "Forgotten 5+ times. Tip: make up your own sentence with the word, or write it out 3 times by hand."))
                    .font(.caption)
                    .foregroundColor(.secondary)
                ForEach(l.prefix(15)) { c in
                    Text("• \(plain(c.frenchText))").font(.subheadline)
                }
            }
            .cardBackground()
        }
    }
}

struct ChartPoint: Identifiable {
    let label: String
    let value: Int
    var id: String { label }
}
