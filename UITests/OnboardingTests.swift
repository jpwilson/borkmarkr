import XCTest

/// The first run ends in a first save: four pages, then "Paste a link" opens
/// the Add sheet, and "I'll do it later" opens the Library.
final class OnboardingTests: XCTestCase {
    private func lastPage() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Signed in, so a simulator full of saves shows the Add sheet, not the sign-up wall.
        app.launchArguments = ["-signedIn", "-startingTab", "library", "-replayTour"]
        app.launch()
        for page in 1...3 {
            let next = app.buttons["Continue"]
            XCTAssertTrue(next.waitForExistence(timeout: 20), "No Continue on page \(page)")
            next.tap()
        }
        XCTAssertTrue(app.buttons["Paste a link"].waitForExistence(timeout: 5), "No first save")
        return app
    }

    /// The Add sheet's link field. It grows with its text, so it is a text view.
    private func link(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Paste any link'")).firstMatch
    }

    func testPasteALinkOpensTheAddSheet() {
        let app = lastPage()
        app.buttons["Paste a link"].tap()
        XCTAssertTrue(link(app).waitForExistence(timeout: 10), "The Add sheet didn't open")
        XCTAssertFalse(app.buttons["I'll do it later"].exists, "The tour is still there")
    }

    func testLaterOpensTheLibrary() {
        let app = lastPage()
        app.buttons["I'll do it later"].tap()
        XCTAssertTrue(app.staticTexts["Your library"].waitForExistence(timeout: 10), "No Library")
        XCTAssertFalse(link(app).exists, "The Add sheet opened by itself")
    }
}
