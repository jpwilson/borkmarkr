import StoreKitTest
import XCTest

/// The way to Pro and through it, on a signed-in free library that is full
/// (`-seed -borks 100 -signedIn -plan free`), buying from Xcode's local App
/// Store (`Tests/Pro.storekit`). The seed only fills an empty library, so
/// start from a fresh install.
final class ProScreenTests: XCTestCase {
    private var shop: SKTestSession!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Pro", withExtension: "storekit"))
        shop = try SKTestSession(contentsOf: file)
        shop.resetToDefaultState()
        shop.disableDialogs = true
        shop.clearTransactions()
    }

    override func tearDown() {
        shop.clearTransactions()
    }

    private func launch(_ extra: [String], plan: String = "free") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seed", "-signedIn", "-plan", plan] + extra
        app.launch()
        return app
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testThe101stSaveWaitsAndProLetsItIn() throws {
        let app = launch(["-borks", "100", "-proNudgeWaitingOfferedAt", "0", "-add", "https://example.com/\(Int(Date().timeIntervalSince1970))"])
        XCTAssertTrue(app.staticTexts["Saved, and waiting"].waitForExistence(timeout: 30), "The save isn't shown as waiting")
        keep("1 Saved and waiting")
        app.buttons["Bookmark"].firstMatch.tap()

        let buy = app.buttons["pro-buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 15), "The Pro screen didn't follow")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' waiting.'")).firstMatch.exists,
                      "The headline doesn't say what is waiting")
        XCTAssertEqual(buy.label, "Go Pro, $29.99 a year", "Yearly is chosen first")
        keep("2 Pro screen")

        app.buttons["pro-plan-monthly"].tap()
        XCTAssertEqual(buy.label, "Go Pro, $4.99 a month")
        XCTAssertTrue(app.buttons["pro-plan-monthly"].isSelected)
        buy.tap()
        XCTAssertTrue(app.staticTexts["You're Pro."].waitForExistence(timeout: 20))
        keep("3 Bought")
        app.buttons["Back to bookmarker"].tap()
        XCTAssertTrue(app.staticTexts["Your library"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        keep("4 Library after")
        let waits = app.buttons.matching(NSPredicate(format: "label MATCHES '^[0-9]+ bookmarks? waiting.*' OR label CONTAINS 'Waiting to join'")).firstMatch
        XCTAssertFalse(waits.exists, "Still waiting after going Pro: \(waits.exists ? waits.label : "")")
    }

    /// At the largest text size every plan, price and the button can be reached.
    func testTheLargestTextSize() throws {
        let app = launch(["-borks", "100", "-proSheet", "limit",
                          "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' waiting.' OR label ENDSWITH ' saved.'"))
            .firstMatch.waitForExistence(timeout: 30))
        for (index, name) in ["pro-plan-yearly", "pro-plan-lifetime", "pro-buy"].enumerated() {
            let button = app.buttons[name]
            for _ in 0..<12 where !(button.exists && button.isHittable && button.frame.maxY < app.frame.maxY) {
                app.swipeUp(velocity: .slow)
            }
            XCTAssertTrue(button.isHittable, name)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, name)
            keep("\(7 + index) Largest text, \(name)")
        }
    }

    /// Sales off: no price, no Pro, nowhere.
    func testNothingIsOfferedWhileSalesAreOff() throws {
        let app = launch(["-borks", "100", "-waiting", "3", "-proNudgeWaitingOfferedAt", "0"], plan: "nosales")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS '3 bookmarks waiting'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(app.buttons["pro-buy"].exists, "The milestone screen opened")
        XCTAssertFalse(row.label.contains("Pro"))
        row.tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(app.buttons["pro-buy"].exists)
        keep("5 Sales off")
        app.buttons["You"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["100 of 100 free bookmarks"].waitForExistence(timeout: 10)
                      || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '100 of 100 free bookmarks'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["you-plan"].exists)
        keep("6 You, sales off")
    }
}
