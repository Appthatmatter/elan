import SwiftUI
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    /// Tapping a reminder opens a study session straight away (zero taps to start).
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .elanOpenStudy, object: nil)
        }
        completionHandler()
    }
}

@main
struct ElanApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = ElanApp.makeStore()

    private static func makeStore() -> Store {
        #if TESTING
        if ProcessInfo.processInfo.arguments.contains("-demo") { return Store.demo() }
        #endif
        return Store()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0
    @State private var lastBackground: Date? = nil
    @State private var didLaunchAutoStart = false
    @AppStorage(UILang.key) private var uiEnglish = false

    var body: some View {
        Group {
            if let err = store.loadError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(err).multilineTextAlignment(.center)
                }
                .padding()
            } else if !store.settings.onboarded {
                OnboardingView()
            } else {
                mainTabs
            }
        }
        .id(uiEnglish)
        .fullScreenCover(item: $store.studyRequest) { req in
            StudyView(request: req)
                .environmentObject(store)
        }
        .onOpenURL { url in
            guard store.settings.onboarded else { return }
            store.importFile(url: url)
        }
        .alert(store.importMessage ?? "", isPresented: Binding(get: { store.importMessage != nil },
                                                               set: { if !$0 { store.importMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onReceive(NotificationCenter.default.publisher(for: .elanOpenStudy)) { _ in
            if store.settings.onboarded && store.studyRequest == nil {
                store.studyRequest = Store.StudyRequest()
            }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .background:
                lastBackground = Date()
                store.refreshReminders()
                store.flush()
            case .active:
                autoStartIfNeeded()
                store.refreshReminders()
            default:
                break
            }
        }
        .onAppear {
            autoStartIfNeeded()
        }
    }

    private var mainTabs: some View {
        TabView(selection: $tab) {
            HomeView()
                .tabItem { Label(L("Aujourd'hui", "Today"), systemImage: "flame.fill") }
                .tag(0)
            PracticeView()
                .tabItem { Label(L("Examen", "Exam"), systemImage: "mic.fill") }
                .tag(1)
            StatsView()
                .tabItem { Label(L("Progrès", "Progress"), systemImage: "chart.bar.fill") }
                .tag(2)
            BrowseView()
                .tabItem { Label(L("Cartes", "Cards"), systemImage: "rectangle.stack.fill") }
                .tag(3)
            SettingsView()
                .tabItem { Label(L("Réglages", "Settings"), systemImage: "gearshape.fill") }
                .tag(4)
        }
    }

    /// Lowest friction: opening the app (after a real break) drops you straight into your cards.
    private func autoStartIfNeeded() {
        let longBreak: Bool
        if let last = lastBackground {
            longBreak = Date().timeIntervalSince(last) > 10 * 60
        } else {
            longBreak = !didLaunchAutoStart
        }
        lastBackground = nil          // only the first .active after a real background counts
        didLaunchAutoStart = true
        guard longBreak, !store.suppressAutoStart, !store.importBusy, store.importMessage == nil, store.settings.onboarded, store.settings.autoStart, store.studyRequest == nil,
              store.currentQueue().total > 0 else { return }
        store.studyRequest = Store.StudyRequest()
    }
}
