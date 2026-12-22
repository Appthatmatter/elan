import SwiftUI

/// At most ONE short advice on the home screen, only when it matters, with one button that solves it.
struct HomeTipCard: View {
    @EnvironmentObject var store: Store
    @State private var refresh = 0
    @State private var askDate = false

    enum Tip: String { case expiring, backupFailed, backup, stopNew, pace, examDate }

    private func dismissed(_ t: Tip, days: Double) -> Bool {
        guard let d = UserDefaults.standard.object(forKey: "tip-\(t.rawValue)") as? Date else { return false }
        return Date().timeIntervalSince(d) < days * 86_400
    }

    private func dismiss(_ t: Tip) {
        UserDefaults.standard.set(Date(), forKey: "tip-\(t.rawValue)")
        refresh += 1
    }

    private var tip: Tip? {
        if let end = Signing.expiry, end.timeIntervalSinceNow < 48 * 3600, !dismissed(.expiring, days: 1) { return .expiring }
        if BackupFolder.failed && !dismissed(.backupFailed, days: 3) { return .backupFailed }
        if !BackupFolder.isSet && store.learnedCount >= 20 && !dismissed(.backup, days: 14) { return .backup }
        if let p = store.pace {
            if p.finalStretch {
                if store.settings.newPerDay > 0 && p.unseen > 0 && !dismissed(.stopNew, days: 30) { return .stopNew }
            } else if suggested(p) > store.settings.newPerDay && !dismissed(.pace, days: 14) { return .pace }
        } else if store.settings.examDate == nil && store.learnedCount >= 10 && !dismissed(.examDate, days: 21) { return .examDate }
        return nil
    }

    /// Rounded up to 5, never above 40 a day (beyond that, reviews become unmanageable).
    private func suggested(_ p: Store.Pace) -> Int { min(40, (p.needed + 4) / 5 * 5) }

    var body: some View {
        Group {
            if let t = tip { card(t) }
        }
        .id(refresh)
        .sheet(isPresented: $askDate) { ExamDateSheet().environmentObject(store) }
    }

    @ViewBuilder
    private func card(_ t: Tip) -> some View {
        switch t {
        case .expiring:
            row("⏳", L("Élan s'arrête \(when(Signing.expiry))", "Élan stops opening \(when(Signing.expiry))"),
                L("Ouvre AltStore › My Apps › Refresh All. Ta progression reste.", "Open AltStore › My Apps › Refresh All. Your progress stays."),
                button: L("C'est fait", "Done"), color: Theme.red) { dismiss(t) }
        case .backupFailed:
            row("⚠️", L("La sauvegarde automatique n'a pas marché", "The automatic backup didn't work"),
                L("Choisis de nouveau le dossier, par exemple dans iCloud Drive.", "Pick the folder again, for example in iCloud Drive."),
                button: L("Choisir", "Choose"), color: Theme.amber) { chooseFolder() }
        case .backup:
            row("🛟", L("Protège ta progression", "Protect your progress"),
                L("Elle n'existe que sur ce téléphone. Choisis un dossier iCloud Drive une fois, Élan s'occupe du reste.",
                  "It only exists on this phone. Pick an iCloud Drive folder once and Élan does the rest."),
                button: L("Choisir un dossier", "Choose a folder"), color: Theme.blue, onClose: { dismiss(t) }) { chooseFolder() }
        case .stopNew:
            row("🏁", L("Dernière ligne droite", "Final stretch"),
                L("L'examen est dans \(store.pace?.daysLeft ?? 0) jours : arrête les nouvelles cartes et consolide.",
                  "The exam is in \(store.pace?.daysLeft ?? 0) days: stop new cards and consolidate."),
                button: L("Arrêter les nouvelles", "Stop new cards"), color: Theme.green, onClose: { dismiss(t) }) {
                store.updateSettings { $0.newPerDay = 0 }
            }
        case .pace:
            let p = store.pace
            let n = p.map(suggested) ?? 15
            let enough = (p?.needed ?? 0) <= 40
            row("📈", L("Passe à \(n) nouvelles cartes par jour", "Go up to \(n) new cards a day"),
                enough ? L("C'est le rythme qu'il faut pour tout voir avant l'examen (actuellement \(store.settings.newPerDay)).",
                           "That's the pace needed to see everything before the exam (now \(store.settings.newPerDay)).")
                       : L("Tu ne verras pas tout avant l'examen, mais les paquets les plus utiles passent en premier.",
                           "You won't see everything before the exam, but the most useful decks come first."),
                button: L("Passer à \(n)", "Switch to \(n)"), color: Theme.blue, onClose: { dismiss(t) }) {
                store.updateSettings { $0.newPerDay = n }
            }
        case .examDate:
            row("🎯", L("Quand est ton examen ?", "When is your exam?"),
                L("Même approximative, la date permet à Élan de régler ton rythme.", "Even a rough date lets Élan set your pace."),
                button: L("Mettre la date", "Set the date"), color: Theme.blue, onClose: { dismiss(t) }) { askDate = true }
        }
    }

    private func when(_ d: Date?) -> String {
        guard let d = d else { return "" }
        return L("le ", "on ") + d.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    private func chooseFolder() {
        FilePicker.shared.pickFolder { url in
            guard BackupFolder.remember(url) else { return }
            if let payload = store.encodedBackup() { BackupFolder.write(payload) }
            refresh += 1
        }
    }

    private func row(_ emoji: String, _ title: String, _ text: String, button: String, color: Color,
                     onClose: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Text(emoji).font(.title3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.bold))
                    Text(text).font(.footnote).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let close = onClose {
                    Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundColor(.secondary).padding(6) }
                        .accessibilityLabel(L("Plus tard", "Later"))
                }
            }
            Button(action: { action(); refresh += 1 }) {
                Text(button).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .tint(color)
        }
        .cardBackground()
    }
}

struct ExamDateSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var date = Calendar.current.date(byAdding: .month, value: 4, to: Date()) ?? Date()
    @State private var exam: ExamType = .unsure

    var body: some View {
        NavigationView {
            Form {
                Picker(L("Examen", "Exam"), selection: $exam) {
                    ForEach(ExamType.allCases) { Text($0.label).tag($0) }
                }
                DatePicker("Date", selection: $date, in: Date()..., displayedComponents: .date)
            }
            .navigationTitle(L("Ton examen", "Your exam"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Annuler", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Enregistrer", "Save")) {
                        store.updateSettings { $0.examDate = date; $0.examType = exam }
                        dismiss()
                    }
                }
            }
            .onAppear {
                exam = store.settings.examType
                if let d = store.settings.examDate { date = d }
            }
        }
    }
}
