import AppKit
import Foundation
import WebKit

// Checking the expectation of a test in the replay browser: a behavioral assertion or a regional snapshot.

extension QARegressionWebKitDriver {
    func evaluate(_ assertion: QABehavioralAssertion, baseURL: String) async throws -> QARegressionCheckResult {
        guard !closed else { return .error("Replay browser session is closed.") }

        if let problem = Self.inputProblem(of: assertion) {
            return .error(problem)
        }

        let deadline = Date().addingTimeInterval(max(0, assertionTimeout))
        var lastResult: QARegressionCheckResult = .failed("Assertion did not pass.")

        while true {
            if Task.isCancelled { return .error("Replay was cancelled.") }
            let current = try await evaluateOnce(assertion, baseURL: baseURL)
            switch current {
            case .passed, .error:
                return current
            case .failed:
                lastResult = current
            }
            if Date() >= deadline {
                return lastResult
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Why `assertion` cannot be evaluated at all, or nil.
    private static func inputProblem(of assertion: QABehavioralAssertion) -> String? {
        if assertion.kind.needsLocator && assertion.locator.isEmpty {
            return "Assertion locator is missing."
        }
        if assertion.kind == .hasAttribute && assertion.attributeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Expected attribute name is missing."
        }
        if assertion.kind == .hasCount {
            let trimmed = assertion.expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let count = Int(trimmed), count >= 0 else {
                return "Expected element count must be a non-negative integer."
            }
        }
        return nil
    }

    private func evaluateOnce(_ assertion: QABehavioralAssertion, baseURL: String) async throws -> QARegressionCheckResult {
        switch assertion.kind {
        case .pageHasURL:
            return try await evaluatePageURL(assertion.expectedValue, baseURL: baseURL)
        case .pageHasTitle:
            return try await evaluatePageTitle(assertion.expectedValue)
        default:
            return try await evaluateElement(assertion)
        }
    }

    private func evaluatePageURL(_ expectedValue: String, baseURL: String) async throws -> QARegressionCheckResult {
        let info = try await invokeDriverScript(["op": "pageInfo"])
        guard info.status == "ok" else {
            return .error(info.message ?? "Could not read current page URL.")
        }
        let actual = info.url ?? session.webView.url?.absoluteString ?? ""
        let expectedRaw = expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedResolved = resolveExpectedURL(expectedRaw, baseURL: baseURL)
        if actual == expectedRaw || actual == expectedResolved
            || QARegressionApproval.normalizeTarget(actual) == QARegressionApproval.normalizeTarget(expectedResolved) {
            return .passed("Page URL matched \"\(actual)\".")
        }
        return .failed("Expected page URL \"\(expectedResolved)\", but got \"\(actual)\".")
    }

    private func evaluatePageTitle(_ expected: String) async throws -> QARegressionCheckResult {
        let info = try await invokeDriverScript(["op": "pageInfo"])
        guard info.status == "ok" else {
            return .error(info.message ?? "Could not read current page title.")
        }
        let actual = info.title ?? session.webView.title ?? ""
        if actual == expected || Self.normalizeWhitespace(actual) == Self.normalizeWhitespace(expected) {
            return .passed("Page title matched \"\(actual)\".")
        }
        return .failed("Expected page title \"\(expected)\", but got \"\(actual)\".")
    }

    private func evaluateElement(_ assertion: QABehavioralAssertion) async throws -> QARegressionCheckResult {
        var payload: [String: Any] = [
            "op": "assert",
            "assertionKind": assertion.kind.rawValue,
            "locator": Self.locatorPayload(assertion.locator),
            "expectedValue": assertion.expectedValue,
            "attributeName": assertion.attributeName
        ]
        if assertion.kind == .hasCount,
           let count = Int(assertion.expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
            payload["expectedCount"] = count
        }
        let response = try await invokeDriverScript(payload)
        let detail = response.message ?? assertion.summary
        switch response.status {
        case "passed": return .passed(detail)
        case "failed": return .failed(detail)
        default: return .error(detail)
        }
    }

    func captureRegion(_ region: QACaptureRegion, rendering: QARenderingSettings) async throws -> Data {
        guard !closed else { throw QARegressionReplayError.driverClosed }

        let bounds = session.webView.bounds
        let captureRect: CGRect
        switch region {
        case .clip(let x, let y, let width, let height):
            guard x >= 0, y >= 0, width > 0, height > 0 else {
                throw QARegressionReplayError.driverError("Capture clip region must have non-negative origin and positive size.")
            }
            let raw = CGRect(x: x, y: y, width: width, height: height)
            let clipped = raw.intersection(bounds)
            guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else {
                throw QARegressionReplayError.driverError("Capture clip region is outside the browser viewport.")
            }
            captureRect = clipped

        case .element(let locator):
            guard !locator.isEmpty else {
                throw QARegressionReplayError.missingLocator("Visual capture region")
            }
            let payload: [String: Any] = [
                "op": "measureElement",
                "locator": Self.locatorPayload(locator)
            ]
            let response = try await runTargetOperationWithRetry(payload: payload, locatorSummary: locator.summary)
            guard let x = response.x, let y = response.y,
                  let width = response.width, let height = response.height,
                  width > 0, height > 0 else {
                throw QARegressionReplayError.driverError("Captured element \(locator.summary) has zero size.")
            }
            let raw = CGRect(x: x, y: y, width: width, height: height)
            let clipped = raw.intersection(bounds)
            guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else {
                throw QARegressionReplayError.driverError("Captured element \(locator.summary) is outside the browser viewport.")
            }
            captureRect = clipped
        }

        return try await snapshotPNG(rect: captureRect, deviceScaleFactor: rendering.deviceScaleFactor)
    }

    private func snapshotPNG(rect: CGRect, deviceScaleFactor: Double) async throws -> Data {
        let web = session.webView
        let scale = max(0.25, deviceScaleFactor)
        let configuration = WKSnapshotConfiguration()
        configuration.rect = rect
        configuration.snapshotWidth = NSNumber(value: Double(rect.width) * scale)
        configuration.afterScreenUpdates = true

        let image = try await web.takeSnapshot(configuration: configuration)
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let rawPNG = bitmap.representation(using: .png, properties: [:]) else {
            throw QARegressionReplayError.driverError("Could not encode browser snapshot as PNG.")
        }

        let targetWidth = max(1, Int((Double(rect.width) * scale).rounded()))
        let targetHeight = max(1, Int((Double(rect.height) * scale).rounded()))
        if let size = QAVisualDiff.imageSize(of: rawPNG),
           size.width == targetWidth,
           size.height == targetHeight,
           let normalized = QAVisualDiff.normalizePNG(rawPNG) {
            return normalized
        }
        if let resized = QAVisualDiff.resizeNormalizedPNG(rawPNG, width: targetWidth, height: targetHeight) {
            return resized
        }
        guard let normalized = QAVisualDiff.normalizePNG(rawPNG) else {
            throw QARegressionReplayError.driverError("Could not normalize captured snapshot PNG.")
        }
        return normalized
    }

    private func resolveExpectedURL(_ expected: String, baseURL: String) -> String {
        guard !expected.isEmpty else { return expected }
        if let base = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
           let resolved = URL(string: expected, relativeTo: base)?.absoluteURL {
            return resolved.absoluteString
        }
        return expected
    }

    private static func normalizeWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
