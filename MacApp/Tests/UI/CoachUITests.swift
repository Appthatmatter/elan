import XCTest

final class CoachUITests: XCTestCase {
    var app: XCUIApplication!
    var dir: URL!

    override func setUpWithError() throws {
        continueAfterFailure = true
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func launch(demo: Bool, claude: Bool, dark: Bool = false) {
        app = XCUIApplication()
        app.launchEnvironment["ELAN_DIR"] = dir.path
        // The stand-in for Claude is compiled into the test build of the app.
        if demo { app.launchEnvironment["ELAN_DEMO"] = "1" }
        if claude { app.launchEnvironment["ELAN_FAKE"] = "1" }
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        if dark { app.launchEnvironment["ELAN_DARK"] = "1" }
        app.launch()
        app.activate()
    }

    func shot(_ n: String) {
        usleep(600_000)
        let a = XCTAttachment(screenshot: app.windows.firstMatch.exists ? app.windows.firstMatch.screenshot() : XCUIScreen.main.screenshot())
        a.name = n; a.lifetime = .keepAlways
        add(a)
    }

    func go(_ page: String) {
        let e = app.descendants(matching: .any)["nav-\(page)"].firstMatch
        XCTAssertTrue(e.waitForExistence(timeout: 10), page)
        e.click()
    }

    func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }

    func testPlacementFromStartToPlan() {
        launch(demo: false, claude: false)
        XCTAssertTrue(button("start").waitForExistence(timeout: 20))
        shot("01-first-launch")
        button("start").click()
        button("begin").click()
        shot("02-placement-question")
        var n = 0
        while n < 90 {
            if button("option-0").exists { button("option-0").click() }
            else if button("dont-know").exists { button("dont-know").click() }
            else { break }
            n += 1
        }
        XCTAssertGreaterThan(n, 35)
        shot("03-placement-listening")
        for _ in 0..<4 {
            if button("play").exists { button("play").click(); usleep(400_000) }
            if button("q0-0").exists { button("q0-0").click() }
            let c = button("check-doc")
            XCTAssertTrue(c.waitForExistence(timeout: 5))
            c.click()
            usleep(400_000)
        }
        XCTAssertTrue(app.staticTexts["Got it, test me"].exists || button("Got it, test me").waitForExistence(timeout: 10) || button("option-0").exists)
        shot("04-first-lesson")
    }

    func testDailySession() {
        launch(demo: true, claude: true)
        XCTAssertTrue(button("start").waitForExistence(timeout: 20))
        sleep(1)
        shot("05-today")
        button("start").click()
        shot("06-fix")
        for i in 0..<3 {
            button("dont-know").click()
            if i == 0 { shot("07-fix-answer") }
            button("next").click()
        }
        button("Continue").click()
        shot("08-lesson-or-drill")
    }

    func testWritingIsCorrected() {
        launch(demo: true, claude: true, dark: true)
        go("write")
        shot("09-writing-list")
        button("task-tef-eb").click()
        let ed = app.textViews["editor"].firstMatch
        XCTAssertTrue(ed.waitForExistence(timeout: 10))
        ed.click()
        ed.typeText("Je pense que les reseaux sociaux sont un grande probleme. Les jeunes passe beaucoup des heures sur son telephone. Mais il permet de rester en contact avec la famille.")
        shot("10-writing")
        button("send").click()
        XCTAssertTrue(app.staticTexts["Your correction"].waitForExistence(timeout: 30))
        shot("11-correction")
    }

    func testSpeakingByTyping() {
        launch(demo: true, claude: true, dark: true)
        go("speak")
        button("task-tef-oa").click()
        shot("12-speaking-intro")
        button("begin-speaking").click()
        sleep(2)
        shot("12b-conversation")
        app.descendants(matching: .any)["type-instead"].firstMatch.click()
        let f = app.textFields["typed-answer"].firstMatch
        f.click()
        f.typeText("Bonjour, je vous appelle au sujet de votre annonce. Quels sont les horaires et quel est le prix du cours ?\r")
        sleep(2)
        shot("13-conversation")
        button("end").click()
        XCTAssertTrue(app.staticTexts["Your correction"].waitForExistence(timeout: 30))
        shot("14-speaking-correction")
    }

    func testEveryPage() {
        launch(demo: true, claude: true)
        for (i, p) in ["listen", "read", "drill", "mistakes", "progress", "settings"].enumerated() { go(p); shot("2\(i)-\(p)") }
        go("read")
        button("next-doc").click()
        shot("26-document")
        go("listen")
        button("dictation").click()
        shot("27-dictation")
    }
}
