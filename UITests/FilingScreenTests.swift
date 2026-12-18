import XCTest

/// The filing screen in the Add sheet (`-seed -signedIn -add <a fresh link>`),
/// walked on the real on-screen keyboard: the screen at rest (what sits
/// above Done, one Done, nothing closes by itself), the wheel (tap, quarter
/// turn, "All topics"), Subtopics (select, clear, search), Tags (the three
/// messages, Return on empty), Title and a three-line Note, honest tags,
/// Done and Undo, no guess (`-filingNoGuess`) and a late answer
/// (`-filingLateAI`).
///
/// Every step is kept as an attachment and, when `FILING_SHOTS` is set (pass
/// `TEST_RUNNER_FILING_SHOTS=<dir>` to xcodebuild), written there as a PNG;
/// the frames at rest go beside them as `frames-at-rest.json`.
final class FilingScreenTests: XCTestCase {
    private static let out = ProcessInfo.processInfo.environment["FILING_SHOTS"]

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Launching

    /// A link the library has never seen, from a creator it knows
    /// (@kaylawalks: Fitness), so the screen opens on a guess.
    private static func kaylaLink() -> String {
        "https://www.tiktok.com/@kaylawalks/video/73\(stamp())"
    }

    /// A link with nothing to go on: no creator, no words.
    private static func blankLink() -> String {
        "https://www.instagram.com/reel/Czz\(stamp())/"
    }

    /// A link whose title (made from its slug) mentions GPT and prompting.
    private static func gptLink() -> String {
        "https://gpt.example.com/notes/gpt-prompting-tips-\(stamp())"
    }

    private static func stamp() -> String { "\(Int(Date().timeIntervalSince1970 * 1000))" }

    private func launch(_ link: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seed", "-signedIn", "-add", link] + extra
        app.launch()
        XCTAssertTrue(app.buttons["filing-finish"].waitForExistence(timeout: 30), "No Done")
        XCTAssertTrue(wheel(app).waitForExistence(timeout: 10), "No wheel")
        return app
    }

    // MARK: Keeping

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

    // MARK: Elements

    private func wheel(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["quickfile-wheel"].firstMatch
    }

    private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func readout(_ app: XCUIApplication) -> String {
        any(app, "Readout").label
    }

    private func status(_ app: XCUIApplication) -> String {
        any(app, "Status line").label
    }

    /// "Fitness, our guess, 1 of 52" → 1.
    private func wheelIndex(_ app: XCUIApplication) -> Int {
        let value = wheel(app).value as? String ?? ""
        guard let range = value.range(of: " of ", options: .backwards) else { return -1 }
        let before = value[..<range.lowerBound]
        return Int(before.split(separator: " ").last ?? "") ?? -1
    }

    private func chip(_ app: XCUIApplication, startingWith name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
    }

    private func message(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["Tag message"]
    }

    /// The final button (by its identifier), and what it says in the Add sheet.
    private func finish(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["filing-finish"]
    }

    private func finishes(_ app: XCUIApplication) -> [XCUIElement] {
        app.buttons.matching(identifier: "filing-finish").allElementsBoundByIndex
    }

    private let finishLabel = "Bookmark"

    /// An alert's "Add". Typing has just moved the keyboard, and a tap sent
    /// while the alert is still settling over it can miss, so wait, tap, and
    /// tap once more if the alert is still up.
    ///
    /// The simulator's keyboard can drop for a moment as `typeText` ends,
    /// and the alert slides down and back up with it; a query made while
    /// it moves finds no alert. So wait for "Add" to be there and in reach
    /// (as a person waits for the alert to settle) before each tap.
    private func tapAdd(_ alert: XCUIElement) {
        Thread.sleep(forTimeInterval: 0.6)
        for _ in 0..<2 {
            let add = alert.buttons["Add"]
            let ready = expectation(for: NSPredicate(format: "exists == true AND hittable == true"), evaluatedWith: add)
            guard XCTWaiter().wait(for: [ready], timeout: 4) == .completed else { return }
            Thread.sleep(forTimeInterval: 0.3)
            guard add.exists, add.isHittable else { continue }
            add.tap()
            if alert.waitForNonExistence(timeout: 2) { return }
        }
    }

    // MARK: The ring

    private struct Dial {
        let centre: XCUICoordinate
        let radius: CGFloat

        /// A point on the ring, degrees clockwise from 12 o'clock.
        func at(_ degrees: Double) -> XCUICoordinate {
            let radians = degrees * .pi / 180
            return centre.withOffset(CGVector(dx: radius * CGFloat(sin(radians)),
                                              dy: -radius * CGFloat(cos(radians))))
        }
    }

    private func dial(_ app: XCUIApplication) -> Dial {
        let frame = wheel(app).frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        return Dial(centre: origin.withOffset(CGVector(dx: frame.midX, dy: frame.midY)),
                    radius: frame.width * 121 / 360)
    }

    // MARK: Waiting

    private func waitFor(_ element: XCUIElement, label: String, timeout: TimeInterval = 5,
                         file: StaticString = #filePath, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: element)
        let result = XCTWaiter().wait(for: [match], timeout: timeout)
        XCTAssertEqual(result, .completed, "Wanted “\(label)”, got “\(element.label)”", file: file, line: line)
    }

    private func waitFor(_ element: XCUIElement, labelContaining text: String, timeout: TimeInterval = 5,
                         file: StaticString = #filePath, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        let result = XCTWaiter().wait(for: [match], timeout: timeout)
        XCTAssertEqual(result, .completed, "Wanted “…\(text)…”, got “\(element.label)”", file: file, line: line)
    }

    private func waitGone(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 5) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        let result = XCTWaiter().wait(for: [gone], timeout: timeout)
        XCTAssertEqual(result, .completed, "\(what) is still there")
    }

    /// `typeText` on the simulator can drop the on-screen keyboard for a
    /// moment; wait (up to 3 s) for it to be back with `element` above it,
    /// then assert.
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
        XCTAssertLessThan(keyboard.frame.minY, bottom - 150, "The keyboard is not up (\(what))", file: file, line: line)
        XCTAssertTrue(element.exists, "\(what) is gone", file: file, line: line)
        let frame = element.frame
        XCTAssertLessThanOrEqual(frame.maxY, keyboard.frame.minY,
                                 "\(what) (\(frame)) is behind the keyboard (\(keyboard.frame.minY))",
                                 file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, 0, "\(what) (\(frame)) is off the top", file: file, line: line)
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

    // MARK: 1. At rest

    func test1AtRest() throws {
        let app = launch(Self.kaylaLink())
        let done = app.buttons["filing-finish"]
        Thread.sleep(forTimeInterval: 2.5)   // past the nudges
        keep("01-rest")

        XCTAssertTrue(any(app, "Status line").exists, "No status line")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Subtopics,'")).firstMatch.exists,
                      "No SUBTOPICS label")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Tags,'")).firstMatch.exists,
                      "No TAGS label")
        XCTAssertEqual(app.buttons.matching(identifier: "filing-finish").count, 1, "Not exactly one final button")
        XCTAssertEqual(done.label, "Bookmark", "The Add sheet's final button doesn't say Bookmark")

        let width = app.frame.width
        let frames: [(String, XCUIElement)] = [
            ("wheel", wheel(app)),
            ("subtopics", any(app, "Subtopics section")),
            ("tags", any(app, "Tags section")),
            ("title", any(app, "Title")),
            ("note", any(app, "Note")),
            ("done", done),
        ]
        var json: [String: Any] = ["screen": ["width": width, "height": app.frame.height]]
        for (name, element) in frames {
            XCTAssertTrue(element.exists, "No \(name)")
            let f = element.frame
            json[name] = ["x": f.minX, "y": f.minY, "width": f.width, "height": f.height, "maxY": f.maxY]
        }
        json["wheelDiameter"] = wheel(app).frame.width
        json["restingHeight"] = Double(any(app, "Resting height").label) ?? -1
        if let out = Self.out,
           let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
            try? data.write(to: URL(fileURLWithPath: "\(out)/frames-at-rest.json"))
        }

        let top = done.frame.minY
        for (name, element) in frames.prefix(3) {
            XCTAssertLessThanOrEqual(element.frame.maxY, top, "\(name) (\(element.frame)) is under Done (\(top))")
        }
        if width >= 400 {
            XCTAssertLessThanOrEqual(any(app, "Title").frame.maxY, top, "The Title field is under Done")
        }
        if width >= 430 {
            XCTAssertLessThan(any(app, "Note").frame.minY, top - 10, "The Note hasn't started above Done")
        }

        Thread.sleep(forTimeInterval: 8)
        XCTAssertTrue(done.exists, "The screen closed by itself")
        XCTAssertTrue(wheel(app).exists, "The wheel went")
        XCTAssertFalse(app.buttons["Not now"].exists, "A “Not now” is back")
        keep("02-rest-after-8s")
    }

    // MARK: 2. The wheel

    func test2Wheel() throws {
        let app = launch(Self.kaylaLink())
        Thread.sleep(forTimeInterval: 1.5)
        let d = dial(app)
        let before = readout(app)
        let start = wheelIndex(app)
        XCTAssertGreaterThan(start, 0, "No index in the wheel's value")

        // Tap the slab at 1:30: it comes to the top.
        d.at(45).tap()
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(wheelIndex(app), start + 1, "The tapped slab is not the selection")
        XCTAssertNotEqual(readout(app), before, "The readout didn't change")
        waitFor(any(app, "Status line"), label: "Your pick")
        keep("03-wheel-tapped")

        // A quarter turn anticlockwise, held at the end: two on.
        let tapped = wheelIndex(app)
        d.at(90).press(forDuration: 0.15, thenDragTo: d.at(0), withVelocity: 250, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(wheelIndex(app), tapped + 2, "A quarter turn didn't move two")
        keep("04-wheel-quarter-turn")

        // "All topics" (10:30): search "Cycl", pick Cycling.
        d.at(315).tap()
        let search = app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "No topic search")
        search.tap()
        app.typeText("Cycl")
        Thread.sleep(forTimeInterval: 1.0)
        keep("05-all-topics-cycl")
        let cycling = app.buttons.matching(NSPredicate(format: "label == 'Cycling' OR label BEGINSWITH 'Cycling,'")).firstMatch
        XCTAssertTrue(cycling.waitForExistence(timeout: 5), "Cycling not offered for “Cycl”")
        if !cycling.isHittable {
            app.swipeDown(velocity: .slow)
            Thread.sleep(forTimeInterval: 0.6)
        }
        cycling.tap()
        // A touch selects; the list stays until "Use …".
        let use = app.buttons["picker-use"]
        waitFor(use, label: "Use Sports › Cycling")
        XCTAssertTrue(app.staticTexts["Pick a topic"].exists, "The list closed on a touch")
        use.tap()
        waitGone(app.staticTexts["Pick a topic"], "Pick a topic")
        waitFor(any(app, "Readout"), label: "Sports › Cycling", timeout: 6)
        XCTAssertTrue(wheel(app).exists, "Not back on the screen")
        waitFor(any(app, "Status line"), label: "Your pick")
        Thread.sleep(forTimeInterval: 0.6)
        keep("06-picked-cycling")
    }

    // MARK: 3. Subtopics

    func test3Subtopics() throws {
        let app = launch(Self.kaylaLink())
        Thread.sleep(forTimeInterval: 2.0)
        let topic = readout(app).components(separatedBy: " › ").first ?? ""
        XCTAssertEqual(topic, "Fitness", "Expected the Fitness guess")

        // A chip that is on screen and not selected.
        let names = ["Calisthenics", "Cardio", "Form check", "HIIT", "Home workouts", "Running", "Strength"]
        guard let name = names.first(where: { chip(app, startingWith: $0).exists && chip(app, startingWith: $0).isHittable
            && !chip(app, startingWith: $0).isSelected }) else {
            return XCTFail("No subtopic chip in reach")
        }
        let subChip = chip(app, startingWith: name)
        subChip.tap()
        waitFor(any(app, "Readout"), label: "Fitness › \(name)")
        XCTAssertTrue(chip(app, startingWith: name).isSelected, "\(name) not selected")
        waitFor(any(app, "Status line"), label: "Your pick")
        keep("07-subtopic-selected")

        // "All topics" opens with that subtopic marked; Cancel returns.
        dial(app).at(315).tap()
        XCTAssertTrue(app.staticTexts["Pick a topic"].waitForExistence(timeout: 5), "No “Pick a topic”")
        Thread.sleep(forTimeInterval: 1.0)
        // The picker's own chip (the rail's, under the sheet, isn't hittable).
        let named = app.buttons.matching(NSPredicate(format: "label == %@", name))
        XCTAssertTrue(named.firstMatch.waitForExistence(timeout: 3), "\(name) not in the open topic")
        let inPicker = named.allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertFalse(inPicker.isEmpty, "\(name) not on screen in All topics")
        XCTAssertTrue(inPicker.allSatisfy(\.isSelected), "\(name) is not marked in All topics")
        keep("07b-all-topics-current")
        app.buttons["Cancel"].tap()
        waitGone(app.staticTexts["Pick a topic"], "Pick a topic")
        waitFor(any(app, "Readout"), label: "Fitness › \(name)")
        Thread.sleep(forTimeInterval: 0.6)

        chip(app, startingWith: name).tap()
        waitFor(any(app, "Readout"), label: "Fitness")
        XCTAssertFalse(chip(app, startingWith: name).isSelected, "\(name) still selected")
        keep("08-subtopic-cleared")

        // Search: "str" finds Stretching above the keyboard.
        app.buttons["Search subtopics"].tap()
        let field = app.textFields["Subtopic search"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No subtopic search")
        settledAbove(app, field, "Subtopic search")
        typeSlowly(app, "str", keeping: field, "Subtopic search")
        let stretching = chip(app, startingWith: "Stretching")
        XCTAssertTrue(stretching.waitForExistence(timeout: 3), "Stretching not found")
        settledAbove(app, stretching, "Stretching")
        keep("09-subtopic-search-str")
        app.buttons["Close keyboard"].tap()
        waitGone(app.keyboards.firstMatch, "Keyboard after closing the search")
        Thread.sleep(forTimeInterval: 0.6)
        keep("10-subtopic-search-closed")
    }

    // MARK: 4. Tags

    func test4Tags() throws {
        // New to the library, however many walks this simulator has seen.
        let fresh = "zz" + String((0..<5).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let app = launch(Self.kaylaLink())
        Thread.sleep(forTimeInterval: 1.5)
        app.buttons["New tag"].tap()
        let field = app.textFields["New tag"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No tag field")
        settledAbove(app, field, "Tag field")
        keep("11-tag-field-open")

        typeSlowly(app, fresh, keeping: field, "Tag field")
        app.typeText("\n")
        XCTAssertTrue(message(app).waitForExistence(timeout: 3), "No message")
        waitFor(message(app), label: "Added #\(fresh)")
        settledAbove(app, message(app), "Added line")
        settledAbove(app, field, "Tag field after Return")
        settledAbove(app, app.buttons["#\(fresh), tag"], "#\(fresh)")
        keep("12-tag-added")

        // One of the library's tags, not on this save.
        typeSlowly(app, "magnesium", keeping: field, "Tag field")
        app.typeText("\n")
        waitFor(message(app), label: "#magnesium is one of your tags. Switched on.")
        settledAbove(app, message(app), "Switched-on line")
        settledAbove(app, field, "Tag field after Return")
        XCTAssertTrue(app.buttons["#magnesium, tag"].isSelected, "#magnesium not on")
        keep("13-tag-switched-on")

        typeSlowly(app, fresh, keeping: field, "Tag field")
        app.typeText("\n")
        waitFor(message(app), label: "#\(fresh) is already on this save.")
        settledAbove(app, message(app), "Already-on line")
        settledAbove(app, field, "Tag field after Return")
        XCTAssertEqual(app.buttons.matching(identifier: "#\(fresh), tag").count, 1, "#\(fresh) twice")
        keep("14-tag-already-on")

        app.typeText("\n")
        waitGone(field, "Tag field after Return on empty")
        waitGone(app.keyboards.firstMatch, "Keyboard after Return on empty")
        XCTAssertTrue(app.buttons["New tag"].waitForExistence(timeout: 3), "+ Tag not back")
        XCTAssertTrue(app.buttons["#\(fresh), tag"].exists, "#\(fresh) gone")
        Thread.sleep(forTimeInterval: 0.6)
        keep("15-tag-field-closed")
    }

    // MARK: 5. Title and note

    func test5TitleAndNote() throws {
        let app = launch(Self.kaylaLink())
        Thread.sleep(forTimeInterval: 1.5)
        let titleButton = any(app, "Title")
        reveal(app, titleButton)
        titleButton.tap()
        let title = any(app, "Title field")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "No title field")
        settledAbove(app, title, "Title field")
        typeSlowly(app, " zz", keeping: title, "Title field")
        keep("16-title-typing")
        app.typeText("\n")
        waitGone(app.keyboards.firstMatch, "Keyboard after Return in the title")
        XCTAssertTrue((any(app, "Title").value as? String ?? "").hasSuffix("zz"), "Title not changed")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ' zz'"))
            .firstMatch.exists, "The saved row doesn't follow the title")

        let noteButton = any(app, "Note")
        reveal(app, noteButton)
        noteButton.tap()
        let note = any(app, "Note field")
        XCTAssertTrue(note.waitForExistence(timeout: 5), "No note field")
        settledAbove(app, note, "Note field")
        for (index, line) in ["Line one", "Line two", "Line three"].enumerated() {
            app.typeText(index == 0 ? line : "\n" + line)
            settledAbove(app, note, "Note field after line \(index + 1)")
        }
        keep("17-note-three-lines")
        app.buttons["Close keyboard"].tap()
        waitGone(app.keyboards.firstMatch, "Keyboard after Close keyboard")
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 3), "No date control with a note")
        Thread.sleep(forTimeInterval: 0.8)
        keep("18-note-closed")
    }

    // MARK: 6. Honest tags

    func test6HonestTags() throws {
        let app = launch(Self.gptLink())
        Thread.sleep(forTimeInterval: 4.0)   // past the page read
        keep("19-gpt-rest")
        let prompting = app.buttons["#prompting, tag"]
        XCTAssertTrue(prompting.waitForExistence(timeout: 3), "No #prompting")
        XCTAssertTrue(prompting.isSelected, "#prompting is not on")
        XCTAssertEqual(prompting.value as? String, "suggested", "#prompting has no ✨")

        // Spin until Fitness is at the top.
        let d = dial(app)
        for _ in 0..<16 where !readout(app).hasPrefix("Fitness") {
            d.at(45).tap()
            Thread.sleep(forTimeInterval: 0.9)
        }
        XCTAssertTrue(readout(app).hasPrefix("Fitness"), "Never reached Fitness")
        Thread.sleep(forTimeInterval: 0.5)
        // Off: still in the row unselected, or gone from it (it is not one
        // of the library's tags and Fitness doesn't suggest it).
        let after = app.buttons["#prompting, tag"]
        XCTAssertFalse(after.exists && after.isSelected, "#prompting is still on under Fitness")
        XCTAssertTrue(app.staticTexts["Tags, 0 on"].exists, "Tags still on under Fitness")
        keep("20-gpt-spun-to-fitness")
    }

    // MARK: 7. Done and Undo

    func test7DoneAndUndo() throws {
        let app = launch(Self.kaylaLink())
        Thread.sleep(forTimeInterval: 1.5)
        let marker = "Zz done \(Int.random(in: 100...999))"
        let titleButton = any(app, "Title")
        reveal(app, titleButton)
        titleButton.tap()
        let title = any(app, "Title field")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "No title field")
        // Clear the title, then type the marker.
        let current = title.value as? String ?? ""
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        app.typeText(marker + "\n")
        waitGone(app.keyboards.firstMatch, "Keyboard after the title")
        let filing = readout(app)
        app.buttons["filing-finish"].tap()

        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "No Undo on the toast")
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved to'")).firstMatch
        XCTAssertTrue(toast.exists, "No “Saved to …” toast")
        XCTAssertTrue(toast.label.contains(filing.components(separatedBy: " › ").first ?? "?"),
                      "Toast “\(toast.label)” doesn't name \(filing)")
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", marker)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "The Library doesn't show the new title")
        keep("21-done-toast")
        undo.tap()
        XCTAssertTrue(app.staticTexts["Save removed"].waitForExistence(timeout: 3), "No “Save removed”")
        waitGone(card, "The undone save")
        keep("22-undone")
    }

    // MARK: 8. No guess

    func test8NoGuess() throws {
        let app = launch(Self.kaylaLink(), ["-filingNoGuess"])
        Thread.sleep(forTimeInterval: 4.0)
        waitFor(any(app, "Status line"), label: "Not filed yet. Spin to pick a topic.")
        waitFor(any(app, "Readout"), label: "Not filed yet")
        keep("23-no-guess")
        app.buttons["filing-finish"].tap()
        let toast = app.staticTexts["Saved to your library"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "Done didn't save with no topic")
        keep("24-no-guess-done")
    }

    // MARK: 9. A late answer

    func test9LateAnswerUntouched() throws {
        let app = launch(Self.blankLink(), ["-filingLateAI", "health:Sleep:5"])
        XCTAssertEqual(readout(app), "Not filed yet", "Something filed it before the answer")
        keep("25-late-before")
        waitFor(any(app, "Readout"), label: "Health › Sleep", timeout: 12)
        waitFor(any(app, "Status line"), labelContaining: "Our guess")
        Thread.sleep(forTimeInterval: 0.8)
        keep("26-late-swapped")
    }

    func test9LateAnswerAfterATap() throws {
        let app = launch(Self.blankLink(), ["-filingLateAI", "health:Sleep:6"])
        Thread.sleep(forTimeInterval: 0.8)
        dial(app).at(45).tap()
        Thread.sleep(forTimeInterval: 1.0)
        let picked = readout(app)
        let wheelTop = wheel(app).frame.minY
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS 'AI suggests'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 14), "No “AI suggests” chip")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(wheel(app).frame.minY, wheelTop, accuracy: 0.5, "The chip pushed the wheel")
        XCTAssertEqual(readout(app), picked, "The late answer moved the wheel after a tap")
        keep("27-late-chip")
        chip.tap()
        waitFor(any(app, "Readout"), label: "Health › Sleep", timeout: 5)
        waitGone(chip, "The chip after applying it")
        Thread.sleep(forTimeInterval: 0.8)
        keep("28-late-applied")
    }

    // MARK: 10. Only Done files: the topic list selects, "Use …" confirms

    /// The owner's report: a new topic, two subtopics, a touch on one. The
    /// list stays open through every touch (the mark moves), "Use …" brings
    /// the screen back showing what was made, "Your pick" until Done, and
    /// nothing closes by itself. Then Cancel and a swipe change nothing.
    func test10OnlyDoneFiles() throws {
        let app = launch(Self.kaylaLink())
        Thread.sleep(forTimeInterval: 1.5)
        let use = app.buttons["picker-use"]
        let pickTitle = app.staticTexts["Pick a topic"]
        func inList(_ name: String) -> XCUIElement {
            let all = app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
            return all.first { $0.isHittable } ?? app.buttons[name]
        }

        dial(app).at(315).tap()
        XCTAssertTrue(pickTitle.waitForExistence(timeout: 5), "No “Pick a topic”")
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(use.exists, "No pinned “Use …” button")
        XCTAssertTrue(use.label.hasPrefix("Keep Fitness"), "Opened with nothing chosen: \(use.label)")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == 'Done'")).allElementsBoundByIndex
            .contains { $0.isHittable && $0.frame.minY < 200 }, "The small top-right Done is still there")

        // Searching: the button and "New topic" ride above the keyboard.
        let search = app.textFields["Find a topic or subtopic"]
        search.tap()
        app.typeText("fit")
        settledAbove(app, use, "“Use …” while searching")
        let footer = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Add topic' OR label CONTAINS 'New topic'"))
            .allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(footer, "No “New topic” footer while searching")
        if let footer { settledAbove(app, footer, "“New topic” while searching") }
        keep("29-list-searching")
        app.buttons["Clear search"].tap()
        Thread.sleep(forTimeInterval: 0.6)

        // A new topic.
        let name = "Zz\(Int(Date().timeIntervalSince1970) % 100000)"
        app.buttons.matching(NSPredicate(format: "label == 'New topic'")).firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), "No “New topic” alert")
        app.alerts.firstMatch.textFields.firstMatch.typeText(name)
        tapAdd(app.alerts.firstMatch)
        waitFor(use, label: "Use \(name)")
        XCTAssertTrue(pickTitle.exists, "The list closed after New topic")

        // Two subtopics.
        for sub in ["Alpha", "Beta"] {
            let add = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Add a subtopic'")).firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 3), "No “Add a subtopic”")
            // What was just made is shown: the keyboard has gone and the
            // row is in view, clear of the pinned buttons.
            let inView = expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: add)
            XCTAssertEqual(XCTWaiter().wait(for: [inView], timeout: 3), .completed, "“Add a subtopic” is not in view")
            XCTAssertFalse(app.keyboards.firstMatch.exists, "The keyboard is still up after making \(sub == "Alpha" ? name : "Alpha")")
            XCTAssertLessThanOrEqual(add.frame.maxY, use.frame.minY, "“Add a subtopic” is under the pinned buttons")
            add.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 5), "No “New subtopic” alert")
            XCTAssertTrue(alert.staticTexts["A subtopic of \(name). You can add more than one."].exists,
                          "The alert's message is not the new one")
            alert.textFields.firstMatch.typeText(sub)
            tapAdd(alert)
            waitFor(use, label: "Use \(name) › \(sub)")
            XCTAssertTrue(pickTitle.exists, "The list closed after adding \(sub)")
        }
        keep("30-list-two-subtopics")

        // Touch one, then the other, then the first: the list stays, the mark moves.
        for (sub, other) in [("Alpha", "Beta"), ("Beta", "Alpha"), ("Alpha", "Beta")] {
            inList(sub).tap()
            waitFor(use, label: "Use \(name) › \(sub)")
            Thread.sleep(forTimeInterval: 0.6)
            XCTAssertTrue(pickTitle.exists, "The list closed on touching \(sub)")
            XCTAssertTrue(inList(sub).isSelected, "\(sub) not marked")
            XCTAssertFalse(inList(other).isSelected, "\(other) still marked")
        }
        keep("31-list-alpha-chosen")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(pickTitle.exists, "The list closed by itself")

        // "Use …": the screen shows what was made, not yet filed.
        use.tap()
        waitGone(pickTitle, "Pick a topic")
        waitFor(any(app, "Readout"), label: "\(name) › Alpha", timeout: 6)
        waitFor(any(app, "Status line"), label: "Your pick")
        XCTAssertTrue(app.staticTexts["Subtopics, 2"].waitForExistence(timeout: 3), "Not SUBTOPICS 2")
        XCTAssertTrue(chip(app, startingWith: "Alpha").isSelected, "Alpha not selected on the screen")
        XCTAssertTrue(chip(app, startingWith: "Beta").exists, "Beta is missing on the screen")
        XCTAssertFalse(chip(app, startingWith: "Beta").isSelected, "Beta selected on the screen")
        XCTAssertTrue(app.buttons["filing-finish"].exists, "Done went")
        Thread.sleep(forTimeInterval: 0.6)
        keep("32-screen-after-use")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(app.buttons["filing-finish"].exists, "The screen closed by itself")
        XCTAssertTrue(wheel(app).exists, "The wheel went")
        waitFor(any(app, "Readout"), label: "\(name) › Alpha")

        // Cancel changes nothing.
        dial(app).at(315).tap()
        XCTAssertTrue(pickTitle.waitForExistence(timeout: 5), "No “Pick a topic” (Cancel)")
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(use.label.hasPrefix("Keep \(name)"), "Reopened: \(use.label)")
        inList("Beta").tap()
        waitFor(use, label: "Use \(name) › Beta")
        app.buttons["Cancel"].tap()
        waitGone(pickTitle, "Pick a topic")
        Thread.sleep(forTimeInterval: 0.6)
        waitFor(any(app, "Readout"), label: "\(name) › Alpha")
        XCTAssertTrue(chip(app, startingWith: "Alpha").isSelected, "Cancel changed the subtopic")
        keep("33-after-cancel")

        // A swipe changes nothing.
        dial(app).at(315).tap()
        XCTAssertTrue(pickTitle.waitForExistence(timeout: 5), "No “Pick a topic” (swipe)")
        Thread.sleep(forTimeInterval: 0.8)
        inList("Beta").tap()
        waitFor(use, label: "Use \(name) › Beta")
        let grab = pickTitle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grab.press(forDuration: 0.05, thenDragTo: grab.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.7)),
                   withVelocity: .fast, thenHoldForDuration: 0)
        waitGone(pickTitle, "Pick a topic after a swipe")
        Thread.sleep(forTimeInterval: 0.6)
        waitFor(any(app, "Readout"), label: "\(name) › Alpha")
        XCTAssertTrue(chip(app, startingWith: "Alpha").isSelected, "A swipe changed the subtopic")
        waitFor(any(app, "Status line"), label: "Your pick")
        keep("34-after-swipe")

        // Done: the toast names it.
        app.buttons["filing-finish"].tap()
        let toast = app.staticTexts["Saved to \(name) › Alpha"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "No “Saved to \(name) › Alpha” toast")
        keep("35-done-toast")
    }

    // MARK: 11. Typing never locks you in

    /// The owner's report (1.5 build 27): with the tag field open, nothing
    /// else could be reached and the only button finished the bookmark.
    /// Now, with the keyboard up: the page is there and live (a subtopic
    /// chip selects, Title takes the typing over), the final button is not
    /// on screen, and "Close keyboard" ends typing with everything kept.
    func test11TypingNeverLocksYouIn() throws {
        let fresh = "zz" + String((0..<5).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let app = launch(Self.kaylaLink())
        Thread.sleep(forTimeInterval: 2.0)
        keep("40-add-rest")
        XCTAssertTrue(readout(app).hasPrefix("Fitness"), "Expected the Fitness guess: \(readout(app))")

        // The tag field, and a tag added.
        app.buttons["New tag"].tap()
        let field = app.textFields["New tag"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No tag field")
        settledAbove(app, field, "Tag field")
        assertNoFinish(app, "the tag field open")
        typeSlowly(app, fresh, keeping: field, "Tag field")
        app.typeText("\n")
        waitFor(message(app), label: "Added #\(fresh)")
        settledAbove(app, field, "Tag field after Return")
        Thread.sleep(forTimeInterval: 0.8)   // the page has scrolled
        keep("41-tag-field-page-visible")

        // The keyboard is still up, and the page is there above the dock.
        let dockTop = field.frame.minY
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard went after adding a tag")
        assertNoFinish(app, "after adding a tag")
        let readoutElement = any(app, "Readout")
        XCTAssertTrue(readoutElement.isHittable, "The readout isn't on screen while typing")
        XCTAssertLessThanOrEqual(readoutElement.frame.maxY, dockTop, "The readout is under the dock")
        let subtopics = any(app, "Subtopics section")
        XCTAssertTrue(subtopics.exists, "No Subtopics section while typing")
        XCTAssertGreaterThanOrEqual(subtopics.frame.minY, readoutElement.frame.minY, "Subtopics clipped at the top")
        XCTAssertLessThanOrEqual(subtopics.frame.maxY, dockTop, "Subtopics (\(subtopics.frame)) under the dock (\(dockTop))")
        XCTAssertFalse(wheel(app).exists, "The wheel is still drawn while typing")

        // A different subtopic: the readout follows, the keyboard stays.
        let section = subtopics.frame
        let candidates = app.buttons.allElementsBoundByIndex.filter {
            section.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) && $0.isHittable && !$0.isSelected
                && !$0.label.isEmpty && !$0.label.localizedCaseInsensitiveContains("subtopic")
                && $0.frame.maxX <= app.frame.maxX - 8
        }
        guard let sub = candidates.first else { return XCTFail("No subtopic chip in reach while typing") }
        let subName = sub.label.components(separatedBy: ",").first ?? sub.label
        sub.tap()
        waitFor(readoutElement, label: "Fitness › \(subName)")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "Tapping a subtopic closed the keyboard")
        XCTAssertTrue(field.exists, "Tapping a subtopic closed the tag field")
        assertNoFinish(app, "after a subtopic tap")
        keep("42-subtopic-changed-keyboard-up")

        // Title is there too: on a small phone a short push up of the page
        // brings it out from behind the dock, the keyboard staying up.
        let titleButton = any(app, "Title")
        XCTAssertTrue(titleButton.exists, "No Title while typing")
        if titleButton.frame.maxY > dockTop {
            let start = any(app, "Tags section").coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -(titleButton.frame.maxY - dockTop + 24))),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.6)
            XCTAssertTrue(app.keyboards.firstMatch.exists, "Moving the page closed the keyboard")
        }
        XCTAssertTrue(titleButton.isHittable, "Title isn't in reach while typing")
        XCTAssertLessThanOrEqual(titleButton.frame.maxY, field.frame.minY,
                                 "Title (\(titleButton.frame)) under the dock (\(field.frame.minY))")

        // Title takes the typing over, keyboard up.
        titleButton.tap()
        let title = any(app, "Title field")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Tapping Title didn't move the typing there")
        waitGone(field, "The tag field after moving to Title")
        settledAbove(app, title, "Title field")
        let before = title.value as? String ?? ""
        typeSlowly(app, " zq", keeping: title, "Title field")
        XCTAssertEqual(title.value as? String, before + " zq", "The title didn't take the typing")
        assertNoFinish(app, "typing the title")
        keep("43-title-typing")

        // "Close keyboard": the wheel back, the tag on, the title kept.
        app.buttons["Close keyboard"].tap()
        waitGone(app.keyboards.firstMatch, "Keyboard after Close keyboard")
        XCTAssertTrue(wheel(app).waitForExistence(timeout: 3), "The wheel didn't come back")
        let finishButton = finish(app)
        XCTAssertTrue(finishButton.waitForExistence(timeout: 3), "The final button didn't come back")
        XCTAssertEqual(finishButton.label, finishLabel, "The final button's words")
        XCTAssertTrue(app.buttons["#\(fresh), tag"].isSelected, "#\(fresh) not on after closing the keyboard")
        XCTAssertTrue((any(app, "Title").value as? String ?? "").hasSuffix(" zq"), "The title wasn't kept")
        waitFor(readoutElement, label: "Fitness › \(subName)")
        Thread.sleep(forTimeInterval: 0.6)
        keep("44-keyboard-closed")
    }

    /// The final button: never in reach while the keyboard is up.
    private func assertNoFinish(_ app: XCUIApplication, _ when: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        // Not the keyboard's own return key, which a title field calls "Done".
        let keys = app.keyboards.firstMatch
        let top = keys.exists ? keys.frame.minY : app.frame.maxY
        let inReach = finishes(app).filter { $0.isHittable && $0.frame.maxY <= top }
        XCTAssertTrue(inReach.isEmpty, "The final button is in reach (\(when)): \(inReach.map(\.frame))",
                      file: file, line: line)
    }
}
