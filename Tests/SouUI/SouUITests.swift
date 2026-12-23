import XCTest

final class SouUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(demo: Bool, _ extra: [String: String] = [:]) {
        continueAfterFailure = true
        app.launchEnvironment["SOU_DIR"] = UUID().uuidString
        XCUIDevice.shared.orientation = .portrait
        if demo { app.launchEnvironment["SOU_DEMO"] = "1" }
        for (k, v) in extra { app.launchEnvironment[k] = v }
        app.launch()
    }
    private func shot(_ n: String) { usleep(500_000); let a = XCTAttachment(screenshot: app.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    /// Scrolls down until it can be tapped.
    private func reveal(_ id: String) { for _ in 0..<6 where !(any(id).exists && any(id).isHittable) { app.swipeUp(velocity: .slow) } }
    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) { let e = any(id); XCTAssertTrue(e.waitForExistence(timeout: 12), id, file: file, line: line); if e.exists { e.tap() } }
    /// Sou remembers the last period chosen.
    private func month() { let b = app.segmentedControls.buttons["Month"].firstMatch; if b.waitForExistence(timeout: 10), !b.isSelected { b.tap(); usleep(500_000) } }
    /// The way iOS opens a link from another app, with its "Open in Sou?" question.
    private func openLink(_ s: String) {
        if #available(iOS 16.4, *) { XCUIDevice.shared.system.open(URL(string: s)!) }
        let ok = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if ok.waitForExistence(timeout: 6) { ok.tap() }
    }
    private func trace() -> String { ((try? String(contentsOfFile: "/tmp/sou-trace.txt", encoding: .utf8)) ?? "nothing").replacingOccurrences(of: "\n", with: " > ") }
    private func tab(_ n: String) { app.tabBars.buttons[n].tap() }

    func testImportFromStartToFinish() {
        launch(demo: false, ["SOU_IMPORT": "1"])
        XCTAssertTrue(any("import").waitForExistence(timeout: 60))
        shot("01-welcome")
        app.buttons["Import a CSV"].firstMatch.tap()
        XCTAssertTrue(any("confirm-import").waitForExistence(timeout: 20))
        shot("02-import-plan")
        tap("confirm-import")
        XCTAssertTrue(any("left-out").waitForExistence(timeout: 20))
        shot("03-import-done")
        tap("import-done")
        tab("Settings"); tap("settings-import")
        XCTAssertTrue(app.staticTexts["Sou is already up to date"].waitForExistence(timeout: 20))
        shot("04-import-again")
    }

    func testCopiesAreFoundAndRemoved() {
        launch(demo: true, ["SOU_COPIES": "1"])
        XCTAssertTrue(any("copies").waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["4 payments may be in here twice"].exists)
        month(); shot("05-copies-card")
        tap("copies")
        XCTAssertTrue(any("remove-copies").waitForExistence(timeout: 10))
        shot("06-copies")
        tap("remove-copies")
        XCTAssertTrue(app.staticTexts["Removed 3 copies"].waitForExistence(timeout: 6))
        XCTAssertFalse(any("copies").exists)
        shot("07-copies-gone")
    }

    func testAddEditUndo() {
        launch(demo: true)
        XCTAssertTrue(any("add").waitForExistence(timeout: 60))
        month(); shot("10-home-month")
        tap("home-category"); XCTAssertTrue(app.buttons["Show all"].waitForExistence(timeout: 5)); shot("09-one-category")
        app.buttons["Show all"].firstMatch.tap()
        tap("add")
        XCTAssertTrue(any("key-1").waitForExistence(timeout: 10))
        shot("11-new-entry")
        for k in ["1", "2", ".", "5", "0", "+", "8"] { tap("key-\(k)") }
        XCTAssertEqual(any("amount").label, "$20.50")
        tap("name"); app.typeText("Corner")
        shot("12-suggestions")
        app.buttons["Done"].firstMatch.tap()
        tap("more")
        shot("13-options")
        tap("save")
        XCTAssertTrue(app.staticTexts["Added −$20.50"].waitForExistence(timeout: 5))
        shot("14-toast")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Undone"].waitForExistence(timeout: 5))
        reveal("row"); any("row").tap()
        XCTAssertTrue(app.staticTexts["Edit entry"].waitForExistence(timeout: 5))
        shot("15-edit")
        app.buttons["Cancel"].firstMatch.tap()
        reveal("row"); any("row").press(forDuration: 1.2)
        shot("16-menu")
    }

    func testPeriodsAndSearch() {
        launch(demo: true)
        XCTAssertTrue(any("add").waitForExistence(timeout: 60))
        month()
        reveal("calendar"); tap("calendar"); shot("20-calendar")
        tap("previous"); shot("21-last-month")
        app.swipeLeft(); usleep(600_000)
        for p in ["Day", "Week", "Year"] { app.segmentedControls.buttons[p].firstMatch.tap(); shot("22-\(p)") }
        tap("search")
        tap("search-field"); app.typeText("sam")
        shot("23-search")
    }

    func testOtherTabs() {
        launch(demo: true)
        XCTAssertTrue(any("add").waitForExistence(timeout: 60))
        tab("Insights"); shot("30-insights"); app.swipeUp(); shot("31-insights-2"); app.swipeUp(); shot("32-insights-3")
        tab("Budgets"); shot("33-budgets"); tap("total-budget"); shot("34-total-budget"); app.buttons["Cancel"].firstMatch.tap()
        tab("Settings"); shot("35-settings"); app.swipeUp(); shot("36-settings-2"); app.swipeDown()
        app.staticTexts["Repeating entries"].firstMatch.tap(); shot("37-repeating"); app.navigationBars.buttons.firstMatch.tap()
        app.staticTexts["Tidy up"].firstMatch.tap(); shot("38-tidy"); app.navigationBars.buttons.firstMatch.tap()
        app.staticTexts["Apple Pay, Siri and Back Tap"].firstMatch.tap(); shot("39-apple-pay")
    }

    func testLinkOpensANewEntry() {
        launch(demo: true)
        XCTAssertTrue(any("add").waitForExistence(timeout: 60))
        tab("Settings")
        openLink("sou://add?type=income")
        XCTAssertTrue(any("key-1").waitForExistence(timeout: 15), "while running")
        shot("40-from-link"); print("IMPORT trace A " + trace())
        app.terminate()
        openLink("sou://add")
        XCTAssertTrue(any("key-1").waitForExistence(timeout: 20), "from closed")
        shot("41-from-closed"); print("IMPORT trace B " + trace())
    }
}
