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

    private static var morningLines: [String] { [
        L("5 minutes suffisent. Une carte, puis une autre. 🙂", "5 minutes is enough. One card, then another. 🙂"),
        L("Ton futur toi (NCLC 7) te remercie déjà. 🎯", "Future you (CLB 7) says thanks already. 🎯"),
        L("Petit pas aujourd'hui, grand pas à l'examen. 🇨🇦", "Small step today, big step on exam day. 🇨🇦"),
        L("Juste 2 minutes ? Ouvre, réponds à 10 cartes, c'est tout.", "Just 2 minutes? Open, answer 10 cards, that's it."),
        L("Les cartes d'aujourd'hui sont prêtes. Allez, on y va ! 💪", "Today's cards are ready. Let's go! 💪"),
        L("Ta mémoire est au meilleur moment pour réviser ces cartes. ⏰", "Your memory is at the perfect moment to review these cards. ⏰"),
    ] }

    private static var eveningLines: [String] { [
        L("Ta série de %d jours t'attend 🔥 Juste 10 cartes ?", "Your %d-day streak is waiting 🔥 Just 10 cards?"),
        L("Il reste du temps pour garder ta série (%d jours) 🔥", "There's still time to keep your streak (%d days) 🔥"),
        L("2 minutes avant de dormir ? Ta série de %d jours compte sur toi.", "2 minutes before bed? Your %d-day streak is counting on you."),
    ] }

    /// - Parameters:
    ///   - dueByDay: expected number of cards for today, tomorrow… (index 0 = today)
    @MainActor
    static func reschedule(settings: Settings, dueByDay: [Int], studiedToday: Bool, streak: Int) {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        guard settings.remindersOn else { return }

        let cal = Calendar.current
        let now = Date()
        if settings.renewReminder { scheduleRenewal(center, now: now) }
        for dayOffset in 0..<14 {
            guard let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: now)) else { continue }
            let due = dayOffset < dueByDay.count ? dueByDay[dayOffset] : 0
            if dayOffset == 0 && studiedToday { continue }

            // Main reminder
            if let fire = cal.date(bySettingHour: settings.reminderHour, minute: settings.reminderMinute, second: 0, of: day) {
                if fire > now {
                    let content = UNMutableNotificationContent()
                    content.title = due > 0 ? L("\(due) cartes à réviser", "\(due) cards to review") : "Élan 🇫🇷"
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
                        content.title = L("Ne casse pas ta série 🔥", "Don't break your streak 🔥")
                        content.body = String(format: eveningLines[cal.component(.day, from: day) % eveningLines.count], streak)
                    } else {
                        content.title = L("Tu n'as pas encore révisé aujourd'hui", "You haven't studied yet today")
                        content.body = L("Juste 10 cartes, 2 minutes. Ça compte déjà. 🙂", "Just 10 cards, 2 minutes. That already counts. 🙂")
                    }
                    content.sound = .default
                    add(center, id: "nudge-\(dayOffset)", content: content, date: fire)
                }
            }
        }
    }

    /// Before the 7-day signature runs out (exact date if known, otherwise every Sunday evening).
    private static func scheduleRenewal(_ center: UNUserNotificationCenter, now: Date) {
        let content = UNMutableNotificationContent()
        content.title = L("Renouvelle Élan dans AltStore", "Renew Élan in AltStore")
        content.body = L("Ouvre AltStore › My Apps › Refresh All (même Wi-Fi que ton ordinateur). Déjà fait ? Ignore ce message.",
                         "Open AltStore › My Apps › Refresh All (same Wi-Fi as your computer). Already done? Ignore this.")
        content.sound = .default
        if let end = Signing.expiry {
            for (i, hours) in [48.0, 20.0].enumerated() {
                let fire = end.addingTimeInterval(-hours * 3600)
                if fire > now { add(center, id: "renew-\(i)", content: content, date: fire) }
            }
        } else {
            let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 18, minute: 0, weekday: 1), repeats: true)
            center.add(UNNotificationRequest(identifier: "renew-weekly", content: content, trigger: trigger))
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
