#if TESTING
import Foundation

/// Made-up money for the screenshots in the tests.
enum Demo {
    static func data(_ now: Date) -> SouData {
        var d = SouData(), seed: UInt64 = 42
        func r(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        d.txns = []
        func add(_ name: String, _ cat: String, _ cents: Int, _ daysAgo: Int, _ h: Int, income: Bool = false) {
            let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: now))!
            let at = min(day.addingTimeInterval(Double(h) * 3600 + Double(r(50)) * 60), now)
            d.txns.append(Txn(cents: cents, isIncome: income, categoryID: d.findOrCreateCategory(cat, income: income), note: name, date: at))
        }
        for i in 0..<400 {
            if i % 14 == 3 { add("Northwind Foods", "Salary", 168_000 + r(9000), i, 7, income: true) }
            if i % 30 == 12 { add("Rent", "Rent", 142_500, i, 9) }
            if i % 30 == 8 { add("City Power", "Bills", 4500 + r(3000), i, 10) }
            if i % 30 == 20 { add("Phone plan", "Phone & Internet", 5650, i, 10) }
            if i % 7 < 5 { add("Transit", "Transport", 330, i, 8) }
            if r(10) < 5 { add(["Corner Cafe", "Bean House", "Corner Cafe - Sam"][r(3)], "Food & Drink", 250 + r(500), i, 9) }
            if r(10) < 3 { add(["Fresh Market", "Green Grocer"][r(2)], "Groceries", 2000 + r(7000), i, 18) }
            if r(20) < 1 { add(["Shoe Barn", "Book Nook"][r(2)], "Shopping", 3000 + r(9000), i, 16) }
        }
        add("Winter jacket (returned $84.75)", "Shopping", 1, 5, 15)
        add("Insurance settlement", "Transport", 62_000, 9, 12, income: true)
        d.recurring = [Recurring(cents: 1699, isIncome: false, categoryID: d.findOrCreateCategory("Entertainment", income: false), note: "Streaming", frequency: .monthly, nextDate: now.addingTimeInterval(2 * 86_400), anchorDay: nil)]
        d.settings.budget = 320_000
        d.pins = ["Sam"]
        d.txns.append(Txn(cents: 1847, isIncome: false, categoryID: d.findOrCreateCategory("Other", income: false), note: "NOODLE BAR 214", date: now, review: true))
        if ProcessInfo.processInfo.environment["SOU_COPIES"] != nil {
            for (n, c, days) in [("Car insurance", 38_680, 1), ("Home insurance", 3093, 2), ("AI subscription", 3164, 3)] {
                let at = Calendar.current.startOfDay(for: now).addingTimeInterval(Double(-days * 86_400 + 9000))
                for _ in 0..<2 { d.txns.append(Txn(cents: c, isIncome: false, categoryID: d.findOrCreateCategory("Bills", income: false), note: n, date: at)) }
            }
            for c in ["Transport", "Shopping"] { d.txns.append(Txn(cents: 8558, isIncome: false, categoryID: d.findOrCreateCategory(c, income: false), note: "Winter tires", date: Calendar.current.startOfDay(for: now).addingTimeInterval(-4 * 86_400 + 9000))) }
        }
        d.dropUnusedDefaults()
        return d
    }

    static let csv = """
    Date,Name,Category,Amount,Source Currency,Target Currency,Conversion Rate,Latitude,Longitude
    2026-03-10T18:18:00Z,Refund office,Tax Refund,"1,369.03",CAD,CAD,1.00,-,-
    2026-03-10T10:55:00Z,,Travel,-3.3,CAD,CAD,1.00,-,-
    2026-03-10T10:55:00Z,,Travel,-3.3,CAD,CAD,1.00,-,-
    2026-04-21T01:14:00Z,"Cafe, downtown",Food & Drink,-3.15,CAD,CAD,1.00,-,-
    2026-05-02T14:00:00Z,Insurance settlement,Car,"13,019.75",CAD,CAD,1.00,-,-
    2026-05-02T15:00:00Z,Car wash,Car,-20,CAD,CAD,1.00,-,-
    2026-05-03T15:00:00Z,Car wash,Car,-20,CAD,CAD,1.00,-,-
    2026-04-09T13:03:00Z,Phone bill,Phone,-55.24,CAD,CAD,1.00,-,-
    2026-04-09T13:03:00Z,Phone bill,Phone,-55.24,CAD,CAD,1.00,-,-
    """
}
#endif
