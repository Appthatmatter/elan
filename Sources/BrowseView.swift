import SwiftUI

struct BrowseView: View {
    @EnvironmentObject var store: Store
    @State private var search = ""

    var body: some View {
        NavigationView {
            List {
                if search.isEmpty {
                    ForEach(store.decks) { deck in
                        NavigationLink {
                            CardListView(deck: deck)
                        } label: {
                            DeckRow(deck: deck)
                        }
                    }
                } else {
                    ForEach(results) { card in
                        NavigationLink {
                            CardDetailView(card: card)
                        } label: {
                            CardRow(card: card)
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: L("Chercher un mot (français ou anglais)", "Search a word (French or English)"))
            .navigationTitle(L("Cartes", "Cards"))
        }
        .navigationViewStyle(.stack)
    }

    private var results: [Card] {
        let q = search.lowercased().folding(options: .diacriticInsensitive, locale: .current)
        return Array(store.cards.lazy.filter { c in
            c.kind != "rev" &&
                (plain(c.front) + " " + plain(c.back)).lowercased()
                    .folding(options: .diacriticInsensitive, locale: .current).contains(q)
        }.prefix(100))
    }
}

struct DeckRow: View {
    @EnvironmentObject var store: Store
    let deck: Deck
    var body: some View {
        let p = store.deckProgress(deck.id)
        HStack {
            Text(deck.emoji).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(deck.name).font(.body)
                Text(L("\(p.learned)/\(p.total) commencées", "\(p.learned)/\(p.total) started") + (store.isDeckEnabled(deck.id) ? "" : L(" · désactivé", " · off")))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }
}

struct CardRow: View {
    @EnvironmentObject var store: Store
    let card: Card
    var body: some View {
        let s = store.state(card.id)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: plain(card.isProduction ? card.back : card.front)).font(.body).lineLimit(2)
                Text(verbatim: plain(card.isProduction ? card.front : card.back)).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            if s.suspended {
                Image(systemName: "eye.slash").foregroundColor(.secondary)
            } else if s.phase == .review {
                Image(systemName: s.stability >= 21 ? "checkmark.seal.fill" : "checkmark.circle")
                    .foregroundColor(Theme.green)
            } else if s.phase != .new {
                Image(systemName: "circle.lefthalf.filled").foregroundColor(Theme.amber)
            }
        }
    }
}

struct CardListView: View {
    @EnvironmentObject var store: Store
    let deck: Deck
    var body: some View {
        List {
            ForEach(store.cards.filter { $0.deck == deck.id }) { card in
                NavigationLink {
                    CardDetailView(card: card)
                } label: {
                    CardRow(card: card)
                }
            }
        }
        .navigationTitle("\(deck.emoji) \(deck.name)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CardDetailView: View {
    @EnvironmentObject var store: Store
    let card: Card

    var body: some View {
        let s = store.state(card.id)
        ScrollView {
            VStack(spacing: 16) {
                CardFaceView(card: card, revealed: true)
                    .padding(20)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Statut : \(statusText(s))", "Status: \(statusText(s))")).font(.subheadline)
                    if s.phase == .review {
                        Text(L("Prochaine révision : \(s.due.formatted(date: .abbreviated, time: .omitted))", "Next review: \(s.due.formatted(date: .abbreviated, time: .omitted))")).font(.subheadline)
                        Text(L("Stabilité : ", "Stability: ") + String(format: "%.1f", s.stability) + L(" j · Difficulté : ", " d · Difficulty: ") + String(format: "%.1f", s.difficulty) + "/10")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Text(L("Révisions : \(s.reps) · Oublis : \(s.lapses)", "Reviews: \(s.reps) · Lapses: \(s.lapses)")).font(.caption).foregroundColor(.secondary)
                }
                .cardBackground()
                HStack {
                    Button(s.suspended ? L("Réactiver", "Unhide") : L("Masquer", "Hide")) {
                        store.setSuspended(card.id, !s.suspended)
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Button(L("Réinitialiser", "Reset"), role: .destructive) {
                        store.resetCard(card.id)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statusText(_ s: CardState) -> String {
        if s.suspended { return L("masquée", "hidden") }
        switch s.phase {
        case .new: return L("nouvelle", "new")
        case .learning: return L("en apprentissage", "learning")
        case .relearning: return L("à réapprendre", "relearning")
        case .review: return s.stability >= 21 ? L("bien ancrée", "well learned") : L("en révision", "in review")
        }
    }
}
