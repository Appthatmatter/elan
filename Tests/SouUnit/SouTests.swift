import XCTest
@testable import Sou

@MainActor
final class SouTests: XCTestCase {
    func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    func ledger(_ f: URL? = nil) -> Ledger { Ledger(folder: f ?? temp()) }
    func date(_ s: String) -> Date { Importer.isoDate(s)! }
    func stored(_ d: SouData) -> [String] { d.txns.map { "\(Int($0.date.timeIntervalSince1970))|\($0.signedNet)|\($0.note)|\(d.category($0.categoryID)?.name ?? "?")" }.sorted() }

    /// Same shape as a real Fin export: 2,000+ rows in random order, no names on many, "1,369.03", commas and quotes, exact repeats, future dates.
    func finFile(rows n: Int = 2038, seed: UInt64 = 7) -> (csv: String, cents: [Int]) {
        var s = seed
        func r(_ k: Int) -> Int { s = s &* 6364136223846793005 &+ 1442695040888963407; return Int((s >> 33) % UInt64(k)) }
        let cats = ["Food & Drink", "Travel", "Groceries", "Shopping", "Car", "Phone", "Rent", "Other", "Sam’s Costs"], names = ["", "", "Corner Cafe", "Corner Cafe - Sam", "Transit - Sam", "Shop, the big one", "The \"Good\" Place", "Rent", "Mark’s Shoes ($45.19 Returned)"]
        var lines: [String] = [], cents: [Int] = []
        let iso = ISO8601DateFormatter(), t0 = date("2024-06-28T12:19:00Z")
        while lines.count < n {
            let income = r(14) == 0, c = income ? 6000 + r(1_400_000) : r(20) == 0 ? 1 : 100 + r(r(30) == 0 ? 300_000 : 9000)
            let d = iso.string(from: t0.addingTimeInterval(Double(r(1_310_000)) * 60)), whole = c / 100
            var a = whole >= 1000 ? "\(whole / 1000)," + String(format: "%03d", whole % 1000) : "\(whole)"
            if c % 100 != 0 { a += c % 10 == 0 ? ".\(c % 100 / 10)" : String(format: ".%02d", c % 100) }
            func q(_ x: String) -> String { x.contains(",") || x.contains("\"") ? "\"" + x.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : x }
            let line = [d, q(income ? "Employer" : names[r(names.count)]), income ? (r(12) == 0 ? "Car" : "Salary") : cats[r(cats.count)], q((income ? "" : "-") + a), "CAD", "CAD", "1.00", "-", "-"].joined(separator: ",")
            for _ in 0..<(r(150) == 0 ? 3 : 1) where lines.count < n { lines.append(line); cents.append(income ? c : -c) }
        }
        return ("Date,Name,Category,Amount,Source Currency,Target Currency,Conversion Rate,Latitude,Longitude\n" + lines.joined(separator: "\n") + "\n", cents)
    }

    func run(_ csv: String, into d: SouData, fresh: Bool = false, keepCopies: Bool = true, set: (inout ImportPlan) -> Void = { _ in }) -> (data: SouData, plan: ImportPlan, result: ImportResult) {
        var p = Importer.plan(Importer.parse(csv), name: "fin.csv", into: d)
        if keepCopies { p = Importer.plan(p.source, name: "fin.csv", into: d, keep: Set(p.copies.map(\.id))) }
        set(&p)
        let r = Importer.apply(p, to: d, fresh: fresh)
        return (r.data, p, r.result)
    }

    // MARK: Import

    func testEveryRowArrivesExactly() {
        let (csv, cents) = finFile()
        let start = Date(), a = run(csv, into: SouData())
        print("IMPORT 2038 rows in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        XCTAssertEqual(a.data.txns.count, 2038)
        XCTAssertEqual(a.plan.file.badCount, 0)
        XCTAssertEqual(a.data.txns.map(\.signedNet).sorted(), cents.sorted())
        XCTAssertTrue(a.result.matches)
        let t = Ledger.totals(a.data.txns)
        XCTAssertEqual(t.income, cents.filter { $0 > 0 }.reduce(0, +), "money in, wherever it's filed, is income, as in Fin")
        XCTAssertEqual(t.expense, -cents.filter { $0 < 0 }.reduce(0, +))
        XCTAssertTrue(a.data.txns.contains { $0.note == "The \"Good\" Place" } && a.data.txns.contains { $0.note == "Shop, the big one" })
        XCTAssertFalse(a.data.categories.contains { $0.name == "Dining out" }, "unused starter categories go away")
        // The same file again, and again after a restart: nothing changes.
        let b = run(csv, into: a.data)
        XCTAssertTrue(b.plan.nothingToDo)
        XCTAssertEqual(stored(b.data), stored(a.data))
        let c = run(csv, into: Ledger.decode(Ledger.encode(a.data)!)!)
        XCTAssertTrue(c.plan.nothingToDo)
    }

    func testNextExportOnlyBringsWhatChanged() {
        let (csv, _) = finFile()
        var lines = csv.split(separator: "\n").map(String.init)
        let first = run(csv, into: SouData()).data
        lines.shuffle()
        lines.removeAll { $0.hasPrefix("Date,") }
        // In Fin: one amount corrected, one name corrected, one deleted, two added.
        let i = lines.firstIndex { $0.contains(",Transit - Sam,") }!
        lines[i] = lines[i].replacingOccurrences(of: ",Transit - Sam,", with: ",Transit,")
        let j = lines.firstIndex { $0.contains(",Rent,Rent,-") && !$0.contains("\"-") }!
        let part = lines[j].components(separatedBy: ",")
        lines[j] = (part[0...2] + ["-77.77"] + part[4...]).joined(separator: ",")
        let k = lines.firstIndex { $0.contains("Corner Cafe - Sam") }!
        lines.remove(at: k)
        lines += ["2026-12-28T10:00:00Z,New one,Travel,-5,CAD,CAD,1.00,-,-", "2026-12-28T11:00:00Z,,Food & Drink,-6.6,CAD,CAD,1.00,-,-"]
        // In Sou meanwhile: an entry of your own and a new category for one imported entry.
        var d = first
        d.txns.append(Txn(cents: 1234, isIncome: false, categoryID: d.categories[0].id, note: "Only in Sou", date: date("2026-12-20T09:00:00Z")))
        let moved = d.txns.firstIndex { $0.note == "Mark’s Shoes ($45.19 Returned)" }!, gifts = d.findOrCreateCategory("Presents", income: false), id = d.txns[moved].id
        d.txns[moved].categoryID = gifts
        let r = run("Date,Name,Category,Amount,Source Currency,Target Currency,Conversion Rate,Latitude,Longitude\n" + lines.joined(separator: "\n"), into: d)
        XCTAssertEqual(r.plan.new.count, 2); XCTAssertEqual(r.plan.changed.count, 2); XCTAssertEqual(r.plan.gone.count, 1); XCTAssertTrue(r.plan.removeGone)
        XCTAssertEqual(r.plan.ownCount, 1)
        XCTAssertEqual(r.data.txns.count, 2038 - 1 + 2 + 1)
        XCTAssertTrue(r.result.complete && r.result.matches)
        XCTAssertEqual(r.data.txns.first { $0.id == id }?.categoryID, gifts, "your own sorting stays")
        XCTAssertTrue(r.data.txns.contains { $0.note == "Only in Sou" })
        XCTAssertTrue(r.data.txns.contains { $0.cents == 7777 })
    }

    func testRepeatingEntriesAndFinNeverDouble() {
        let c = Calendar.current
        var d = SouData(), at = c.date(from: DateComponents(year: 2026, month: 9, day: 1, hour: 0))!
        let rent = d.findOrCreateCategory("Rent", income: false), rule = Recurring(cents: 80_000, isIncome: false, categoryID: rent, note: "Rent", frequency: .monthly, nextDate: at, anchorDay: 1)
        d.recurring = [rule]
        for _ in 0..<3 { d.txns.append(Txn(cents: 80_000, isIncome: false, categoryID: rent, note: "Rent", date: at, recurringID: rule.id)); at = Frequency.monthly.next(after: at, anchor: 1) }
        // Fin has the same three payments, up to two days off, and one with another amount.
        let csv = "Date,Name,Category,Amount\n2026-09-02T14:10:00Z,Rent,Rent,-800\n2026-10-01T20:10:00Z,Rent,Rent,-815.5\n2026-11-03T03:00:00Z,Rent,Rent,-800\n"
        let r = run(csv, into: d)
        XCTAssertEqual(r.data.txns.count, 3); XCTAssertEqual(r.plan.joined.count, 3)
        XCTAssertEqual(Ledger.totals(r.data.txns).expense, 241_550, "the file has the real amounts")
        // The other way round: imported first, then the rule comes due.
        let l = ledger()
        l.change { $0 = self.run(csv, into: SouData()).data; $0.recurring = [Recurring(cents: 80_000, isIncome: false, categoryID: $0.categories.first { $0.name == "Rent" }!.id, note: "Rent", frequency: .monthly, nextDate: self.date("2026-09-01T12:00:00Z"), anchorDay: 1)] }
        l.applyRecurring(now: date("2026-12-02T12:00:00Z"))
        XCTAssertEqual(l.data.txns.count, 4, "only December is new")
        l.applyRecurring(now: date("2026-12-02T12:00:00Z"))
        XCTAssertEqual(l.data.txns.count, 4)
    }

    func testCleansUpAfterOlderVersions() {
        let (csv, _) = finFile(rows: 400)
        let file = Importer.parse(csv)
        // What old Sou versions left: no row identity, some at midnight, some twice.
        var d = run(csv, into: SouData()).data
        for i in d.txns.indices { d.txns[i].importKey = nil }
        let copies = d.txns.prefix(47).map { t -> Txn in var c = t; c.id = UUID().uuidString; c.date = Calendar.current.startOfDay(for: t.date); return c }
        d.txns += copies
        let r = run(csv, into: d)
        XCTAssertTrue(r.plan.removeExtras)
        XCTAssertEqual(r.data.txns.count, file.rows.count)
        XCTAssertTrue(r.result.matches)
        // Starting over gives exactly the file too.
        let f = run(csv, into: d, fresh: true)
        XCTAssertEqual(f.data.txns.count, 400); XCTAssertTrue(f.result.matches)
    }

    /// Fin's export has some repeating bills twice, down to the minute.
    func testBillsThatFinExportsTwice() {
        let head = "Date,Name,Category,Amount\n"
        let once = ["2026-10-08T08:07:00Z,Car loan,Car,-177", "2026-12-08T09:07:00Z,Car loan,Car,-177", "2026-12-24T07:28:00Z,Car insurance,Car,-386.8", "2026-09-13T06:58:00Z,Phone,Phone,-46.33", "2026-12-09T10:00:00Z,,Travel,-3.3", "2026-12-09T10:00:00Z,,Travel,-3.3"]
        let csv = head + (once + [once[1], once[2], once[3], once[3]]).joined(separator: "\n")
        let clean = 17_700 * 2 + 38_680 + 4633 + 660

        // A first import keeps one of each bill, but both bus taps, and says so.
        let a = run(csv, into: SouData(), keepCopies: false)
        XCTAssertEqual(a.plan.copies.count, 4); XCTAssertEqual(a.plan.copyCount, 4)
        XCTAssertEqual(a.data.txns.count, 6); XCTAssertEqual(a.result.leftOut, 4); XCTAssertTrue(a.result.matches)
        XCTAssertEqual(Ledger.totals(a.data.txns).expense, clean)
        let again = run(csv, into: Ledger.decode(Ledger.encode(a.data)!)!, keepCopies: false)
        XCTAssertTrue(again.plan.nothingToDo); XCTAssertTrue(again.plan.copies.isEmpty); XCTAssertEqual(again.data.txns.count, 6)

        // Someone who has them already (imported with Sou 2.0): found without a file, removed, and they stay away.
        let l = ledger()
        var old = run(csv, into: SouData()).data
        old.kept = [:]
        l.change { $0 = old }
        XCTAssertEqual(l.data.txns.count, 10); XCTAssertEqual(l.copies.count, 3)
        l.removeCopies(l.copies, keep: [])
        XCTAssertEqual(l.data.txns.count, 6); XCTAssertTrue(l.copies.isEmpty); XCTAssertEqual(Ledger.totals(l.data.txns).expense, clean)
        let next = run(csv + "\n2026-12-26T10:00:00Z,New,Car,-5", into: l.data, keepCopies: false)
        XCTAssertEqual(next.plan.new.count, 1); XCTAssertEqual(next.plan.gone.count, 0); XCTAssertEqual(next.plan.changed.count, 0); XCTAssertEqual(next.data.txns.count, 7)
        // Fin repairs its export: the one that's left stays.
        XCTAssertEqual(run(head + once.joined(separator: "\n"), into: l.data, keepCopies: false).data.txns.count, 6)
        l.undo()
        XCTAssertEqual(l.data.txns.count, 10)

        // Importing the same file over the copies cleans up too.
        let over = run(csv, into: old, keepCopies: false)
        XCTAssertEqual(over.plan.copyIDs.count, 4); XCTAssertEqual(over.plan.gone.count, 0); XCTAssertEqual(over.data.txns.count, 6); XCTAssertTrue(over.result.matches)
        // "I really paid twice" is respected and not asked again.
        let loan = l.copies.first { $0.txns[0].note == "Car loan" }!.id
        l.removeCopies(l.copies, keep: [loan])
        XCTAssertEqual(l.data.txns.count, 7); XCTAssertTrue(l.copies.isEmpty)
        XCTAssertEqual(run(csv, into: l.data, keepCopies: false).data.txns.count, 7)
        // Starting over with the file gives the clean list.
        XCTAssertEqual(run(csv, into: old, fresh: true, keepCopies: false).data.txns.count, 6)
    }

    /// One bill in two categories at the same minute: asked about, never removed by itself.
    func testSameBillInTwoCategories() {
        let csv = "Date,Name,Category,Amount\n2026-09-08T14:37:00Z,Tires,Car,-85.58\n2026-09-08T14:37:00Z,Tires,Shopping,-85.58\n2026-11-08T15:37:00Z,Tires,Car,-85.58\n2026-04-10T18:10:00Z,Tax refund,Tax,261.75\n2026-04-10T18:10:00Z,Tax refund,Tax,281.68\n"
        let a = run(csv, into: SouData(), keepCopies: false)
        XCTAssertEqual(a.data.txns.count, 5); XCTAssertTrue(a.plan.copies.isEmpty)
        let l = ledger()
        l.change { $0 = a.data }
        XCTAssertTrue(l.copies.isEmpty); XCTAssertEqual(l.maybeCopies.count, 1)
        l.removeCopies(l.maybeCopies, keep: [])
        XCTAssertEqual(l.data.txns.count, 4); XCTAssertTrue(l.maybeCopies.isEmpty)
        XCTAssertEqual(Set(l.data.txns.filter { $0.note == "Tires" }.map { l.category($0.categoryID)!.name }), ["Car"])
        let again = run(csv, into: l.data, keepCopies: false)
        XCTAssertTrue(again.plan.nothingToDo); XCTAssertEqual(again.data.txns.count, 4)
        l.undo()
        l.removeCopies(l.maybeCopies, keep: Set(l.maybeCopies.map(\.id)))
        XCTAssertEqual(l.data.txns.count, 5); XCTAssertTrue(l.maybeCopies.isEmpty, "not asked again")
    }

    func testDeletedStaysDeleted() {
        let csv = "Date,Name,Category,Amount\n2026-05-01T10:00:00Z,Cafe,Food,-3\n2026-05-01T10:00:00Z,Cafe,Food,-3\n2026-05-02T10:00:00Z,Shoes,Shopping,-80\n"
        let l = ledger()
        l.change { $0 = self.run(csv, into: SouData()).data }
        l.delete([l.data.txns.first { $0.note == "Shoes" }!.id])
        l.delete([l.data.txns.first { $0.note == "Cafe" }!.id])
        let r = run(csv, into: l.data, keepCopies: false)
        XCTAssertTrue(r.plan.nothingToDo); XCTAssertEqual(r.data.txns.count, 1); XCTAssertTrue(r.result.matches); XCTAssertEqual(r.result.leftOut, 2)
        XCTAssertEqual(run(csv, into: l.data, fresh: true).data.txns.count, 3, "starting over brings them back")
    }

    func testAPartialFileCannotEmptySou() {
        let (csv, _) = finFile()
        let all = run(csv, into: SouData()).data, only = csv.split(separator: "\n").filter { $0.hasPrefix("Date") || $0.contains(",Travel,") }.joined(separator: "\n")
        let r = run(only, into: all)
        XCTAssertFalse(r.plan.removeGone)
        XCTAssertEqual(r.data.txns.count, 2038)
    }

    func testOtherFiles() {
        let bank = Importer.parse("Account: 1234\nExported on: today\n\nTransaction Date;Description;Debit;Credit;Balance\n03/14/2026;COFFEE;4,50;;100\n03/02/2026;PAY;;1.200,00;1300\n")
        XCTAssertEqual(bank.rows.map(\.cents), [-450, 120_000])
        XCTAssertEqual(Calendar.current.component(.month, from: bank.rows[1].date), 3, "one date order for the whole file")
        XCTAssertEqual(Importer.parse("Date,Amount\n2026-01-05,12.5\n2026-01-06,3\n").rows.map(\.cents), [-1250, -300], "no signs: spending")
        XCTAssertNotNil(Importer.parse("a,b\n1,2").problem); XCTAssertNotNil(Importer.parse("").problem)
        XCTAssertEqual(Importer.parse("Date,Name,Amount\r\n2026-01-05T10:00:00Z,\"two\r\nlines\",-1\r\nrubbish,,\r\n").rows.count, 1)
        for (s, c) in [("1,369.03", 136_903), ("-3.3", -330), ("13,019.75", 1_301_975), ("(45.10)", -4510), ("1.234,56", 123_456), ("$12", 1200), ("-0.01", -1), ("1,300", 130_000), ("−7", -700), ("0.1", 10), ("CA$1,234,567.89", 123_456_789)] { XCTAssertEqual(Importer.amount(s), c, s) }
        XCTAssertNil(Importer.amount("-"))
        XCTAssertEqual(Importer.isoDate("2026-03-10T18:18:00Z"), ISO8601DateFormatter().date(from: "2026-03-10T18:18:00Z"))
        XCTAssertEqual(Importer.isoDate("2026-03-10T18:18:00.250-05:00"), ISO8601DateFormatter().date(from: "2026-03-10T23:18:00Z"))
    }

    func testExportComesBackTheSame() {
        let d = run(finFile(rows: 500).csv, into: SouData()).data, again = run(Ledger.csv(d), into: d)
        XCTAssertTrue(again.plan.nothingToDo, "\(again.plan.new.count) new, \(again.plan.changed.count) changed")
        XCTAssertEqual(stored(run(Ledger.csv(d), into: SouData()).data), stored(d))
    }

    // MARK: Money

    func testRefundsReturnsAndTotals() {
        var d = SouData()
        let shop = d.findOrCreateCategory("Shopping", income: false)
        d.txns = [Txn(cents: 10_000, isIncome: false, categoryID: shop, returned: 4000), Txn(cents: 2000, isIncome: true, categoryID: shop, refund: true), Txn(cents: 1_301_975, isIncome: true, categoryID: shop), Txn(cents: 999, isIncome: false, categoryID: shop, excluded: true)]
        XCTAssertEqual(Ledger.totals(d.txns), Ledger.Totals(income: 1_301_975, expense: 4000))
        let l = ledger(); l.change { $0 = d }
        XCTAssertEqual(l.byCategory(d.txns).map(\.cents), [4000]); XCTAssertEqual(l.byCategory(d.txns, income: true).map(\.cents), [1_301_975])
        XCTAssertEqual(l.money(-1_301_975), "−$13,019.75"); XCTAssertEqual(l.round(1_301_975), "$13,020"); XCTAssertEqual(l.money(5, sign: true), "+$0.05")
    }

    func testOldFilesOpenAndAreUpgraded() throws {
        let old = """
        {"txns":[{"id":"a","cents":500,"isIncome":true,"categoryID":"c","note":"typed refund","date":1790000000},{"id":"b","cents":1301975,"isIncome":true,"categoryID":"c","note":"settlement","date":1790000000,"importKey":"1|2|x|y#0"}],
        "categories":[{"id":"c","name":"Car","emoji":"🚗","isIncome":false,"budget":100}],"recurring":[{"id":"r","cents":100,"isIncome":false,"categoryID":"c","note":"x","frequency":"Every month","nextDate":1900000000}],"settings":{"currency":"CAD","lock":false}}
        """
        let f = temp()
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        try Data(old.utf8).write(to: f.appendingPathComponent("sou-data.json"))
        let l = ledger(f)
        XCTAssertNil(l.notice); XCTAssertEqual(l.data.txns.count, 2); XCTAssertEqual(l.data.recurring.count, 1)
        XCTAssertEqual(Ledger.totals(l.data.txns), Ledger.Totals(income: 1_301_975, expense: -500))
    }

    func testDamagedFileFallsBackToTheBackup() throws {
        let f = temp(), l = ledger(f)
        l.save(Txn(cents: 100, isIncome: false, categoryID: l.data.categories[0].id, note: "kept"))
        l.waitForSaves()
        try Data("{oops".utf8).write(to: f.appendingPathComponent("sou-data.json"))
        let again = ledger(f)
        XCTAssertEqual(again.data.txns.map(\.note), ["kept"]); XCTAssertNotNil(again.notice)
    }

    func testUndo() {
        let l = ledger(), a = Txn(cents: 100, isIncome: false, categoryID: l.data.categories[0].id)
        l.save(a); l.save(Txn(cents: 200, isIncome: false, categoryID: l.data.categories[0].id)); l.delete([a.id])
        XCTAssertEqual(l.data.txns.count, 1); l.undo(); XCTAssertEqual(l.data.txns.count, 2); l.undo(); XCTAssertEqual(l.data.txns.count, 1); l.undo(); XCTAssertTrue(l.data.txns.isEmpty)
    }

    func testRepeatDates() {
        let c = Calendar.current, d = c.date(from: DateComponents(year: 2027, month: 1, day: 31, hour: 9))!
        var x = d, days: [Int] = []
        for _ in 0..<4 { x = Frequency.monthly.next(after: x, anchor: 31); days.append(c.component(.day, from: x)) }
        XCTAssertEqual(days, [28, 31, 30, 31], "the 31st doesn't drift to the 28th")
        var s = c.date(from: DateComponents(year: 2027, month: 1, day: 3))!, got: [String] = []
        for _ in 0..<4 { s = Frequency.semimonthly.next(after: s); got.append(Ledger.dayName(s)) }
        XCTAssertEqual(got, ["2027-01-15", "2027-02-01", "2027-02-15", "2027-03-01"])
    }

    func testKeypad() {
        func type(_ s: String) -> String { s.reduce("") { Keypad.press(String($1), $0) } }
        XCTAssertEqual(Keypad.total(type("12.50+8-3")), 1750); XCTAssertEqual(Keypad.total(type("4×3.25+1")), 1400); XCTAssertEqual(Keypad.total(type("5+")), 500)
        XCTAssertEqual(type("1.234"), "1.23"); XCTAssertEqual(type("..5"), "0.5"); XCTAssertEqual(type("5+-3"), "5-3"); XCTAssertEqual(Keypad.total("0.1+0.2"), 30); XCTAssertEqual(Keypad.total(""), 0)
        XCTAssertEqual(Keypad.plain(1305), "13.05")
    }

    // MARK: Without typing

    func testApplePayEntriesFindTheirCategory() {
        let l = ledger()
        l.change { $0 = self.run("Date,Name,Category,Amount\n2026-05-01T10:00:00Z,Tim's Cafe,Food & Drink,-3.15\n2026-05-02T10:00:00Z,Tim's Cafe - Sam,Food & Drink,-4\n2026-05-03T10:00:00Z,Pay,Salary,100\n", into: SouData()).data }
        let a = l.log(amount: 325, name: "TIMS CAFE #0412")
        XCTAssertEqual(l.category(a.categoryID)?.name, "Food & Drink"); XCTAssertNil(a.review)
        let b = l.log(amount: 999, name: "Never Seen Store")
        XCTAssertEqual(b.review, true); XCTAssertEqual(l.toReview.count, 1)
    }

    func testReceipts() {
        let r = Receipts.parse(["FRESH MARKET", "123 King St W", "Milk 5.49", "Bread 3.99", "SUBTOTAL 9.48", "HST 13% 1.23", "TOTAL $1,010.71", "VISA ****1234", "Total saved 2.00"])
        XCTAssertEqual(r.total, 101_071); XCTAssertEqual(r.store, "Fresh Market")
        XCTAssertEqual(Receipts.parse(["Cafe Uno", "TOTAL", "12.40"]).total, 1240)
    }

    func testTidy() {
        let l = ledger()
        l.change { $0 = self.run("Date,Name,Category,Amount\n2026-05-01T10:00:00Z,Jacket ($45.19 Returned),Shopping,-0.01\n2026-05-01T11:00:00Z,Shop - Pants returned,Shopping,30.49\n2026-05-02T11:00:00Z,Shoes,Shopping,-80\n2026-05-02T12:00:00Z,Hat,Shopping,-8\n", into: SouData()).data }
        XCTAssertEqual(l.tidyItems().count, 2)
        l.apply(l.tidyItems())
        XCTAssertEqual(l.tidyItems().count, 0)
        XCTAssertEqual(Ledger.totals(l.data.txns), Ledger.Totals(income: 0, expense: 8800 - 3049))
        XCTAssertEqual(l.data.txns.first { $0.note.hasPrefix("Jacket") }?.cents, 4519)
    }

    func testFindsBills() {
        let l = ledger(), now = Date()
        l.change { d in
            let p = d.findOrCreateCategory("Phone", income: false), f = d.findOrCreateCategory("Food", income: false)
            for i in 0..<5 { d.txns.append(Txn(cents: 5650, isIncome: false, categoryID: p, note: "Phone plan", date: addMonths(now, -i).addingTimeInterval(-3 * 86_400))) }
            for i in 0..<40 { d.txns.append(Txn(cents: 300 + i * 20, isIncome: false, categoryID: f, note: "Cafe", date: now.addingTimeInterval(-Double(i * i) * 3000))) }
        }
        XCTAssertEqual(l.detected().map(\.name), ["Phone plan"])
        l.track(l.detected()[0])
        XCTAssertEqual(l.data.txns.filter { $0.note == "Phone plan" }.count, 5, "tracking adds nothing to the past")
        XCTAssertTrue(l.detected().isEmpty)
    }

    func testSpeedWithYearsOfData() {
        let l = ledger()
        l.change { $0 = self.run(self.finFile(rows: 12_000).csv, into: SouData()).data }
        let s = Date()
        for i in 0..<24 { let m = l.txns(inMonth: addMonths(date("2026-12-01T12:00:00Z"), -i)); _ = Ledger.totals(m); _ = l.byCategory(m) }
        let ms = Date().timeIntervalSince(s) * 1000
        print("SPEED 24 months of 12,000 entries: \(Int(ms)) ms")
        XCTAssertLessThan(ms, 900)
    }
}
