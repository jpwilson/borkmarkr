import Foundation
import SwiftData

/// Puts the server's answer about which saves are live (`Plan.liveIDs`) onto
/// the phone's own `waitingSince`, which every list and count filters by.
@MainActor
enum PlanSync {
    /// `seen` is every undeleted bork the pull just before the answer brought,
    /// with when the server first had it. Only those are marked: one saved
    /// here since isn't in the answer, and keeps the guess it was saved with.
    ///
    /// Never `touch()`: waiting is not an edit, and a restamp would upload the
    /// row and beat a real change made on another device.
    static func apply(_ plan: Plan, seen: [String: Date], in context: ModelContext) {
        if let liveIDs = plan.liveIDs, plan.saveLimit != nil {
            let live = Set(liveIDs)
            let all = (try? context.fetch(FetchDescriptor<Bookmark>(
                predicate: #Predicate { $0.deletedAt == nil }))) ?? []
            for bookmark in all {
                guard let arrived = seen[bookmark.id] else { continue }
                if live.contains(bookmark.id) {
                    if bookmark.isWaiting { bookmark.waitingSince = nil }
                } else if !bookmark.isWaiting {
                    bookmark.waitingSince = arrived
                }
            }
            if context.hasChanges { try? context.save() }
        }
        // No limit: everything in. With one, a bork deleted here while the
        // answer was on its way has already made room.
        Store.admitWaiting(in: context, limit: plan.saveLimit)
    }

    /// What to upload: everything changed since `cutoff`, waiting borks too —
    /// waiting is no reason not to be backed up. Live ones first and oldest
    /// first, because the server fills the limit in the order they arrive.
    static func toPush(_ all: [Bookmark], since cutoff: Date?) -> [Bookmark] {
        all.filter { cutoff == nil || $0.updatedAt > cutoff! }
            .sorted {
                $0.isWaiting == $1.isWaiting
                    ? ($0.waitingSince ?? $0.savedAt) < ($1.waitingSince ?? $1.savedAt)
                    : !$0.isWaiting
            }
    }
}
