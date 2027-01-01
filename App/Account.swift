import Foundation
import SwiftData
import OSLog

/// Signed-in state and two-way sync.
///
/// The app stays **local-first**: everything works signed out, saving never
/// waits on the network, and the phone remains the thing you actually use. Sync
/// is a backup-and-mirror layer on top, not the source of truth. That ordering
/// matters — an app that can't save without a server is worse than one that
/// can't sync.
@MainActor
final class Account: ObservableObject {

    @Published private(set) var session: Supabase.Session?
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSynced: Date?
    @Published var lastError: String?

    var isSignedIn: Bool { session != nil }
    var email: String? { session?.email }

    /// The server's last word on this account's plan, or `nil` if it has never
    /// given one. Kept across launches, per account (`Plan.cached`).
    @Published private(set) var plan: Plan?
    /// Apple has confirmed a purchase for this account that the server hasn't
    /// answered for yet, so it counts as Pro meanwhile (`ProStore`).
    @Published var paidUnconfirmed = false

    /// How many borks this library may hold, or `nil` for no limit.
    var saveLimit: Int? {
        guard isSignedIn else { return SaveLimit.signedOut }
        return paidUnconfirmed ? nil : plan?.saveLimit
    }

    /// Whether anything may offer Pro here.
    var canBuyPro: Bool { isSignedIn && !paidUnconfirmed && plan?.offersPro == true }

    var waitingRemedy: SaveLimit.Remedy {
        isSignedIn ? (canBuyPro ? .goPro : .makeRoom) : .signUp
    }

    /// When this device last finished a sync.
    ///
    /// Two jobs, and neither is "what to download". It decides which local rows
    /// still need uploading, and it's the "Backed up 5 minutes ago" line on the
    /// You tab. It is never sent to the server as a filter on what comes back —
    /// see `pull(context:session:)` for what that cost us.
    private let lastSyncKey = "lastSyncedAt"

    /// Not before this, after `share_key_issue` failed. Sync runs every 30
    /// seconds while the app is open, and a server without migration 0018
    /// would otherwise be asked every time.
    private var shareKeyRetryAt = Date.distantPast
    /// The same for `my_plan`, while the server has no such function.
    private var planRetryAt = Date.distantPast
    /// Counts answers taken, so one asked for before a purchase and arriving
    /// after it can't undo it.
    private var planAnswers = 0

    /// Asks the server for the plan. Replaced in tests.
    var fetchPlan: (Supabase.Session) async throws -> Data = {
        try await Supabase.rpc("my_plan", bodyJSON: Data("{}".utf8), session: $0)
    }

    /// A thousand borks per request; most libraries are one request.
    private static let pullPageSize = 1000
    /// A runaway pull is worse than a short one. 30 pages is 30,000 borks.
    private static let pullPageLimit = 30

    init() {
        #if DEBUG
        // Screenshot and QA states. `-signedOut` ignores a real session on a
        // device that has one; `-signedIn` fakes one so the signed-in screens
        // can be captured without an email round-trip. Neither is parsed
        // outside DEBUG, so no launch argument can put a shipped build here.
        if ScreenshotDefaults.forceSignedOut {
            session = nil
            lastSynced = nil
            return
        }
        if let fake = ScreenshotDefaults.fakeSession {
            session = fake
            lastSynced = .now
            plan = ScreenshotDefaults.fakePlan
            return
        }
        #endif
        session = SessionKeychain.load()
        lastSynced = UserDefaults.standard.object(forKey: lastSyncKey) as? Date
        plan = session.flatMap { Plan.cached(for: $0.userID) }
    }

    #if DEBUG
    /// For unit tests: signed in, with no Keychain and no server.
    init(testing session: Supabase.Session, plan: Plan? = nil) {
        self.session = session
        self.plan = plan
    }
    #endif

    // MARK: - Auth

    func sendCode(to email: String, createIfNew: Bool) async throws {
        try await Supabase.sendCode(to: email.trimmingCharacters(in: .whitespaces).lowercased(),
                                    createIfNew: createIfNew)
    }

    func verify(code: String, email: String) async throws {
        let new = try await Supabase.verifyCode(
            code.trimmingCharacters(in: .whitespaces),
            email: email.trimmingCharacters(in: .whitespaces).lowercased()
        )
        SessionKeychain.save(new)
        plan = Plan.cached(for: new.userID)
        session = new
    }

    /// Password sign-in, for the App Review demo account only.
    func signIn(email: String, password: String) async throws {
        let new = try await Supabase.signIn(
            email: email.trimmingCharacters(in: .whitespaces).lowercased(),
            password: password
        )
        SessionKeychain.save(new)
        plan = Plan.cached(for: new.userID)
        session = new
    }

    /// Deletes the account server-side, then signs out. Local borks stay on
    /// the phone — the app is local-first and the user's device is theirs.
    func deleteAccount() async throws {
        let current = try await validSession()
        try await Supabase.deleteAccount(session: current)
        signOut()
    }

    /// Signed out here at once; the server ends the session afterwards, and
    /// the share key with it. Signing out never waits for the network.
    func signOut() {
        let ending = session
        SessionKeychain.clear()
        SessionKeychain.clearShareKey()
        if let ending { Plan.forget(ending.userID) }
        session = nil
        plan = nil
        paidUnconfirmed = false
        lastSynced = nil
        UserDefaults.standard.removeObject(forKey: lastSyncKey)
        if let ending { Task { await Supabase.endSession(ending) } }
    }

    /// A session with a usable access token, or `nil`.
    ///
    /// For callers that want the network *if* it's available and should quietly
    /// do without otherwise — AI categorisation, not sync. Signed out, a failed
    /// refresh and an expired refresh token all look the same from here on
    /// purpose: there is nothing for the caller to do differently.
    func currentSession() async -> Supabase.Session? {
        guard session != nil else { return nil }
        return try? await validSession()
    }

    /// Refreshes silently when the access token is close to expiry.
    private func validSession() async throws -> Supabase.Session {
        guard var current = session else { throw Supabase.Failure.notConfigured }
        if current.isExpired {
            current = try await Supabase.refresh(current)
            SessionKeychain.save(current)
            session = current
        }
        return current
    }

    /// Gives the Share Extension a share key for this session, so the share
    /// sheet can ask the model however long ago the app was opened
    /// (`SessionKeychain.ShareKey`). One request when there is none for this
    /// account or it is 30 days old, and none otherwise. A server without
    /// migration 0018 refuses, and the sheet asks only while the token it
    /// borrows is live, as before.
    private func ensureShareKey(_ current: Supabase.Session) async {
        if let held = SessionKeychain.loadShareKey(), held.userID == current.userID,
           held.issuedAt > .now.addingTimeInterval(-30 * 86_400) { return }
        guard Date.now >= shareKeyRetryAt else { return }
        guard let key = try? await Supabase.issueShareKey(session: current) else {
            shareKeyRetryAt = .now.addingTimeInterval(3600)
            return
        }
        // Signed out, or into another account, while it was being issued.
        guard session?.userID == current.userID else { return }
        SessionKeychain.saveShareKey(.init(key: key, userID: current.userID, issuedAt: .now))
    }

    // MARK: - Sync

    /// Push local changes, then pull remote ones.
    ///
    /// Conflict resolution is last-write-wins on `updatedAt`. That's the right
    /// trade for this data: a bookmark is small, edits are rare, and the cost of
    /// losing one manual re-categorisation is far below the complexity of
    /// merging field-by-field.
    func sync(context: ModelContext) async {
        guard Supabase.isConfigured, isSignedIn, !isSyncing else { return }
        isSyncing = true
        let syncStartedAt = Date.now
        defer { isSyncing = false }

        do {
            let session = try await validSession()
            await ensureShareKey(session)
            // The borks themselves always back up. Topics, quests and opens
            // live in tables a server may not have yet (migrations 0013–0017),
            // and until it does they sync nothing rather than stopping the
            // backup of everything else.
            try await unlessServerBehind("custom topics") {
                try await TaxonomySync.run(context: context, session: session)
            }
            try await push(context: context, session: session)
            let seen = try await pull(context: context, session: session)
            await refreshPlan(seen: seen, context: context, session: session)
            try await unlessServerBehind("side quests") {
                try await QuestSync.run(context: context, session: session)
            }
            try await unlessServerBehind("opens") {
                try await OpenSignalSync.run(context: context, session: session)
            }

            // Edits made while requests were in flight must be pushed next time.
            lastSynced = syncStartedAt
            UserDefaults.standard.set(lastSynced, forKey: lastSyncKey)
            lastError = nil
        } catch {
            // The raw text ("Expected 3 parts in JWT; got 1") is for the log;
            // the You tab and the share sheet show it as a person would say it.
            #if DEBUG
            Logger(subsystem: "com.jpwilson.borkmarkr", category: "sync")
                .error("Sync failed: \(String(describing: error), privacy: .public)")
            #endif
            // A cancelled sync still failed (callers like sharing wait on
            // it), so it keeps a message rather than PlainError's "".
            let message = PlainError.message(error, doing: "back up")
            lastError = message.isEmpty ? PlainError.message(nil, doing: "back up") : message
        }
    }

    // MARK: - Plan

    /// Asks what this account may hold and marks which saves wait. Any failure
    /// (no signal, a server without the function, a reply that makes no sense)
    /// keeps the last answer, and never fails the sync.
    func refreshPlan(seen: [String: Date], context: ModelContext, session asked: Supabase.Session) async {
        guard Date.now >= planRetryAt else { return }
        let before = planAnswers
        do {
            let answer = try Plan(json: await fetchPlan(asked))
            // Signed out, or into another account, while it was being asked.
            guard session?.userID == asked.userID, planAnswers == before else { return }
            adopt(answer)
            if paidUnconfirmed {
                Store.admitWaiting(in: context, limit: nil)
            } else {
                PlanSync.apply(answer, seen: seen, in: context)
            }
        } catch {
            if case Supabase.Failure.http(404, _) = error { planRetryAt = .now.addingTimeInterval(600) }
            Logger(subsystem: "com.jpwilson.borkmarkr", category: "sync")
                .notice("No plan from the server; keeping the last one")
        }
    }

    /// The server's answer, from a sync or from a purchase it has just recorded.
    func adopt(_ answer: Plan) {
        guard let session else { return }
        planAnswers += 1
        if plan != answer { plan = answer }
        answer.cache(for: session.userID)
    }

    /// Runs one optional part of sync; a server not yet migrated for it is
    /// logged and skipped (`Supabase.isSchemaBehind`). Any other failure
    /// still fails the sync, as before.
    private func unlessServerBehind(_ part: String, _ run: () async throws -> Void) async throws {
        do {
            try await run()
        } catch where Supabase.isSchemaBehind(error) {
            Logger(subsystem: "com.jpwilson.borkmarkr", category: "sync")
                .notice("Server not migrated for \(part, privacy: .public); skipped")
        }
    }

    /// Columns migration 0016 added to `bookmarks`. A server without them
    /// rejects a whole upsert that mentions them, so a push retries without
    /// them rather than not backing up at all.
    private static let provenanceColumns: Set<String> = [
        "filing_source", "tags_edited", "title_edited",
        "enrichment_version", "enrichment_attempts", "enrichment_attempted_at",
    ]

    /// Runs a sync and waits for it — including one already in flight.
    ///
    /// `sync` is fire-and-forget for foreground and sign-in, which is right
    /// for them: nothing there needs to know when the upload lands. Sharing
    /// does. A collection is a set of server rows, so every bork in it has to
    /// be on the server *before* the link is made, and a sync that foreground
    /// started a moment ago cannot be joined — only waited out, after which
    /// this runs its own. Returns the sync's error, if it had one, so the
    /// caller can say why the link was not made rather than making an empty
    /// one.
    func syncAndWait(context: ModelContext) async -> String? {
        let deadline = Date.now.addingTimeInterval(45)
        while isSyncing {
            guard Date.now < deadline else {
                return "Your backup is still running. Try again in a moment."
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        await sync(context: context)
        return lastError
    }

    private func push(context: ModelContext, session: Supabase.Session) async throws {
        // Unchanged, and safe in a way the old pull wasn't: both sides of this
        // comparison were stamped by *this* device's clock, so it can only
        // over-send (a row we already pushed), never under-send.
        let cutoff = lastSynced
        let all = (try? context.fetch(FetchDescriptor<Bookmark>())) ?? []
        let changed = PlanSync.toPush(all, since: cutoff)
        guard !changed.isEmpty else { return }

        // PostgREST rejects a bulk upsert whose rows don't share an identical
        // key set (PGRST102 "All object keys must match"). Assigning a nil
        // Optional to a dictionary subscript *removes* the key, so the old
        // per-row optional assignments made every mixed batch fail. Absent
        // values must be explicit nulls, never missing keys.
        func nullable(_ value: Any?) -> Any { value ?? NSNull() }
        let rows = changed.map { bookmark -> [String: Any] in
            [
                "id": bookmark.id,
                "owner_id": session.userID,
                "url": bookmark.urlString,
                "title": bookmark.title,
                "platform": bookmark.platformRaw,
                "kind": bookmark.kindRaw,
                "tags": bookmark.tags,
                "saved_at": SupabaseDate.string(from: bookmark.savedAt),
                "updated_at": SupabaseDate.string(from: bookmark.updatedAt),
                "author": nullable(bookmark.author),
                "category_id": nullable(bookmark.categoryID),
                "subcategory": nullable(bookmark.subcategory),
                "body_text": nullable(bookmark.text),
                "duration_seconds": nullable(bookmark.durationSeconds),
                "note_text": nullable(bookmark.noteText),
                "image_url": nullable(bookmark.imageURLString),
                "note_date": nullable(bookmark.noteDate.map(QuestSyncRecord.dayString)),
                "filing_source": nullable(bookmark.filingSource),
                "tags_edited": nullable(bookmark.tagsEdited),
                "title_edited": nullable(bookmark.titleEdited),
                "enrichment_version": nullable(bookmark.enrichmentVersion),
                "enrichment_attempts": nullable(bookmark.enrichmentAttempts),
                "enrichment_attempted_at": nullable(bookmark.previewFetchedAt.map { SupabaseDate.string(from: $0) }),
                "deleted_at": nullable(bookmark.deletedAt.map { SupabaseDate.string(from: $0) }),
            ]
        }

        // Chunked so a large first sync doesn't hit request size limits, and
        // encoded here on the main actor so only Sendable `Data` crosses over.
        for start in stride(from: 0, to: rows.count, by: 200) {
            let chunk = Array(rows[start..<min(start + 200, rows.count)])
            let json = try JSONSerialization.data(withJSONObject: chunk)
            do {
                try await Supabase.upsert(rowsJSON: json, into: "bookmarks",
                                          onConflict: "owner_id,id", session: session)
            } catch where Supabase.isSchemaBehind(error) {
                let trimmed = chunk.map { $0.filter { !Self.provenanceColumns.contains($0.key) } }
                try await Supabase.upsert(rowsJSON: JSONSerialization.data(withJSONObject: trimmed),
                                          into: "bookmarks", onConflict: "owner_id,id", session: session)
            }
        }
    }

    /// Read the **whole** library, every sync. Never a since-cursor.
    ///
    /// `updated_at` is stamped by whichever *client* wrote the row — there is no
    /// server clock in this design — so a row routinely reaches the server
    /// carrying a timestamp older than a cursor this device saved earlier: a
    /// phone that saved while offline and pushed later, a second device whose
    /// clock is a few seconds behind, or simply a phone save at 20:48Z followed
    /// by a web edit that advanced the cursor past it. `updated_at=gt.<cursor>`
    /// then hides that row from this device *permanently* — it is never newer
    /// than the cursor again — and two devices editing on the same day silently
    /// diverge. That is exactly what happened to a bork saved on the phone on
    /// 30 Aug; the web app reached the same conclusion first and now always
    /// pulls in full (`pull()` in `docs/index.html`).
    ///
    /// So: read everything, merge last-writer-wins, respect the tombstones. One
    /// request per thousand borks, on foreground, is the price of never losing
    /// one — and it is the cheap half of the sync anyway, since `push` still
    /// only uploads what changed.
    ///
    /// Returns every undeleted bork the server has, with when it first got it,
    /// for `PlanSync`.
    private func pull(context: ModelContext, session: Supabase.Session) async throws -> [String: Date] {
        // One fetch of what's already here rather than one per row. A full pull
        // visits every row every sync, and a predicate fetch each time is
        // thousands of SQLite round-trips on the main actor.
        var local: [String: Bookmark] = [:]
        for bookmark in (try? context.fetch(FetchDescriptor<Bookmark>())) ?? [] {
            local[bookmark.id] = bookmark
        }

        var seen: [String: Date] = [:]
        // A bork new to this phone waits if the library is full, until the
        // plan asked for after this pull says which ones really do.
        let limit = saveLimit

        for page in 0..<Self.pullPageLimit {
            let data = try await Supabase.fetchPage(
                from: "bookmarks", ownerID: session.userID,
                offset: page * Self.pullPageSize, limit: Self.pullPageSize, session: session
            )
            guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw Supabase.Failure.decoding }
            if rows.isEmpty { return seen }

            var live = limit == nil ? 0 : Store.liveCount(in: context)
            for row in rows {
                let isNew = (row["id"] as? String).map { local[$0] == nil } ?? false
                merge(row, into: context, local: &local)
                guard let id = row["id"] as? String, row["deleted_at"] as? String == nil else { continue }
                seen[id] = (row["arrived_at"] as? String).flatMap(SupabaseDate.parse) ?? .now
                guard isNew, let bookmark = local[id] else { continue }
                if SaveLimit.mustWait(liveCount: live, limit: limit) { bookmark.waitingSince = seen[id] } else { live += 1 }
            }
            // Save per page, so a pull that dies on page four keeps the first
            // three rather than starting over.
            try? context.save()

            if rows.count < Self.pullPageSize { return seen }
            await Task.yield()
        }
        throw Supabase.Failure.http(413, "Your library refresh is incomplete. Please retry.")
    }

    /// Fold one remote row into the local store: last-writer-wins on
    /// `updated_at`, tombstones included.
    ///
    /// A `deleted_at` row with no local copy is still inserted — soft-deleted,
    /// so it stays out of every view — because that is what stops a device that
    /// missed the delete from re-uploading the bork on its next push.
    private func merge(_ row: [String: Any], into context: ModelContext,
                       local: inout [String: Bookmark]) {
        guard
            let id = row["id"] as? String,
            let urlString = row["url"] as? String,
            let url = URL(string: urlString),
            let updatedRaw = row["updated_at"] as? String,
            let remoteUpdated = SupabaseDate.parse(updatedRaw)
        else { return }

        let existing = local[id]

        // Local wins if it's newer — the user is holding this device.
        if let existing, existing.updatedAt >= remoteUpdated { return }

        let target = existing ?? {
            let fresh = Bookmark(url: url, title: (row["title"] as? String) ?? "")
            context.insert(fresh)
            local[id] = fresh
            return fresh
        }()

        target.title = (row["title"] as? String) ?? target.title
        target.author = row["author"] as? String
        target.categoryID = row["category_id"] as? String
        target.subcategory = row["subcategory"] as? String
        target.tags = (row["tags"] as? [String]) ?? []
        target.text = row["body_text"] as? String
        target.durationSeconds = row["duration_seconds"] as? Int
        target.noteText = row["note_text"] as? String
        target.imageURLString = row["image_url"] as? String
        target.noteDate = (row["note_date"] as? String).flatMap(QuestSyncRecord.dayDate)
        // Only what the server actually sent. A server without migration 0016
        // has no such keys, and reading their absence as "none" would erase
        // who filed a bork and how far its enrichment got.
        if row.keys.contains("filing_source") { target.filingSource = row["filing_source"] as? String }
        if row.keys.contains("tags_edited") { target.tagsEdited = row["tags_edited"] as? Bool }
        if row.keys.contains("title_edited") { target.titleEdited = row["title_edited"] as? Bool }
        // Never lower: a copy that read less (an older app, another device)
        // must not send this save back to be read again and again.
        if row.keys.contains("enrichment_version") {
            target.enrichmentVersion = EnrichmentPolicy.merged(local: existing?.enrichmentVersion,
                                                               remote: row["enrichment_version"] as? Int)
        }
        if row.keys.contains("enrichment_attempts") { target.enrichmentAttempts = row["enrichment_attempts"] as? Int }
        if row.keys.contains("enrichment_attempted_at") {
            target.previewFetchedAt = (row["enrichment_attempted_at"] as? String).flatMap(SupabaseDate.parse)
        }
        if let savedRaw = row["saved_at"] as? String,
           let saved = SupabaseDate.parse(savedRaw) {
            target.savedAt = saved
        }
        if let deletedRaw = row["deleted_at"] as? String {
            target.deletedAt = SupabaseDate.parse(deletedRaw)
        } else {
            target.deletedAt = nil
        }
        target.updatedAt = remoteUpdated
        target.rebuildSearchBlob()
    }
}
