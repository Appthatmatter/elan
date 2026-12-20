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
            .navigationTitle("Progrès")
        }
        .navigationViewStyle(.stack)
    }

    private var summary: some View {
        let ret = store.retention()
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            StatBox(value: "🔥 \(store.streak)", label: "jours de suite", color: Theme.amber)
            StatBox(value: "\(store.learnedCount)", label: "cartes commencées", color: Theme.blue)
            StatBox(value: "\(store.matureCount)", label: "bien ancrées (21 j +)", color: Theme.green)
            StatBox(value: ret.map { "\(Int(($0 * 100).rounded())) %" } ?? "—", label: "réussite (30 j)", color: Theme.purple)
        }
    }

    @ViewBuilder
    private var examCard: some View {
        if let d = store.daysUntilExam, d >= 0 {
            let enabled = store.cards.filter { store.isDeckEnabled($0.deck) }
            let total = enabled.count
            let learned = enabled.filter { store.state($0.id).phase != .new }.count
            let left = max(0, total - learned)
            let perDay = d > 0 ? Int((Double(left) / Double(d)).rounded(.up)) : left
            VStack(alignment: .leading, spacing: 6) {
                Text("🎯 \(store.settings.examType == .unsure ? "Examen" : store.settings.examType.rawValue) dans \(d) jour\(d > 1 ? "s" : "")")
                    .font(.headline)
                Text("Il reste \(left) cartes jamais vues dans tes paquets actifs. Pour toutes les voir avant l'examen : ~\(perDay) nouvelles par jour (actuellement \(store.settings.newPerDay)).")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            .cardBackground()
        }
    }

    private var forecastCard: some View {
        let f = store.forecast(days: 7)
        let labels = ["Auj.", "Dem.", "J+2", "J+3", "J+4", "J+5", "J+6"]
        let points: [ChartPoint] = f.enumerated().map { ChartPoint(label: labels[$0.offset], value: $0.element) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Révisions prévues (7 jours)").font(.headline)
            Chart(points) { p in
                BarMark(x: .value("Jour", p.label), y: .value("Cartes", p.value))
                    .foregroundStyle(Theme.blue)
            }
            .frame(height: 160)
            Text("Sans compter les nouvelles cartes.").font(.caption).foregroundColor(.secondary)
        }
        .cardBackground()
    }

    private var historyCard: some View {
        let h = store.history(days: 14)
        let points: [ChartPoint] = h.map { ChartPoint(label: $0.0, value: $0.1) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Réponses (14 derniers jours)").font(.headline)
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
            Text("Par paquet").font(.headline)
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
                Text("🧲 Cartes qui résistent (\(l.count))").font(.headline)
                Text("Oubliées 5 fois ou plus. Astuce : invente ta propre phrase avec le mot, ou écris-la 3 fois à la main.")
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
