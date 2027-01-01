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

    private func quit() { if app.buttons["pad-menu"].waitForExistence(timeout: 8) { app.buttons["pad-menu"].tap() }; app.swipeUp(); tap(app.buttons["Leave game"]) }

    /// If the simulated iPhone itself freezes partway ("Lost connection to the application"), run it again.
    func testWalkthrough() {
        app.launch()
        XCTAssertTrue(app.buttons["Kanto Demo"].waitForExistence(timeout: 20)); shot("01-games"); XCTAssertTrue(app.buttons["Add games"].exists)
        tap(app.buttons["Kanto Demo"]); XCTAssertTrue(app.buttons["play"].waitForExistence(timeout: 8)); shot("02-game-new")
        tap(app.buttons["play"])
        XCTAssertTrue(app.buttons["pad-a"].waitForExistence(timeout: 10)); shot("03-play")
        app.buttons["pad-a"].press(forDuration: 0.3)
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(1); shot("04-play-sideways")
        XCUIDevice.shared.orientation = .portrait; sleep(1)
        tap(app.buttons["pad-fast"]); shot("05-fast-forward"); app.buttons["pad-fast"].tap()
        tap(app.buttons["pad-menu"])
        tap(app.buttons["save-1"]); shot("06-menu")
        tap(app.buttons["Cheats"])
        XCTAssertTrue(app.switches["Walk through walls"].waitForExistence(timeout: 20) || app.staticTexts["Give me any item"].waitForExistence(timeout: 5)); shot("07-cheats")
        tap(app.buttons["Give me any item"]); if !app.buttons["Master Ball"].firstMatch.waitForExistence(timeout: 5) { tap(app.buttons["Give me any item"]) }; shot("08-items")   // iOS 18 sometimes drops a tap while the list is still settling
        tap(app.buttons["Master Ball"].firstMatch); shot("09-cheats-added")
        tap(app.navigationBars["Cheats"].buttons.element(boundBy: 0))
        tap(app.buttons["load-1"]); quit()
        XCTAssertTrue(app.buttons["play"].waitForExistence(timeout: 8)); shot("10-game-played")
        tap(app.buttons["Slot 1, Empty"].exists ? app.buttons["Back up"] : app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Slot 1'")).firstMatch); XCTAssertTrue(app.buttons["Play from here"].waitForExistence(timeout: 5)); shot("11-slot")
        tap(app.buttons["Play from here"]); XCTAssertTrue(app.buttons["pad-a"].waitForExistence(timeout: 10)); quit()
        tap(app.buttons["Back up"]); XCTAssertTrue(app.buttons["The game's save (.sav)"].waitForExistence(timeout: 5)); shot("12-back-up"); tap(app.buttons["The game's save (.sav)"]); sleep(2); shot("13-share")
        for _ in 0..<4 where !app.buttons["Restore"].isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.903, dy: 0.126)).tap(); sleep(3) }
        if app.buttons["Close"].exists { app.buttons["Close"].firstMatch.tap() } else if app.buttons["header.closeButton"].exists { app.buttons["header.closeButton"].tap() }
        tap(app.buttons["Restore"]); XCTAssertTrue(app.buttons["From a link"].waitForExistence(timeout: 5)); shot("14-restore"); app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap(); if app.buttons["Cancel"].exists { app.buttons["Cancel"].firstMatch.tap() }
        tap(app.buttons["link"]); XCTAssertTrue(app.buttons["Host"].waitForExistence(timeout: 8)); shot("15-link")
        tap(app.buttons["Host"]); shot("16-hosting"); tap(app.buttons["Cancel"].firstMatch); tap(app.buttons["Join"]); shot("17-joining"); tap(app.buttons["Cancel"].firstMatch)
        tap(app.buttons["Host online"]); XCTAssertTrue(app.buttons["send-link"].waitForExistence(timeout: 20)); shot("17b-inviting"); tap(app.buttons["Cancel"].firstMatch)
        app.swipeUp(); tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hyrule Demo,'")).firstMatch)
        XCTAssertTrue(app.buttons["pad-swap"].waitForExistence(timeout: 12)); shot("18-two-games"); tap(app.buttons["pad-swap"]); shot("19-other-game")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(1); shot("19b-two-sideways"); XCUIDevice.shared.orientation = .portrait; sleep(1)
        tap(app.buttons["pad-menu"]); shot("19c-link-menu"); tap(app.buttons["Unplug and go back"]); tap(app.buttons["Unplug"])
        XCTAssertTrue(app.buttons["play"].waitForExistence(timeout: 12)); tap(app.buttons["Back to games"]); XCTAssertTrue(app.buttons["carry-on"].waitForExistence(timeout: 8)); shot("20-games-after")
        XCTAssertEqual(app.buttons["Hyrule Demo"].frame.width, app.buttons["Button Test"].frame.width, accuracy: 1, "a picture stretched its cartridge")
        tap(app.buttons["tab-ds"]); shot("21-ds-games"); tap(app.buttons["Sinnoh Demo"]); shot("22-ds-game"); tap(app.buttons["play"])
        XCTAssertTrue(app.buttons["pad-x"].waitForExistence(timeout: 15)); shot("23-ds")
        tap(app.buttons["pad-swap"]); shot("24-ds-big-bottom")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.5)
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(1); tap(app.buttons["pad-swap"]); tap(app.buttons["pad-swap"]); shot("25-ds-sideways")
        XCUIDevice.shared.orientation = .portrait; sleep(1)
        tap(app.buttons["pad-menu"]); shot("26-ds-menu"); tap(app.buttons["Cheats"])
        XCTAssertTrue(app.buttons["Add your own code"].waitForExistence(timeout: 20)); shot("27-ds-cheats")
        tap(app.navigationBars["Cheats"].buttons.element(boundBy: 0)); tap(app.buttons["Keep playing"]); quit(); tap(app.buttons["Back to games"])
        tap(app.buttons["Add games"]); tap(app.buttons["Copy from a repo"]); shot("28-repos"); tap(app.buttons["Done"])
        tap(app.buttons["Add games"]); tap(app.buttons["Download from a link"]); XCTAssertTrue(app.textFields["game-link"].waitForExistence(timeout: 8)); shot("29-game-link"); tap(app.buttons["Done"])
        // The bank: out of a game, evolved, and into another one up
        tap(app.buttons["tab-gb"]); tap(app.buttons["bank"]); XCTAssertTrue(app.buttons["place-Mushroom Demo.gba"].waitForExistence(timeout: 10)); tap(app.buttons["place-Mushroom Demo.gba"]); shot("31-bank-game")
        tap(app.buttons["Clamperl, level 25"]); XCTAssertTrue(app.buttons["evolve"].waitForExistence(timeout: 8)); shot("32-bank-one"); app.swipeUp(); tap(app.buttons["to-"]); XCTAssertTrue(app.buttons["Move"].waitForExistence(timeout: 5)); shot("33-bank-ask"); tap(app.buttons["Move"]); tap(app.buttons["OK"])
        tap(app.buttons["place-"]); shot("34-bank"); tap(app.buttons["Clamperl, level 25"]); tap(app.buttons["evolve"]); tap(app.buttons["Evolve"]); tap(app.buttons["OK"]); XCTAssertTrue(app.buttons["Huntail, level 25"].waitForExistence(timeout: 5))
        tap(app.buttons["dex"]); XCTAssertTrue(app.buttons["Bulbasaur, number 1, missing"].waitForExistence(timeout: 8)); shot("39-dex"); tap(app.buttons["Caught"]); tap(app.buttons["Huntail, number 367, you have it"]); XCTAssertTrue(app.staticTexts["Trade holding Deep Sea Tooth"].waitForExistence(timeout: 5)); shot("40-dex-one")
        tap(app.buttons["Bank, Box 1"]); XCTAssertTrue(app.buttons["Huntail, level 25"].waitForExistence(timeout: 5))
        // Picked up, carried to another box, put down, sorted, and the box named
        tap(app.buttons["Pick up"]); tap(app.buttons["Huntail, level 25"]); shot("45-bank-carry"); tap(app.buttons["Next box"]); tap(app.buttons["Space 6"]); XCTAssertTrue(app.buttons["Huntail, level 25"].waitForExistence(timeout: 5)); XCTAssertTrue(app.buttons["Space 1"].waitForNonExistence(timeout: 5)); tap(app.buttons["Stop picking up"])
        tap(app.buttons["Sort"]); shot("46-bank-sort"); tap(app.buttons["Name"]); tap(app.buttons["boxes"]); tap(app.buttons["Name box 2"]); app.textFields.firstMatch.typeText("Trades"); tap(app.buttons["Save"]); shot("47-bank-boxes"); tap(app.buttons["box-2"]); XCTAssertTrue(app.staticTexts["Trades"].waitForExistence(timeout: 5) || app.buttons["boxes"].label.contains("Trades"))
        tap(app.buttons["events"]); XCTAssertTrue(app.buttons["ticket-0-Mushroom Demo.gba"].waitForExistence(timeout: 8)); shot("35-events"); app.swipeUp(velocity: .slow); tap(app.buttons["ticket-3-Mushroom Demo.gba"]); tap(app.buttons["OK"]); tap(app.buttons["Done"])
        tap(app.buttons["More"]); tap(app.buttons["Practise with pretend saves"]); XCTAssertTrue(app.buttons["place-pt"].waitForExistence(timeout: 10)); app.buttons["place-e"].swipeLeft(); tap(app.buttons["place-pt"]); shot("36-practice"); tap(app.buttons["Garchomp, level 52"]); app.swipeUp(); shot("37-practice-where"); tap(app.buttons["to-b2w2"]); tap(app.buttons["Move"]); tap(app.buttons["OK"])
        tap(app.buttons["events"].firstMatch.isHittable ? app.buttons["events"].firstMatch : app.buttons.matching(identifier: "events").element(boundBy: 1)); tap(app.buttons["event-list"]); XCTAssertTrue(app.buttons["event-TCGWC Pikachu"].waitForExistence(timeout: 8)); shot("41-event-list")
        tap(app.searchFields.firstMatch); app.searchFields.firstMatch.typeText("member"); tap(app.buttons["event-Member Card"]); XCTAssertTrue(app.buttons["Mystery Gift in Platinum"].waitForExistence(timeout: 8)); shot("42-event-where"); tap(app.buttons["Mystery Gift in Platinum"]); XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 40)); shot("43-event-done"); tap(app.buttons["OK"])
        if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() } else if app.buttons["Close"].exists { app.buttons["Close"].tap() }
        tap(app.navigationBars.buttons.element(boundBy: 0)); XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'Mystery Gift in Platinum'")).firstMatch.waitForExistence(timeout: 8)); shot("44-event-waiting"); tap(app.buttons["Done"])
        tap(app.buttons["Leave practice"]); sleep(1); tap(app.buttons["Leave the bank"])
        tap(app.buttons["Settings"]); shot("30-settings"); let s = app.switches["Show cheats"]; tap(s.switches.firstMatch.exists ? s.switches.firstMatch : s); tap(app.buttons["Done"])
        tap(app.buttons["Button Test"]); XCTAssertTrue(app.buttons["play"].waitForExistence(timeout: 8)); XCTAssertFalse(app.buttons["cheats"].exists); shot("38-no-cheats"); tap(app.buttons["Back to games"])
        XCUIDevice.shared.press(.home); sleep(1); app.activate()
        XCTAssertTrue(app.buttons["tab-gb"].waitForExistence(timeout: 8))
    }
}
