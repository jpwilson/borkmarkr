import XCTest

/// The share sheet's filing screen, in the app's DEBUG share harness
/// (`-quickFileShare <url> -caption <text>`, which runs the extension's own
/// session and view; a real Share Extension can't be launched from a test),
/// walked on the real on-screen keyboard: at rest (the post's title, the
/// wheel, both rails and Done; still up after 10 s untouched with no "Not
/// now"), a spin, a subtopic, a tag ("Added #…" above the keyboard), a title
/// and a note, then Done.
///
/// Every step is kept as an attachment and, when `SHARE_SHOTS` is set (pass
/// `TEST_RUNNER_SHARE_SHOTS=<dir>` to xcodebuild), written there as a PNG.
final class ShareFilingTests: XCTestCase {
    private static let out = ProcessInfo.processInfo.environment["SHARE_SHOTS"]
    private static let caption = "Hip mobility flow for desk days"

    override func setUp() {
        continueAfterFailure = false
    }

    private func keep(_ name: String) {
        let screen = XCUIScreen.main.screenshot()
        let shot = XCTAttachment(screenshot: screen)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        if let out = Self.out {
            try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
            try? screen.pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        }
    }

    private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func wheel(_ app: XCUIApplication) -> XCUIElement { any(app, "quickfile-wheel") }

    private func wheelIndex(_ app: XCUIApplication) -> Int {
        let value = wheel(app).value as? String ?? ""
        guard let range = value.range(of: " of ", options: .backwards) else { return -1 }
        return Int(value[..<range.lowerBound].split(separator: " ").last ?? "") ?? -1
    }

    private func chip(_ app: XCUIApplication, startingWith name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
    }

    private func waitFor(_ element: XCUIElement, labelContaining text: String, timeout: TimeInterval = 5,
                         file: StaticString = #filePath, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        let result = XCTWaiter().wait(for: [match], timeout: timeout)
        XCTAssertEqual(result, .completed, "Wanted “…\(text)…”, got “\(element.label)”", file: file, line: line)
    }

    private func waitGone(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 5) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: timeout), .completed, "\(what) is still there")
    }

    /// Waits (up to 3 s) for the keyboard to be up with `element` above it,
    /// then asserts it.
    private func settledAbove(_ app: XCUIApplication, _ element: XCUIElement, _ what: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let bottom = app.frame.maxY
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists, !keyboard.frame.isEmpty, keyboard.frame.minY < bottom - 150, element.exists,
               element.frame.maxY <= keyboard.frame.minY, element.frame.minY >= 0 {
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.exists, "No keyboard (\(what))", file: file, line: line)
        XCTAssertTrue(element.exists, "\(what) is gone", file: file, line: line)
        XCTAssertLessThanOrEqual(element.frame.maxY, keyboard.frame.minY,
                                 "\(what) (\(element.frame)) is behind the keyboard (\(keyboard.frame.minY))",
                                 file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.minY, 0, "\(what) is off the top", file: file, line: line)
    }

    private func typeSlowly(_ app: XCUIApplication, _ text: String, keeping element: XCUIElement, _ what: String) {
        for character in text {
            app.typeText(String(character))
            settledAbove(app, element, "\(what) after “\(character)”")
        }
    }

    /// Scrolls the page until `element` can be tapped clear of Done.
    private func reveal(_ app: XCUIApplication, _ element: XCUIElement) {
        let done = app.buttons["filing-finish"]
        for _ in 0..<5 {
            if element.exists, element.isHittable, element.frame.maxY <= done.frame.minY - 8 { break }
            app.swipeUp(velocity: .slow)
            Thread.sleep(forTimeInterval: 0.8)
        }
    }

    /// The final button, and every button that says what it says.
    private func finish(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["filing-finish"]
    }

    private func finishes(_ app: XCUIApplication) -> [XCUIElement] {
        app.buttons.matching(identifier: "filing-finish").allElementsBoundByIndex
    }

    /// Never in reach while the keyboard is up (the keyboard's own return
    /// key, which a title field calls "Done", aside).
    private func assertNoFinish(_ app: XCUIApplication, _ when: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        let keys = app.keyboards.firstMatch
        let top = keys.exists ? keys.frame.minY : app.frame.maxY
        let inReach = finishes(app).filter { $0.isHittable && $0.frame.maxY <= top }
        XCTAssertTrue(inReach.isEmpty, "The final button is in reach (\(when))", file: file, line: line)
    }

    func testShareSheetWalk() throws {
        let fresh = "zz" + String((0..<5).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let link = "https://www.tiktok.com/@kaylawalks/video/73\(Int(Date().timeIntervalSince1970 * 1000))"
        let app = XCUIApplication()
        app.launchArguments = ["-quickFileShare", link, "-caption", Self.caption]
        app.launch()

        // 1. At rest: the post's title, the wheel, both rails, one Done.
        let done = app.buttons["filing-finish"]
        XCTAssertTrue(done.waitForExistence(timeout: 30), "No Done")
        XCTAssertTrue(wheel(app).waitForExistence(timeout: 10), "No wheel")
        Thread.sleep(forTimeInterval: 2.5)   // past the nudges
        keep("01-rest")
        let row = any(app, "Saved row")
        XCTAssertTrue(row.exists, "No saved row")
        XCTAssertTrue(row.label.contains(Self.caption), "The saved row doesn't show the post's title: \(row.label)")
        XCTAssertTrue(row.label.contains("kaylawalks"), "The saved row doesn't show the creator: \(row.label)")
        XCTAssertEqual(app.buttons.matching(identifier: "filing-finish").count, 1, "Not exactly one final button")
        XCTAssertEqual(done.label, "Bookmark", "The share sheet's final button doesn't say Bookmark")
        let top = done.frame.minY
        for (name, element) in [("wheel", wheel(app)), ("subtopics", any(app, "Subtopics section")),
                                ("tags", any(app, "Tags section"))] {
            XCTAssertTrue(element.exists, "No \(name)")
            XCTAssertLessThanOrEqual(element.frame.maxY, top, "\(name) (\(element.frame)) is under Done (\(top))")
        }

        // 2. Ten seconds untouched: still up, and no "Not now".
        Thread.sleep(forTimeInterval: 10)
        XCTAssertTrue(done.exists, "The sheet closed by itself")
        XCTAssertTrue(wheel(app).exists, "The wheel went")
        XCTAssertFalse(app.buttons["Not now"].exists, "A “Not now” is there")
        keep("02-rest-after-10s")

        // 3. Spin: a quarter turn anticlockwise moves two on.
        let frame = wheel(app).frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let centre = origin.withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        let radius = frame.width * 121 / 360
        func at(_ degrees: Double) -> XCUICoordinate {
            let r = degrees * .pi / 180
            return centre.withOffset(CGVector(dx: radius * CGFloat(sin(r)), dy: -radius * CGFloat(cos(r))))
        }
        let start = wheelIndex(app)
        XCTAssertGreaterThan(start, 0, "No index in the wheel's value")
        at(90).press(forDuration: 0.15, thenDragTo: at(0), withVelocity: 250, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(wheelIndex(app), start + 2, "A quarter turn didn't move two")
        waitFor(any(app, "Status line"), labelContaining: "Your pick")
        keep("03-spun")

        // Back to Fitness (the guess) through "All topics", for its subtopics.
        at(315).tap()
        let search = app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "No topic search")
        search.tap()
        app.typeText("Fitn")
        Thread.sleep(forTimeInterval: 0.8)
        keep("04-all-topics-search")
        let mobility = chip(app, startingWith: "Mobility")
        XCTAssertTrue(mobility.waitForExistence(timeout: 5), "No Mobility under Fitness")
        mobility.tap()
        // A touch selects; the list stays until "Use …".
        let use = app.buttons["picker-use"]
        waitFor(use, labelContaining: "Use Fitness › Mobility")
        XCTAssertTrue(app.buttons["Back to the wheel"].exists, "The list closed on a touch")
        XCTAssertTrue(chip(app, startingWith: "Mobility").isSelected, "Mobility not selected in the list")
        keep("04b-all-topics-chosen")
        use.tap()
        waitFor(any(app, "Readout"), labelContaining: "Fitness › Mobility", timeout: 6)
        Thread.sleep(forTimeInterval: 0.8)
        keep("05-picked-fitness-mobility")

        // 4. A subtopic chip.
        let names = ["Running", "Stretching", "Calisthenics", "Cardio", "HIIT", "Strength"]
        guard let name = names.first(where: { chip(app, startingWith: $0).exists && chip(app, startingWith: $0).isHittable })
        else { return XCTFail("No subtopic chip in reach") }
        chip(app, startingWith: name).tap()
        waitFor(any(app, "Readout"), labelContaining: "Fitness › \(name)")
        XCTAssertTrue(chip(app, startingWith: name).isSelected, "\(name) not selected")
        keep("06-subtopic-selected")

        // The subtopic search offers no "+ Add … as a subtopic" here (the
        // extension can't create one); Return with no match does nothing.
        app.buttons["Search subtopics"].tap()
        let subSearch = app.textFields["Subtopic search"]
        XCTAssertTrue(subSearch.waitForExistence(timeout: 5), "No subtopic search")
        settledAbove(app, subSearch, "Subtopic search")
        app.typeText("Zzq")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertFalse(app.buttons["Add subtopic"].exists, "The share sheet offers to add a subtopic")
        keep("06a-subtopic-search-no-add")
        app.typeText("\n")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(subSearch.exists, "Return with no match closed the search")
        waitFor(any(app, "Readout"), labelContaining: "Fitness › \(name)")
        app.buttons["Close keyboard"].tap()
        waitGone(app.keyboards.firstMatch, "Keyboard after closing the subtopic search")
        Thread.sleep(forTimeInterval: 0.6)

        // "All topics" marks the current topic and subtopic; Back returns.
        at(315).tap()
        let marked = chip(app, startingWith: name)
        XCTAssertTrue(marked.waitForExistence(timeout: 5), "The current topic didn't open in All topics")
        XCTAssertTrue(marked.isSelected, "\(name) not marked as current in All topics")
        keep("06b-all-topics-current")
        app.buttons["Back to the wheel"].tap()
        XCTAssertTrue(wheel(app).waitForExistence(timeout: 5), "Not back on the screen")
        Thread.sleep(forTimeInterval: 0.6)

        // 5. A new tag: "Added #…" above the keyboard.
        app.buttons["New tag"].tap()
        let field = app.textFields["New tag"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No tag field")
        settledAbove(app, field, "Tag field")
        typeSlowly(app, fresh, keeping: field, "Tag field")
        app.typeText("\n")
        let message = app.staticTexts["Tag message"]
        XCTAssertTrue(message.waitForExistence(timeout: 3), "No message")
        waitFor(message, labelContaining: "Added #\(fresh)")
        settledAbove(app, message, "Added line")
        settledAbove(app, app.buttons["#\(fresh), tag"], "#\(fresh)")
        keep("07-tag-added")

        // With the keyboard up the page is there and live, and the final
        // button is not: Subtopics above the dock, Title one tap away.
        Thread.sleep(forTimeInterval: 0.6)
        let dockTop = field.frame.minY
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard went after adding a tag")
        assertNoFinish(app, "the tag field open")
        XCTAssertTrue(any(app, "Readout").isHittable, "No readout while typing")
        XCTAssertLessThanOrEqual(any(app, "Subtopics section").frame.maxY, dockTop, "Subtopics under the dock")
        let titleButton = any(app, "Title")
        if titleButton.frame.maxY > dockTop {
            let start = any(app, "Tags section").coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -(titleButton.frame.maxY - dockTop + 24))),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.6)
        }
        XCTAssertTrue(titleButton.isHittable, "Title isn't in reach while typing")

        // 6. Title (the typing moves there in one tap) and note.
        let marker = "Zz share \(Int.random(in: 100...999))"
        titleButton.tap()
        let title = any(app, "Title field")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "No title field")
        waitGone(field, "The tag field after moving to Title")
        settledAbove(app, title, "Title field")
        assertNoFinish(app, "typing the title")
        let current = title.value as? String ?? ""
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        typeSlowly(app, marker, keeping: title, "Title field")
        keep("08-title-typing")
        app.typeText("\n")
        waitGone(app.keyboards.firstMatch, "Keyboard after the title")
        XCTAssertTrue(any(app, "Saved row").label.contains(marker), "The saved row doesn't follow the title")

        let noteButton = any(app, "Note")
        reveal(app, noteButton)
        noteButton.tap()
        let note = any(app, "Note field")
        XCTAssertTrue(note.waitForExistence(timeout: 5), "No note field")
        settledAbove(app, note, "Note field")
        typeSlowly(app, "For later", keeping: note, "Note field")
        keep("09-note-typing")
        app.buttons["Close keyboard"].tap()
        waitGone(app.keyboards.firstMatch, "Keyboard after Close keyboard")
        Thread.sleep(forTimeInterval: 0.6)
        keep("10-before-done")

        // 7. Done: the sheet closes, and what it wrote is the person's.
        done.tap()
        let outcome = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Done:'")).firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout: 5), "The sheet didn't close on Done")
        XCTAssertTrue(outcome.label.contains("(user)"), "Not written as the person's: \(outcome.label)")
        XCTAssertTrue(outcome.label.contains(name), "No subtopic in: \(outcome.label)")
        XCTAssertTrue(outcome.label.contains("#\(fresh)"), "No tag in: \(outcome.label)")
        XCTAssertTrue(outcome.label.contains(marker), "No title in: \(outcome.label)")
        XCTAssertTrue(outcome.label.contains("note: For later"), "No note in: \(outcome.label)")
        keep("11-done")
    }
}
