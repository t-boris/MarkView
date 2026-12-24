import Foundation
import XCTest
@testable import MarkViewCore

/// What the registry must say about a key besides its name; `defaultText` is the default as `String(describing:)` shows it.
struct SettingsKeyShape {
    let scope: SettingsScope
    let type: String
    let defaultText: String

    init(_ scope: SettingsScope, _ type: String, default defaultText: String) {
        self.scope = scope
        self.type = type
        self.defaultText = defaultText
    }
}

/// Checks the table row by row and remembers which registry patterns the rows stand for.
struct SettingsKeyTable {
    /// The registry literal each row stands for.
    private(set) var patterns: [String] = []
    private var seenNames: [String: String] = [:]

    /// One row. `pattern` is the registry literal this row stands for (the name itself for a key that is not a family).
    mutating func row<V: SettingsValue>(_ old: String, _ key: SettingsKey<V>, _ shape: SettingsKeyShape,
                                        sample: V, pattern: String? = nil) {
        checkDescriptor(of: key, named: old, shape: shape)
        if let other = seenNames[old] { XCTFail("\(old) is the name of two keys (also \(other))") }
        seenNames[old] = String(describing: V.self)
        patterns.append(pattern ?? old)
        XCTAssertTrue(matches(old, pattern ?? old), "\(old) does not match its pattern \(pattern ?? old)")
        checkStorage(of: key, named: old, sample: sample)
    }

    private func checkDescriptor<V: SettingsValue>(of key: SettingsKey<V>, named old: String, shape: SettingsKeyShape) {
        let shown = key.erased
        XCTAssertTrue(shown.name == old, "name: \(old) is now \(shown.name)")
        XCTAssertTrue(shown.scope == shape.scope, "scope of \(old): \(shown.scope) instead of \(shape.scope)")
        XCTAssertTrue(shown.valueType == shape.type, "type of \(old): \(shown.valueType) instead of \(shape.type)")
        let defaultText = String(describing: key.defaultValue)
        XCTAssertTrue(defaultText == shape.defaultText, "default of \(old): \(defaultText) instead of \(shape.defaultText)")
    }

    /// The key against a preferences suite of its own: what is read and written is what sits under the old name.
    private func checkStorage<V: SettingsValue>(of key: SettingsKey<V>, named old: String, sample: V) {
        let suite = "settings-key-table-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            XCTFail("no preferences suite for \(old)")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults)
        XCTAssertTrue(same(settings.stored(key), nil) && same(settings.value(key), key.defaultValue),
                      "nothing stored: the default applies for \(old)")
        // A value an earlier build wrote under the old name.
        defaults.set(sample, forKey: old)
        XCTAssertTrue(same(settings.value(key), sample), "a value stored under \(old) by an earlier build is read through the key")
        defaults.removeObject(forKey: old)
        // A value written through the key lands under the old name.
        settings.set(sample, for: key)
        XCTAssertTrue(same(defaults.object(forKey: old), sample), "a value written through the key lands under \(old)")
        settings.remove(key)
        XCTAssertTrue(defaults.object(forKey: old) == nil, "removing the key removes \(old)")
    }

    private func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let a = a as? NSObject, let b = b as? NSObject else { return a == nil && b == nil }
        return a.isEqual(b)
    }

    /// A glob where `*` stands for the part a family fills in (an assistant id, a project token, a path).
    private func matches(_ name: String, _ pattern: String) -> Bool {
        let parts = pattern.components(separatedBy: "*")
        guard parts.count > 1, let head = parts.first, let tail = parts.last else { return name == pattern }
        guard name.hasPrefix(head), name.hasSuffix(tail), name.count >= parts.joined().count else { return false }
        var rest = Substring(name.dropFirst(head.count))
        for middle in parts.dropFirst().dropLast() {
            guard let found = rest.range(of: middle) else { return false }
            rest = rest[found.upperBound...]
        }
        return true
    }
}
