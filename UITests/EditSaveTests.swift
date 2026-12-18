import XCTest

/// "Edit save": the filing screen on a save you already have (`-seed
/// -signedIn`), walked on the real on-screen keyboard. From the detail
/// sheet's Edit button: change the subtopic, switch a tag off and another
/// on, change the title, add to the note; Done says "Filed to …" with Undo,
/// and Undo puts every one of them back; done again, the detail sheet shows
/// the new values. A tap on a tag on the detail sheet opens the editor and
/// removes nothing. "Edit…" in the press-and-hold menu opens the same sheet.
/// In "All topics" the save's subtopic is marked and "Cycl" shows Cycling.
///
/// Every step is kept as an attachment and, when `FILING_SHOTS` is set (pass
/// `TEST_RUNNER_FILING_SHOTS=<dir>` to xcodebuild), written there as a PNG.
final class EditSaveTests: XCTestCase {
    private static let out = ProcessInfo.processInfo.environment["FILING_SHOTS"]

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Launching

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seed", "-signedIn"] + extra
        app.launch()
        return app
    }

    /// The Library, then the newest save's detail sheet.
    private func openDetail(_ app: XCUIApplication) {
        let card = app.buttons.matching(identifier: "bork-card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "No Library")
        for _ in 0..<4 where !card.isHittable {
            app.swipeUp(velocity: .slow)
            Thread.sleep(forTimeInterval: 0.6)
        }
        card.tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5), "No Edit on the detail sheet")
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func waitForEditor(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Edit save"].waitForExistence(timeout: 8), "“Edit save” didn't open")
        XCTAssertTrue(wheel(app).waitForExistence(timeout: 5), "No wheel in Edit save")
        Thread.sleep(forTimeInterval: 1.0)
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

    private func chip(_ app: XCUIApplication, startingWith name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
    }

    /// The tag chips on screen ("#x, tag"), with whether each is on.
    private func tagChips(_ app: XCUIApplication) -> [(tag: String, on: Bool, hittable: Bool)] {
        let query = app.buttons.matching(NSPredicate(format: "label ENDSWITH ', tag'"))
        return query.allElementsBoundByIndex.map {
            (String($0.label.dropLast(", tag".count).drop { $0 == "#" }), $0.isSelected, onScreen($0, app))
        }
    }

    /// Its start is on screen, sideways (`isHittable` throws for a chip
    /// scrolled off a rail; a long tag can be wider than the screen).
    private func onScreen(_ element: XCUIElement, _ app: XCUIApplication) -> Bool {
        let frame = element.frame
        return !frame.isEmpty && frame.minX >= 0 && frame.minX < app.frame.maxX - 44
    }

    /// Taps near a chip's leading end, which is on screen even when the
    /// chip is wider than the screen.
    private func tapStart(_ element: XCUIElement, _ app: XCUIApplication) {
        let frame = element.frame
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.minX + min(frame.width / 2, 40), dy: frame.midY))
            .tap()
    }

    /// The detail sheet's tag chips (TagChip: "Tag x"), as bare names.
    private func detailTags(_ app: XCUIApplication) -> Set<String> {
        let query = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tag '"))
        return Set(query.allElementsBoundByIndex.map { String($0.label.dropFirst("Tag ".count)) })
    }

    private func detailTopic(_ app: XCUIApplication) -> String {
        any(app, "Detail topic").label
    }

    private func detailTitle(_ app: XCUIApplication) -> String {
        any(app, "Detail title").label
    }

    private func detailNote(_ app: XCUIApplication) -> String {
        any(app, "Detail note").label
    }

    // MARK: The ring

    /// "All topics", at 10:30 on the ring.
    private func allTopics(_ app: XCUIApplication) {
        let frame = wheel(app).frame
        let radius = frame.width * 121 / 360
        let radians = 315 * Double.pi / 180
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX + radius * CGFloat(sin(radians)),
                                 dy: frame.midY - radius * CGFloat(cos(radians))))
            .tap()
    }

    // MARK: Waiting

    private func waitFor(_ element: XCUIElement, label: String, timeout: TimeInterval = 5,
                         file: StaticString = #filePath, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: element)
        let result = XCTWaiter().wait(for: [match], timeout: timeout)
        XCTAssertEqual(result, .completed, "Wanted “\(label)”, got “\(element.label)”", file: file, line: line)
    }

    private func waitGone(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 5) {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        let result = XCTWaiter().wait(for: [gone], timeout: timeout)
        XCTAssertEqual(result, .completed, "\(what) is still there")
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

    private func keyboardAbove(_ app: XCUIApplication, _ element: XCUIElement, _ what: String) {
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 3), "No keyboard (\(what))")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertLessThanOrEqual(element.frame.maxY, keyboard.frame.minY, "\(what) is behind the keyboard")
    }

    // MARK: The edits

    private struct Edits {
        var filing = ""
        var tagOff = ""
        var tagOn = ""
        var titleMark = ""
        var noteMark = ""
        /// The stored title was one the app made from the post: the Title
        /// section showed "Add your own title" and the field opened empty.
        var titleWasMade = false
    }

    /// Subtopic, one tag off, one on, the title, the note. Leaves the
    /// keyboard down, on the screen, before Done.
    private func makeEdits(_ app: XCUIApplication, shots: Bool) -> Edits {
        var edits = Edits()
        let before = readout(app)
        let topic = before.components(separatedBy: " › ").first ?? ""
        XCTAssertFalse(topic.isEmpty || topic == "Not filed yet", "The save isn't filed: \(before)")

        // Subtopic: a chip in reach that isn't the selected one.
        // The section's own buttons (search, expand, add) all say "subtopic".
        let section = any(app, "Subtopics section").frame
        let candidates = app.buttons.allElementsBoundByIndex
            .filter { section.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
                && onScreen($0, app) && $0.isHittable && !$0.isSelected && !$0.label.isEmpty
                && !$0.label.localizedCaseInsensitiveContains("subtopic") && $0.label != "Close keyboard" }
        guard let sub = candidates.first else {
            XCTFail("No subtopic chip in reach")
            return edits
        }
        let subName = sub.label.components(separatedBy: ",").first ?? sub.label
        sub.tap()
        edits.filing = "\(topic) › \(subName)"
        waitFor(any(app, "Readout"), label: edits.filing)
        if shots { keep("02-subtopic-changed") }

        // Tags: one that is on goes off, one that is off goes on.
        let chips = tagChips(app)
        guard let on = chips.first(where: { $0.on && $0.hittable }) else {
            XCTFail("No tag on in reach: \(chips)")
            return edits
        }
        tapStart(app.buttons["#\(on.tag), tag"], app)
        edits.tagOff = on.tag
        XCTAssertFalse(app.buttons["#\(on.tag), tag"].isSelected, "\(on.tag) still on")
        let offs = tagChips(app).filter { !$0.on && $0.tag != on.tag }
        guard let off = offs.first(where: \.hittable) ?? offs.first else {
            XCTFail("No tag off in the row: \(chips)")
            return edits
        }
        let offChip = app.buttons["#\(off.tag), tag"]
        if !onScreen(offChip, app) { any(app, "Tags section").swipeLeft(); Thread.sleep(forTimeInterval: 0.8) }
        tapStart(offChip, app)
        edits.tagOn = off.tag
        XCTAssertTrue(app.buttons["#\(off.tag), tag"].isSelected, "\(off.tag) not on")
        if shots { keep("03-tags-switched") }

        // Title: typed on the keyboard, above it.
        edits.titleMark = "zz\(Int.random(in: 100...999))"
        let titleButton = any(app, "Title")
        reveal(app, titleButton)
        // A text post's stored title ("Name on X: \"…\"") is not offered as
        // the person's: the section is empty, "Add your own title".
        edits.titleWasMade = (titleButton.value as? String) == "Add your own title"
        titleButton.tap()
        let title = any(app, "Title field")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "No title field")
        keyboardAbove(app, title, "Title field")
        if edits.titleWasMade {
            let opened = title.value as? String ?? ""
            XCTAssertTrue(opened.isEmpty || opened == "Add your own title", "The field didn't open empty: “\(opened)”")
            app.typeText(edits.titleMark)
        } else {
            app.typeText(" " + edits.titleMark)
        }
        if shots { keep("04-title-typing") }

        // With the keyboard up: no final button, the page live above the
        // dock, and the Note one tap away (the typing moves there).
        assertNoFinish(app, "typing the title")
        let dockTop = title.frame.minY - 30
        XCTAssertTrue(any(app, "Tags section").exists, "No Tags section while typing")
        XCTAssertLessThanOrEqual(any(app, "Tags section").frame.maxY, dockTop, "Tags under the dock")
        edits.noteMark = "Note \(Int.random(in: 100...999))"
        let noteButton = any(app, "Note")
        XCTAssertTrue(noteButton.isHittable && noteButton.frame.maxY <= dockTop, "The Note isn't in reach while typing")
        noteButton.tap()
        let note = any(app, "Note field")
        XCTAssertTrue(note.waitForExistence(timeout: 5), "No note field")
        waitGone(title, "The title field after moving to the Note")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard went moving to the Note")
        keyboardAbove(app, note, "Note field")
        let existing = note.value as? String ?? ""
        let placeholder = existing.isEmpty || existing.hasPrefix("Why did you")
        app.typeText(placeholder ? edits.noteMark : "\n" + edits.noteMark)
        if shots { keep("05-note-typing") }
        app.buttons["Close keyboard"].tap()
        waitGone(app.keyboards.firstMatch, "Keyboard after the note")
        Thread.sleep(forTimeInterval: 0.6)
        return edits
    }

    private func pressDone(_ app: XCUIApplication) -> XCUIElement {
        XCTAssertEqual(app.buttons["filing-finish"].label, "Done", "“Edit save”'s final button doesn't say Done")
        app.buttons["filing-finish"].tap()
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Filed to'")).firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "No “Filed to …” toast")
        XCTAssertTrue(app.buttons["Undo"].exists, "No Undo on the toast")
        return toast
    }

    // MARK: 1. Edit from the detail sheet, Done, Undo, Done

    func test1EditFromDetailSheet() throws {
        let app = launch()
        openDetail(app)
        let topic0 = detailTopic(app)
        let title0 = detailTitle(app)
        let note0 = detailNote(app)
        let tags0 = detailTags(app)
        keep("00-detail-before")

        // Edit, Done, Undo: everything back.
        app.buttons["Edit"].tap()
        waitForEditor(app)
        keep("01-edit-save")
        var edits = makeEdits(app, shots: true)
        // On a fresh install the newest save is the seeded text post.
        XCTAssertTrue(edits.titleWasMade, "Expected the text post's made title to open as “Add your own title”")
        let toast = pressDone(app)
        XCTAssertEqual(toast.label, "Filed to \(edits.filing)", "Toast")
        keep("06-done-toast")
        app.buttons["Undo"].tap()
        waitFor(any(app, "Detail topic"), label: topic0)
        XCTAssertEqual(detailTitle(app), title0, "Title not put back")
        XCTAssertEqual(detailNote(app), note0, "Note not put back")
        XCTAssertEqual(detailTags(app), tags0, "Tags not put back")
        keep("07-undone")

        // Edit again, Done: the detail sheet shows the new values.
        app.buttons["Edit"].tap()
        waitForEditor(app)
        edits = makeEdits(app, shots: false)
        _ = pressDone(app)
        waitFor(any(app, "Detail topic"), label: edits.filing)
        XCTAssertTrue(detailTitle(app).contains(edits.titleMark), "Title “\(detailTitle(app))” not changed")
        // A text post's words lived in its made title: a typed title keeps them.
        XCTAssertTrue(any(app, "Detail words").exists, "The post's words went with the old title")
        XCTAssertTrue(detailNote(app).contains(edits.noteMark), "Note “\(detailNote(app))” not changed")
        let tags = detailTags(app)
        XCTAssertFalse(tags.contains(edits.tagOff), "\(edits.tagOff) still on: \(tags)")
        XCTAssertTrue(tags.contains(edits.tagOn), "\(edits.tagOn) not on: \(tags)")
        keep("08-detail-after")
    }

    // MARK: 2. A tag tap opens the editor and removes nothing

    func test2TagTapOpensEditor() throws {
        let app = launch()
        openDetail(app)
        let tags0 = detailTags(app)
        guard let first = tags0.sorted().first else { return XCTFail("The save has no tags") }
        app.buttons["Tag \(first)"].firstMatch.tap()
        waitForEditor(app)
        keep("09-tag-tap-opens-editor")
        XCTAssertTrue(app.buttons["#\(first), tag"].isSelected, "\(first) is off in the editor")
        app.buttons["filing-finish"].tap()
        waitGone(app.staticTexts["Edit save"], "Edit save")
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(detailTags(app), tags0, "A tag tap changed the tags")
        keep("10-tag-tap-nothing-removed")
    }

    // MARK: 3. Press and hold → Edit…

    func test3HoldMenuEdit() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["bork-card"].firstMatch.waitForExistence(timeout: 30))
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1.0)
        let screen = app.frame
        var target: CGRect?
        func find(_ node: XCUIElementSnapshot) {
            if target == nil, node.identifier == "bork-card",
               node.frame.minY > screen.minY + 120, node.frame.maxY < screen.maxY - 160 {
                target = node.frame
            }
            node.children.forEach(find)
        }
        find(try app.snapshot())
        let card = try XCTUnwrap(target, "No card wholly on screen")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: card.midX, dy: card.midY))
            .press(forDuration: 1.2)
        let edit = app.buttons["Edit…"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "No Edit… in the hold menu")
        keep("11-hold-menu")
        edit.tap()
        waitForEditor(app)
        keep("12-hold-edit-save")
        app.buttons["filing-finish"].tap()
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Filed to' OR label == 'Saved to your library'")).firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "No toast after Done")
        XCTAssertTrue(app.buttons["Undo"].exists, "No Undo on the toast")
        keep("13-hold-done-toast")
    }

    // MARK: 4. All topics: the current subtopic is marked, "Cycl" finds Cycling

    func test4AllTopics() throws {
        let app = launch(["-editFirst"])
        waitForEditor(app)
        let parts = readout(app).components(separatedBy: " › ")
        XCTAssertEqual(parts.count, 2, "The save has no subtopic: \(readout(app))")
        let current = parts.last ?? ""

        allTopics(app)
        XCTAssertTrue(app.staticTexts["Pick a topic"].waitForExistence(timeout: 5), "No “Pick a topic”")
        Thread.sleep(forTimeInterval: 1.0)
        let marked = app.buttons.matching(NSPredicate(format: "label == %@", current)).firstMatch
        XCTAssertTrue(marked.waitForExistence(timeout: 3), "\(current) not in the open topic")
        XCTAssertTrue(marked.isSelected, "\(current) is not marked")
        keep("14-picker-current-marked")

        let search = app.textFields["Find a topic or subtopic"]
        XCTAssertTrue(search.exists, "No topic search")
        search.tap()
        app.typeText("Cycl")
        Thread.sleep(forTimeInterval: 1.0)
        keep("15-picker-cycl")
        let cycling = app.buttons.matching(NSPredicate(format: "label == 'Cycling'")).firstMatch
        XCTAssertTrue(cycling.waitForExistence(timeout: 3), "Cycling not offered for “Cycl”")
        // On screen, without scrolling: the fix.
        XCTAssertTrue(cycling.isHittable, "Cycling is off screen")
        let frame = cycling.frame
        XCTAssertGreaterThan(frame.minY, search.frame.maxY, "Cycling is above the list")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists { XCTAssertLessThan(frame.maxY, keyboard.frame.minY, "Cycling is under the keyboard") }
        cycling.tap()
        // A touch selects; the list stays until "Use …".
        let use = app.buttons["picker-use"]
        waitFor(use, label: "Use Sports › Cycling")
        XCTAssertTrue(app.staticTexts["Pick a topic"].exists, "The list closed on a touch")
        XCTAssertTrue(cycling.isSelected, "Cycling not selected in the list")
        use.tap()
        waitGone(app.staticTexts["Pick a topic"], "Pick a topic")
        waitFor(any(app, "Readout"), label: "Sports › Cycling", timeout: 6)
        Thread.sleep(forTimeInterval: 0.8)
        keep("16-picked-cycling")

        // Swiped away: kept, with Undo; Undo puts it back.
        app.buttons["filing-finish"].tap()
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "No Undo")
        undo.tap()
    }
}
