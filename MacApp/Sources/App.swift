import SwiftUI

@main
struct ElanCoachApp: App {
    @StateObject private var coach = Coach()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        Window("Élan Coach", id: "main") {
            RootView()
                .environmentObject(coach)
                .frame(minWidth: 940, minHeight: 640)
                .task { await coach.checkClaude() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    coach.refreshPlan()
                    coach.loadElanBackup()
                    if !coach.ready { Task { await coach.checkClaude() } }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in coach.saveNow() }
        }
        .defaultSize(width: 1120, height: 760)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

enum Page: String, CaseIterable, Identifiable {
    case today, write, speak, listen, read, drill, mistakes, progress, settings
    var id: String { rawValue }
    var label: String {
        switch self {
        case .today: return "Today"
        case .write: return "Writing"
        case .speak: return "Speaking"
        case .listen: return "Listening"
        case .read: return "Reading"
        case .drill: return "Grammar"
        case .mistakes: return "My mistakes"
        case .progress: return "Progress"
        case .settings: return "Settings"
        }
    }
    var icon: String {
        switch self {
        case .today: return "sun.max"
        case .write: return Module.write.icon
        case .speak: return Module.speak.icon
        case .listen: return Module.listen.icon
        case .read: return Module.read.icon
        case .drill: return "target"
        case .mistakes: return "bandage"
        case .progress: return "chart.line.uptrend.xyaxis"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var coach: Coach
    @State private var page = Page.today
    @State private var session = false

    var body: some View {
        Group {
            if session {
                SessionView { session = false; coach.refreshPlan() }
            } else {
                NavigationSplitView {
                    List {
                        row(.today)
                        Section("Practise") { ForEach([Page.write, .speak, .listen, .read, .drill]) { row($0) } }
                        Section("You") { ForEach([Page.mistakes, .progress, .settings]) { row($0) } }
                    }
                    .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
                } detail: {
                    detail.id(page)
                }
            }
        }
        .tint(Theme.blue)
        .alert("Élan Coach", isPresented: Binding(get: { coach.problem != nil }, set: { if !$0 { coach.problem = nil } })) {
            Button("OK") { coach.problem = nil }
        } message: { Text(coach.problem ?? "") }
    }

    private func row(_ p: Page) -> some View {
        let due = p == .mistakes ? Engine.due(coach.saved, now: coach.now, limit: 99).count : 0
        return Button { page = p } label: {
            HStack {
                Label(p.label, systemImage: p.icon).fontWeight(page == p ? .semibold : .regular)
                Spacer()
                if due > 0 { Text("\(due)").font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.red) }
            }
            .padding(.vertical, 4).padding(.horizontal, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(RoundedRectangle(cornerRadius: 7).fill(page == p ? Theme.blue.opacity(0.16) : .clear).padding(.horizontal, 8))
        .accessibilityIdentifier("nav-\(p.rawValue)")
        .accessibilityAddTraits(page == p ? .isSelected : [])
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .today: TodayView(start: { session = true }, open: { page = $0 })
        case .write: TaskListView(module: .write)
        case .speak: TaskListView(module: .speak)
        case .listen: DocListView(module: .listen)
        case .read: DocListView(module: .read)
        case .drill: SkillListView()
        case .mistakes: MistakesView()
        case .progress: ProgressPage()
        case .settings: SettingsPage()
        }
    }
}

// MARK: - Look

enum Theme {
    static let blue = adaptive((0.13, 0.34, 0.82), dark: (0.47, 0.67, 1.0))
    static let red = adaptive((0.76, 0.10, 0.20), dark: (1.0, 0.48, 0.50))
    static let green = adaptive((0.07, 0.48, 0.29), dark: (0.36, 0.82, 0.56))
    static let amber = adaptive((0.66, 0.38, 0.0), dark: (1.0, 0.72, 0.30))
    static let fill = Color(red: 0.13, green: 0.34, blue: 0.82)

    private static func adaptive(_ l: (CGFloat, CGFloat, CGFloat), dark d: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let c = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

extension View {
    /// French is always set in a serif, so your eye knows which language it is reading.
    func french(_ size: CGFloat = 19) -> some View { font(.system(size: size, design: .serif)).lineSpacing(size * 0.28) }

    func panel(_ tint: Color = .primary) -> some View {
        padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(tint == .primary ? 0.045 : 0.10), in: RoundedRectangle(cornerRadius: 14))
    }

    /// Counts the time spent on a screen where you study.
    func timed() -> some View { modifier(Timed()) }
}

private struct Timed: ViewModifier {
    @EnvironmentObject var coach: Coach
    @State private var since: Date?
    func body(content: Content) -> some View {
        content.onAppear { since = Date() }
            .onDisappear { if let s = since { coach.addTime(Date().timeIntervalSince(s)) }; since = nil }
    }
}

/// A page with a comfortable reading width.
struct Column<C: View>: View {
    var width: CGFloat = 760
    @ViewBuilder var content: C
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .frame(maxWidth: width, alignment: .leading)
                .padding(.horizontal, 32).padding(.vertical, 28)
                .frame(maxWidth: .infinity)
        }
    }
}

struct Title: View {
    let text: String
    var sub: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.system(size: 28, weight: .bold))
            if let sub { Text(sub).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct BigButton: View {
    let title: String
    var key: KeyEquivalent? = .return
    let action: () -> Void
    init(_ title: String, key: KeyEquivalent? = .return, action: @escaping () -> Void) { self.title = title; self.key = key; self.action = action }
    var body: some View {
        let b = Button(action: action) { Text(title).font(.headline).padding(.horizontal, 14).padding(.vertical, 5) }
            .buttonStyle(.borderedProminent).tint(Theme.fill).controlSize(.large)
        if let key { b.keyboardShortcut(key, modifiers: []) } else { b }
    }
}

struct Waiting: View {
    let text: String
    @State private var seconds = 0
    @State private var tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(text)
            Text("\(seconds) s").monospacedDigit().foregroundStyle(.secondary)
        }
        .panel()
        .onReceive(tick) { _ in seconds += 1 }
    }
}

struct Problem: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true) }
}

/// "Why?" on anything: a question to Claude about what's on screen.
struct AskClaude: View {
    @EnvironmentObject var coach: Coach
    let about: String
    @State private var open = false
    @State private var question = ""
    @State private var answer = ""
    @State private var busy = false

    var body: some View {
        Button { open = true } label: { Label("Ask why", systemImage: "questionmark.bubble") }
            .disabled(!coach.ready)
            .help(coach.ready ? "Ask Claude about this" : "Connect Claude in Settings first")
            .popover(isPresented: $open) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Ask about this").font(.headline)
                    TextField("Why is this wrong?", text: $question).textFieldStyle(.roundedBorder).onSubmit(ask)
                    if busy { ProgressView().controlSize(.small) }
                    if !answer.isEmpty { ScrollView { Text(answer).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 220) }
                    HStack { Spacer(); Button("Ask", action: ask).keyboardShortcut(.defaultAction).disabled(busy) }
                }
                .padding(16).frame(width: 380)
            }
    }

    private func ask() {
        busy = true
        let q = question.isEmpty ? "Why?" : question
        Task {
            do { answer = try await coach.claude.explain(q, about: about) } catch { answer = error.localizedDescription }
            busy = false
        }
    }
}
