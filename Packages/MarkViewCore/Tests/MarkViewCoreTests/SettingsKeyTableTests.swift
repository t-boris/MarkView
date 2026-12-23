import Foundation
import XCTest
@testable import MarkViewCore

// AR-18: every persisted setting has a typed key in the registry (`Setting`), and the name of every key is the name an earlier build
// of the app wrote. The person's preferences file is the contract: a key that changes name loses what the person chose.
//
// The table below is written from the keys the app used before the registry existed (the old constants and the string literals
// passed to UserDefaults, @AppStorage and @WindowStorage), one row each:
//   - the old name, the descriptor the registry must give it (scope, value type, default), and a sample value;
//   - behavior: a value an earlier build left under the old name is read through the key; a value written through the key lands
//     under the old name; with nothing stored the key's default applies.
// A family of keys (one per assistant, per project, per folder) has a row for an instance and the pattern it stands for.
//
// Completeness: every key literal in SettingsKeys.swift must be a row's pattern, so a key added without a row fails here.
final class SettingsKeyTableTests: XCTestCase {
    func testPersistedKeyCompatibility() throws {
        var table = SettingsKeyTable()
        addAssistantRows(to: &table)
        addUsageAndDictationRows(to: &table)
        addGitHubAndBrowserRows(to: &table)
        addAppearanceRows(to: &table)
        addWorkspaceRows(to: &table)
        addPerProjectRows(to: &table)
        addQAAndRemoteRows(to: &table)
        addWindowLayoutRows(to: &table)
        addWindowPanelRows(to: &table)
        try checkRegistryAgrees(with: table)
    }

    /// The registry source and the table name the same keys.
    private func checkRegistryAgrees(with table: SettingsKeyTable) throws {
        let literals = try registryKeyLiterals()
        XCTAssertGreaterThanOrEqual(literals.count, 60, "the registry source was read (\(literals.count) key literals)")
        for literal in literals where !table.patterns.contains(literal) {
            XCTFail("the registry has a key named \(literal) that this table has no row for")
        }
        for pattern in Set(table.patterns) where !literals.contains(pattern) {
            XCTFail("this table has a row for \(pattern), which the registry no longer has")
        }
    }

    /// The names written in SettingsKeys.swift, with `*` where an interpolation fills in a family's part.
    private func registryKeyLiterals() throws -> [String] {
        let registry = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/MarkViewCore/SettingsKeys.swift").standardizedFileURL
        let source = try String(contentsOf: registry, encoding: .utf8)
        let marker = try NSRegularExpression(pattern: #"SettingsKey(?:<[^>]*>)?\("((?:[^"\\]|\\.)*)""#)
        return marker.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: source) else { return nil }
            var text = String(source[range])
            while let open = text.range(of: #"\("#), let close = text[open.upperBound...].firstIndex(of: ")") {
                text.replaceSubrange(open.lowerBound...close, with: "*")
            }
            return text
        }
    }
}
