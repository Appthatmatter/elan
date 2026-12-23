import LocalAuthentication
import SwiftUI

extension Notification.Name { static let souQuickAction = Notification.Name("souQuickAction") }
enum QuickAction { static var pending: String? }

/// A file or a sou:// link handed to Sou. It can arrive through SwiftUI or through the scene, also when Sou wasn't running:
/// whichever comes first counts, the second one is ignored.
@MainActor
enum Incoming {
    private static var last: (url: URL, at: Date)?

    static func open(_ url: URL) {
        if let l = last, l.url == url, Date().timeIntervalSince(l.at) < 3 { return }
        last = (url, Date())
        trace("got \(url.absoluteString)")
        if url.scheme == "sou" { quick(url.query?.contains("income") ?? false) } else { Ledger.shared.startImport(url) }
    }

    static func trace(_ s: String) {
        #if TESTING
        let f = URL(fileURLWithPath: "/tmp/sou-trace.txt"), old = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        try? (old + s + "\n").write(to: f, atomically: true, encoding: .utf8)
        #endif
    }

    /// Home first, then the entry sheet: a sheet can't open on a tab that isn't on screen yet.
    static func quick(_ income: Bool) {
        Ledger.shared.tab = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Ledger.shared.quickAdd = income }
    }
}

/// Home Screen quick actions (long-press the app icon).
final class SouAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickAction.pending = item.type }
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SouSceneDelegate.self
        return config
    }
}
final class SouSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        Incoming.trace("scene connects, \(options.urlContexts.count) links")
        options.urlContexts.forEach { Incoming.open($0.url) }
    }
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        Incoming.trace("scene gets \(contexts.count) links")
        contexts.forEach { Incoming.open($0.url) }
    }
    func windowScene(_ scene: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        NotificationCenter.default.post(name: .souQuickAction, object: item.type)
        completionHandler(true)
    }
}

@main
struct SouApp: App {
    @UIApplicationDelegateAdaptor(SouAppDelegate.self) private var appDelegate
    @StateObject private var ledger = Ledger.shared
    @Environment(\.scenePhase) private var phase
    @State private var locked = Ledger.shared.data.settings.lock
    @State private var covered = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                MainTabs()
                if locked || covered { LockView(locked: locked, unlock: unlock) }
            }
            .environmentObject(ledger)
            .tint(Look.accent(ledger))
            .onOpenURL { Incoming.trace("onOpenURL"); Incoming.open($0) }
            .onReceive(NotificationCenter.default.publisher(for: .souQuickAction)) { n in quick((n.object as? String)?.hasSuffix("income") ?? false) }
            .sheet(item: $ledger.importing) { _ in ImportSheet().environmentObject(ledger).tint(Look.accent(ledger)) }
            .alert("Sou", isPresented: Binding(get: { ledger.notice != nil }, set: { if !$0 { ledger.notice = nil } })) {
                Button("OK") { ledger.notice = nil }
            } message: { Text(ledger.notice ?? "") }
            .onAppear {
                if let p = QuickAction.pending { QuickAction.pending = nil; quick(p.hasSuffix("income")) }
                if locked { unlock() }
            }
            .onChange(of: phase) { p in
                switch p {
                case .active:
                    covered = false
                    ledger.applyRecurring()
                    if locked { unlock() }
                case .inactive:
                    // Amounts don't show in the app switcher when Sou is locked.
                    if ledger.data.settings.lock { covered = true }
                case .background:
                    if ledger.data.settings.lock { locked = true }
                    ledger.scheduleNotifications()
                    if BackupFolder.isDue, let d = Ledger.encode(ledger.data), !ledger.data.txns.isEmpty { BackupFolder.write(d) }
                @unknown default: break
                }
            }
        }
    }

    private func quick(_ income: Bool) { Incoming.quick(income) }

    private func unlock() {
        let c = LAContext()
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { locked = false; return }
        c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your finances") { ok, _ in DispatchQueue.main.async { if ok { locked = false } } }
    }
}

struct LockView: View {
    let locked: Bool
    let unlock: () -> Void
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(.tint)
                if locked { Button("Unlock", action: unlock).buttonStyle(.borderedProminent) }
            }
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject var ledger: Ledger
    var body: some View {
        TabView(selection: $ledger.tab) {
            HomeView().tabItem { Label("Home", systemImage: "house.fill") }.tag(0)
            InsightsView().tabItem { Label("Insights", systemImage: "chart.pie.fill") }.tag(1)
            BudgetsView().tabItem { Label("Budgets", systemImage: "target") }.tag(2)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(3)
        }
        .overlay(alignment: .bottom) { ToastView().padding(.bottom, ledger.tab == 0 ? 132 : 62) }
    }
}

struct ToastView: View {
    @EnvironmentObject var ledger: Ledger
    var body: some View {
        if let t = ledger.toast {
            HStack(spacing: 14) {
                Text(t.text).font(.subheadline.weight(.medium)).lineLimit(1)
                if t.canUndo { Button("Undo") { ledger.undo() }.font(.subheadline.weight(.bold)).foregroundColor(Color(uiColor: .systemBackground)).underline() }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(Color(uiColor: .label).opacity(0.92), in: Capsule())
            .foregroundColor(Color(uiColor: .systemBackground))
            .padding(.horizontal, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: t.id) {
                try? await Task.sleep(nanoseconds: t.canUndo ? 8_000_000_000 : 1_500_000_000)
                if ledger.toast?.id == t.id { withAnimation { ledger.toast = nil } }
            }
            .accessibilityIdentifier("toast")
        }
    }
}

// MARK: - Shared look

enum Look {
    static let income = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.36, green: 0.83, blue: 0.58, alpha: 1) : UIColor(red: 0.04, green: 0.48, blue: 0.30, alpha: 1) })
    static let over = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1.0, green: 0.48, blue: 0.45, alpha: 1) : UIColor(red: 0.80, green: 0.16, blue: 0.16, alpha: 1) })
    static let warn = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1.0, green: 0.72, blue: 0.30, alpha: 1) : UIColor(red: 0.70, green: 0.40, blue: 0.0, alpha: 1) })
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let page = Color(uiColor: .systemGroupedBackground)

    @MainActor static func accent(_ l: Ledger) -> Color {
        let i = l.data.settings.theme ?? 0
        let c = Palette.accents[Palette.accents.indices.contains(i) ? i : 0].color
        // On black the same colour needs to be a little lighter to stay easy to read.
        return Color(uiColor: UIColor { t in
            let base = UIColor(c)
            guard t.userInterfaceStyle == .dark else { return base }
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            base.getRed(&r, green: &g, blue: &b, alpha: &a)
            let k: CGFloat = 0.20
            return UIColor(red: r + (1 - r) * k, green: g + (1 - g) * k, blue: b + (1 - b) * k, alpha: 1)
        })
    }
}

extension View {
    func card(_ p: CGFloat = 16) -> some View {
        padding(p).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

func monthTitle(_ d: Date) -> String {
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate(Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "LLLL" : "LLLL yyyy")
    return f.string(from: d)
}
func dayTitle(_ d: Date) -> String {
    let c = Calendar.current
    if c.isDateInToday(d) { return "Today" }
    if c.isDateInYesterday(d) { return "Yesterday" }
    if c.isDateInTomorrow(d) { return "Tomorrow" }
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate(c.isDate(d, equalTo: Date(), toGranularity: .year) ? "EEE d MMM" : "EEE d MMM yyyy")
    return f.string(from: d)
}

struct Badge: View {
    @EnvironmentObject var ledger: Ledger
    let category: Category?
    var size: CGFloat = 40
    var body: some View {
        Text(category?.emoji ?? "💸").font(.system(size: size * 0.48)).frame(width: size, height: size)
            .background(ledger.color(category).opacity(0.22), in: Circle())
            .accessibilityHidden(true)
    }
}

struct TxnRow: View {
    @EnvironmentObject var ledger: Ledger
    let t: Txn
    var showDate = false

    var body: some View {
        let cat = ledger.category(t.categoryID), future = t.date > Date()
        HStack(spacing: 12) {
            Badge(category: cat)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name.isEmpty ? (cat?.name ?? "No category") : t.name).font(.body.weight(.medium)).lineLimit(1)
                HStack(spacing: 5) {
                    Text(detail(cat)).lineLimit(1)
                    if t.recurringID != nil { Image(systemName: "repeat").accessibilityLabel("Repeats") }
                    if t.receipt != nil { Image(systemName: "paperclip").accessibilityLabel("Has a photo") }
                    if t.memo?.isEmpty == false { Image(systemName: "text.alignleft").accessibilityLabel("Has a note") }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text(ledger.money(t.signedNet, sign: true)).font(.body.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(t.isIncome ? Look.income : .primary).strikethrough(t.isExcluded)
                if let r = t.returned, r > 0 { Text("\(ledger.money(t.cents)) − \(ledger.money(r))").font(.caption2).monospacedDigit().foregroundStyle(.secondary) }
            }
        }
        .opacity(t.isExcluded || future ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ cat: Category?) -> String {
        var p: [String] = []
        if !t.name.isEmpty { p.append(cat?.name ?? "") }
        p.append(showDate ? dayTitle(t.date) : t.date.formatted(date: .omitted, time: .shortened))
        if t.isRefund { p.append("refund") }
        if let r = t.returned, r > 0 { p.append(r >= t.cents ? "returned" : "partly returned") }
        if t.isExcluded { p.append("not counted") }
        if t.date > Date() { p.append("planned") }
        return p.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct Bar: View {
    let value: Double
    var color: Color = Look.income
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(color).frame(width: max(value > 0 ? 6 : 0, g.size.width * min(1, max(0, value))))
            }
        }.frame(height: 8)
    }
}

/// Left/right arrows around a title.
struct Stepper2: View {
    let title: String
    var sub: String? = nil
    let canGoOn: Bool
    let step: (Int) -> Void
    var tapTitle: (() -> Void)? = nil
    var body: some View {
        HStack {
            Button { step(-1) } label: { Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 40) }.accessibilityLabel("Previous").accessibilityIdentifier("previous")
            Spacer()
            Button { tapTitle?() } label: {
                VStack(spacing: 1) {
                    Text(title).font(.headline).foregroundStyle(Color.primary)
                    if let sub { Text(sub).font(.caption).foregroundStyle(.secondary) }
                }
            }.buttonStyle(.plain).accessibilityIdentifier("period-title")
            Spacer()
            Button { step(1) } label: { Image(systemName: "chevron.right").font(.headline).frame(width: 44, height: 40) }.disabled(!canGoOn).accessibilityLabel("Next").accessibilityIdentifier("next")
        }
    }
}
