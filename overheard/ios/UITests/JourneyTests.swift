import XCTest

/// The whole journey on a simulated iPhone, against the real server and a fake Spotify.
/// Sam is already in the group and playing "Paper Lanterns"; this phone joins as Alex.
final class JourneyTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    func testJoinConnectAndPin() throws {
        let code = try XCTUnwrap(env["GROUP_CODE"], "GROUP_CODE is set by the workflow")
        let app = XCUIApplication()
        app.launchArguments = ["-reset"]
        app.launchEnvironment["OVERHEARD_SERVER"] = "http://127.0.0.1:8787"
        app.launch()

        let name = app.textFields["name"]
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        photo("1-welcome")
        name.tap()
        name.typeText("Alex")
        app.textFields["code"].tap()
        app.textFields["code"].typeText(code)
        app.buttons["Join group"].tap()

        XCTAssertTrue(app.staticTexts["Paper Lanterns"].waitForExistence(timeout: 20), "Sam's song appears")
        XCTAssertTrue(app.staticTexts["● Now"].exists)
        photo("2-friend-playing")

        app.buttons["Share from Spotify"].tap()
        let allow = springboard.buttons["Continue"]
        XCTAssertTrue(allow.waitForExistence(timeout: 15))
        allow.tap()
        XCTAssertTrue(app.staticTexts["Corner Booth"].waitForExistence(timeout: 30), "Your own song appears")
        photo("3-both-playing")

        app.buttons["Settings"].tap()
        let toggle = app.switches["Pause sharing"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        photo("4-settings")
        toggle.switches.firstMatch.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["You've paused sharing."].waitForExistence(timeout: 15))

        app.buttons["Show on Lock Screen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove from Lock Screen"].waitForExistence(timeout: 15))
        lockPhone()
        photo("5-lock-screen")
    }

    func testWidgetGallery() {
        let app = XCUIApplication()
        app.launchArguments = ["-gallery"]
        app.launchEnvironment["COVER"] = "http://127.0.0.1:8788/cover.png"
        app.launch()
        XCTAssertTrue(app.staticTexts["Harbour Club"].waitForExistence(timeout: 20))
        sleep(2)
        photo("6-widgets")
    }

    private func lockPhone() {
        let lock = NSSelectorFromString("pressLockButton")
        XCUIDevice.shared.perform(lock)
        sleep(2)
        XCUIDevice.shared.press(.home) // wakes the screen without unlocking
        sleep(3)
    }

    private func photo(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
