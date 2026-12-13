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
}
