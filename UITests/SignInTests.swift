import XCTest

/// "Sign in" must open Sign in. Until 1.5.1 the first tap after a launch
/// opened "Create your account" instead, because the sheet kept the mode it
/// was built with; an unknown address then became a second, empty account.
/// Nothing here sends a code, so no network and no account is involved.
final class SignInTests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(onboarded: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", onboarded ? "YES" : "NO", "-signedOut"]
        app.launch()
        return app
    }

    func testFirstTapOnSignInOpensSignIn() {
        let app = launch(onboarded: true)
        app.buttons["You"].firstMatch.tap()
        let signIn = app.buttons["Sign in"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 10))
        signIn.tap()
        XCTAssertTrue(app.buttons["New here? Sign up"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Create your account"].exists)
    }
}
