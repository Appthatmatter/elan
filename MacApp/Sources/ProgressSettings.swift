import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct ProgressPage: View {
    @EnvironmentObject var coach: Coach

    var body: some View {
        Column(width: 860) {
            Title(text: "Progress")
            LevelsPanel()
            let texts = coach.saved.works.filter { $0.feedback != nil && $0.words >= 20 }
            VStack(alignment: .leading, spacing: 12) {
                Text("Mistakes per 100 words").font(.headline)
                if texts.count < 2 { Text("Appears after 2 corrected texts. This is the number to bring down.").foregroundStyle(.secondary) } else {
                    Bars(items: texts.suffix(16).map { w in
                        Bars.Item(id: w.id, value: rate(w), top: String(format: "%.0f", rate(w)), bottom: w.date.formatted(.dateTime.month(.abbreviated).day()),
                                  color: w.module == .write ? Theme.blue : Theme.amber)
                    }, height: 170)
                    HStack(spacing: 16) {
                        Label("Writing", systemImage: "square.fill").foregroundStyle(Theme.blue)
                        Label("Speaking", systemImage: "square.fill").foregroundStyle(Theme.amber)
                    }.font(.callout)
                }
            }.panel()
            VStack(alignment: .leading, spacing: 12) {
                Text("Minutes per day").font(.headline)
                Bars(items: days.map { d in
                    Bars.Item(id: Engine.dayKey(d.day), value: d.minutes, top: d.minutes >= 1 ? String(format: "%.0f", d.minutes) : "",
                              bottom: d.day.formatted(.dateTime.day()), color: Theme.blue)
                }, height: 130)
            }.panel()
            Text("Every point").font(.title3.bold())
            ForEach(coach.skills.sorted { coach.mastery($0.id) < coach.mastery($1.id) }) { MasteryRow(skill: $0) }
        }
    }

    private func rate(_ w: Work) -> Double { Double(w.feedback?.mistakes.count ?? 0) * 100 / Double(max(1, w.words)) }
    private struct DayBar { let day: Date; let minutes: Double }
    private var days: [DayBar] {
        (0..<14).reversed().map { n in
            let d = coach.now.addingTimeInterval(-Double(n) * Engine.day)
            return DayBar(day: d, minutes: (coach.saved.secondsByDay[Engine.dayKey(d)] ?? 0) / 60)
        }
    }
}

/// A plain bar chart.
struct Bars: View {
    struct Item: Identifiable { let id: String; let value: Double; let top: String; let bottom: String; let color: Color }
    let items: [Item]
    let height: CGFloat
    var body: some View {
        let most = max(1, items.map(\.value).max() ?? 1)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(items) { i in
                VStack(spacing: 5) {
                    Text(i.top).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Rectangle().fill(i.color).frame(height: max(2, height * i.value / most))
                    Text(i.bottom).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: 46)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsPage: View {
    @EnvironmentObject var coach: Coach
    @State private var importing = false
    @State private var what = Import.elan
    enum Import { case elan, backup }

    var body: some View {
        Form {
            Section("Exam") {
                Picker("Exam", selection: pref(\.exam)) { Text("TEF Canada").tag("TEF Canada"); Text("TCF Canada").tag("TCF Canada") }
                Toggle("I have a date", isOn: Binding(get: { coach.saved.prefs.examDate != nil }, set: { coach.saved.prefs.examDate = $0 ? coach.now.addingTimeInterval(100 * Engine.day) : nil }))
                if coach.saved.prefs.examDate != nil {
                    DatePicker("Date", selection: Binding(get: { coach.saved.prefs.examDate ?? coach.now }, set: { coach.saved.prefs.examDate = $0 }), displayedComponents: .date)
                }
                Picker("Length of my day", selection: pref(\.minutes)) { ForEach([30, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) } }
            }
            Section("Claude") {
                HStack {
                    status
                    Spacer()
                    if coach.claudeState != .ready { Button("Connect") { coach.connectClaude() } }
                    Button("Check again") { Task { await coach.checkClaude() } }
                }
                Text("Connect opens Terminal, installs Claude Code (Anthropic's official tool) if needed, and lets you sign in with your own Claude account. Corrections then count toward your plan's normal limits. The app never sees your password. What you write and say (as text) is sent to Claude to be corrected.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Model", selection: pref(\.model)) { Text("Sonnet (recommended)").tag("sonnet"); Text("Opus (deeper, uses your limits faster)").tag("opus"); Text("Haiku (fastest)").tag("haiku") }
            }
            Section("French voice") {
                Picker("Accent", selection: pref(\.voice)) { Text("Canada").tag("fr-CA"); Text("France").tag("fr-FR") }
                HStack { Text("Speed"); Slider(value: pref(\.rate), in: 0.38...0.6); Button("Test") { Speaker.shared.say("Bonjour ! Aujourd'hui, on travaille vos points faibles.", language: coach.saved.prefs.voice, rate: coach.saved.prefs.rate) } }
                if Speaker.onlyBasicVoice(coach.saved.prefs.voice) {
                    Text("Only the basic voice is installed. For a natural one, free: System Settings › Accessibility › Spoken Library › System Voice › Manage Voices › French, then download an Enhanced or Premium voice.").font(.callout).foregroundStyle(Theme.amber)
                }
            }
            Section("Élan on your iPhone") {
                HStack {
                    Text(coach.saved.prefs.elanBackupPath.isEmpty ? "Not linked" : "Linked: \(coach.weakWords.count) words you keep forgetting")
                    Spacer()
                    Button("Choose Elan-backup.json…") { what = .elan; importing = true }
                    if !coach.saved.prefs.elanBackupPath.isEmpty { Button("Unlink") { coach.saved.prefs.elanBackupPath = ""; coach.loadElanBackup() } }
                }
                Text("Pick the backup Élan saves in your iCloud Drive folder. New documents will then use the words you keep forgetting. It's only read, never changed.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Your data") {
                HStack {
                    Button("Save a backup…", action: export)
                    Button("Restore a backup…") { what = .backup; importing = true }
                    Button("Show the folder") { NSWorkspace.shared.open(coach.folder) }
                    Spacer()
                    Button("Redo the placement test") { coach.saved.placed = false; coach.refreshPlan(force: true) }
                }
                Text("Saved on this Mac, with a daily copy for the last 30 days you studied.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: coach.saved.prefs.minutes) { _, _ in coach.refreshPlan(force: true) }
        .onChange(of: coach.saved.prefs.exam) { _, _ in coach.refreshPlan(force: true) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
            guard case .success(let u) = r else { return }
            _ = u.startAccessingSecurityScopedResource()
            defer { u.stopAccessingSecurityScopedResource() }
            if what == .backup { coach.restore(from: u) } else {
                coach.saved.prefs.elanBackupPath = u.path
                coach.loadElanBackup()
                if coach.weakWords.isEmpty { coach.problem = "Linked. No hard words found yet: they appear once you've reviewed enough cards in Élan." }
            }
        }
    }

    private func pref<T>(_ k: WritableKeyPath<Prefs, T>) -> Binding<T> { Binding(get: { coach.saved.prefs[keyPath: k] }, set: { coach.saved.prefs[keyPath: k] = $0 }) }

    @ViewBuilder private var status: some View {
        switch coach.claudeState {
        case .ready: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.green)
        case .unknown, .checking: HStack { ProgressView().controlSize(.small); Text("Checking…") }
        case .notInstalled: Label("Not connected yet", systemImage: "link").foregroundStyle(Theme.amber)
        case .notSignedIn: Label("Not signed in", systemImage: "person.crop.circle.badge.exclamationmark").foregroundStyle(Theme.amber)
        case .failed(let s): Label(s, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.amber)
        }
    }

    private func export() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "Elan Coach backup \(Engine.dayKey(coach.now)).json"
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try Coach.encoder.encode(coach.saved).write(to: u, options: .atomic) } catch { coach.problem = error.localizedDescription }
    }
}
