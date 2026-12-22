import XCTest

/// Walks through the app like a learner and keeps a screenshot of every screen.
final class ElanUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-demo", "-uiEnglish", "YES"]
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testStudyFlow() {
        XCTAssertTrue(app.buttons["Study now"].waitForExistence(timeout: 60) || app.staticTexts["Study now"].exists)
        shot("01-home")
        app.staticTexts["Study now"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Show answer"].waitForExistence(timeout: 20) || app.buttons["Got it ✓"].exists)
        shot("02-question")
        for i in 0..<12 {
            if app.buttons["Got it ✓"].exists { app.buttons["Got it ✓"].tap(); continue }
            guard app.buttons["Show answer"].waitForExistence(timeout: 5) else { break }
            app.buttons["Show answer"].tap()
            let good = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Good'")).firstMatch
            XCTAssertTrue(good.waitForExistence(timeout: 5))
            if i < 3 { shot("03-answer-\(i)") }
            good.tap()
        }
        shot("04-after-12")
        // Undo brings the previous card back.
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Show answer"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Undo"].isEnabled, "several answers can be undone in a row")
        shot("04b-undo")
    }

    func testTabs() {
        XCTAssertTrue(app.staticTexts["Study now"].waitForExistence(timeout: 60))
        app.swipeUp()
        shot("05-home-decks")
        app.tabBars.buttons["Exam"].tap()
        shot("06-exam")
        app.staticTexts["Quick listening"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Listen"].waitForExistence(timeout: 10))
        app.buttons["Listen"].tap()
        sleep(1)
        shot("07-quick-listening")
        app.navigationBars.buttons.firstMatch.tap()
        app.staticTexts["Dictation"].firstMatch.tap()
        let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Je suis")
        app.buttons["Check"].tap()
        shot("08-dictation")
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Progress"].tap()
        shot("09-progress")
        app.tabBars.buttons["Cards"].tap()
        shot("10-cards")
        app.tabBars.buttons["Settings"].tap()
        shot("11-settings")
        for i in 0..<6 { app.swipeUp(); shot("12-settings-\(i)") }
    }

    func testExamTasks() {
        XCTAssertTrue(app.staticTexts["Study now"].waitForExistence(timeout: 60))
        app.tabBars.buttons["Exam"].tap()
        let doc = app.staticTexts["Message sur le répondeur"].firstMatch
        for _ in 0..<14 where !(doc.exists && doc.isHittable) { app.swipeUp(velocity: .slow) }
        doc.tap()
        shot("13-document")
        app.swipeUp()
        shot("14-document-questions")
        app.navigationBars.buttons.firstMatch.tap()
        let write = app.staticTexts["Tâche 1 · Message"].firstMatch
        for _ in 0..<20 where !(write.exists && write.isHittable) { app.swipeUp(velocity: .slow) }
        write.tap()
        shot("15-writing")
        app.navigationBars.buttons.firstMatch.tap()
        let talk = app.staticTexts["Tâche 3 · Expression d'un point de vue"].firstMatch
        for _ in 0..<20 where !(talk.exists && talk.isHittable) { app.swipeDown(velocity: .slow) }
        if talk.exists && talk.isHittable { talk.tap(); shot("16-speaking") }
    }
}
