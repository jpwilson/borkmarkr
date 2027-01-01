import XCTest

/// "Share usage data", in You: on to begin with, and off stays off.
final class UsageSwitchTests: XCTestCase {

    private func openYou() -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["-seed", "-signedOut"]
        app.launch()
        XCTAssertTrue(app.buttons["You"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["You"].firstMatch.tap()
        let toggle = app.switches["share-usage-data"]
        for _ in 0..<6 where !(toggle.exists && toggle.isHittable) { app.swipeUp() }
        XCTAssertTrue(toggle.exists, "no Share usage data switch")
        return (app, toggle)
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testTheSwitchIsOnAndOffStaysOff() {
        var (app, toggle) = openYou()
        XCTAssertEqual(toggle.value as? String, "1")
        keep(app, "usage-on")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        keep(app, "usage-off")
        app.terminate()

        (app, toggle) = openYou()
        XCTAssertEqual(toggle.value as? String, "0", "off after a relaunch")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
    }
}
