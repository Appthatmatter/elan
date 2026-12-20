import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let q = store.currentQueue()
        let today = store.today
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    ProgressRing(done: today.reviews, remaining: q.total)
                        .frame(height: 190)
                        .padding(.top, 4)
                    if q.total > 0 {
                        startButtons(q)
                    } else {
                        allDone
                    }
                    countsRow(q, today: today)
                    tipCard
                }
                .padding()
            }
            .navigationTitle("Élan")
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

    private func startButtons(_ q: Store.Queue) -> some View {
        VStack(spacing: 12) {
            Button {
                Haptics.tap()
                store.studyRequest = Store.StudyRequest()
            } label: {
                VStack(spacing: 4) {
                    Text(L("Commencer", "Start")).font(.title2.weight(.bold))
                    Text(L("\(q.total) cartes · ~\(store.estimatedMinutes(q.total)) min", "\(q.total) cards · ~\(store.estimatedMinutes(q.total)) min"))
                        .font(.subheadline)
                        .opacity(0.9)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(Theme.blue)
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            if q.total > 10 {
                Button {
                    Haptics.tap()
                    store.studyRequest = Store.StudyRequest(limit: 10)
                } label: {
                    Label(L("Pas motivé ? Juste 10 cartes (2 min)", "Not motivated? Just 10 cards (2 min)"), systemImage: "bolt.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.amber.opacity(0.15))
                        .foregroundColor(Theme.amber)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    private var allDone: some View {
        VStack(spacing: 10) {
            Text(L("✅ Tout est fait pour aujourd'hui !", "✅ All done for today!"))
                .font(.title3.weight(.bold))
            Text(L("Ta mémoire travaille maintenant en arrière-plan. Reviens demain.", "Your memory is working in the background now. Come back tomorrow."))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button {
                Haptics.tap()
                store.studyRequest = Store.StudyRequest(limit: nil, extraNew: 5)
            } label: {
                Label(L("Apprendre 5 cartes de plus", "Learn 5 more cards"), systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.green.opacity(0.15))
                    .foregroundColor(Theme.green)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .cardBackground()
    }

    private func countsRow(_ q: Store.Queue, today: DayStat) -> some View {
        HStack(spacing: 10) {
            StatBox(value: "\(q.new.count)", label: L("nouvelles", "new"), color: Theme.blue)
            StatBox(value: "\(q.reviews.count + q.learning.count)", label: L("à réviser", "to review"), color: Theme.green)
            StatBox(value: L("\(Int(today.seconds / 60)) min", "\(Int(today.seconds / 60)) min"), label: L("aujourd'hui", "today"), color: Theme.purple)
        }
    }

    private var tipCard: some View {
        let tips = [
            L("Dis la réponse À VOIX HAUTE avant de retourner la carte : c'est ce qui la fait rester.", "Say the answer OUT LOUD before flipping the card: that's what makes it stick."),
            L("Glisse la carte vers la droite si tu savais, vers la gauche si tu as oublié.", "Swipe the card right if you knew it, left if you forgot."),
            L("Oublier une carte, c'est normal : c'est justement là que la mémoire se renforce.", "Forgetting a card is normal: that's exactly when memory gets stronger."),
            L("Pour une voix plus naturelle : Réglages iPhone › Accessibilité › Contenu énoncé › Voix › Français › télécharge une voix « Améliorée ».", "For a more natural voice: iPhone Settings › Accessibility › Spoken Content › Voices › French › download an \"Enhanced\" voice."),
            L("L'onglet Examen te fait pratiquer l'oral et l'écrit avec un chronomètre, comme le jour J.", "The Exam tab lets you practise speaking and writing with a timer, just like exam day."),
            L("Active les cartes « Inverse » dans Réglages quand les premières cartes deviennent faciles.", "Turn on \"Reverse\" cards in Settings once the first cards feel easy."),
        ]
        let i = Calendar.current.component(.day, from: Date()) % tips.count
        return VStack(alignment: .leading, spacing: 6) {
            Text(L("💡 Astuce", "💡 Tip")).font(.headline)
            Text(tips[i]).font(.subheadline).foregroundColor(.secondary)
        }
        .cardBackground()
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
