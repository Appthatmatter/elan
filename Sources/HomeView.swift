import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var adding = false

    var body: some View {
        let q = store.currentQueue()
        let today = store.today
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    todayCard(q, today: today)
                    HomeTipCard()
                    DeckListSection(queue: q)
                }
                .padding()
            }
            .navigationTitle("Élan")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel(L("Ajouter une carte", "Add card"))
                }
            }
            .sheet(isPresented: $adding) { AddCardSheet().environmentObject(store) }
        }
        .navigationViewStyle(.stack)
    }

    private var header: some View {
        HStack(spacing: 10) {
            if store.streak > 0 {
                Pill(text: L("🔥 \(store.streak) jour\(store.streak > 1 ? "s" : "") de suite", "🔥 \(store.streak)-day streak"), color: Theme.amber)
            } else {
                Pill(text: L("🌱 Commence ta série aujourd'hui", "🌱 Start your streak today"), color: Theme.green)
            }
            Spacer()
            if let d = store.daysUntilExam, d >= 0 {
                Pill(text: L("🎯 \(store.settings.examType.shortName) : J-\(d)", "🎯 \(store.settings.examType.shortName): \(d) days"),
                     color: Theme.red)
            }
        }
    }

    /// Anki's overview: the three numbers and one big button.
    private func todayCard(_ q: Store.Queue, today: DayStat) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 0) {
                bigCount(q.new.count, L("Nouvelles", "New"), Theme.blue)
                bigCount(q.learnCount, L("En cours", "Learning"), Theme.red)
                bigCount(q.reviews.count, L("À revoir", "To review"), Theme.green)
            }
            if q.total > 0 {
                Button {
                    Haptics.tap()
                    store.studyRequest = Store.StudyRequest()
                } label: {
                    VStack(spacing: 2) {
                        Text(L("Étudier", "Study now")).font(.title2.weight(.bold))
                        Text(L("~\(store.estimatedMinutes(q)) min", "~\(store.estimatedMinutes(q)) min")).font(.subheadline).opacity(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.blueFill)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                if q.total > 10 {
                    Button {
                        Haptics.tap()
                        store.studyRequest = Store.StudyRequest(limit: 10)
                    } label: {
                        Label(L("Pas motivé ? Juste 10 cartes", "Not motivated? Just 10 cards"), systemImage: "bolt.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Theme.amber)
                    }
                }
            } else {
                Text(today.reviews > 0 ? L("✅ Fini pour aujourd'hui. Reviens demain.", "✅ Done for today. Come back tomorrow.")
                                       : L("Rien à étudier pour l'instant.", "Nothing to study right now."))
                    .font(.headline)
                if let next = store.nextLearningDue(deck: nil) {
                    Text(L("Une carte en apprentissage revient à \(next.formatted(date: .omitted, time: .shortened)).",
                           "A learning card comes back at \(next.formatted(date: .omitted, time: .shortened))."))
                        .font(.caption).foregroundColor(.secondary)
                }
                Button {
                    Haptics.tap()
                    store.studyRequest = Store.StudyRequest(limit: nil, extraNew: 5)
                } label: {
                    Label(L("Apprendre 5 cartes de plus", "Learn 5 more cards"), systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Theme.green)
                }
            }
            Text(L("Aujourd'hui : \(today.reviews) réponses · \(Int(today.seconds / 60)) min", "Today: \(today.reviews) answers · \(Int(today.seconds / 60)) min"))
                .font(.caption).foregroundColor(.secondary)
        }
        .cardBackground()
    }

    private func bigCount(_ n: Int, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundColor(n > 0 ? color : .secondary.opacity(0.5))
            Text(label).font(.caption).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Anki-style deck list: tap a deck to study only that deck. Blue = new, red = learning, green = due.
struct DeckListSection: View {
    @EnvironmentObject var store: Store
    let queue: Store.Queue
    @State private var importing = false

    var body: some View {
        let counts = deckCounts()
        let shown = store.decks.filter { store.isDeckEnabled($0.id) }
        let titles = stepTitles(shown)
        let current = store.currentStep
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("Paquets", "Decks")).font(.title3.weight(.bold))
                Spacer()
                HStack(spacing: 10) {
                    Text(L("Nouv.", "New")).foregroundColor(Theme.blue)
                    Text(L("Appr.", "Learn")).foregroundColor(Theme.red)
                    Text(L("À rév.", "Due")).foregroundColor(Theme.green)
                }
                .font(.caption2.weight(.semibold))
            }
            .padding(.bottom, 8)
            ForEach(shown) { deck in
                let c = counts[deck.id] ?? (0, 0, 0)
                if let title = titles[deck.id] {
                    HStack(spacing: 6) {
                        Text(title)
                        if deck.step == current { Text(L("← tu es ici", "← you are here")) }
                        Spacer(minLength: 0)
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(deck.step == current ? Theme.blue : .secondary)
                    .padding(.top, 14)
                    .padding(.bottom, 2)
                }
                Button {
                    Haptics.tap()
                    store.studyRequest = Store.StudyRequest(limit: nil, extraNew: 0, deck: deck.id)
                } label: {
                    HStack(spacing: 10) {
                        Text(deck.emoji).font(.title3)
                        Text(number(deck) + deck.name.replacingOccurrences(of: "Vocabulaire · ", with: ""))
                            .font(.subheadline)
                            .foregroundColor(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 6)
                        CountText(n: c.0, color: Theme.blue)
                        CountText(n: c.1, color: Theme.red)
                        CountText(n: c.2, color: Theme.green)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider()
            }
            Button {
                FilePicker.shared.pickMany { urls in store.importFiles(urls) }
            } label: {
                Label(L("Importer des paquets Anki (un ou plusieurs)", "Import Anki decks (one or several)"),
                      systemImage: "tray.and.arrow.down.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
            .padding(.top, 12)
            .disabled(store.importBusy)
            if store.importBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("Import en cours… ", "Importing… ") + (store.importProgress ?? "")).font(.caption).lineLimit(1)
                }
                .padding(.top, 6)
            }
        }
        .cardBackground()
    }

    /// "29 · " in front of the built-in sections, so a section can be found by its number.
    private func number(_ deck: Deck) -> String {
        guard deck.step != nil, deck.id != Store.guideDeck, deck.id != Store.reverseDeck, Int(deck.id) != nil else { return "" }
        return deck.id + " · "
    }

    /// Title above the first deck of each step of the staircase.
    private func stepTitles(_ shown: [Deck]) -> [String: String] {
        var out: [String: String] = [:]
        var last: Int? = nil
        for d in shown {
            guard let s = d.step, s > 0, s < store.steps.count else { continue }
            if s != last { out[d.id] = L("Étape \(s) · \(store.steps[s].fr)", "Step \(s) · \(store.steps[s].en)") }
            last = s
        }
        return out
    }

    /// Counts per deck from today's queue (new / learning / due).
    private func deckCounts() -> [String: (Int, Int, Int)] {
        // Each deck shows what a deck-only session would contain.
        store.queuesByDeck().mapValues { ($0.new.count, $0.learnCount, $0.reviews.count) }
    }
}

struct CountText: View {
    let n: Int
    let color: Color
    var body: some View {
        Text("\(n)")
            .font(.subheadline.weight(n > 0 ? .bold : .regular).monospacedDigit())
            .foregroundColor(n > 0 ? color : Color.secondary.opacity(0.5))
            .frame(minWidth: 26, alignment: .trailing)
    }
}

struct StatBox: View {
    let value: String
    let label: String
    let color: Color
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.bold)).foregroundColor(color)
            Text(label).font(.caption).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct ProgressRing: View {
    let done: Int
    let remaining: Int

    var fraction: Double {
        let total = done + remaining
        return total == 0 ? 0 : Double(done) / Double(total)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.blue.opacity(0.12), lineWidth: 18)
            Circle()
                .trim(from: 0, to: CGFloat(remaining == 0 && done > 0 ? 1 : fraction))
                .stroke(remaining == 0 && done > 0 ? Theme.green : Theme.blue,
                        style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.6), value: fraction)
            VStack(spacing: 2) {
                Text("\(done)")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                Text(remaining == 0 ? (done > 0 ? L("terminé 🎉", "done 🎉") : L("rien à faire", "nothing to do")) : L("fait · \(remaining) restantes", "done · \(remaining) left"))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
    }
}
