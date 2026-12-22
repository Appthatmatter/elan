import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var shareItem: ShareItem? = nil
    @State private var importing = false
    @State private var importMode: ImportMode = .backup

    enum ImportMode { case backup, apkg }
    @State private var confirmReset = false
    @State private var message: String? = nil
    @State private var folderSet = BackupFolder.isSet
    @AppStorage(UILang.key) private var uiEnglish = false

    private func bind<T>(_ kp: WritableKeyPath<Settings, T>) -> Binding<T> {
        Binding(get: { store.settings[keyPath: kp] },
                set: { v in store.updateSettings { $0[keyPath: kp] = v } })
    }

    private var reminderTime: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: store.settings.reminderHour, minute: store.settings.reminderMinute,
                                  second: 0, of: Date()) ?? Date()
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            store.updateSettings { s in
                s.reminderHour = c.hour ?? 19
                s.reminderMinute = c.minute ?? 0
            }
            store.refreshReminders()
        })
    }

    private var examDate: Binding<Date> {
        Binding(get: { store.settings.examDate ?? Date() },
                set: { d in store.updateSettings { $0.examDate = d } })
    }

    private var hasExamDate: Binding<Bool> {
        Binding(get: { store.settings.examDate != nil },
                set: { on in
                    store.updateSettings {
                        $0.examDate = on ? (Calendar.current.date(byAdding: .month, value: 3, to: Date()) ?? Date()) : nil
                    }
                })
    }

    private var remindersOn: Binding<Bool> {
        Binding(get: { store.settings.remindersOn },
                set: { on in
                    if on {
                        Reminders.requestPermission { granted in
                            store.updateSettings { $0.remindersOn = granted }
                            if !granted { message = L("Autorise les notifications dans Réglages iPhone › Élan.", "Allow notifications in iPhone Settings › Élan.") }
                            store.refreshReminders()
                        }
                    } else {
                        store.updateSettings { $0.remindersOn = false }
                        store.refreshReminders()
                    }
                })
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Toggle("English interface 🇬🇧 / Interface en anglais", isOn: $uiEnglish)
                } footer: {
                    Text(L("Les cartes restent en français avec leur traduction anglaise.", "Cards stay in French with their English translation."))
                }
                importSection
                studySection
                ankiSection
                voiceSection
                reminderSection
                examSection
                Section(L("Paquets", "Decks")) {
                    NavigationLink(L("Choisir les paquets étudiés", "Choose decks to study")) { DeckToggleView() }
                    Toggle(L("Cartes inverses (anglais → français)", "Reverse cards (English → French)"), isOn: bind(\.reverseEnabled))
                }
                backupSection
                aboutSection
            }
            .navigationTitle(L("Réglages", "Settings"))
            .sheet(item: $shareItem) { item in ActivityView(items: [item.url]) }
            .alert(L("Effacer toute ta progression ?", "Erase all your progress?"), isPresented: $confirmReset) {
                Button(L("Effacer", "Erase"), role: .destructive) { store.resetAllProgress(); store.refreshReminders() }
                Button(L("Annuler", "Cancel"), role: .cancel) {}
            } message: {
                Text(L("Exporte une sauvegarde avant, si tu veux pouvoir revenir en arrière.", "Export a backup first if you want to be able to go back."))
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
    }

    private var studySection: some View {
        Section {
            Stepper(L("Nouvelles cartes / jour : \(store.settings.newPerDay)", "New cards / day: \(store.settings.newPerDay)"), value: bind(\.newPerDay), in: 0...60, step: 5)
            Stepper(L("Révisions max / jour : \(store.settings.maxReviewsPerDay)", "Max reviews / day: \(store.settings.maxReviewsPerDay)"), value: bind(\.maxReviewsPerDay),
                    in: 50...1000, step: 50)
            Toggle(L("Ouvrir directement les cartes au lancement", "Open straight into cards at launch"), isOn: bind(\.autoStart))
            Toggle(L("4 boutons (Encore / Difficile / Bien / Facile)", "4 buttons (Again / Hard / Good / Easy)"), isOn: bind(\.fourButtons))
            Toggle(L("Afficher les intervalles sur les boutons", "Show intervals on buttons"), isOn: bind(\.showIntervals))
            Toggle(L("Secouer pour annuler la dernière réponse", "Shake to undo the last answer"), isOn: bind(\.shakeToUndo))
            Toggle(L("Toujours afficher les astuces et détails", "Always show tips & details"), isOn: bind(\.expandDetails))
            Picker(L("Mémorisation visée", "Target retention"), selection: bind(\.desiredRetention)) {
                Text(L("85 % (moins de révisions)", "85% (fewer reviews)")).tag(0.85)
                Text(L("90 % (recommandé)", "90% (recommended)")).tag(0.90)
                Text("93 %").tag(0.93)
                Text(L("95 % (beaucoup de révisions)", "95% (many reviews)")).tag(0.95)
            }
            Picker(L("Intervalle maximum", "Maximum interval"), selection: bind(\.maxIntervalDays)) {
                Text(L("3 mois", "3 months")).tag(90)
                Text(L("6 mois", "6 months")).tag(180)
                Text(L("1 an", "1 year")).tag(365)
                Text(L("2 ans", "2 years")).tag(730)
            }
        } header: {
            Text(L("Étude", "Study"))
        } footer: {
            Text(L("Élan calcule les intervalles avec FSRS, la méthode qu'Anki propose aussi. Avec un examen proche, un intervalle maximum de 3 mois te fait revoir chaque carte avant le jour J.", "Élan sets intervals with FSRS, the method Anki also offers. With an exam coming up, a 3-month maximum interval makes sure you see every card again before the day."))
        }
    }

    private func stepsBinding(_ kp: WritableKeyPath<Settings, [Double]>, allowEmpty: Bool) -> Binding<String> {
        Binding(get: { store.settings[keyPath: kp].map(Self.stepText).joined(separator: " ") },
                set: { text in
                    let steps = text.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Self.parseStep(String($0)) }
                    if !steps.isEmpty || allowEmpty { store.updateSettings { $0[keyPath: kp] = steps } }
                })
    }

    static func stepText(_ m: Double) -> String {
        if m >= 1440, m.truncatingRemainder(dividingBy: 1440) == 0 { return "\(Int(m / 1440))d" }
        if m >= 60, m.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(m / 60))h" }
        return "\(Int(m))m"
    }

    /// "1m", "10m", "1h", "1d" (or a bare number = minutes), like Anki's step field.
    static func parseStep(_ t: String) -> Double? {
        let s = t.lowercased().trimmingCharacters(in: .whitespaces)
        guard let unit = s.last else { return nil }
        if unit.isNumber { return Double(s).flatMap { $0 > 0 ? $0 : nil } }
        guard let v = Double(s.dropLast()), v > 0 else { return nil }
        switch unit {
        case "m": return v
        case "h": return v * 60
        case "d", "j": return v * 1440
        case "s": return max(1, v / 60)
        default: return nil
        }
    }

    private var ankiSection: some View {
        Section {
            HStack {
                Text(L("Étapes d'apprentissage", "Learning steps"))
                Spacer()
                TextField("1m 10m", text: stepsBinding(\.learningSteps, allowEmpty: false))
                    .multilineTextAlignment(.trailing).frame(maxWidth: 130)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            HStack {
                Text(L("Étapes de réapprentissage", "Relearning steps"))
                Spacer()
                TextField("10m", text: stepsBinding(\.relearningSteps, allowEmpty: true))
                    .multilineTextAlignment(.trailing).frame(maxWidth: 130)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Picker(L("Le jour suivant commence à", "Next day starts at"), selection: bind(\.dayStartHour)) {
                ForEach(0..<12, id: \.self) { h in Text("\(h):00").tag(h) }
            }
            Toggle(L("Reporter les cartes sœurs au lendemain", "Bury sibling cards until tomorrow"), isOn: bind(\.burySiblings))
            Toggle(L("Nouvelles cartes même en cas de retard", "New cards ignore review limit"), isOn: bind(\.newIgnoresReviewLimit))
        } header: {
            Text(L("Options du paquet (comme Anki)", "Deck options (like Anki)"))
        } footer: {
            Text(L("Mêmes réglages par défaut qu'Anki : étapes 1m 10m, réapprentissage 10m, nouveau jour à 4 h. Au-delà de 100 révisions en retard, les nouvelles cartes se mettent en pause jusqu'à ce que tu rattrapes (sauf si tu actives l'option ci-dessus).",
                   "Same defaults as Anki: steps 1m 10m, relearning 10m, new day at 4 a.m. With more than 100 overdue reviews, new cards pause until you catch up (unless you turn on the option above)."))
        }
    }

    private var voiceSection: some View {
        Section {
            Toggle(L("Lecture automatique", "Auto-play audio"), isOn: bind(\.autoSpeak))
            Picker(L("Accent", "Accent"), selection: bind(\.voiceLanguage)) {
                Text(L("Québécois / Canada (fr-CA)", "Québec / Canada (fr-CA)")).tag("fr-CA")
                Text(L("France (fr-FR)", "France (fr-FR)")).tag("fr-FR")
            }
            VStack(alignment: .leading) {
                Text(L("Vitesse", "Speed"))
                Slider(value: bind(\.speechRate), in: 0.3...0.6)
            }
            Button {
                Speaker.shared.speak("Bonjour ! Je m'appelle Élan. On révise ensemble aujourd'hui ?",
                                     language: store.settings.voiceLanguage, rate: store.settings.speechRate)
            } label: {
                Label(L("Tester la voix", "Test the voice"), systemImage: "speaker.wave.2.fill")
            }
        } header: {
            Text(L("Voix française", "French voice"))
        } footer: {
            Text(L("Pour une voix beaucoup plus naturelle : Réglages iPhone › Accessibilité › Contenu énoncé › Voix › Français (Canada) › télécharge une voix « Améliorée » ou « Premium ». Élan choisit automatiquement la meilleure voix installée.", "For a much more natural voice: iPhone Settings › Accessibility › Spoken Content › Voices › French (Canada) › download an \"Enhanced\" or \"Premium\" voice. Élan picks the best installed voice automatically."))
        }
    }

    private var reminderSection: some View {
        Section {
            Toggle(L("Rappels", "Reminders"), isOn: remindersOn)
            if store.settings.remindersOn {
                DatePicker(L("Heure", "Time"), selection: reminderTime, displayedComponents: .hourAndMinute)
                Toggle(L("Rappel du soir si pas encore révisé", "Evening reminder if not studied yet"), isOn: bind(\.eveningNudge))
                Toggle(L("Rappel pour renouveler l'app (AltStore)", "Reminder to renew the app (AltStore)"), isOn: bind(\.renewReminder))
            }
        } header: {
            Text(L("Rappels", "Reminders"))
        } footer: {
            Text(L("Aucun rappel si tu as déjà révisé ce jour-là.", "No reminder if you've already studied that day."))
        }
    }

    private var examSection: some View {
        Section(L("Examen", "Exam")) {
            Picker(L("Examen", "Exam"), selection: bind(\.examType)) {
                ForEach(ExamType.allCases) { Text($0.label).tag($0) }
            }
            Toggle(L("Date connue", "Date known"), isOn: hasExamDate)
            if store.settings.examDate != nil {
                DatePicker("Date", selection: examDate, displayedComponents: .date)
            }
        }
    }

    private var backupSection: some View {
        Section {
            if folderSet {
                VStack(alignment: .leading, spacing: 2) {
                    Label(L("Sauvegarde automatique activée", "Automatic backup is on"), systemImage: "checkmark.icloud.fill")
                        .foregroundColor(BackupFolder.failed ? Theme.amber : Theme.green)
                    Text(BackupFolder.failed ? L("La dernière copie a échoué : choisis de nouveau le dossier.", "The last copy failed: pick the folder again.")
                         : (BackupFolder.lastBackup.map { L("Dernière copie : ", "Last copy: ") + $0.formatted(date: .abbreviated, time: .shortened) }
                            ?? L("Première copie en quittant l'app.", "First copy when you leave the app.")))
                        .font(.caption).foregroundColor(.secondary)
                }
                Button(L("Arrêter la sauvegarde automatique", "Turn off automatic backup")) { BackupFolder.forget(); folderSet = false }
            }
            Button {
                FilePicker.shared.pickFolder { url in
                    guard BackupFolder.remember(url), let payload = store.encodedBackup(), BackupFolder.write(payload) else {
                        message = L("Impossible d'écrire dans ce dossier. Essaie un dossier d'iCloud Drive.", "Couldn't write to that folder. Try one in iCloud Drive.")
                        folderSet = BackupFolder.isSet
                        return
                    }
                    folderSet = true
                    message = L("Sauvegarde automatique activée ✅", "Automatic backup is on ✅")
                }
            } label: {
                Label(folderSet ? L("Changer de dossier", "Change folder") : L("Sauvegarde automatique dans iCloud Drive…", "Automatic backup to iCloud Drive…"),
                      systemImage: "folder.badge.gearshape")
            }
            Button {
                exportBackup()
            } label: {
                Label(L("Exporter ma progression", "Export my progress"), systemImage: "square.and.arrow.up")
            }
            Button {
                FilePicker.shared.pick { url in handleImport(.success(url)) }
            } label: {
                Label(L("Importer une sauvegarde", "Import a backup"), systemImage: "square.and.arrow.down")
            }
            Button(role: .destructive) {
                confirmReset = true
            } label: {
                Label(L("Tout recommencer", "Start over"), systemImage: "trash")
            }
        } header: {
            Text(L("Sauvegarde", "Backup"))
        } footer: {
            Text(L("Supprimer l'app efface tout ce qu'elle contient. Choisis un dossier une seule fois et Élan y garde une copie à jour : progression, cartes à toi et paquets importés (sauf audio et images). Pour récupérer : « Importer une sauvegarde » › Elan-backup.json.",
                   "Deleting the app erases everything in it. Pick a folder once and Élan keeps an up-to-date copy there: progress, your own cards and imported decks (not audio or images). To recover: \"Import a backup\" › Elan-backup.json."))
        }
    }

    private var aboutSection: some View {
        Section(L("À propos", "About")) {
            HStack {
                Text("Version")
                Spacer()
                Text((Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0")
                    .foregroundColor(.secondary)
            }
            HStack {
                Text(L("Cartes", "Cards"))
                Spacer()
                Text("\(store.cards.count)").foregroundColor(.secondary)
            }
            Text(L("Application libre et open source (licence MIT). Aucune publicité, aucun compte. Tout reste sur ton iPhone, sauf la transcription de l'oral si ton iPhone ne sait pas la faire lui-même (serveurs d'Apple).", "Free, open-source app (MIT licence). No ads, no account. Everything stays on your iPhone, except speech transcription when your iPhone can't do it itself (Apple's servers)."))
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }

    private func exportBackup() {
        guard let payload = store.encodedBackup() else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Elan-sauvegarde-\(f.string(from: Date())).json")
        do {
            try payload.write(to: url, options: .atomic)
            shareItem = ShareItem(url: url)
        } catch {
            message = L("Export impossible : \(error.localizedDescription)", "Export failed: \(error.localizedDescription)")
        }
    }

    private var importSection: some View {
        Section {
            Button {
                FilePicker.shared.pickMany { urls in store.importFiles(urls) }
            } label: {
                Label(L("Importer des paquets Anki (un ou plusieurs)", "Import Anki decks (one or several)"), systemImage: "tray.and.arrow.down.fill")
            }
            .disabled(store.importBusy)
            if store.importBusy {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(L("Import en cours… ", "Importing… ") + (store.importProgress ?? "")).lineLimit(1)
                }
            }
            Toggle(L("Garder ma progression Anki", "Keep my Anki progress"), isOn: bind(\.importKeepsProgress))
            ForEach(store.imported.decks) { d in
                HStack {
                    Text("📥 \(d.name)")
                    Spacer()
                    Text("\(store.deckProgress(d.id).total)").foregroundColor(.secondary)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        store.deleteImportedDeck(d.id)
                    } label: {
                        Label(L("Supprimer", "Delete"), systemImage: "trash")
                    }
                }
            }
        } header: {
            Text(L("Paquets Anki", "Anki decks"))
        } footer: {
            Text(L("Choisis plusieurs fichiers d'un coup dans le sélecteur (« Sélectionner »), ou partage-les depuis Fichiers vers Élan. Les cartes suivent les modèles Anki du paquet (recto/verso, inversées, textes à trous), avec l'audio et les images. Avec « Garder ma progression », les cartes déjà révisées dans Anki gardent leurs échéances. Glisse un paquet vers la gauche pour le supprimer.",
                   "Pick several files at once in the picker (\"Select\"), or share them from Files to Élan. Cards follow the deck's Anki templates (front/back, reversed, cloze) with audio and images. With \"Keep my Anki progress\", cards you already reviewed in Anki keep their due dates. Swipe a deck left to delete it."))
        }
    }

    private func handleApkg(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            store.importFile(url: url)
        case .failure(let error):
            message = L("Import impossible : ", "Import failed: ") + error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let raw = try? Data(contentsOf: url), store.importProgress(from: raw) {
                message = L("Sauvegarde importée ✅", "Backup imported ✅")
                store.refreshReminders()
            } else {
                message = L("Ce fichier n'est pas une sauvegarde Élan valide.", "This file is not a valid Élan backup.")
            }
        case .failure(let error):
            message = L("Import impossible : \(error.localizedDescription)", "Import failed: \(error.localizedDescription)")
        }
    }
}

struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct DeckToggleView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        List {
            Section {
                let builtIn = store.decks.filter { $0.kind != "imported" && $0.kind != "custom" && $0.id != "99" }.map { $0.id }
                let allOff = builtIn.allSatisfy { store.settings.disabledDecks.contains($0) }
                Button(allOff ? L("Réactiver le paquet intégré d'Élan", "Turn the built-in Élan deck back on")
                              : L("Désactiver tout le paquet intégré d'Élan", "Turn off the whole built-in Élan deck")) {
                    store.updateSettings { s in
                        if allOff { s.disabledDecks.removeAll { builtIn.contains($0) } }
                        else { for id in builtIn where !s.disabledDecks.contains(id) { s.disabledDecks.append(id) } }
                    }
                }
            } footer: {
                Text(L("Le fichier « Elan CLB 7.apkg » est ce même paquet : l'importer ne crée pas de doublons.",
                       "The \"Elan CLB 7.apkg\" file is this same deck: importing it doesn't create duplicates."))
            }
            ForEach(store.decks.filter { $0.id != "99" }) { deck in
                Toggle(isOn: Binding(
                    get: { !store.settings.disabledDecks.contains(deck.id) },
                    set: { on in
                        store.updateSettings { s in
                            if on { s.disabledDecks.removeAll { $0 == deck.id } } else if !s.disabledDecks.contains(deck.id) {
                                s.disabledDecks.append(deck.id)
                            }
                        }
                    })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(deck.emoji) \(deck.name)")
                        let p = store.deckProgress(deck.id)
                        Text(L("\(p.learned)/\(p.total) commencées", "\(p.learned)/\(p.total) started")).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle(L("Paquets", "Decks"))
    }
}
