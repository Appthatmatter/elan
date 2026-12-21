import SwiftUI

struct StudyView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let request: Store.StudyRequest

    @State private var queue: [String] = []
    @State private var revealed = false
    @State private var shownAt = Date()
    @State private var sessionStart = Date()
    @State private var answered = 0
    @State private var correct = 0
    @State private var started = false
    @State private var finished = false
    @State private var drag: CGFloat = 0
    @State private var initialTotal = 0
    @State private var lastWasCorrect: Bool? = nil
    @State private var tick: Rating? = nil
    @State private var toast: String? = nil

    private var currentCard: Card? {
        guard let id = queue.first else { return nil }
        return store.cardsByID[id]
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if finished || (started && currentCard == nil) {
                FinishedView(answered: answered, correct: correct, minutes: Date().timeIntervalSince(sessionStart) / 60,
                             onMore: { loadMore() }, onClose: { close() })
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
        .onAppear(perform: start)
        .onDisappear { Speaker.shared.stop() }
    }

    // MARK: Session

    private func start() {
        guard !started else { return }
        store.clearUndo()
        queue = store.buildSession(limit: request.limit, extraNew: request.extraNew, deck: request.deck)
        initialTotal = queue.count
        sessionStart = Date()
        shownAt = Date()
        started = true
        if queue.isEmpty { finished = true } else { autoSpeakQuestion() }
    }

    private func loadMore() {
        queue = store.buildSession(limit: nil, extraNew: 5, deck: request.deck)
        initialTotal = answered + queue.count
        finished = queue.isEmpty
        revealed = false
        shownAt = Date()
        autoSpeakQuestion()
    }

    private func close() {
        Speaker.shared.stop()
        store.refreshReminders()
        store.studyRequest = nil
        dismiss()
    }

    private func finishLesson() {
        guard let id = queue.first else { return }
        store.markLessonSeen(id)
        Haptics.tap()
        queue.removeFirst()
        revealed = false
        shownAt = Date()
        if queue.isEmpty { finished = true } else { autoSpeakQuestion() }
    }

    private func reveal() {
        if let c = currentCard, c.isLesson { return }
        guard !revealed else { return }
        Haptics.soft()
        withAnimation(.easeOut(duration: 0.18)) { revealed = true }
        if let c = currentCard, store.settings.autoSpeak, !c.isRecognition {
            Speaker.shared.speak(c.frenchText, language: store.settings.voiceLanguage, rate: store.settings.speechRate)
        }
    }

    private func autoSpeakQuestion() {
        guard store.settings.autoSpeak, let c = currentCard, c.isRecognition, c.speakFront else { return }
        Speaker.shared.speak(c.front, language: store.settings.voiceLanguage, rate: store.settings.speechRate)
    }

    private func rate(_ r: Rating) {
        guard let id = queue.first else { return }
        let seconds = Date().timeIntervalSince(shownAt)
        let next = store.answer(id, rating: r, seconds: seconds)
        if r == .again { Haptics.soft() } else { Haptics.tap() }
        withAnimation(.easeOut(duration: 0.15)) { tick = r }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            withAnimation(.easeIn(duration: 0.2)) { tick = nil }
        }
        answered += 1
        lastWasCorrect = (r != .again)
        if r != .again { correct += 1 }
        queue.removeFirst()
        if next.phase == .learning || next.phase == .relearning {
            // Comes back later in this same session.
            let gap: Int
            switch r {
            case .again: gap = 3
            case .hard: gap = 5
            default: gap = 8
            }
            queue.insert(id, at: min(gap, queue.count))
        }
        revealed = false
        drag = 0
        shownAt = Date()
        if queue.isEmpty {
            Haptics.success()
            finished = true
            store.refreshReminders()
        } else {
            autoSpeakQuestion()
        }
    }

    private func flashToast(_ text: String) {
        Haptics.success()
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            withAnimation { toast = nil }
        }
    }

    private func undo() {
        guard let id = store.undo() else { return }
        if lastWasCorrect == true { correct = max(0, correct - 1) }
        lastWasCorrect = nil
        queue.removeAll { $0 == id }
        queue.insert(id, at: 0)
        answered = max(0, answered - 1)
        finished = false
        revealed = false
        shownAt = Date()
    }

    // MARK: UI pieces

    private var topBar: some View {
        let remaining = queue.count
        let total = max(initialTotal, answered + remaining)
        let fraction = total == 0 ? 0 : Double(answered) / Double(total)
        return VStack(spacing: 8) {
            HStack(spacing: 16) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.title3.weight(.semibold))
                }
                ProgressView(value: min(max(fraction, 0), 1))
                    .tint(Theme.green)
                Button(action: undo) {
                    Image(systemName: "arrow.uturn.backward").font(.title3)
                }
                .disabled(!store.canUndo)
                if let c = currentCard, !finished {
                    Menu {
                        Button {
                            Speaker.shared.speak(c.frenchText, language: store.settings.voiceLanguage,
                                                 rate: store.settings.speechRate)
                        } label: { Label(L("Écouter le français", "Listen to the French"), systemImage: "speaker.wave.2") }
                        Button(role: .destructive) {
                            store.setSuspended(c.id, true)
                            queue.removeAll { $0 == c.id }
                            revealed = false
                            if queue.isEmpty { finished = true } else { autoSpeakQuestion() }
                        } label: { Label(L("Masquer cette carte (je la connais)", "Hide this card (I know it)"), systemImage: "eye.slash") }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                }
            }
            if !finished {
                Text(L("\(remaining) restante\(remaining > 1 ? "s" : "")", "\(remaining) left"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 6)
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
                        .background(Theme.purple)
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
                        .background(Theme.blue)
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
                                       ? store.scheduler.preview(store.state(card.id), rating: r, cardID: card.id, now: Date())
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
                    .background(Theme.blue)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding()
    }
}
