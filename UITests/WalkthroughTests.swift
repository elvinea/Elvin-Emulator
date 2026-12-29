import XCTest

final class WalkthroughTests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false; app.launchArguments = ["-demo"]; XCUIDevice.shared.orientation = .portrait }
    override func tearDown() {
        if let r = testRun, r.failureCount > 0 { shot("99-failed"); try? app.debugDescription.write(toFile: "/tmp/emu-shots/screen.txt", atomically: true, encoding: .utf8) }
    }
    private func shot(_ n: String) {
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/emu-shots/\(n).png"))
    }
    private func tap(_ e: XCUIElement, _ line: UInt = #line) { if !e.waitForExistence(timeout: 12) { XCTFail("missing \(e)", line: line) }
        // Pressing by position is what a finger does. XCTest's own tap sometimes refuses toolbar menus on iOS 18.
        if app.navigationBars.buttons.matching(identifier: e.label).count > 0 { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() } else { e.tap() } }

    func testWalkthrough() {
        app.launch()
        XCTAssertTrue(app.buttons["Kanto Demo"].waitForExistence(timeout: 20)); shot("01-games"); XCTAssertTrue(app.buttons["Add games"].exists)
        tap(app.buttons["Kanto Demo"])
        XCTAssertTrue(app.buttons["pad-a"].waitForExistence(timeout: 10)); shot("02-play")
        app.buttons["pad-a"].press(forDuration: 0.3)
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(1); shot("03-play-sideways")
        XCUIDevice.shared.orientation = .portrait; sleep(1)
        tap(app.buttons["pad-fast"]); shot("04-fast-forward"); app.buttons["pad-fast"].tap()
        tap(app.buttons["pad-menu"])
        tap(app.buttons["save-1"]); shot("05-menu")
        tap(app.buttons["Cheats"])
        XCTAssertTrue(app.switches["Walk through walls"].waitForExistence(timeout: 20) || app.staticTexts["Give me any item"].waitForExistence(timeout: 5)); shot("06-cheats")
        tap(app.buttons["Give me any item"]); shot("07-items")
        tap(app.buttons["Master Ball"].firstMatch); shot("08-cheats-added")
        tap(app.navigationBars["Cheats"].buttons.element(boundBy: 0))
        tap(app.buttons["load-1"])
        XCTAssertTrue(app.buttons["pad-menu"].waitForExistence(timeout: 8)); app.buttons["pad-menu"].tap()
        app.swipeUp(); tap(app.buttons["Back to games"])
        XCTAssertTrue(app.navigationBars["Games"].waitForExistence(timeout: 8)); shot("09-games-after")
        tap(app.buttons["Sinnoh Demo"])
        XCTAssertTrue(app.buttons["pad-x"].waitForExistence(timeout: 15)); shot("20-ds")
        tap(app.buttons["pad-swap"]); shot("21-ds-big-bottom")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.5)
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(1); shot("22-ds-sideways-big"); tap(app.buttons["pad-swap"]); tap(app.buttons["pad-swap"]); shot("23-ds-sideways")
        XCUIDevice.shared.orientation = .portrait; sleep(1)
        tap(app.buttons["pad-menu"]); shot("24-ds-menu"); tap(app.buttons["Cheats"])
        XCTAssertTrue(app.buttons["Add your own code"].waitForExistence(timeout: 20)); shot("25-ds-cheats")
        tap(app.buttons["Get codes from the web"]); shot("27-web-codes"); tap(app.buttons["Close"])
        tap(app.navigationBars["Cheats"].buttons.element(boundBy: 0))
        tap(app.buttons["Keep playing"]); tap(app.buttons["pad-menu"]); app.swipeUp(); tap(app.buttons["Back to games"]); shot("26-games-ds")
        tap(app.buttons["Add games"]); tap(app.buttons["Copy from a repo"]); shot("10-repos")
        tap(app.buttons["Done"])
        tap(app.buttons["Add games"]); tap(app.buttons["Download from a link"]); XCTAssertTrue(app.textFields["game-link"].waitForExistence(timeout: 8)); shot("28-game-link")
        app.textFields["game-link"].tap(); app.textFields["game-link"].typeText("ftp://x"); tap(app.buttons["Download"])
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "look like a link")).firstMatch.waitForExistence(timeout: 8)); tap(app.buttons["Done"])
        tap(app.buttons["Settings"]); shot("11-settings"); tap(app.buttons["Done"])
        XCUIDevice.shared.press(.home); sleep(1); app.activate()
        XCTAssertTrue(app.navigationBars["Games"].waitForExistence(timeout: 8))
    }
}
