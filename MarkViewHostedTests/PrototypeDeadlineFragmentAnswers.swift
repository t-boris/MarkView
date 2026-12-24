import Foundation
import XCTest
@testable import MarkView

/// The fragment variants: whole answers come back cut off, and the parts that follow are served piece by piece.
extension PrototypeAssistantFixture {
    /// Nil when the request is answered like in any other variant.
    static func fragmentAnswer(_ request: Request, variant: String) async throws -> Result? {
        if let range = request.label.range(of: ":part:") {
            return try await partAnswer(request, range: range, variant: variant)
        }
        if request.label.hasPrefix("prototype:foundation:") || request.label == "prototype:screen:orders"
            || request.label == "prototype:component:src-index-html" {
            throw try failure("the answer was cut off before its JSON ended (261514 characters after 3 continuation turns)")
        }
        return nil
    }

    private static func partAnswer(_ request: Request, range: Range<String.Index>, variant: String) async throws -> Result {
        let path = String(request.label[range.upperBound...].split(separator: ":")[0])
        if request.label.hasPrefix("prototype:foundation:shell:part:"), request.label.hasSuffix(":1") {
            try await audit.shellFilePart()
        }
        let line = String(request.prompt.split(separator: "\n").last ?? "")
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String])
        let prefix = try XCTUnwrap(saved["content"])
        let whole = try XCTUnwrap(fragmentFiles[path])
        XCTAssertTrue(saved["path"] == path && whole.hasPrefix(prefix), "Every part receives the exact saved prefix.")
        XCTAssertTrue(request.jsonSchema?["required"] as? [String] == ["content", "done"])
        try failFragment(path: path, prefix: prefix, variant: variant)
        let rest = String(whole.dropFirst(prefix.count))
        let content = String(rest.prefix(4_096))
        let fragment: [String: Any] = ["content": content, "done": rest.count <= 4_096]
        return try Result(text: "", structured: fragment, inputTokens: 1, outputTokens: 1, costUSD: nil)
    }

    private static func failFragment(path: String, prefix: String, variant: String) throws {
        if path == "data.js", !prefix.isEmpty {
            if variant == "fragments-fail" { throw try failure("fixture: fragment failed") }
            if variant == "fragments-cancel" { throw CancellationError() }
        }
    }
}
