import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject var store: Store
    @State private var exam: ExamType = .unsure
    @State private var knowsDate = false
    @State private var examDate = Calendar.current.date(byAdding: .month, value: 3, to: Date()) ?? Date()
    @State private var perDay = 15
    @State private var reminder = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: Date()) ?? Date()

    var body: some View {
        NavigationView {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Bienvenue 👋").font(.largeTitle.weight(.bold))
                        Text("Élan t'aide à apprendre un peu chaque jour pour décrocher le NCLC 7. Quatre réglages, puis c'est parti.")
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                Section("Ton examen") {
                    Picker("Examen", selection: $exam) {
                        ForEach(ExamType.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Je connais la date", isOn: $knowsDate)
                    if knowsDate {
                        DatePicker("Date", selection: $examDate, in: Date()..., displayedComponents: .date)
                    }
                }
                Section {
                    Picker("Nouvelles cartes par jour", selection: $perDay) {
                        Text("10").tag(10)
                        Text("15").tag(15)
                        Text("20").tag(20)
                        Text("30").tag(30)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Nouvelles cartes par jour")
                } footer: {
                    Text("15 par jour ≈ 10–15 minutes quotidiennes une fois lancé. Tu pourras changer ça à tout moment.")
                }
                Section {
                    DatePicker("Heure du rappel", selection: $reminder, displayedComponents: .hourAndMinute)
                } header: {
                    Text("Rappel quotidien")
                } footer: {
                    Text("Un petit rappel par jour, plus un rappel le soir seulement si tu n'as pas encore révisé. Le chiffre rouge sur l'icône = cartes en attente.")
                }
                Section {
                    Button(action: finish) {
                        Text("C'est parti 🚀")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                }
            }
            .navigationTitle("Élan")
        }
        .navigationViewStyle(.stack)
    }

    private func finish() {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: reminder)
        store.updateSettings { s in
            s.examType = exam
            s.examDate = knowsDate ? examDate : nil
            s.newPerDay = perDay
            s.reminderHour = comps.hour ?? 19
            s.reminderMinute = comps.minute ?? 0
        }
        Reminders.requestPermission { granted in
            store.updateSettings { s in
                s.remindersOn = granted
                s.onboarded = true
            }
            store.refreshReminders()
            if store.settings.autoStart {
                store.studyRequest = Store.StudyRequest()
            }
        }
    }
}
