import XCTest
@testable import borkmarkr

/// The three promises behind "Share usage data": no content can be in an
/// event, nothing is lost or piles up while offline, and off means off.
final class UsageEventTests: XCTestCase {

    /// One of each, built with the values most likely to leak.
    @MainActor
    static let everyEvent: [UsageEvent] = [
        .appOpened(daysSinceInstall: 12, start: .cold, signedIn: true, library: 137),
        .tourStarted(replay: false), .tourFinished(how: .first_save, page: 4, replay: false),
        .tabSwitched(AppTab.revisit), .addOpened(afterTour: true),
        .bookmarkAdded(platform: .tiktok, via: .share, isFirst: true, duplicate: true, waiting: true),
        .shareFinished(.noLink),
        .bookmarkFiled(in: .add, how: .done, platform: .x, verdict: .changed,
                       topic: UsageTopic("custom.my-divorce"), guessed: UsageTopic("fitness"),
                       tagsEdited: true, note: true),
        .bookmarkRemoved(platform: .web), .bookmarkDeleted(platform: .web),
        .topicCreated, .subtopicAdded, .sortOpened, .importOpened,
        .importParsed(format: Importer.Format.instagram, count: 2048), .importFailed(.no_links),
        .importDone(format: Importer.Format.xArchive, count: 2048, isFirst: false),
        .searchPerformed(results: 3, related: true, scoped: false),
        .bookmarkOpened(platform: .youtube, from: .search), .originalOpened(platform: .youtube),
        .browseAxis(BrowseView.Axis.journeys), .topicOpened(UsageTopic("custom.my-divorce")),
        .sourceOpened(.pinterest), .revisitQueueOpened(count: 40), .insightsOpened,
        .questCreated(from: .form, bookmarks: 0), .questOpened(bookmarks: 7), .questDeleted,
        .collectOpened(count: 9), .collectionCreated(count: 9), .collectionLinkCopied,
        .collectionsListOpened, .collectionSaved(added: 9),
        .wallShown(.add_sheet), .wallAnswered(.make_room),
        .authOpened(mode: .signup, from: .wall), .codeRequested(mode: .signup, resend: false),
        .codeRequestFailed(mode: .signin, resend: true, reason: .unknown_account),
        .codeRefused(mode: .signin, reason: .rejected), .authFinished(mode: .signup, from: .you),
        .signedOut, .accountDeleted,
        .proOpened(from: ProSheet.Origin.you), .proPlanTapped(ProSheet.Plan.yearly, from: ProSheet.Origin.you),
    ]

    @MainActor
    func testEveryValueIsAShortPlainWordOrAYesNo() {
        for event in Self.everyEvent {
            XCTAssertNotNil(event.name.wholeMatch(of: /[a-z_]{3,30}/), event.name)
            for (key, value) in event.properties {
                XCTAssertNotNil(key.wholeMatch(of: /[a-z_]{2,20}/), key)
                // No spaces, dots, slashes, @ or #: no link, email, tag,
                // sentence or "custom.…" topic id fits.
                if case .word(let word) = value {
                    XCTAssertNotNil(word.wholeMatch(of: /[A-Za-z0-9_+\-]{1,20}/), "\(event.name).\(key) = \(word)")
                }
            }
        }
    }

    func testOnlyBuiltInTopicsAreNamed() {
        Taxonomy.installCustomTopics([Topic(id: "custom.my-divorce", name: "My divorce", hue: 20, subs: [])])
        defer { Taxonomy.installCustomTopics([]) }
        XCTAssertNotNil(Taxonomy.category(id: "custom.my-divorce"), "installed, so a looser check would pass it")
        XCTAssertEqual(UsageTopic("custom.my-divorce").id, "custom")
        XCTAssertEqual(UsageTopic("anything else").id, "custom")
        XCTAssertEqual(UsageTopic(nil).id, "none")
        XCTAssertEqual(UsageTopic("fitness").id, "fitness")
        for id in UsageTopic.withheld {
            XCTAssertTrue(Taxonomy.all.contains { $0.id == id }, "\(id) is no longer a topic")
            XCTAssertEqual(UsageTopic(id).id, "private")
        }
    }

    func testCountsAreRanges() {
        XCTAssertEqual([0, 1, 5, 6, 20, 21, 500, 501].map(UsageRange.of),
                       ["0", "1", "2-5", "6-10", "11-20", "21-50", "101-500", "500+"])
        XCTAssertEqual([0, 1, 6, 7, 30, 400].map(UsageRange.days), ["0", "1", "2-6", "7-13", "30-89", "90+"])
    }

    func testTheVerdictOnOurGuess() {
        XCTAssertEqual(UsageEvent.Verdict(guessed: "fitness", chosen: "fitness"), .kept)
        XCTAssertEqual(UsageEvent.Verdict(guessed: "fitness", chosen: "recipes"), .changed)
        XCTAssertEqual(UsageEvent.Verdict(guessed: "fitness", chosen: nil), .cleared)
        XCTAssertEqual(UsageEvent.Verdict(guessed: nil, chosen: "recipes"), .no_guess)
    }

    /// A share full of things that must not leave, filed and noted.
    @MainActor
    func testFilingAShareSendsNoneOfItsContent() throws {
        let url = try XCTUnwrap(URL(string: "https://www.instagram.com/reel/SECRETcode/"))
        let draft = BookmarkDraft.handedOver(url: url, caption: "Zebrafish hip mobility #mobility")
        let share = QuickFileShareSession(saved: draft, snapshot: nil, enqueue: { _ in })
        share.state.pick(topicID: "recipes")
        share.state.setTitle("Zebrafish title")
        share.state.setNote("Zebrafish note")
        share.state.enterTag("zebrafish")
        share.done()

        let event = try XCTUnwrap(share.state.filedEvent(in: .share))
        XCTAssertEqual(event.properties["guess"], .word("changed"))
        XCTAssertEqual(event.properties["topic"], .word("recipes"))
        XCTAssertEqual(event.properties["guessed_topic"], .word("fitness"))
        XCTAssertEqual(event.properties["platform"], .word("instagram"))
        XCTAssertEqual(event.properties["how"], .word("done"))
        let record = UsageRecord(event, at: .now, version: "1", build: "1")
        let sent = String(decoding: try XCTUnwrap(UsageUpload.body([record], installID: "x")), as: UTF8.self)
        for secret in ["ebrafish", "SECRETcode", "instagram.com", "mobility"] {
            XCTAssertFalse(sent.contains(secret), secret)
        }
    }
}

@MainActor
final class UsageQueueTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        suite = "usage-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func usage(live: Bool = true) -> Usage { Usage(folder: folder, defaults: defaults, isLive: live) }

    /// What was posted, and the answer to give.
    private actor Server {
        var bodies: [Data] = []
        var status: Int?
        init(_ status: Int?) { self.status = status }
        func answer(_ status: Int?) { self.status = status }
        func post(_ body: Data) throws -> Int {
            bodies.append(body)
            guard let status else { throw URLError(.notConnectedToInternet) }
            return status
        }
    }

    private func upload(_ usage: Usage, _ server: Server) -> UsageUpload {
        UsageUpload(usage: usage) { try await server.post($0) }
    }

    func testEventsOutliveARelaunchInOrder() {
        let first = usage()
        first.record(.sortOpened, at: Date(timeIntervalSince1970: 2000))
        first.record(.signedOut, at: Date(timeIntervalSince1970: 1000))
        first.settle()
        XCTAssertEqual(usage().queue.oldest(10).map(\.record.name), ["signed_out", "sort_opened"])
    }

    func testTheQueueIsBoundedAndDropsTheOldest() {
        let queue = UsageQueue(folder: folder, limit: 5)
        for second in 1...8 {
            queue.add(UsageRecord(.sortOpened, at: Date(timeIntervalSince1970: Double(second)), version: "1", build: "1"))
        }
        XCTAssertEqual(queue.oldest(10).map { $0.record.at.timeIntervalSince1970 }, [4, 5, 6, 7, 8])
    }

    func testAnUnreadableFileIsDropped() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("nonsense".utf8).write(to: folder.appendingPathComponent("0.json"))
        XCTAssertTrue(usage().queue.oldest(10).isEmpty)
        XCTAssertEqual(usage().queue.count, 0)
    }

    func testOfflineKeepsThemAndTheNextTrySendsThemOnce() async throws {
        let usage = usage(), server = Server(nil)
        let upload = upload(usage, server)
        usage.record(.topicOpened(UsageTopic("fitness")))
        usage.record(.appOpened(daysSinceInstall: 0, start: .cold, signedIn: false, library: 3))
        await upload.flush()?.value
        XCTAssertEqual(usage.queue.count, 2, "offline")
        await Task.yield()
        await server.answer(503)
        await self.upload(usage, server).flush()?.value
        XCTAssertEqual(usage.queue.count, 2, "the server is down")
        await server.answer(200)
        await self.upload(usage, server).flush()?.value
        XCTAssertEqual(usage.queue.count, 0)

        let bodies = await server.bodies
        XCTAssertEqual(bodies.count, 3)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodies[2]) as? [String: Any])
        let batch = try XCTUnwrap(body["batch"] as? [[String: Any]])
        XCTAssertEqual(Set(batch.compactMap { $0["event"] as? String }), ["topic_opened", "app_opened"])
        XCTAssertEqual(Set(batch.compactMap { $0["distinct_id"] as? String }), [usage.installID()])
        for event in batch {
            let properties = try XCTUnwrap(event["properties"] as? [String: Any])
            XCTAssertEqual(properties["app"] as? String, "bookmarker-ios")
            XCTAssertEqual(properties["$process_person_profile"] as? Bool, false)
            XCTAssertEqual(properties["$geoip_disable"] as? Bool, true)
            XCTAssertEqual(properties["$ip"] as? String, "0.0.0.0")
        }
    }

    func testARefusedBatchIsNotSentForever() async {
        let usage = usage()
        usage.record(.sortOpened)
        await upload(usage, Server(400)).flush()?.value
        XCTAssertEqual(usage.queue.count, 0)
    }

    func testMoreThanOneBatchGoesInOneRun() async {
        let usage = usage(), server = Server(200)
        for _ in 0..<(UsageUpload.batchSize + 1) { usage.record(.sortOpened) }
        await upload(usage, server).flush()?.value
        let posts = await server.bodies.count
        XCTAssertEqual(posts, 2)
        XCTAssertEqual(usage.queue.count, 0)
    }

    func testOffStopsClearsAndForgetsTheInstall() async {
        let usage = usage(), server = Server(200)
        let upload = upload(usage, server)
        usage.record(.sortOpened)
        usage.settle()
        let before = usage.installID()

        defaults.set(false, forKey: Usage.sharingKey)
        upload.stop()
        XCTAssertEqual(usage.queue.count, 0, "what was waiting is gone")
        usage.record(.sortOpened)
        usage.settle()
        XCTAssertEqual(usage.queue.count, 0, "nothing new is kept")
        XCTAssertNil(upload.flush())
        let posts = await server.bodies.count
        XCTAssertEqual(posts, 0)

        defaults.set(true, forKey: Usage.sharingKey)
        usage.record(.sortOpened)
        usage.settle()
        XCTAssertEqual(usage.queue.count, 1)
        XCTAssertNotEqual(usage.installID(), before)
    }

    func testThisBuildSendsNothing() {
        XCTAssertFalse(Usage.isLiveBuild, "a debug or simulator build")
        XCTAssertFalse(Usage.shared.isOn)
        let usage = usage(live: false)
        usage.record(.sortOpened)
        usage.settle()
        XCTAssertEqual(usage.queue.count, 0)
    }

    func testAVisitIsHalfAnHourApart() {
        let now = Date.now
        XCTAssertTrue(UsageVisit.isNewVisit(last: nil, now: now))
        XCTAssertFalse(UsageVisit.isNewVisit(last: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(UsageVisit.isNewVisit(last: now.addingTimeInterval(-1801), now: now))
    }
}
