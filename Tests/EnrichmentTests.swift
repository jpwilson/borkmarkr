import XCTest
import SwiftData
@testable import borkmarkr

final class EnrichmentTests: XCTestCase {
    @MainActor func testLegacyAndManualChoicesSurviveResavingFromShareSheet() throws {
        let container = try ModelContainer(for: Bookmark.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let url = URL(string: "https://example.com/a")!
        let existing = Bookmark(url:url,title:"My title",categoryID:"health",subcategory:"Breathing",tags:["mine"])
        existing.filingSource = nil; existing.tagsEdited = nil; existing.titleEdited = true
        context.insert(existing); try context.save()
        let incoming = BookmarkDraft(url:url,title:"Automatic title",categoryID:"fitness",subcategory:"Running",tags:["auto"])
        let saved = try Store.save(incoming,in:context)
        XCTAssertEqual(saved.id,existing.id); XCTAssertEqual(saved.title,"My title")
        XCTAssertEqual(saved.categoryID,"health"); XCTAssertEqual(saved.tags,["mine"])
        XCTAssertFalse(EnrichmentPolicy.mayFile(source:nil)); XCTAssertFalse(EnrichmentPolicy.mayFile(source:"user"))
        XCTAssertTrue(EnrichmentPolicy.mayFile(source:"automatic"))
    }
    func testAttemptsResumeAndStopHammeringUnavailableSources() {
        XCTAssertTrue(EnrichmentPolicy.due(version:nil,attempts:nil,lastAttempt:nil))
        XCTAssertFalse(EnrichmentPolicy.due(version:2,attempts:1,lastAttempt:nil))
        XCTAssertFalse(EnrichmentPolicy.due(version:nil,attempts:3,lastAttempt:nil))
        XCTAssertFalse(EnrichmentPolicy.due(version:nil,attempts:1,lastAttempt:.now))
        XCTAssertTrue(EnrichmentPolicy.due(version:nil,attempts:1,lastAttempt:.now.addingTimeInterval(-3601)))
    }
    /// X and Threads saves read at version 2 are read once more, for their
    /// picture and date; everything else stays done.
    func testXAndThreadsAreReadOnceMore() {
        XCTAssertEqual(EnrichmentPolicy.version(for: .x), 3)
        XCTAssertEqual(EnrichmentPolicy.version(for: .threads), 3)
        XCTAssertEqual(EnrichmentPolicy.version(for: .instagram), 2)
        let post = Bookmark(url: URL(string: "https://x.com/sample/status/2133000000000000001")!, title: "t")
        post.enrichmentVersion = 2; post.enrichmentAttempts = 1
        XCTAssertTrue(post.needsPreview)
        post.enrichmentVersion = 3
        XCTAssertFalse(post.needsPreview)
        let page = Bookmark(url: URL(string: "https://example.com/a")!, title: "t")
        page.enrichmentVersion = 2; page.enrichmentAttempts = 1
        XCTAssertFalse(page.needsPreview)
    }
    /// A copy from the server never lowers how far a save has been read.
    func testSyncNeverLowersTheVersion() {
        XCTAssertEqual(EnrichmentPolicy.merged(local: 3, remote: 2), 3)
        XCTAssertEqual(EnrichmentPolicy.merged(local: 2, remote: 3), 3)
        XCTAssertEqual(EnrichmentPolicy.merged(local: nil, remote: 2), 2)
        XCTAssertNil(EnrichmentPolicy.merged(local: 3, remote: nil))
    }
}
