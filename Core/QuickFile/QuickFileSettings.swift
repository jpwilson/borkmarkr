import Foundation

/// What Quick File remembers, kept in the App Group's defaults so a choice
/// made in the app reaches the Share Extension.
///
/// The You page's toggle binds straight to the key:
/// `@AppStorage(QuickFileSettings.askAfterShareKey, store: QuickFileSettings.store) var ask = true`.
enum QuickFileSettings {
    static let askAfterShareKey = "quickFile.askAfterShare"

    static var store: UserDefaults? { UserDefaults(suiteName: Store.appGroupID) }

    /// "Ask where it goes after sharing". On unless turned off: off brings
    /// back the one-tap share that saves and leaves.
    static var askAfterShare: Bool {
        get { store?.object(forKey: askAfterShareKey) as? Bool ?? true }
        set { store?.set(newValue, forKey: askAfterShareKey) }
    }
}
