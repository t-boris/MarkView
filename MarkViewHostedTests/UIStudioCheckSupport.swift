import XCTest
@testable import MarkView

/// How the split UI Studio scenarios report a failed check, and the frame readers they share.
protocol StudioFailureChecking {}

extension StudioFailureChecking {
    func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if !condition { XCTFail("\(name): \(detail())") }
    }
}

@MainActor protocol StudioAssertionChecking {}

extension StudioAssertionChecking {
    func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        XCTAssertTrue(condition, name + " " + detail())
    }
}

func studioJSON(_ text: String) -> StudioJSON { StudioJSON(text: text) ?? .null }

func studioFrameTexts(_ frames: [StudioChannelFrame]) -> [String] {
    frames.compactMap { if case .text(let text) = $0 { return text }; return nil }
}
