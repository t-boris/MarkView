import XCTest
@testable import MarkView

extension ThemeWebSuite {
    /// Classic equals the page before themes.
    func checkClassicEqualsBefore(fixturePath: String?) {
        if let fixturePath, let data = FileManager.default.contents(atPath: fixturePath),
           let fixture = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] {
            compareClassicEditor(with: fixture)
            compareClassicCodeView(with: fixture)
        } else {
            print("info no fixture given: the comparison with the page before themes is skipped")
        }
    }

    private func compareClassicEditor(with fixture: [String: [String: Any]]) {
        let fresh = loadEditor()
        for look in looks where look.classic {
            setLook(fresh, look)
            let now = samples(fresh)
            let found = ColourComparison(expected: fixture[look.id] ?? [:], actual: now)
            check(found.different.isEmpty && found.compared > 100, "\(look.id): \(found.compared) sampled colours equal the page before themes", found.different.prefix(12).joined(separator: "; "))
        }
    }

    private func compareClassicCodeView(with fixture: [String: [String: Any]]) {
        let freshCode = loadCodeView()
        for look in looks where look.classic {
            setLook(freshCode, look)
            let now = codeSamples(freshCode)
            let found = ColourComparison(expected: fixture["code:" + look.id] ?? [:], actual: now)
            check(found.different.isEmpty && found.compared >= 20, "\(look.id): \(found.compared) code-view colours equal the page before themes", found.different.prefix(12).joined(separator: "; "))
        }
    }
}

/// How the sampled colours of one appearance differ from the ones recorded for it.
private struct ColourComparison {
    private(set) var different: [String] = []
    private(set) var compared = 0

    init(expected fixture: [String: Any], actual now: [String: [String: String]]) {
        for (name, expected) in fixture {
            guard let expectedProps = expected as? [String: String] else { continue }   // the element did not exist then
            guard let actual = now[name] else { different.append("\(name): element missing"); continue }
            compare(expectedProps, with: actual, of: name)
        }
    }

    private mutating func compare(_ expectedProps: [String: String], with actual: [String: String], of name: String) {
        for (prop, value) in expectedProps {
            compared += 1
            if actual[prop] != value { different.append("\(name).\(prop): \(value) → \(actual[prop] ?? "nil")") }
        }
    }
}
