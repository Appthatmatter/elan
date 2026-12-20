import Foundation
import UIKit
import UserNotifications

/// Local reminders (no server, no account). Rescheduled every time the app goes to the background.
enum Reminders {
    static func requestPermission(_ done: @escaping @MainActor (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            Task { @MainActor in done(granted) }
        }
    }

    private static let morningLines = [
        "5 minutes suffisent. Une carte, puis une autre. 🙂",
        "Ton futur toi (NCLC 7) te remercie déjà. 🎯",
        "Petit pas aujourd'hui, grand pas à l'examen. 🇨🇦",
        "Juste 2 minutes ? Ouvre, réponds à 10 cartes, c'est tout.",
        "Les cartes d'aujourd'hui sont prêtes. Allez, on y va ! 💪",
        "Ta mémoire est au meilleur moment pour réviser ces cartes. ⏰",
    ]

    private static let eveningLines = [
        "Ta série de %d jours t'attend 🔥 Juste 10 cartes ?",
        "Il reste du temps pour garder ta série (%d jours) 🔥",
        "2 minutes avant de dormir ? Ta série de %d jours compte sur toi.",
    ]

    /// - Parameters:
    ///   - dueByDay: expected number of cards for today, tomorrow… (index 0 = today)
    @MainActor
    static func reschedule(settings: Settings, dueByDay: [Int], studiedToday: Bool, streak: Int) {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        guard settings.remindersOn else { return }

        let cal = Calendar.current
        let now = Date()
        for dayOffset in 0..<7 {
            guard let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: now)) else { continue }
            let due = dayOffset < dueByDay.count ? dueByDay[dayOffset] : 0
            if dayOffset == 0 && studiedToday { continue }

            // Main reminder
            if let fire = cal.date(bySettingHour: settings.reminderHour, minute: settings.reminderMinute, second: 0, of: day) {
                if fire > now {
                    let content = UNMutableNotificationContent()
                    content.title = due > 0 ? "\(due) cartes à réviser" : "Élan 🇫🇷"
                    content.body = morningLines[(dayOffset + cal.component(.day, from: day)) % morningLines.count]
                    content.sound = .default
                    content.badge = NSNumber(value: max(due, 0))
                    add(center, id: "main-\(dayOffset)", content: content, date: fire)
                }
            }

            // Evening nudge to protect the streak
            if settings.eveningNudge {
                let nudgeHour = max(settings.reminderHour + 2, 21)
                if nudgeHour <= 23, let fire = cal.date(bySettingHour: nudgeHour, minute: 30, second: 0, of: day), fire > now {
                    let content = UNMutableNotificationContent()
                    if dayOffset == 0 && streak > 0 {
                        content.title = "Ne casse pas ta série 🔥"
                        content.body = String(format: eveningLines[cal.component(.day, from: day) % eveningLines.count], streak)
                    } else {
                        content.title = "Tu n'as pas encore révisé aujourd'hui"
                        content.body = "Juste 10 cartes, 2 minutes. Ça compte déjà. 🙂"
                    }
                    content.sound = .default
                    add(center, id: "nudge-\(dayOffset)", content: content, date: fire)
                }
            }
        }
    }

    private static func add(_ center: UNUserNotificationCenter, id: String, content: UNNotificationContent, date: Date) {
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// Red number on the app icon = cards waiting right now.
    @MainActor
    static func setBadge(_ n: Int) {
        if #available(iOS 17.0, *) {
            UNUserNotificationCenter.current().setBadgeCount(n) { _ in }
        } else {
            UIApplication.shared.applicationIconBadgeNumber = n
        }
    }
}
