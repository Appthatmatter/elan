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
            .searchable(text: $search, prompt: "Chercher un mot (français ou anglais)")
            .navigationTitle("Cartes")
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
                Text("\(p.learned)/\(p.total) commencées\(store.isDeckEnabled(deck.id) ? "" : " · désactivé")")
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
                    Text("Statut : \(statusText(s))").font(.subheadline)
                    if s.phase == .review {
                        Text("Prochaine révision : \(s.due.formatted(date: .abbreviated, time: .omitted))").font(.subheadline)
                        Text("Stabilité : \(String(format: "%.1f", s.stability)) j · Difficulté : \(String(format: "%.1f", s.difficulty))/10")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Text("Révisions : \(s.reps) · Oublis : \(s.lapses)").font(.caption).foregroundColor(.secondary)
                }
                .cardBackground()
                HStack {
                    Button(s.suspended ? "Réactiver" : "Masquer") {
                        store.setSuspended(card.id, !s.suspended)
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Button("Réinitialiser", role: .destructive) {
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
        if s.suspended { return "masquée" }
        switch s.phase {
        case .new: return "nouvelle"
        case .learning: return "en apprentissage"
        case .relearning: return "à réapprendre"
        case .review: return s.stability >= 21 ? "bien ancrée" : "en révision"
        }
    }
}
