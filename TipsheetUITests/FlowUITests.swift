import XCTest

final class FlowUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testFirstShiftAndTwoTapRepeat() {
        let app = launch(["-ui-testing"])
        let card = app.textFields["cardTips"]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        app.typeText("140")
        app.buttons["saveShift"].tap()
        XCTAssertTrue(app.buttons["logShift"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.descendants(matching: .any)["recentShift-0"].firstMatch.exists)
        app.buttons["logShift"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        app.typeText("95")
        app.buttons["saveShift"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["recentShift-1"].firstMatch.waitForExistence(timeout: 4))
    }

    func testDeleteUndoAndPrivacy() {
        let app = launch(["-demo"])
        let first = app.descendants(matching: .any)["recentShift-0"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        first.swipeLeft()
        let remove = app.buttons["Delete"].firstMatch
        if remove.waitForExistence(timeout: 1) { remove.tap() }
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(first.exists)

        app.buttons["privacyButton"].tap()
        let total = app.staticTexts["weeklyTotal"].firstMatch
        XCTAssertTrue(total.exists)
        XCTAssertTrue(total.label.contains("••••"))
        XCTAssertTrue(app.staticTexts["Amounts hidden"].exists)
    }

    func testExistingOverLimitShiftsRemainEditableButBlockNewShift() {
        let app = launch(["-demo", "-expired", "-first-launch-paywall"])
        app.buttons["insightsTab"].tap()
        let insights = app.buttons["viewPremiumInsights"]
        XCTAssertTrue(insights.waitForExistence(timeout: 4))
        insights.tap()
        tapPremiumAlertButton("Cancel", in: app)
        app.buttons["homeTab"].tap()
        let saved = app.buttons["recentShift-0"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        saved.tap()
        XCTAssertTrue(app.buttons["doneShift"].waitForExistence(timeout: 4))
        app.buttons["doneShift"].tap()
        app.buttons["logShift"].tap()
        XCTAssertTrue(app.buttons["buyPro"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["closePaywall"].tap()
        XCTAssertTrue(app.buttons["settingsButton"].waitForExistence(timeout: 4))
    }

    func testWelcomePaywallCanBeDismissedAndOnlyAppearsOnce() {
        let args = ["-ui-testing", "-first-launch-paywall", "-welcome-state-" + UUID().uuidString]
        let app = launch(args)
        let close = app.buttons["closePaywall"]
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["saveShift"].exists)
        close.tap()
        XCTAssertTrue(app.buttons["saveShift"].waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["saveShift"].waitForExistence(timeout: 6))
        XCTAssertFalse(close.exists)
    }

    func testFreeShiftLimitRejectsSixthShiftWithoutAnOffer() {
        let app = launch(["-ui-testing", "-first-launch-paywall", "-skip-first-paywall"])
        let save = app.buttons["saveShift"]
        let logShift = app.buttons["logShift"]
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        for count in 1...5 {
            if count > 1 { logShift.tap() }
            XCTAssertTrue(save.waitForExistence(timeout: 4))
            XCTAssertTrue(save.isEnabled, "Shift \(count) must be savable")
            save.tap()
            XCTAssertTrue(save.waitForNonExistence(timeout: 4), "Shift \(count) editor must close")
            let homeReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: logShift)
            XCTAssertEqual(XCTWaiter.wait(for: [homeReady], timeout: 4), .completed)
        }
        let fifth = app.buttons["recentShift-4"].firstMatch
        for _ in 0..<3 where !fifth.exists { app.swipeUp() }
        XCTAssertTrue(fifth.exists, "All five free shifts must be saved")

        logShift.tap()
        XCTAssertTrue(app.buttons["closePaywall"].waitForExistence(timeout: 6), "Shift six must open the paywall")
        XCTAssertTrue(app.buttons["buyPro"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(save.exists)
        XCTAssertEqual(app.alerts.count, 0)
    }

    func testPremiumWidgetOffersAreIndependentAndCancellationKeepsTheOffer() {
        let app = launch(["-demo", "-expired"])
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(app.buttons["upgradeButton"].waitForExistence(timeout: 4))
        let more = app.buttons["moreWidgets"]
        for _ in 0..<5 where !more.isHittable { app.swipeUp() }
        XCTAssertTrue(more.exists && more.isHittable)
        more.tap()
        tapPremiumAlertButton("Cancel", in: app)
        more.tap()
        tapPremiumAlertButton("Use once", in: app)
        let lockScreen = app.buttons["lockScreenWidget"]
        for _ in 0..<3 where !lockScreen.isHittable { app.swipeUp() }
        XCTAssertTrue(lockScreen.exists && lockScreen.isHittable)
        lockScreen.tap()
        tapPremiumAlertButton("Cancel", in: app)
        more.tap()
        XCTAssertTrue(app.buttons["buyPro"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.alerts.count, 0)
    }

    private func tapPremiumAlertButton(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts["Premium feature"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 4), file: file, line: line)
        XCTAssertEqual(app.alerts.count, 1, file: file, line: line)
        alert.buttons[title].firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 4), file: file, line: line)
    }

    @discardableResult
    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
        app.launch()
        return app
    }
}
