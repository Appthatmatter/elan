import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var shareItem: ShareItem? = nil
    @State private var importing = false
    @State private var importMode: ImportMode = .backup
    @State private var importingDeck = false

    enum ImportMode { case backup, apkg }
    @State private var confirmReset = false
    @State private var message: String? = nil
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
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType.item]) { result in
                if importMode == .apkg { handleApkg(result) } else { handleImport(result) }
            }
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
            Text(L("Élan utilise FSRS-5, l'algorithme de répétition espacée le plus précis, que Anki propose aussi. Avec un examen proche, un intervalle maximum de 3 mois garde tout frais pour le jour J.", "Élan uses FSRS-5, the most accurate spaced-repetition algorithm, also offered by Anki. With an exam coming up, a 3-month maximum interval keeps everything fresh for exam day."))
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
            Button {
                exportBackup()
            } label: {
                Label(L("Exporter ma progression", "Export my progress"), systemImage: "square.and.arrow.up")
            }
            Button {
                importMode = .backup
                importing = true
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
            Text(L("Ta progression est enregistrée sur ton iPhone. Exporte-la de temps en temps (Fichiers, iCloud Drive…) : si l'app est supprimée par erreur, tu pourras tout récupérer.", "Your progress is saved on your iPhone. Export it now and then (Files, iCloud Drive…): if the app gets deleted by mistake, you can restore everything."))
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
            Text(L("Application libre et open source (licence MIT). Aucune publicité, aucun compte, aucune donnée envoyée.", "Free, open-source app (MIT licence). No ads, no account, no data sent anywhere."))
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }

    private func exportBackup() {
        guard let payload = store.encodedProgress() else { return }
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
                importMode = .apkg
                importing = true
            } label: {
                Label(L("Importer un paquet Anki (.apkg)", "Import an Anki deck (.apkg)"), systemImage: "tray.and.arrow.down.fill")
            }
            .disabled(importingDeck)
            if importingDeck {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(L("Import en cours…", "Importing…"))
                }
            }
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
            Text(L("Les cartes importées s'ajoutent à tes révisions quotidiennes (même algorithme). Glisse un paquet vers la gauche pour le supprimer.",
                   "Imported cards join your daily reviews (same algorithm). Swipe a deck left to delete it."))
        }
    }

    private func handleApkg(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            let raw = try? Data(contentsOf: url)
            if scoped { url.stopAccessingSecurityScopedResource() }
            guard let fileData = raw else {
                message = L("Impossible d'ouvrir ce fichier.", "Could not open this file.")
                return
            }
            let name = url.lastPathComponent
            importingDeck = true
            Task {
                let outcome: Swift.Result<ApkgImporter.Result, Error> = await Task.detached(priority: .userInitiated) {
                    do {
                        return .success(try ApkgImporter.parse(data: fileData, fileName: name))
                    } catch {
                        return .failure(error)
                    }
                }.value
                importingDeck = false
                switch outcome {
                case .success(let parsed):
                    let n = store.addImported(parsed)
                    message = n > 0
                        ? L("✅ \(n) cartes importées. Elles apparaîtront dans tes nouvelles cartes.", "✅ \(n) cards imported. They'll show up among your new cards.")
                        : L("Ces cartes sont déjà dans Élan.", "These cards are already in Élan.")
                    store.refreshReminders()
                case .failure(let error):
                    message = error.localizedDescription
                }
            }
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
