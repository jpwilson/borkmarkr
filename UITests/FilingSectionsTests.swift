import XCTest

/// The filing screen's sections alone (DEBUG `-filingSections`), typed into
/// on the real on-screen keyboard: every field docks above the keyboard and
/// stays there after every key; the tag field's three outcomes and their
/// line; subtopic search and its "+ Add" chip; title and a three-line note;
/// Return on the empty tag field closing it; expand and collapse; the nudge;
/// and after 8 seconds nothing has closed.
///
/// Each step is kept as an attachment and, when `FILING_SHOTS` is set (pass
/// `TEST_RUNNER_FILING_SHOTS=<dir>` to xcodebuild), written there as a PNG.
final class FilingSectionsTests: XCTestCase {
    private static let out = ProcessInfo.processInfo.environment["FILING_SHOTS"]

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

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-filingSections"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["filing-finish"].waitForExistence(timeout: 30), "No Done")
        return app
    }

    /// `typeText` on the simulator can drop the on-screen keyboard for a
    /// moment; wait (up to 3 s) for it to be back with `element` above it,
    /// then assert.
    private func settledAbove(_ app: XCUIApplication, _ element: XCUIElement, _ what: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        // On screen means its top is well above the bottom edge (a dropped
        // keyboard can still exist, parked below the screen).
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
        XCTAssertLessThan(keyboard.frame.minY, bottom - 150, "The keyboard is not up (\(what))", file: file, line: line)
        XCTAssertTrue(element.exists, "\(what) is gone", file: file, line: line)
        let frame = element.frame
        XCTAssertLessThanOrEqual(frame.maxY, keyboard.frame.minY,
                                 "\(what) (\(frame)) is behind the keyboard (\(keyboard.frame.minY))",
                                 file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, 0, "\(what) (\(frame)) is off the top", file: file, line: line)
    }

    /// Types one key at a time, checking `element` after each.
    private func typeSlowly(_ app: XCUIApplication, _ text: String, keeping element: XCUIElement, _ what: String) {
        for character in text {
            app.typeText(String(character))
            settledAbove(app, element, "\(what) after “\(character)”")
        }
    }

    private func waitGone(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 5) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        let result = XCTWaiter().wait(for: [gone], timeout: timeout)
        XCTAssertEqual(result, .completed, "\(what) is still there")
    }

    /// Scrolls the page until `element` can be tapped (not under Done), and
    /// lets the scroll stop, so the tap lands on it rather than on the scroll.
    private func reveal(_ app: XCUIApplication, _ element: XCUIElement, up: Bool = true) {
        let done = app.buttons["filing-finish"]
        for _ in 0..<4 {
            if element.exists, element.isHittable, !up || element.frame.maxY <= done.frame.minY - 8 { break }
            if up {
                app.swipeUp(velocity: .slow)
            } else {
                app.swipeDown(velocity: .slow)
            }
            Thread.sleep(forTimeInterval: 0.8)
        }
    }

    private func message(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["Tag message"]
    }

    func testSections() throws {
        let app = launch()
        let done = app.buttons["filing-finish"]
        Thread.sleep(forTimeInterval: 2.5)   // past the first nudge
        keep("01-rest")

        // The nudge, mid-way, twice.
        app.buttons["Replay nudge"].tap()
        Thread.sleep(forTimeInterval: 0.55)
        keep("02-nudge-a")
        Thread.sleep(forTimeInterval: 0.25)
        keep("03-nudge-b")
        Thread.sleep(forTimeInterval: 1.2)

        // Expand and collapse Subtopics.
        app.buttons["Show all subtopics"].tap()
        XCTAssertTrue(app.buttons["Show fewer subtopics"].waitForExistence(timeout: 3), "Subtopics didn't expand")
        XCTAssertTrue(app.buttons["Rowing"].waitForExistence(timeout: 3), "Rowing not in the block")
        Thread.sleep(forTimeInterval: 0.4)
        keep("04-subtopics-expanded")
        app.buttons["Show fewer subtopics"].tap()
        XCTAssertTrue(app.buttons["Show all subtopics"].waitForExistence(timeout: 3), "Subtopics didn't fold")

        // Expand and collapse Tags (scrolled to, as it opens below the fold).
        let showTags = app.buttons["Show all tags"]
        reveal(app, showTags)
        showTags.tap()
        let doneTags = app.buttons["tags-done"]
        XCTAssertTrue(doneTags.waitForExistence(timeout: 3), "All tags didn't open")
        XCTAssertEqual(doneTags.label, "Done with tags")
        XCTAssertFalse(done.exists, "The Bookmark button is there while looking for a tag")
        let find = app.textFields["All tags search"]
        find.tap()
        find.typeText("zon")
        XCTAssertTrue(app.buttons["#zone 2, tag"].waitForExistence(timeout: 3), "Search doesn't find #zone 2")
        keep("05-tags-expanded")
        app.typeText("\n")
        doneTags.tap()
        XCTAssertTrue(app.buttons["Show all tags"].waitForExistence(timeout: 3), "Tags didn't fold")
        app.swipeDown()
        Thread.sleep(forTimeInterval: 0.6)
        keep("06-collapsed")

        // Subtopic search: docked above the keyboard, filters as you type.
        app.buttons["Search subtopics"].tap()
        let subSearch = app.textFields["Subtopic search"]
        XCTAssertTrue(subSearch.waitForExistence(timeout: 5), "No subtopic search")
        settledAbove(app, subSearch, "Subtopic search")
        keep("07-subtopic-search-open")
        typeSlowly(app, "st", keeping: subSearch, "Subtopic search")
        XCTAssertTrue(app.buttons["Stretching, about this post"].exists, "Stretching not offered")
        XCTAssertTrue(app.buttons["Strength"].exists, "Strength not offered")
        XCTAssertFalse(app.buttons["Cardio"].exists, "Cardio not filtered out")
        settledAbove(app, app.buttons["Strength"], "Filtered chip")
        keep("08-subtopic-filtered")
        typeSlowly(app, "eps", keeping: subSearch, "Subtopic search")
        let addSub = app.buttons["Add subtopic"]
        XCTAssertTrue(addSub.waitForExistence(timeout: 3), "No + Add chip")
        settledAbove(app, addSub, "+ Add chip")
        keep("09-subtopic-add")
        addSub.tap()
        waitGone(app.keyboards.firstMatch, "Keyboard after adding a subtopic")
        XCTAssertTrue(app.buttons["Steps"].waitForExistence(timeout: 3), "Steps not added")
        XCTAssertTrue(app.buttons["Steps"].isSelected, "Steps not selected")
        Thread.sleep(forTimeInterval: 0.5)
        keep("10-subtopic-added")

        // The tag field: "+ Tag" docks it.
        app.buttons["New tag"].tap()
        let tagField = app.textFields["New tag"]
        XCTAssertTrue(tagField.waitForExistence(timeout: 5), "No tag field")
        settledAbove(app, tagField, "Tag field")
        keep("11-tag-field-open")

        // A new tag.
        typeSlowly(app, "zzfresh", keeping: tagField, "Tag field")
        XCTAssertTrue(app.buttons["Add tag chip"].exists, "No + Add #… chip")
        keep("12-tag-typed")
        app.typeText("\n")
        XCTAssertTrue(message(app).waitForExistence(timeout: 3), "No message")
        XCTAssertEqual(message(app).label, "Added #zzfresh")
        settledAbove(app, message(app), "Added line")
        settledAbove(app, tagField, "Tag field after Return")
        let fresh = app.buttons["#zzfresh, tag"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 3), "#zzfresh not in the row")
        settledAbove(app, fresh, "#zzfresh")
        keep("13-tag-added")

        // One of your tags, off: switched on.
        typeSlowly(app, "yoga", keeping: tagField, "Tag field")
        app.typeText("\n")
        XCTAssertTrue(message(app).waitForExistence(timeout: 3), "No message")
        let switched = NSPredicate(format: "label == %@", "#yoga is one of your tags. Switched on.")
        wait(for: [expectation(for: switched, evaluatedWith: message(app))], timeout: 3)
        settledAbove(app, message(app), "Switched-on line")
        settledAbove(app, tagField, "Tag field after Return")
        Thread.sleep(forTimeInterval: 0.6)
        let yoga = app.buttons["#yoga, tag"]
        XCTAssertTrue(yoga.exists && yoga.isSelected, "#yoga not on")
        keep("14-tag-switched-on")

        // Already on: said so, nothing added twice.
        typeSlowly(app, "hips", keeping: tagField, "Tag field")
        app.typeText("\n")
        let already = NSPredicate(format: "label == %@", "#hips is already on this save.")
        wait(for: [expectation(for: already, evaluatedWith: message(app))], timeout: 3)
        settledAbove(app, message(app), "Already-on line")
        settledAbove(app, tagField, "Tag field after Return")
        XCTAssertEqual(app.buttons.matching(identifier: "#hips, tag").count, 1, "#hips twice")
        Thread.sleep(forTimeInterval: 0.3)
        keep("15-tag-already-on")

        // After 8 seconds nothing has closed.
        Thread.sleep(forTimeInterval: 8)
        XCTAssertTrue(tagField.exists, "The tag field closed by itself")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard went by itself")
        // The final button is not drawn while the keyboard is up.
        XCTAssertFalse(done.exists, "The final button is there over the keyboard")
        keep("16-after-8s")

        // Return on the empty field closes it; the page is back.
        app.typeText("\n")
        waitGone(tagField, "Tag field after Return on empty")
        waitGone(app.keyboards.firstMatch, "Keyboard after Return on empty")
        XCTAssertTrue(app.buttons["New tag"].waitForExistence(timeout: 3), "+ Tag not back")
        XCTAssertTrue(app.buttons["#zzfresh, tag"].exists, "#zzfresh gone")
        Thread.sleep(forTimeInterval: 0.5)
        keep("17-tag-closed")

        // Title.
        let titleButton = app.buttons["Title"]
        reveal(app, titleButton)
        titleButton.tap()
        let title = app.descendants(matching: .any).matching(identifier: "Title field").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "No title field")
        settledAbove(app, title, "Title field")
        typeSlowly(app, " ok", keeping: title, "Title field")
        keep("18-title-typing")
        app.typeText("\n")
        waitGone(app.keyboards.firstMatch, "Keyboard after Return in the title")
        XCTAssertTrue(app.buttons["Title"].waitForExistence(timeout: 3), "Title not back")
        XCTAssertTrue((app.buttons["Title"].value as? String ?? "").hasSuffix("ok"), "Title not changed")

        // A three-line note.
        let noteButton = app.buttons["Note"]
        reveal(app, noteButton)
        noteButton.tap()
        let note = app.descendants(matching: .any).matching(identifier: "Note field").firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5), "No note field")
        settledAbove(app, note, "Note field")
        for (index, line) in ["Line one", "Line two", "Line three"].enumerated() {
            app.typeText(index == 0 ? line : "\n" + line)
            settledAbove(app, note, "Note field after line \(index + 1)")
        }
        keep("19-note-three-lines")
        app.buttons["Close keyboard"].tap()
        waitGone(app.keyboards.firstMatch, "Keyboard after Close keyboard")
        XCTAssertTrue(app.buttons["Note"].waitForExistence(timeout: 3), "Note not back")
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 3), "No date control with a note")
        Thread.sleep(forTimeInterval: 0.8)
        // The page comes back where the note is, not at the top.
        XCTAssertLessThanOrEqual(app.buttons["Note"].frame.maxY, done.frame.minY, "The note is under Done")
        XCTAssertGreaterThan(app.buttons["Note"].frame.minY, 0, "The note is off the top")
        keep("20-note-closed")

        // Nothing closed at rest either.
        Thread.sleep(forTimeInterval: 8)
        XCTAssertTrue(done.exists, "Done went at rest")
        XCTAssertFalse(app.staticTexts["Harness log"].exists, "Something pressed Done")
        done.tap()
        XCTAssertTrue(app.staticTexts["Harness log"].waitForExistence(timeout: 3), "Done did nothing")
    }

    /// The largest standard text size: the rails and the docked tag field
    /// still work and stay above the keyboard.
    func testLargestStandardText() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
        Thread.sleep(forTimeInterval: 2.5)
        keep("x1-rest-xxxl")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 0.6)
        keep("x2-scrolled-xxxl")
        app.buttons["New tag"].tap()
        let tagField = app.textFields["New tag"]
        XCTAssertTrue(tagField.waitForExistence(timeout: 5), "No tag field")
        typeSlowly(app, "zzbig", keeping: tagField, "Tag field")
        app.typeText("\n")
        XCTAssertTrue(message(app).waitForExistence(timeout: 3), "No message")
        settledAbove(app, message(app), "Added line")
        settledAbove(app, tagField, "Tag field")
        keep("x3-tag-added-xxxl")
        app.typeText("\n")
        waitGone(tagField, "Tag field")
        let noteButton = app.buttons["Note"]
        reveal(app, noteButton)
        noteButton.tap()
        let note = app.descendants(matching: .any).matching(identifier: "Note field").firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5), "No note field")
        app.typeText("One\nTwo\nThree")
        settledAbove(app, note, "Note field")
        keep("x4-note-xxxl")
    }
}
