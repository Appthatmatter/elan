import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var shareItem: ShareItem? = nil
    @State private var importing = false
    @State private var confirmReset = false
    @State private var message: String? = nil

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
                            if !granted { message = "Autorise les notifications dans Réglages iPhone › Élan." }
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
                studySection
                voiceSection
                reminderSection
                examSection
                Section("Paquets") {
                    NavigationLink("Choisir les paquets étudiés") { DeckToggleView() }
                    Toggle("Cartes inverses (anglais → français)", isOn: bind(\.reverseEnabled))
                }
                backupSection
                aboutSection
            }
            .navigationTitle("Réglages")
            .sheet(item: $shareItem) { item in ActivityView(items: [item.url]) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType.json]) { result in
                handleImport(result)
            }
            .alert("Effacer toute ta progression ?", isPresented: $confirmReset) {
                Button("Effacer", role: .destructive) { store.resetAllProgress(); store.refreshReminders() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Exporte une sauvegarde avant, si tu veux pouvoir revenir en arrière.")
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
    }

    private var studySection: some View {
        Section {
            Stepper("Nouvelles cartes / jour : \(store.settings.newPerDay)", value: bind(\.newPerDay), in: 0...60, step: 5)
            Stepper("Révisions max / jour : \(store.settings.maxReviewsPerDay)", value: bind(\.maxReviewsPerDay),
                    in: 50...1000, step: 50)
            Toggle("Ouvrir directement les cartes au lancement", isOn: bind(\.autoStart))
            Toggle("4 boutons (Encore / Difficile / Bien / Facile)", isOn: bind(\.fourButtons))
            Toggle("Afficher les intervalles sur les boutons", isOn: bind(\.showIntervals))
            Picker("Mémorisation visée", selection: bind(\.desiredRetention)) {
                Text("85 % (moins de révisions)").tag(0.85)
                Text("90 % (recommandé)").tag(0.90)
                Text("93 %").tag(0.93)
                Text("95 % (beaucoup de révisions)").tag(0.95)
            }
            Picker("Intervalle maximum", selection: bind(\.maxIntervalDays)) {
                Text("3 mois").tag(90)
                Text("6 mois").tag(180)
                Text("1 an").tag(365)
                Text("2 ans").tag(730)
            }
        } header: {
            Text("Étude")
        } footer: {
            Text("Élan utilise FSRS-5, l'algorithme de répétition espacée le plus précis, que Anki propose aussi. Avec un examen proche, un intervalle maximum de 3 mois garde tout frais pour le jour J.")
        }
    }

    private var voiceSection: some View {
        Section {
            Toggle("Lecture automatique", isOn: bind(\.autoSpeak))
            Picker("Accent", selection: bind(\.voiceLanguage)) {
                Text("Québécois / Canada (fr-CA)").tag("fr-CA")
                Text("France (fr-FR)").tag("fr-FR")
            }
            VStack(alignment: .leading) {
                Text("Vitesse")
                Slider(value: bind(\.speechRate), in: 0.3...0.6)
            }
            Button {
                Speaker.shared.speak("Bonjour ! Je m'appelle Élan. On révise ensemble aujourd'hui ?",
                                     language: store.settings.voiceLanguage, rate: store.settings.speechRate)
            } label: {
                Label("Tester la voix", systemImage: "speaker.wave.2.fill")
            }
        } header: {
            Text("Voix française")
        } footer: {
            Text("Pour une voix beaucoup plus naturelle : Réglages iPhone › Accessibilité › Contenu énoncé › Voix › Français (Canada) › télécharge une voix « Améliorée » ou « Premium ». Élan choisit automatiquement la meilleure voix installée.")
        }
    }

    private var reminderSection: some View {
        Section {
            Toggle("Rappels", isOn: remindersOn)
            if store.settings.remindersOn {
                DatePicker("Heure", selection: reminderTime, displayedComponents: .hourAndMinute)
                Toggle("Rappel du soir si pas encore révisé", isOn: bind(\.eveningNudge))
            }
        } header: {
            Text("Rappels")
        } footer: {
            Text("Aucun rappel si tu as déjà révisé ce jour-là.")
        }
    }

    private var examSection: some View {
        Section("Examen") {
            Picker("Examen", selection: bind(\.examType)) {
                ForEach(ExamType.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Date connue", isOn: hasExamDate)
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
                Label("Exporter ma progression", systemImage: "square.and.arrow.up")
            }
            Button {
                importing = true
            } label: {
                Label("Importer une sauvegarde", systemImage: "square.and.arrow.down")
            }
            Button(role: .destructive) {
                confirmReset = true
            } label: {
                Label("Tout recommencer", systemImage: "trash")
            }
        } header: {
            Text("Sauvegarde")
        } footer: {
            Text("Ta progression est enregistrée sur ton iPhone. Exporte-la de temps en temps (Fichiers, iCloud Drive…) : si l'app est supprimée par erreur, tu pourras tout récupérer.")
        }
    }

    private var aboutSection: some View {
        Section("À propos") {
            HStack {
                Text("Version")
                Spacer()
                Text((Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0")
                    .foregroundColor(.secondary)
            }
            HStack {
                Text("Cartes")
                Spacer()
                Text("\(store.cards.count)").foregroundColor(.secondary)
            }
            Text("Application libre et open source (licence MIT). Aucune publicité, aucun compte, aucune donnée envoyée.")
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
            message = "Export impossible : \(error.localizedDescription)"
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let raw = try? Data(contentsOf: url), store.importProgress(from: raw) {
                message = "Sauvegarde importée ✅"
                store.refreshReminders()
            } else {
                message = "Ce fichier n'est pas une sauvegarde Élan valide."
            }
        case .failure(let error):
            message = "Import impossible : \(error.localizedDescription)"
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
                        Text("\(p.learned)/\(p.total) commencées").font(.caption).foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Paquets")
    }
}
