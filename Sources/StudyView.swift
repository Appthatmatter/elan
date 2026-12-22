import SwiftUI

struct StudyView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let request: Store.StudyRequest

    /// The card on screen. Chosen live after every answer, exactly like Anki (no pre-built list).
    @State private var current: String? = nil
    @State private var revealed = false
    @State private var shownAt = Date()
    @State private var sessionStart = Date()
    @State private var answered = 0
    @State private var correct = 0
    @State private var started = false
    @State private var finished = false
    @State private var drag: CGFloat = 0
    @State private var reviewsSinceNew = 0
    @State private var history: [(id: String, correct: Bool, kind: Store.Kind)] = []
    @State private var tick: Rating? = nil
    @State private var toast: String? = nil
    /// Learning cards will be due soon: wait screen with a countdown, then continue on its own.
    @State private var waitUntil: Date? = nil
    @State private var editing: Card? = nil
    @State private var now = Date()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var currentCard: Card? {
        guard let id = current else { return nil }
        return store.cardsByID[id]
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if let until = waitUntil, !finished {
                WaitView(until: until, now: now, onClose: { close() })
            } else if finished || (started && currentCard == nil) {
                FinishedView(answered: answered, correct: correct, minutes: Date().timeIntervalSince(sessionStart) / 60,
                             onMore: { store.addExtraNew(5); finished = false; advance() }, onClose: { close() })
            } else if let card = currentCard {
                cardArea(card)
                bottomBar(card)
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            if let t = tick {
                Image(systemName: t == .again ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 54))
                    .foregroundColor(t == .again ? Theme.red : (t == .hard ? Theme.amber : Theme.green))
                    .padding(.top, 70)
                    .padding(.trailing, 24)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .overlay(alignment: .top) {
            if let msg = toast {
                Text(msg)
                    .font(.headline)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .padding(.top, 60)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .elanShake)) { _ in
            guard store.settings.shakeToUndo, store.canUndo else { return }
            undo()
            flashToast(L("↶ Réponse annulée", "↶ Answer undone"))
        }
        .onReceive(clock) { t in
            now = t
            if let until = waitUntil, t >= until {
                waitUntil = nil
                advance()
            }
        }
        .sheet(item: $editing) { c in
            EditCardSheet(card: c).environmentObject(store)
        }
        .onAppear(perform: start)
        .onDisappear { Speaker.shared.stop(); ClipPlayer.shared.stop() }
    }

    // MARK: Session

    private func start() {
        guard !started else { return }
        store.clearUndo()
        if request.extraNew > 0 { store.addExtraNew(request.extraNew) }
        sessionStart = Date()
        started = true
        advance()
    }

    /// Picks the next card from the live queue (learning due now → reviews/new mixed → learn-ahead).
    private func advance() {
        revealed = false
        drag = 0
        shownAt = Date()
        if let limit = request.limit, answered >= limit {
            finished = true
            store.refreshReminders()
            return
        }
        if let id = store.nextCard(deck: request.deck, reviewsSinceNew: reviewsSinceNew) {
            current = id
            waitUntil = nil
            finished = false
            autoSpeakQuestion()
            return
        }
        current = nil
        // Only learning cards left, due later: wait for them if it's soon (Anki shows them when due).
        if let next = store.nextLearningDue(deck: request.deck), next.timeIntervalSinceNow < 30 * 60 {
            waitUntil = next
        } else {
            if answered > 0 { Haptics.success() }
            finished = true
            store.refreshReminders()
        }
    }

    private func close() {
        Speaker.shared.stop()
        store.refreshReminders()
        store.studyRequest = nil
        dismiss()
    }

    private func finishLesson() {
        guard let id = current else { return }
        store.completeLesson(id)
        Haptics.tap()
        answered += 1
        correct += 1
        history.append((id, true, .new))
        advance()
    }

    private func reveal() {
        if let c = currentCard, c.isLesson { return }
        guard !revealed else { return }
        Haptics.soft()
        withAnimation(.easeOut(duration: 0.18)) { revealed = true }
        if let c = currentCard, let clips = c.backAudio, !clips.isEmpty {
            ClipPlayer.shared.play(clips)
        } else if let c = currentCard, store.settings.autoSpeak, !c.isRecognition {
            Speaker.shared.speak(c.frenchText, language: store.settings.voiceLanguage, rate: store.settings.speechRate)
        }
    }

    private func autoSpeakQuestion() {
        ClipPlayer.shared.stop()
        if let c = currentCard, let clips = c.frontAudio, !clips.isEmpty {
            ClipPlayer.shared.play(clips)   // Anki plays a card's audio automatically
            return
        }
        guard store.settings.autoSpeak, let c = currentCard, c.isRecognition, c.speakFront else { return }
        Speaker.shared.speak(c.spokenFront, language: store.settings.voiceLanguage, rate: store.settings.speechRate)
    }

    private func rate(_ r: Rating) {
        guard let id = current else { return }
        let kind = store.kind(of: id)
        let seconds = Date().timeIntervalSince(shownAt)
        let next = store.answer(id, rating: r, seconds: seconds)
        if r == .again { Haptics.soft() } else { Haptics.tap() }
        withAnimation(.easeOut(duration: 0.15)) { tick = r }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            withAnimation(.easeIn(duration: 0.2)) { tick = nil }
        }
        answered += 1
        if r != .again { correct += 1 }
        history.append((id, r != .again, kind))
        switch kind {
        case .new: reviewsSinceNew = 0
        case .review: reviewsSinceNew += 1
        case .learning: break
        }
        if next.leech && r == .again && next.lapses >= 8 {
            flashToast(L("🩹 Carte difficile : modifie-la ou masque-la (⋯)", "🩹 Leech: edit or suspend this card (⋯)"))
        }
        advance()
    }

    private func flashToast(_ text: String) {
        Haptics.success()
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation { toast = nil }
        }
    }

    private func undo() {
        guard let id = store.undo() else { return }
        if let last = history.popLast() {
            if last.correct { correct = max(0, correct - 1) }
            if last.kind == .review { reviewsSinceNew = max(0, reviewsSinceNew - 1) }
        }
        answered = max(0, answered - 1)
        current = id
        waitUntil = nil
        finished = false
        revealed = false
        shownAt = Date()
    }

    private func removeCurrentAndContinue() {
        current = nil
        advance()
    }

    // MARK: UI pieces

    private var topBar: some View {
        let q = store.currentQueue(now: now, deck: request.deck)
        let kind = current.map { store.kind(of: $0) }
        return VStack(spacing: 6) {
            HStack(spacing: 16) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.title3.weight(.semibold))
                }
                .accessibilityLabel(L("Fermer", "Close"))
                Spacer()
                // Anki's three numbers: new + learning + review (the current card's type is underlined).
                HStack(spacing: 10) {
                    countLabel(q.new.count, Theme.blue, active: kind == .new)
                    countLabel(q.learnCount, Theme.red, active: kind == .learning)
                    countLabel(q.reviews.count, Theme.green, active: kind == .review)
                }
                .font(.headline.monospacedDigit())
                Spacer()
                Button(action: undo) {
                    Image(systemName: "arrow.uturn.backward").font(.title3)
                }
                .disabled(!store.canUndo)
                .accessibilityLabel(L("Annuler", "Undo"))
                Menu {
                    if let c = currentCard, !finished {
                        Button {
                            Speaker.shared.speak(c.frenchText, language: store.settings.voiceLanguage,
                                                 rate: store.settings.speechRate)
                        } label: { Label(L("Écouter le français", "Listen to the French"), systemImage: "speaker.wave.2") }
                        Button { store.updateSettings { $0.autoSpeak.toggle() } } label: {
                            store.settings.autoSpeak
                                ? Label(L("Couper la voix automatique", "Turn auto-play off"), systemImage: "speaker.slash")
                                : Label(L("Activer la voix automatique", "Turn auto-play on"), systemImage: "speaker.wave.2.circle")
                        }
                        Button { editing = c } label: { Label(L("Modifier la carte", "Edit card"), systemImage: "pencil") }
                        Button {
                            store.bury(c.id)
                            flashToast(L("Carte reportée à demain", "Card buried until tomorrow"))
                            removeCurrentAndContinue()
                        } label: { Label(L("Reporter à demain", "Bury until tomorrow"), systemImage: "moon.zzz") }
                        Button(role: .destructive) {
                            store.setSuspended(c.id, true)
                            flashToast(L("Carte suspendue", "Card suspended"))
                            removeCurrentAndContinue()
                        } label: { Label(L("Suspendre (ne plus la montrer)", "Suspend (stop showing it)"), systemImage: "eye.slash") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
            }
            if let limit = request.limit, !finished {
                Text(L("\(max(0, limit - answered)) avant la pause", "\(max(0, limit - answered)) to go"))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func countLabel(_ n: Int, _ color: Color, active: Bool) -> some View {
        Text("\(n)")
            .foregroundColor(n > 0 ? color : .secondary.opacity(0.5))
            .underline(active, color: color)
            .fontWeight(active ? .heavy : .semibold)
    }

    private func cardArea(_ card: Card) -> some View {
        ScrollView {
            CardFaceView(card: card, revealed: revealed || card.isLesson)
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: 380)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(swipeHint)
                .offset(x: drag)
                .rotationEffect(.degrees(Double(drag) / 40))
                .padding(.horizontal)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture { if !revealed { reveal() } }
                .simultaneousGesture(swipe)
                .id(card.id)
        }
    }

    @ViewBuilder
    private var swipeHint: some View {
        if revealed && abs(drag) > 30 {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(drag > 0 ? Theme.green : Theme.red, lineWidth: 4)
                .overlay(
                    Text(drag > 0 ? L("JE SAIS ✓", "I KNEW IT ✓") : L("OUBLIÉ ↺", "FORGOT ↺"))
                        .font(.title2.weight(.heavy))
                        .foregroundColor(drag > 0 ? Theme.green : Theme.red)
                        .padding(.top, 14),
                    alignment: .top
                )
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 25)
            .onChanged { v in
                guard revealed, abs(v.translation.width) > abs(v.translation.height) else { return }
                drag = v.translation.width
            }
            .onEnded { v in
                guard revealed else { return }
                if v.translation.width > 110 {
                    rate(.good)
                } else if v.translation.width < -110 {
                    rate(.again)
                } else {
                    withAnimation(.spring()) { drag = 0 }
                }
            }
    }

    @ViewBuilder
    private func bottomBar(_ card: Card) -> some View {
        VStack(spacing: 8) {
            if card.isLesson {
                Button(action: finishLesson) {
                    Text(L("Compris ✓", "Got it ✓"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .background(Theme.purpleFill)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                Text(L("Les cartes qui suivent testent chaque point séparément.", "The next cards test each point one at a time."))
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if !revealed {
                Button(action: reveal) {
                    Text(L("Afficher la réponse", "Show answer"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .background(Theme.blueFill)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                Text(L("Dis la réponse à voix haute d'abord 🗣️", "Say the answer out loud first 🗣️"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                let options: [Rating] = store.settings.fourButtons ? [.again, .hard, .good, .easy] : [.again, .good]
                HStack(spacing: 8) {
                    ForEach(options, id: \.self) { r in
                        RateButton(rating: r,
                                   fourButtons: store.settings.fourButtons,
                                   preview: store.settings.showIntervals
                                       ? store.scheduler.preview(store.state(card.id), rating: r, cardID: card.id, now: now)
                                       : nil,
                                   action: { rate(r) })
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 12)
        .padding(.top, 6)
    }
}

struct RateButton: View {
    let rating: Rating
    let fourButtons: Bool
    let preview: String?
    let action: () -> Void

    private var color: Color {
        switch rating {
        case .again: return Theme.red
        case .hard: return Theme.amber
        case .good: return Theme.green
        case .easy: return Theme.blue
        }
    }

    private var title: String {
        if fourButtons { return rating.label }
        return rating == .again ? L("Oublié", "Forgot") : L("Je sais", "I knew it")
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                if let p = preview {
                    Text(p).font(.caption.weight(.semibold)).monospacedDigit()
                }
                Text(title).font(fourButtons ? .subheadline.weight(.bold) : .headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(color.opacity(0.15))
            .foregroundColor(color)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

struct FinishedView: View {
    @EnvironmentObject var store: Store
    let answered: Int
    let correct: Int
    let minutes: Double
    let onMore: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Text(answered == 0 ? "😌" : "🎉").font(.system(size: 72))
            Text(answered == 0 ? L("Rien à réviser pour l'instant", "Nothing to review right now") : L("Bravo !", "Well done!"))
                .font(.largeTitle.weight(.bold))
            if answered > 0 {
                let pct = min(100, correct * 100 / answered)
                Text(L("\(answered) réponses · \(Int(minutes.rounded(.up))) min · \(pct) % réussies", "\(answered) answers · \(Int(minutes.rounded(.up))) min · \(pct)% correct"))
                    .foregroundColor(.secondary)
            }
            if store.streak > 0 {
                Pill(text: L("🔥 Série : \(store.streak) jour\(store.streak > 1 ? "s" : "")", "🔥 Streak: \(store.streak) day\(store.streak > 1 ? "s" : "")"), color: Theme.amber)
            }
            Spacer()
            Button(action: onMore) {
                Label(L("Encore 5 nouvelles cartes", "5 more new cards"), systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.green.opacity(0.15))
                    .foregroundColor(Theme.green)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Button(action: onClose) {
                Text(L("Terminer", "Done"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.blueFill)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding()
    }
}

/// Only learning cards remain and they aren't due yet: count down, then continue automatically.
struct WaitView: View {
    let until: Date
    let now: Date
    let onClose: () -> Void

    var body: some View {
        let secs = max(0, Int(until.timeIntervalSince(now)))
        VStack(spacing: 16) {
            Spacer()
            Text("⏳").font(.system(size: 64))
            Text(L("Prochaine carte dans \(secs / 60):\(String(format: "%02d", secs % 60))", "Next card in \(secs / 60):\(String(format: "%02d", secs % 60))"))
                .font(.title2.weight(.bold)).monospacedDigit()
            Text(L("Une carte que tu viens d'apprendre revient au bon moment, comme dans Anki. Reste ici ou reviens plus tard : elle t'attendra.",
                   "A card you just learned comes back at the right time, like in Anki. Wait here or come back later: it will be waiting."))
                .font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal)
            Spacer()
            Button(action: onClose) {
                Text(L("Terminer pour l'instant", "Done for now"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.blueFill)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding()
        }
        .keepAwake()
    }
}

/// Fix a card's text (saved as your own correction; works for built-in and imported cards).
struct EditCardSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let card: Card
    @State private var front = ""
    @State private var back = ""

    var body: some View {
        NavigationView {
            Form {
                Section(L("Recto", "Front")) { TextEditor(text: $front).frame(minHeight: 70) }
                Section(L("Verso", "Back")) { TextEditor(text: $back).frame(minHeight: 70) }
            }
            .navigationTitle(L("Modifier", "Edit card"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Annuler", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Enregistrer", "Save")) {
                        store.editCard(card.id, front: front.trimmingCharacters(in: .whitespacesAndNewlines),
                                       back: back.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .disabled(front.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { front = card.front; back = card.back }
        }
    }
}

/// Anki "Add": a new card of your own, studied like the others.
struct AddCardSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var front = ""
    @State private var back = ""
    @State private var reverse = true
    @State private var added = 0
    @FocusState private var focusFront: Bool

    var body: some View {
        NavigationView {
            Form {
                Section(L("Français (recto)", "French (front)")) {
                    TextField(L("ex. se débrouiller", "e.g. se débrouiller"), text: $front, axis: .vertical).focused($focusFront)
                }
                Section(L("Sens (verso)", "Meaning (back)")) {
                    TextField(L("ex. to manage, to get by", "e.g. to manage, to get by"), text: $back, axis: .vertical)
                }
                Section {
                    Toggle(L("Aussi la carte inverse (EN → FR)", "Also the reverse card (EN → FR)"), isOn: $reverse)
                } footer: {
                    Text(added > 0 ? L("✅ \(added) ajoutée(s) dans « Mes cartes ».", "✅ \(added) added to \"My cards\".")
                                   : L("Elles arrivent dans le paquet « Mes cartes », comme de nouvelles cartes.", "They go to the \"My cards\" deck as new cards."))
                }
            }
            .navigationTitle(L("Ajouter", "Add card"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Fermer", "Close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Ajouter", "Add")) {
                        store.addCustomCard(front: front.trimmingCharacters(in: .whitespacesAndNewlines),
                                            back: back.trimmingCharacters(in: .whitespacesAndNewlines), reverse: reverse)
                        added += 1
                        front = ""
                        back = ""
                        focusFront = true
                        Haptics.success()
                    }
                    .disabled(front.trimmingCharacters(in: .whitespaces).isEmpty || back.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { focusFront = true }
        }
    }
}
