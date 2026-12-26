import Foundation

/// Title of a workspace window: "my-project — MarkView 2.18.0", or "MarkView 2.18.0" without
/// a folder (issue #25). Foundation only, so tools/tests/window-title-tests.sh compiles it alone.
enum WindowTitle {
    /// Parts that are empty are left out, so there is never a double or dangling separator.
    static func text(version: String, folderName: String?) -> String {
        var title = "MarkView"
        if !version.isEmpty { title += " " + version }
        if let folderName, !folderName.isEmpty { title = folderName + " — " + title }
        return title
    }

    /// The folder as Finder names it (localized, volume name for "/"), else its last path component.
    static func folderName(of url: URL) -> String {
        let displayName = FileManager.default.displayName(atPath: url.path)
        return displayName.isEmpty ? url.lastPathComponent : displayName
    }
}
