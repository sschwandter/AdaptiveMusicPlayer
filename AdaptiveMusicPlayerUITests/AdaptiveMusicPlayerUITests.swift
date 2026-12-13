import XCTest

final class AdaptiveMusicPlayerUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testInitialWindowState() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-skipStartupFolder")
        app.launch()

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        XCTAssertTrue(window.staticTexts["Adaptive Music Player"].exists)
        XCTAssertTrue(window.staticTexts["Choose an audio file or folder to begin"].exists)
        XCTAssertTrue(window.staticTexts["No File Loaded"].exists)
    }

    @MainActor
    func testUpdateCommandsRemainAvailableAfterClosingPlayer() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-skipStartupFolder", "-EnableSparkle", "-SUEnableAutomaticChecks", "NO"]
        app.launch()

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        window.buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))

        let menuBar = app.menuBars.firstMatch
        menuBar.menuBarItems.element(boundBy: 1).click()
        let check = menuBar.menuItems["Check for Updates…"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertTrue(check.isEnabled)
        XCTAssertTrue(menuBar.menuItems["Automatic Updates"].exists)
    }
}
