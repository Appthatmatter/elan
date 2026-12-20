import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject var store: Store
    @State private var exam: ExamType = .unsure
    @State private var knowsDate = false
    @State private var examDate = Calendar.current.date(byAdding: .month, value: 3, to: Date()) ?? Date()
    @State private var perDay = 15
    @AppStorage(UILang.key) private var uiEnglish = false
    @State private var reminder = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: Date()) ?? Date()

    var body: some View {
        NavigationView {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Bienvenue 👋", "Welcome 👋")).font(.largeTitle.weight(.bold))
                        Text(L("Élan t'aide à apprendre un peu chaque jour pour décrocher le NCLC 7. Quatre réglages, puis c'est parti.", "Élan helps you learn a little every day to reach CLB 7. Four settings, then you're off."))
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    Toggle("English interface 🇬🇧", isOn: $uiEnglish)
                }
                Section(L("Ton examen", "Your exam")) {
                    Picker(L("Examen", "Exam"), selection: $exam) {
                        ForEach(ExamType.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle(L("Je connais la date", "I know the date"), isOn: $knowsDate)
                    if knowsDate {
                        DatePicker("Date", selection: $examDate, in: Date()..., displayedComponents: .date)
                    }
                }
                Section {
                    Picker(L("Nouvelles cartes par jour", "New cards per day"), selection: $perDay) {
                        Text("10").tag(10)
                        Text("15").tag(15)
                        Text("20").tag(20)
                        Text("30").tag(30)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(L("Nouvelles cartes par jour", "New cards per day"))
                } footer: {
                    Text(L("15 par jour ≈ 10–15 minutes quotidiennes une fois lancé. Tu pourras changer ça à tout moment.", "15 a day ≈ 10–15 minutes daily once you're going. You can change this anytime."))
                }
                Section {
                    DatePicker(L("Heure du rappel", "Reminder time"), selection: $reminder, displayedComponents: .hourAndMinute)
                } header: {
                    Text(L("Rappel quotidien", "Daily reminder"))
                } footer: {
                    Text(L("Un petit rappel par jour, plus un rappel le soir seulement si tu n'as pas encore révisé. Le chiffre rouge sur l'icône = cartes en attente.", "One small reminder a day, plus an evening one only if you haven't studied yet. The red number on the icon = cards waiting."))
                }
                Section {
                    Button(action: finish) {
                        Text(L("C'est parti 🚀", "Let's go 🚀"))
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
