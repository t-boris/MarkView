import MarkViewCore
import SwiftUI
import XCTest
@testable import MarkView

/// The `UserDefaults` suites a test made, removed together when it ends.
final class ThemeTestDefaults {
    private var names: [String] = []

    /// A new, empty suite with a name starting with `prefix`.
    func make(_ prefix: String) -> UserDefaults {
        let name = "\(prefix)-\(UUID().uuidString)"
        names.append(name)
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func removeAll() {
        for name in names { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
    }
}
