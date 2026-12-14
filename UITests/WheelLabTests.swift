import XCTest

/// The spinning wheel in the DEBUG `-wheelLab`: a drag turns it, a tap on a
/// slab spins that slab to the top, spinning on brings in topics that were
/// not on the ring, and triage still files in one tap. Screenshots go to the
/// result bundle, and to `WHEEL_SHOTS` (a folder on the Mac) when it is set.
final class WheelLabTests: XCTestCase {

    private func launch(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["WHEEL_SHOTS"], !folder.isEmpty {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    // MARK: Reading the lab

    private struct Reading {
        let name: String
        let index: Int
        let count: Int
    }

    /// "Fitness · 3 of 52"
    private func selection(_ app: XCUIApplication) -> Reading {
        let text = app.staticTexts["wheel-lab-selection"].label
        let parts = text.components(separatedBy: " · ")
        let numbers = (parts.last ?? "").components(separatedBy: " of ")
        return Reading(name: parts.dropLast().joined(separator: " · "),
                       index: Int(numbers.first ?? "") ?? -1, count: Int(numbers.last ?? "") ?? -1)
    }

    private func settles(_ app: XCUIApplication) -> Int {
        let text = app.staticTexts["wheel-lab-settles"].label
        return Int(text.components(separatedBy: " · ").first?.replacingOccurrences(of: "Settles: ", with: "") ?? "") ?? -1
    }

    private func seats(_ app: XCUIApplication) -> [String] {
        app.staticTexts["wheel-lab-seats"].label
            .replacingOccurrences(of: "On the ring: ", with: "")
            .components(separatedBy: " | ")
    }

    // MARK: Moving the wheel

    private struct Dial {
        let centre: XCUICoordinate
        let radius: CGFloat

        /// A point on the ring, degrees clockwise from 12 o'clock.
        func at(_ degrees: Double, _ r: CGFloat? = nil) -> XCUICoordinate {
            let radians = degrees * .pi / 180
            let radius = r ?? self.radius
            return centre.withOffset(CGVector(dx: radius * CGFloat(sin(radians)), dy: -radius * CGFloat(cos(radians))))
        }
    }

    private func dial(_ app: XCUIApplication) -> Dial {
        let wheel = app.descendants(matching: .any)["quickfile-wheel"].firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 20))
        let frame = wheel.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        return Dial(centre: origin.withOffset(CGVector(dx: frame.midX, dy: frame.midY)),
                    radius: frame.width * 121 / 360)
    }

    /// A quarter turn anticlockwise, from 3 o'clock to 12, slowly and held
    /// at the end so it is not a flick: two detents on.
    private func quarterTurnBack(_ d: Dial) {
        d.at(90).press(forDuration: 0.15, thenDragTo: d.at(0), withVelocity: 250, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 0.8)
    }

    // MARK: Tests

    func testDragTapAndSpinOn() throws {
        let app = launch(["-wheelLab"])
        let d = dial(app)
        let start = selection(app)
        XCTAssertEqual(start.index, 1)
        XCTAssertEqual(start.count, 52)
        keep(app, "lab-300-rest")

        // A quarter turn is two detents, and settles once.
        quarterTurnBack(d)
        let turned = selection(app)
        XCTAssertEqual(turned.index, start.index + 2, "a quarter turn moves two entries")
        XCTAssertEqual(settles(app), 1)
        keep(app, "lab-300-after-quarter-turn")

        // A tap on the slab at 1:30 brings it to the top.
        let next = seats(app)[1]
        d.at(45).tap()
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(selection(app).name, next)
        XCTAssertEqual(selection(app).index, turned.index + 1)
        XCTAssertEqual(settles(app), 2)
        keep(app, "lab-300-after-tap-1-30")

        // Spinning on past the seven on the ring brings new topics in.
        app.buttons["wheel-lab-reset"].tap()
        Thread.sleep(forTimeInterval: 0.5)
        let firstSeven = Set(seats(app))
        XCTAssertEqual(firstSeven.count, 7)
        for _ in 0..<4 { quarterTurnBack(d) }
        let far = selection(app)
        XCTAssertEqual(far.index, 9)
        XCTAssertFalse(firstSeven.contains(far.name), "\(far.name) was on the ring already")
        XCTAssertTrue(Set(seats(app)).isDisjoint(with: firstSeven))
        keep(app, "lab-300-after-eight-detents")

        // And back the other way: clockwise brings the list back round.
        d.at(0).press(forDuration: 0.15, thenDragTo: d.at(90), withVelocity: 250, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(selection(app).index, 7)
    }

    /// One slow third-of-a-turn drag, for the frame strip (recorded from outside).
    func testSlowDragForStrip() throws {
        let app = launch(["-wheelLab"])
        let d = dial(app)
        Thread.sleep(forTimeInterval: 1.5)
        d.at(120).press(forDuration: 0.3, thenDragTo: d.at(0), withVelocity: 90, thenHoldForDuration: 0.6)
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(selection(app).index, 4)
    }

    func testSizes() throws {
        for size in [300, 262, 232] {
            let app = launch(["-wheelLab", "-wheelLabSize", "\(size)"])
            _ = dial(app)
            Thread.sleep(forTimeInterval: 0.8)
            keep(app, "lab-\(size)")
            app.terminate()
        }
        let app = launch(["-wheelLab", "-wheelLabUnfiled", "-wheelLabSize", "262"])
        _ = dial(app)
        Thread.sleep(forTimeInterval: 0.8)
        keep(app, "lab-262-not-filed")
    }

    /// Triage still files in one tap: a tap on a slab spins it up and files.
    func testTriageFilesInOneTap() throws {
        let app = launch(["-seed", "-signedIn", "-triage"])
        let d = dial(app)
        Thread.sleep(forTimeInterval: 1.5)
        keep(app, "triage-before")
        let counter = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Switch deck'")).firstMatch
        let before = counter.label
        XCTAssertTrue(before.hasPrefix("1 of"), before)
        d.at(45).tap()
        Thread.sleep(forTimeInterval: 1.6)
        keep(app, "triage-after-one-tap")
        XCTAssertTrue(counter.label.hasPrefix("2 of"), counter.label)
    }
}
