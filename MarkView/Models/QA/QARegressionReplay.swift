import AppKit
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif
import WebKit

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// Deterministic pre-export replay engine, testable command-runner and browser-driver abstractions, and
// MarkView's WebKit driver that enforces setup execution, per-run production approval, strict locator
// ambiguity checks, and behavioral or regional visual verification before export unlocks.

// MARK: - Command runner abstractions

struct QARegressionCommandResult: Equatable, Sendable {
    var exitCode: Int32
    var stdout: String
    var stderr: String
    var timedOut: Bool = false

    /// Bounded combined output excerpt suitable for UI status and diagnostics.
    var combinedOutput: String {
        var parts: [String] = []
        if timedOut {
            parts.append("Setup command timed out.")
        }
        let out = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !out.isEmpty { parts.append(out) }
        if !err.isEmpty { parts.append(err) }
        let joined = parts.joined(separator: "\n")
        let limit = 2000
        guard joined.count > limit else { return joined }
        return String(joined.prefix(limit / 2)) + "\n[… output omitted]\n" + String(joined.suffix(limit / 2))
    }
}

protocol QARegressionCommandRunner: Sendable {
    func run(
        command: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> QARegressionCommandResult
}

struct QASubprocessCommandRunner: QARegressionCommandRunner {
    func run(
        command: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> QARegressionCommandResult {
        #if canImport(MarkViewCore)
        let spec = SubprocessSpec(
            executable: "/bin/sh",
            arguments: ["-lc", command],
            cwd: workingDirectory,
            environment: environment.isEmpty ? nil : environment,
            stdin: nil,
            timeout: max(1, timeout)
        )
        let result = await Subprocess.run(spec)
        return QARegressionCommandResult(
            exitCode: result.exitCode,
            stdout: result.stdout,
            stderr: result.stderr,
            timedOut: result.timedOut
        )
        #else
        throw QARegressionReplayError.setupCommandUnavailable
        #endif
    }
}

// MARK: - Browser driver abstractions

enum QARegressionCheckResult: Equatable, Sendable {
    case passed(String)
    case failed(String)
    case error(String)
}

protocol QARegressionBrowserDriver: Sendable {
    var backendName: String { get }
    func configure(rendering: QARenderingSettings, faults: [QAFault]) async throws
    func perform(_ step: QARecordedStep, baseURL: String, environment: [String: String]) async throws
    func evaluate(_ assertion: QABehavioralAssertion, baseURL: String) async throws -> QARegressionCheckResult
    func captureRegion(_ region: QACaptureRegion, rendering: QARenderingSettings) async throws -> Data
    func close() async
}

protocol QARegressionBrowserDriverFactory: Sendable {
    func makeDriver() async throws -> any QARegressionBrowserDriver
}

enum QARegressionReplayError: Error, LocalizedError, Equatable, Sendable {
    case driverClosed
    case missingLocator(String)
    case missingEnvironmentVariable(String)
    case invalidURL(String)
    case locatorNotFound(String)
    case ambiguousLocator(String)
    case unsupportedStep(String)
    case driverError(String)
    case setupCommandUnavailable

    var errorDescription: String? {
        switch self {
        case .driverClosed:
            return "Replay browser session is closed."
        case .missingLocator(let step):
            return "Step \"\(step)\" is missing a target locator."
        case .missingEnvironmentVariable(let message):
            return message
        case .invalidURL(let raw):
            return "\"\(raw)\" is not a valid URL."
        case .locatorNotFound(let message):
            return message
        case .ambiguousLocator(let message):
            return message
        case .unsupportedStep(let message):
            return message
        case .driverError(let message):
            return message
        case .setupCommandUnavailable:
            return "Subprocess runner is unavailable in this build configuration."
        }
    }
}

// MARK: - MarkView WebKit browser driver

@MainActor
final class QARegressionWebKitDriver: QARegressionBrowserDriver {
    nonisolated var backendName: String { "MarkView WebKit" }

    var actionTimeout: TimeInterval = 3.0
    var assertionTimeout: TimeInterval = 1.0

    private let session: BrowserSession
    private let window: NSWindow
    private var animationsDisabledInstalled = false
    private var closed = false

    init() {
        session = BrowserSession(url: nil, dataStore: .nonPersistent(), extraHandlers: [], prompts: QAPlayerPrompts())
        let size = NSSize(width: 1280, height: 800)
        window = QAWebWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.transient, .ignoresCycle, .stationary]
        let web = session.webView
        web.frame = NSRect(origin: .zero, size: size)
        web.autoresizingMask = [.width, .height]
        window.contentView = web
        window.orderBack(nil)
    }

    func configure(rendering: QARenderingSettings, faults: [QAFault]) async throws {
        guard !closed else { throw QARegressionReplayError.driverClosed }

        let size = NSSize(width: max(100, rendering.viewportWidth), height: max(100, rendering.viewportHeight))
        window.setFrame(NSRect(x: -30000, y: -30000, width: size.width, height: size.height), display: false)
        session.webView.frame = NSRect(origin: .zero, size: size)
        window.appearance = NSAppearance(named: rendering.colorScheme == "dark" ? .darkAqua : .aqua)

        let controller = session.webView.configuration.userContentController
        if rendering.animations == "disabled" && !animationsDisabledInstalled {
            animationsDisabledInstalled = true
            controller.addUserScript(WKUserScript(
                source: Self.disableAnimationsScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false,
                in: .page
            ))
            if session.webView.url != nil {
                _ = try? await session.webView.callAsyncJavaScript(
                    Self.disableAnimationsScript,
                    arguments: [:],
                    in: nil,
                    contentWorld: .page
                )
            }
        }

        if !faults.isEmpty {
            guard let source = QAWebActor.faultScript(faults) else {
                throw QARegressionReplayError.driverError("Network fault rules could not be encoded.")
            }
            controller.addUserScript(WKUserScript(
                source: source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .page
            ))
            if session.webView.url != nil {
                _ = try? await session.webView.callAsyncJavaScript(source, arguments: [:], in: nil, contentWorld: .page)
            }
        }
    }

    func perform(_ step: QARecordedStep, baseURL: String, environment: [String: String]) async throws {
        guard !closed else { throw QARegressionReplayError.driverClosed }

        switch step.kind {
        case .navigate:
            let url = try resolveURL(step.value, baseURL: baseURL)
            session.load(url)
            await BrowserAgentExecutor.settle(session, started: true)
            if let loadError = session.loadError {
                throw QARegressionReplayError.driverError("Could not load \(url.absoluteString): \(loadError)")
            }

        case .click:
            guard let locator = step.locator, !locator.isEmpty else {
                throw QARegressionReplayError.missingLocator(step.actionSummary)
            }
            try await performClick(locator: locator, allowHiddenFileInput: step.valueKind == .fileUpload)

        case .fill:
            guard let locator = step.locator, !locator.isEmpty else {
                throw QARegressionReplayError.missingLocator(step.actionSummary)
            }
            switch step.valueKind {
            case .plain:
                try await performFill(locator: locator, value: step.value)
            case .envVar:
                let envName = (step.envVarName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !envName.isEmpty else {
                    throw QARegressionReplayError.missingEnvironmentVariable("Step \"\(step.actionSummary)\" is missing an environment variable name.")
                }
                guard let resolvedValue = environment[envName], !resolvedValue.isEmpty else {
                    throw QARegressionReplayError.missingEnvironmentVariable("Environment variable \(envName) is not set.")
                }
                try await performFill(locator: locator, value: resolvedValue)
            case .fileUpload:
                try await performClick(locator: locator, allowHiddenFileInput: true)
            }

        case .select:
            guard let locator = step.locator, !locator.isEmpty else {
                throw QARegressionReplayError.missingLocator(step.actionSummary)
            }
            let payload: [String: Any] = [
                "op": "select",
                "locator": Self.locatorPayload(locator),
                "value": step.value
            ]
            _ = try await runTargetOperationWithRetry(payload: payload, locatorSummary: locator.summary)
            await BrowserAgentExecutor.settle(session, started: false)

        case .key:
            let key = step.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                throw QARegressionReplayError.driverError("Key step is missing a key name.")
            }
            let reply = await BrowserAgentExecutor.run("browser_press_key", ["key": key], in: session)
            if reply.isError {
                throw QARegressionReplayError.driverError(reply.text)
            }

        case .scroll:
            let sign: Double = step.direction.lowercased() == "up" ? -1.0 : 1.0
            let pixels = step.amount > 0 ? Double(step.amount) : 0.0
            let response = try await invokeDriverScript([
                "op": "scroll",
                "sign": sign,
                "pixels": pixels
            ])
            if response.status != "ok" {
                throw QARegressionReplayError.driverError(response.message ?? "Scroll failed.")
            }

        case .wait:
            let ms = min(max(step.amount, 0), 30_000)
            try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)

        case .inspect, .http:
            throw QARegressionReplayError.unsupportedStep("Step kind \"\(step.kind.rawValue)\" is not supported in browser regression replay.")
        }
    }

    func evaluate(_ assertion: QABehavioralAssertion, baseURL: String) async throws -> QARegressionCheckResult {
        guard !closed else { return .error("Replay browser session is closed.") }

        if assertion.kind.needsLocator && assertion.locator.isEmpty {
            return .error("Assertion locator is missing.")
        }
        if assertion.kind == .hasAttribute && assertion.attributeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .error("Expected attribute name is missing.")
        }
        if assertion.kind == .hasCount {
            let trimmed = assertion.expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let count = Int(trimmed), count >= 0 else {
                return .error("Expected element count must be a non-negative integer.")
            }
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

    func close() async {
        guard !closed else { return }
        closed = true
        session.close()
        let web = session.webView
        web.navigationDelegate = nil
        web.uiDelegate = nil
        window.contentView = nil
        window.close()
    }

    // MARK: - Driver helpers

    private func performClick(locator: QALocatorSpec, allowHiddenFileInput: Bool) async throws {
        let locatePayload: [String: Any] = [
            "op": "locateForClick",
            "locator": Self.locatorPayload(locator),
            "allowHiddenFileInput": allowHiddenFileInput
        ]
        let located = try await runTargetOperationWithRetry(payload: locatePayload, locatorSummary: locator.summary)
        let web = session.webView
        if located.hit == true, let x = located.x, let y = located.y, let activeWindow = web.window {
            let location = Self.windowPoint(CGPoint(x: x, y: y), in: web)
            for eventType in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: eventType,
                    location: location,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: activeWindow.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: eventType == .mouseMoved ? 0 : 1,
                    pressure: eventType == .leftMouseDown ? 1 : 0
                ) else { continue }
                switch eventType {
                case .mouseMoved: web.mouseMoved(with: event)
                case .leftMouseDown: web.mouseDown(with: event)
                default: web.mouseUp(with: event)
                }
            }
        } else {
            let clickPayload: [String: Any] = [
                "op": "click",
                "locator": Self.locatorPayload(locator),
                "allowHiddenFileInput": allowHiddenFileInput
            ]
            _ = try await runTargetOperationWithRetry(payload: clickPayload, locatorSummary: locator.summary)
        }
        await BrowserAgentExecutor.settle(session, started: false)
    }

    private func performFill(locator: QALocatorSpec, value: String) async throws {
        let payload: [String: Any] = [
            "op": "fill",
            "locator": Self.locatorPayload(locator),
            "value": value
        ]
        _ = try await runTargetOperationWithRetry(payload: payload, locatorSummary: locator.summary)
    }

    private func evaluateOnce(_ assertion: QABehavioralAssertion, baseURL: String) async throws -> QARegressionCheckResult {
        switch assertion.kind {
        case .pageHasURL:
            let info = try await invokeDriverScript(["op": "pageInfo"])
            guard info.status == "ok" else {
                return .error(info.message ?? "Could not read current page URL.")
            }
            let actual = info.url ?? session.webView.url?.absoluteString ?? ""
            let expectedRaw = assertion.expectedValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let expectedResolved = resolveExpectedURL(expectedRaw, baseURL: baseURL)
            if actual == expectedRaw || actual == expectedResolved
                || QARegressionApproval.normalizeTarget(actual) == QARegressionApproval.normalizeTarget(expectedResolved) {
                return .passed("Page URL matched \"\(actual)\".")
            }
            return .failed("Expected page URL \"\(expectedResolved)\", but got \"\(actual)\".")

        case .pageHasTitle:
            let info = try await invokeDriverScript(["op": "pageInfo"])
            guard info.status == "ok" else {
                return .error(info.message ?? "Could not read current page title.")
            }
            let actual = info.title ?? session.webView.title ?? ""
            let expected = assertion.expectedValue
            if actual == expected || Self.normalizeWhitespace(actual) == Self.normalizeWhitespace(expected) {
                return .passed("Page title matched \"\(actual)\".")
            }
            return .failed("Expected page title \"\(expected)\", but got \"\(actual)\".")

        default:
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
    }

    private func runTargetOperationWithRetry(
        payload: [String: Any],
        locatorSummary: String
    ) async throws -> DriverJSResponse {
        let deadline = Date().addingTimeInterval(max(0, actionTimeout))
        while true {
            if Task.isCancelled { throw CancellationError() }
            let response = try await invokeDriverScript(payload)
            switch response.status {
            case "ok":
                return response
            case "ambiguous":
                throw QARegressionReplayError.ambiguousLocator(
                    response.message ?? "Ambiguous locator (\(locatorSummary)): matched multiple visible elements."
                )
            case "not_found":
                if Date() >= deadline {
                    throw QARegressionReplayError.locatorNotFound(
                        response.message ?? "Locator matched 0 visible elements (\(locatorSummary))."
                    )
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            default:
                throw QARegressionReplayError.driverError(response.message ?? "Browser operation failed.")
            }
        }
    }

    private func invokeDriverScript(_ payload: [String: Any]) async throws -> DriverJSResponse {
        guard !closed else { throw QARegressionReplayError.driverClosed }
        let rawResult: Any?
        do {
            rawResult = try await session.webView.callAsyncJavaScript(
                Self.driverScript,
                arguments: ["args": payload],
                in: nil,
                contentWorld: .page
            )
        } catch {
            let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
            throw QARegressionReplayError.driverError("JavaScript execution failed: \(message)")
        }

        guard let jsonString = rawResult as? String, let data = jsonString.data(using: .utf8) else {
            throw QARegressionReplayError.driverError("Browser script returned an unexpected result.")
        }
        do {
            return try JSONDecoder().decode(DriverJSResponse.self, from: data)
        } catch {
            throw QARegressionReplayError.driverError("Could not decode browser script response: \(error.localizedDescription)")
        }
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

    private func resolveURL(_ raw: String, baseURL: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw QARegressionReplayError.invalidURL(raw) }
        if let base = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
           let resolved = URL(string: trimmed, relativeTo: base)?.absoluteURL,
           let scheme = resolved.scheme?.lowercased(),
           ["http", "https", "file", "about"].contains(scheme) {
            return resolved
        }
        if let direct = BrowserAddress.url(from: trimmed) ?? URL(string: trimmed),
           let scheme = direct.scheme?.lowercased(),
           ["http", "https", "file", "about"].contains(scheme) {
            return direct
        }
        throw QARegressionReplayError.invalidURL(raw)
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

    private static func windowPoint(_ point: CGPoint, in web: WKWebView) -> CGPoint {
        let scale = web.pageZoom * web.magnification
        var local = CGPoint(x: point.x * scale, y: point.y * scale)
        if !web.isFlipped {
            local.y = web.bounds.height - local.y
        }
        return web.convert(local, to: nil)
    }

    private static func locatorPayload(_ locator: QALocatorSpec) -> [String: Any] {
        var dict: [String: Any] = [
            "strategy": locator.strategy.rawValue,
            "value": locator.value,
            "role": locator.role,
            "attribute": locator.attribute,
            "exact": locator.exact
        ]
        if let nth = locator.nth {
            dict["nth"] = nth
        }
        if let frameSelector = locator.frameSelector, !frameSelector.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            dict["frameSelector"] = frameSelector
        }
        return dict
    }

    private struct DriverJSResponse: Decodable {
        var status: String
        var message: String?
        var x: Double?
        var y: Double?
        var width: Double?
        var height: Double?
        var hit: Bool?
        var fileInput: Bool?
        var url: String?
        var title: String?
    }

    private static let disableAnimationsScript = #"""
    (function () {
      function apply() {
        if (document.getElementById('__mv_qa_disable_animations')) return;
        var root = document.head || document.documentElement;
        if (!root) return;
        var style = document.createElement('style');
        style.id = '__mv_qa_disable_animations';
        style.textContent = '*, *::before, *::after { animation-duration: 0s !important; animation-delay: 0s !important; transition-duration: 0s !important; transition-delay: 0s !important; scroll-behavior: auto !important; caret-color: transparent !important; }';
        root.appendChild(style);
      }
      if (document.documentElement) apply();
      document.addEventListener('DOMContentLoaded', apply, { once: true });
    })();
    """#

    private static let driverScript = #"""
    const op = args && args.op;
    if (op === 'pageInfo') {
      return JSON.stringify({ status: 'ok', url: window.location.href, title: document.title || '' });
    }
    if (op === 'scroll') {
      const sign = Number(args.sign) < 0 ? -1 : 1;
      const pixels = Number(args.pixels) || 0;
      const delta = (pixels > 0 ? pixels : Math.round(window.innerHeight * 0.8)) * sign;
      window.scrollBy(0, delta);
      return JSON.stringify({ status: 'ok' });
    }

    function normText(value) {
      return String(value ?? '').replace(/\s+/g, ' ').trim();
    }

    function textMatches(actual, expected, exact) {
      const a = normText(actual);
      const e = normText(expected);
      if (exact) return a === e;
      return a.toLowerCase().includes(e.toLowerCase());
    }

    function labelOwnText(label) {
      const parts = [];
      for (const node of label.childNodes) {
        if (node.nodeType === 3) {
          parts.push(node.textContent || '');
        } else if (node.nodeType === 1 && !/^(INPUT|SELECT|TEXTAREA|BUTTON)$/i.test(node.tagName)) {
          parts.push(node.innerText || node.textContent || '');
        }
      }
      return normText(parts.join(' '));
    }

    function ariaLabelledByText(el, doc) {
      const raw = (el.getAttribute('aria-labelledby') || '').trim();
      if (!raw) return '';
      const ids = raw.split(/\s+/);
      const texts = [];
      for (const id of ids) {
        const ref = doc.getElementById(id);
        if (ref) texts.push(ref.innerText || ref.textContent || '');
      }
      return normText(texts.join(' '));
    }

    function controlLabels(el, doc) {
      const labels = [];
      const by = ariaLabelledByText(el, doc);
      if (by) labels.push(by);
      const aria = normText(el.getAttribute('aria-label') || '');
      if (aria) labels.push(aria);
      if (el.labels && el.labels.length > 0) {
        for (const label of Array.from(el.labels)) {
          const text = labelOwnText(label);
          if (text) labels.push(text);
        }
      } else if (el.id) {
        const matching = doc.querySelectorAll('label[for="' + CSS.escape(el.id) + '"]');
        for (const label of Array.from(matching)) {
          const text = labelOwnText(label);
          if (text) labels.push(text);
        }
      }
      return labels;
    }

    function implicitRole(el) {
      const explicit = (el.getAttribute('role') || '').trim().split(/\s+/)[0];
      if (explicit) return explicit.toLowerCase();
      const tag = el.tagName.toLowerCase();
      if (tag === 'button' || tag === 'summary') return 'button';
      if (tag === 'a') return el.hasAttribute('href') ? 'link' : '';
      if (tag === 'textarea') return 'textbox';
      if (tag === 'select') return (el.multiple || Number(el.size) > 1) ? 'listbox' : 'combobox';
      if (tag === 'option') return 'option';
      if (/^h[1-6]$/.test(tag)) return 'heading';
      if (tag === 'img') return el.getAttribute('alt') === '' ? 'presentation' : 'img';
      if (tag === 'nav') return 'navigation';
      if (tag === 'main') return 'main';
      if (tag === 'form') return 'form';
      if (tag === 'dialog') return 'dialog';
      if (tag === 'ul' || tag === 'ol' || tag === 'menu') return 'list';
      if (tag === 'li') return 'listitem';
      if (tag === 'table') return 'table';
      if (tag === 'tr') return 'row';
      if (tag === 'th') return 'columnheader';
      if (tag === 'td') return 'cell';
      if (tag === 'progress') return 'progressbar';
      if (tag === 'article') return 'article';
      if (tag === 'header') return 'banner';
      if (tag === 'footer') return 'contentinfo';
      if (tag === 'aside') return 'complementary';
      if (tag === 'section') return 'region';
      if (tag === 'input') {
        const type = (el.getAttribute('type') || 'text').toLowerCase();
        if (type === 'button' || type === 'submit' || type === 'reset' || type === 'image') return 'button';
        if (type === 'checkbox') return 'checkbox';
        if (type === 'radio') return 'radio';
        if (type === 'number') return 'spinbutton';
        if (type === 'range') return 'slider';
        if (type === 'search') return 'searchbox';
        if (type === 'hidden') return '';
        return el.hasAttribute('list') ? 'combobox' : 'textbox';
      }
      return '';
    }

    function accessibleName(el, doc) {
      const by = ariaLabelledByText(el, doc);
      if (by) return by;
      const aria = normText(el.getAttribute('aria-label') || '');
      if (aria) return aria;
      const labels = controlLabels(el, doc);
      if (labels.length > 0) return labels[0];
      const tag = el.tagName.toLowerCase();
      if (tag === 'input' && /^(submit|button|reset)$/i.test(el.type || '')) {
        const val = normText(el.value || '');
        if (val) return val;
      }
      if (tag === 'img' || (tag === 'input' && (el.type || '').toLowerCase() === 'image')) {
        const alt = normText(el.getAttribute('alt') || '');
        if (alt) return alt;
      }
      if (tag !== 'input' && tag !== 'select' && tag !== 'textarea') {
        const inner = normText(el.innerText || el.textContent || '');
        if (inner) return inner;
      }
      return normText(el.getAttribute('placeholder') || el.getAttribute('title') || '');
    }

    function isDisabled(el) {
      if (el.disabled === true) return true;
      if (el.getAttribute('aria-disabled') === 'true') return true;
      const fs = el.closest('fieldset[disabled]');
      if (fs) {
        const firstLegend = fs.querySelector(':scope > legend');
        if (!firstLegend || !firstLegend.contains(el)) return true;
      }
      return false;
    }

    function resolveContext(loc) {
      let doc = document;
      let win = window;
      let frameOffsetX = 0;
      let frameOffsetY = 0;
      let inFrame = false;
      const fsel = loc && loc.frameSelector ? String(loc.frameSelector).trim() : '';
      if (fsel) {
        let frameEl = null;
        try {
          frameEl = document.querySelector(fsel);
        } catch (e) {
          return { error: 'Invalid frame selector "' + fsel + '": ' + e.message };
        }
        if (!frameEl) {
          return { error: 'Frame not found for selector "' + fsel + '".' };
        }
        let frameDoc = null;
        try {
          frameDoc = frameEl.contentDocument;
        } catch (e) {
          return { error: 'Cannot access cross-origin frame "' + fsel + '".' };
        }
        if (!frameDoc) {
          return { error: 'Frame "' + fsel + '" has no accessible document.' };
        }
        const fr = frameEl.getBoundingClientRect();
        frameOffsetX = fr.left + (frameEl.clientLeft || 0);
        frameOffsetY = fr.top + (frameEl.clientTop || 0);
        doc = frameDoc;
        win = frameEl.contentWindow || window;
        inFrame = true;
      }
      return { doc, win, frameOffsetX, frameOffsetY, inFrame };
    }

    function findMatches(loc, allowHiddenFileInput) {
      const ctx = resolveContext(loc);
      if (ctx.error) return { status: 'error', message: ctx.error };
      const { doc, win } = ctx;

      function isVisible(el) {
        if (!el || !el.isConnected) return false;
        const view = (el.ownerDocument && el.ownerDocument.defaultView) || win;
        const style = view.getComputedStyle(el);
        if (!style || style.display === 'none' || style.visibility === 'hidden' || style.visibility === 'collapse') return false;
        const rect = el.getBoundingClientRect();
        return rect.width > 0 && rect.height > 0;
      }

      function isMatchVisible(el) {
        if (isVisible(el)) return true;
        if (allowHiddenFileInput && el.tagName === 'INPUT' && (el.type || '').toLowerCase() === 'file') {
          return el.isConnected;
        }
        return false;
      }

      const strategy = String(loc.strategy || '');
      const value = String(loc.value ?? '');
      const exact = Boolean(loc.exact);
      let matches = [];

      if (strategy === 'testId') {
        const attr = (loc.attribute && String(loc.attribute).trim()) ? String(loc.attribute).trim() : 'data-testid';
        let all = [];
        try {
          all = Array.from(doc.querySelectorAll('[' + CSS.escape(attr) + ']'));
        } catch (e) {
          return { status: 'error', message: 'Invalid test ID attribute "' + attr + '": ' + e.message };
        }
        matches = all.filter(el => el.getAttribute(attr) === value && isMatchVisible(el));
      } else if (strategy === 'role') {
        const wantRole = String(loc.role || '').trim().toLowerCase();
        if (!wantRole) return { status: 'error', message: 'Role locator is missing a role name.' };
        const all = Array.from(doc.querySelectorAll('*'));
        matches = all.filter(el => {
          if (!isMatchVisible(el)) return false;
          if (el.getAttribute('aria-hidden') === 'true' || el.closest('[aria-hidden="true"]')) return false;
          if (implicitRole(el) !== wantRole) return false;
          if (value.trim() !== '') {
            return textMatches(accessibleName(el, doc), value, exact);
          }
          return true;
        });
      } else if (strategy === 'label') {
        const controls = Array.from(doc.querySelectorAll(
          'input, textarea, select, [contenteditable="true"], [role="textbox"], [role="combobox"], [role="checkbox"], [role="radio"], [role="switch"], [role="spinbutton"], [role="slider"]'
        ));
        matches = controls.filter(el => {
          if (!isMatchVisible(el)) return false;
          return controlLabels(el, doc).some(lbl => textMatches(lbl, value, exact));
        });
      } else if (strategy === 'placeholder') {
        matches = Array.from(doc.querySelectorAll('[placeholder]'))
          .filter(el => isMatchVisible(el) && textMatches(el.getAttribute('placeholder') || '', value, exact));
      } else if (strategy === 'text') {
        const ignored = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'HEAD', 'META', 'LINK', 'TITLE', 'HTML']);
        const candidates = [];
        for (const el of Array.from(doc.querySelectorAll('*'))) {
          if (ignored.has(el.tagName) || !isMatchVisible(el)) continue;
          const txt = (el.tagName === 'INPUT' && /^(submit|button|reset)$/i.test(el.type || ''))
            ? (el.value || '')
            : (el.innerText ?? el.textContent ?? '');
          if (textMatches(txt, value, exact)) candidates.push(el);
        }
        const candidateSet = new Set(candidates);
        const ancestors = new Set();
        for (const el of candidates) {
          let parent = el.parentElement;
          while (parent) {
            if (candidateSet.has(parent)) ancestors.add(parent);
            parent = parent.parentElement;
          }
        }
        matches = candidates.filter(el => !ancestors.has(el));
      } else if (strategy === 'css') {
        const selector = value.trim();
        if (!selector) return { status: 'error', message: 'CSS selector is empty.' };
        let all = [];
        try {
          all = Array.from(doc.querySelectorAll(selector));
        } catch (e) {
          return { status: 'error', message: 'Invalid CSS selector "' + selector + '": ' + e.message };
        }
        matches = all.filter(isMatchVisible);
      } else {
        return { status: 'error', message: 'Unsupported locator strategy "' + strategy + '".' };
      }

      return { status: 'ok', matches, ctx };
    }

    function pickTarget(matches, nth) {
      if (typeof nth === 'number' && nth >= 0) {
        if (nth >= matches.length) {
          return { status: 'not_found', message: 'Locator matched ' + matches.length + ' visible element(s), so index ' + nth + ' is out of range.' };
        }
        return { status: 'ok', element: matches[nth] };
      }
      if (matches.length === 0) {
        return { status: 'not_found', message: 'Locator matched 0 visible elements.' };
      }
      if (matches.length > 1) {
        return { status: 'ambiguous', message: 'Ambiguous locator: matched ' + matches.length + ' visible elements without an explicit index.' };
      }
      return { status: 'ok', element: matches[0] };
    }

    const loc = args.locator || {};
    const allowHiddenFileInput = Boolean(args.allowHiddenFileInput);
    const found = findMatches(loc, allowHiddenFileInput);
    if (found.status !== 'ok') {
      return JSON.stringify(found);
    }

    if (op === 'assert') {
      const kind = String(args.assertionKind || '');
      if (kind === 'hasCount') {
        const expectedCount = Number(args.expectedCount);
        const count = (typeof loc.nth === 'number' && loc.nth >= 0)
          ? (loc.nth < found.matches.length ? 1 : 0)
          : found.matches.length;
        if (count === expectedCount) {
          return JSON.stringify({ status: 'passed', message: 'Element count matched ' + expectedCount + '.' });
        }
        return JSON.stringify({ status: 'failed', message: 'Expected ' + expectedCount + ' matching element(s), but found ' + count + '.' });
      }

      const picked = pickTarget(found.matches, loc.nth);
      if (kind === 'visible') {
        if (picked.status === 'ok') return JSON.stringify({ status: 'passed', message: 'Element is visible.' });
        if (picked.status === 'not_found') return JSON.stringify({ status: 'failed', message: 'Expected element to be visible, but ' + picked.message });
        return JSON.stringify({ status: 'error', message: picked.message });
      }
      if (kind === 'hidden') {
        if (picked.status === 'not_found') return JSON.stringify({ status: 'passed', message: 'Element is hidden.' });
        if (picked.status === 'ok') return JSON.stringify({ status: 'failed', message: 'Expected element to be hidden, but it is visible.' });
        return JSON.stringify({ status: 'error', message: picked.message });
      }

      if (picked.status === 'ambiguous') {
        return JSON.stringify({ status: 'error', message: picked.message });
      }
      if (picked.status !== 'ok') {
        return JSON.stringify({ status: 'failed', message: 'Expected element did not appear: ' + picked.message });
      }

      const el = picked.element;
      const expectedValue = String(args.expectedValue ?? '');
      if (kind === 'hasText') {
        const actual = normText(el.innerText ?? el.textContent ?? '');
        const expected = normText(expectedValue);
        return JSON.stringify(actual === expected
          ? { status: 'passed', message: 'Element text matched "' + actual + '".' }
          : { status: 'failed', message: 'Expected exact text "' + expected + '", but found "' + actual + '".' });
      }
      if (kind === 'containsText') {
        const actual = normText(el.innerText ?? el.textContent ?? '');
        const expected = normText(expectedValue);
        return JSON.stringify(actual.includes(expected)
          ? { status: 'passed', message: 'Element text contained "' + expected + '".' }
          : { status: 'failed', message: 'Expected text containing "' + expected + '", but found "' + actual + '".' });
      }
      if (kind === 'hasValue') {
        const actual = ('value' in el) ? String(el.value ?? '') : (el.isContentEditable ? String(el.textContent ?? '') : '');
        return JSON.stringify(actual === expectedValue
          ? { status: 'passed', message: 'Field value matched "' + actual + '".' }
          : { status: 'failed', message: 'Expected value "' + expectedValue + '", but found "' + actual + '".' });
      }
      if (kind === 'hasAttribute') {
        const attrName = String(args.attributeName || '').trim();
        if (!attrName) return JSON.stringify({ status: 'error', message: 'Expected attribute name is missing.' });
        const actual = el.getAttribute(attrName);
        if (actual !== null && actual === expectedValue) {
          return JSON.stringify({ status: 'passed', message: 'Attribute ' + attrName + ' matched "' + actual + '".' });
        }
        const shown = actual === null ? 'missing' : '"' + actual + '"';
        return JSON.stringify({ status: 'failed', message: 'Expected attribute ' + attrName + '="' + expectedValue + '", but found ' + shown + '.' });
      }
      if (kind === 'enabled') {
        return JSON.stringify(!isDisabled(el)
          ? { status: 'passed', message: 'Element is enabled.' }
          : { status: 'failed', message: 'Expected element to be enabled, but it is disabled.' });
      }
      if (kind === 'disabled') {
        return JSON.stringify(isDisabled(el)
          ? { status: 'passed', message: 'Element is disabled.' }
          : { status: 'failed', message: 'Expected element to be disabled, but it is enabled.' });
      }
      if (kind === 'checked') {
        const checked = Boolean(el.checked) || el.getAttribute('aria-checked') === 'true';
        return JSON.stringify(checked
          ? { status: 'passed', message: 'Element is checked.' }
          : { status: 'failed', message: 'Expected element to be checked, but it is unchecked.' });
      }
      return JSON.stringify({ status: 'error', message: 'Unsupported assertion kind "' + kind + '".' });
    }

    const picked = pickTarget(found.matches, loc.nth);
    if (picked.status !== 'ok') {
      return JSON.stringify(picked);
    }
    const el = picked.element;
    const { doc, win, frameOffsetX, frameOffsetY, inFrame } = found.ctx;

    if (op === 'measureElement') {
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      await new Promise(resolve => win.requestAnimationFrame(() => resolve()));
      const r = el.getBoundingClientRect();
      return JSON.stringify({
        status: 'ok',
        x: r.left + frameOffsetX,
        y: r.top + frameOffsetY,
        width: r.width,
        height: r.height
      });
    }

    if (op === 'locateForClick') {
      if (isDisabled(el)) return JSON.stringify({ status: 'error', message: 'Target element is disabled.' });
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      const r = el.getBoundingClientRect();
      const cx = r.left + r.width / 2;
      const cy = r.top + r.height / 2;
      const top = doc.elementFromPoint(cx, cy);
      const hit = !inFrame && !!top && (top === el || el.contains(top) || top.contains(el));
      const fileInput = (el.tagName === 'INPUT' && (el.type || '').toLowerCase() === 'file')
        || (el.tagName === 'LABEL' && !!el.control && (el.control.type || '').toLowerCase() === 'file');
      return JSON.stringify({ status: 'ok', x: cx + frameOffsetX, y: cy + frameOffsetY, hit, fileInput });
    }

    if (op === 'click') {
      if (isDisabled(el)) return JSON.stringify({ status: 'error', message: 'Target element is disabled.' });
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      if (typeof el.focus === 'function') el.focus();
      for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) {
        el.dispatchEvent(new win.MouseEvent(type, { bubbles: true, cancelable: true, view: win }));
      }
      el.click();
      return JSON.stringify({ status: 'ok' });
    }

    if (op === 'fill') {
      if (isDisabled(el)) return JSON.stringify({ status: 'error', message: 'Target field is disabled.' });
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      const val = String(args.value ?? '');
      if (el.isContentEditable) {
        el.focus();
        el.textContent = val;
        el.dispatchEvent(new win.InputEvent('input', { bubbles: true }));
        el.dispatchEvent(new win.Event('change', { bubbles: true }));
        return JSON.stringify({ status: 'ok' });
      }
      if ('value' in el) {
        el.focus();
        const proto = el instanceof win.HTMLTextAreaElement ? win.HTMLTextAreaElement.prototype
          : el instanceof win.HTMLSelectElement ? win.HTMLSelectElement.prototype : win.HTMLInputElement.prototype;
        const desc = Object.getOwnPropertyDescriptor(proto, 'value');
        if (desc && desc.set) {
          desc.set.call(el, val);
        } else {
          el.value = val;
        }
        el.dispatchEvent(new win.Event('input', { bubbles: true }));
        el.dispatchEvent(new win.Event('change', { bubbles: true }));
        return JSON.stringify({ status: 'ok' });
      }
      return JSON.stringify({ status: 'error', message: 'Target element does not accept text input.' });
    }

    if (op === 'select') {
      if (isDisabled(el)) return JSON.stringify({ status: 'error', message: 'Target select list is disabled.' });
      if (el.tagName !== 'SELECT') return JSON.stringify({ status: 'error', message: 'Target element is not a <select> control.' });
      el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
      const wanted = String(args.value ?? '').trim().toLowerCase();
      const options = Array.from(el.options);
      const option = options.find(o => o.text.trim().toLowerCase() === wanted || o.value.trim().toLowerCase() === wanted)
        || options.find(o => o.text.trim().toLowerCase().includes(wanted));
      if (!option) {
        return JSON.stringify({
          status: 'error',
          message: 'Option "' + String(args.value ?? '') + '" not found. Available options: ' + options.map(o => o.text.trim()).join(', ')
        });
      }
      el.value = option.value;
      el.dispatchEvent(new win.Event('input', { bubbles: true }));
      el.dispatchEvent(new win.Event('change', { bubbles: true }));
      return JSON.stringify({ status: 'ok' });
    }

    return JSON.stringify({ status: 'error', message: 'Unknown driver operation "' + String(op) + '".' });
    """#
}

struct QARegressionWebKitDriverFactory: QARegressionBrowserDriverFactory {
    func makeDriver() async throws -> any QARegressionBrowserDriver {
        await MainActor.run {
            QARegressionWebKitDriver()
        }
    }
}

// MARK: - Replay options and verification engine

struct QARegressionReplayOptions: Sendable {
    var projectRoot: URL
    var runID: String = UUID().uuidString
    var approvalMode: QARegressionApproval.Mode = .local
    var approval: QARegressionApproval? = nil
    var authorizedCIApprovers: Set<String> = []
    var environment: [String: String] = [:]
    var setupTimeout: TimeInterval = 120
}

struct QARegressionReplayEngine: Sendable {
    var commandRunner: any QARegressionCommandRunner
    var driverFactory: any QARegressionBrowserDriverFactory

    init(
        commandRunner: any QARegressionCommandRunner = QASubprocessCommandRunner(),
        driverFactory: any QARegressionBrowserDriverFactory = QARegressionWebKitDriverFactory()
    ) {
        self.commandRunner = commandRunner
        self.driverFactory = driverFactory
    }

    /// Executes the full pre-export verification lifecycle on the buggy revision (REQ-001, DEC-016..DEC-019).
    func verify(
        _ draft: QARegressionDraft,
        options: QARegressionReplayOptions,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async -> QARegressionVerification {
        let fingerprint = draft.fingerprint

        func makeResult(_ outcome: QARegressionVerification.Outcome, backend: String) -> QARegressionVerification {
            QARegressionVerification(
                fingerprint: fingerprint,
                outcome: outcome,
                verifiedAt: Date(),
                backendName: backend
            )
        }

        // Step 1: Ensure draft is complete and replayable before touching setup or browser.
        guard draft.canReplay else {
            return makeResult(.error(draft.replayBlockingReasons.joined(separator: " ")), backend: "none")
        }

        if Task.isCancelled {
            return makeResult(.error("Replay was cancelled."), backend: "none")
        }

        // Step 2: Per-run production approval check helper (DEC-016).
        func checkProductionApproval() -> String? {
            guard draft.requiresProductionApproval else { return nil }
            let result = QARegressionApproval.validate(
                options.approval,
                expectedMode: options.approvalMode,
                expectedRunID: options.runID,
                expectedTarget: draft.targetURL,
                expectedChanges: draft.canonicalProductionChanges,
                authorizedCIApprovers: options.authorizedCIApprovers
            )
            if case .blocked(let reason) = result { return reason }
            return nil
        }

        var approvalChecked = false

        // Step 3: External state setup before the first browser action (DEC-018).
        if draft.setup.required {
            if draft.requiresProductionApproval && draft.setup.changesProductionData {
                if let reason = checkProductionApproval() {
                    return makeResult(.approvalBlocked(reason: reason), backend: "none")
                }
                approvalChecked = true
            }

            guard let setupDir = Self.resolveSetupWorkingDirectory(draft.setup.workingDirectory, projectRoot: options.projectRoot) else {
                return makeResult(
                    .setupFailed(
                        exitCode: -1,
                        output: "Setup working directory \"\(draft.setup.workingDirectory)\" escapes the project root."
                    ),
                    backend: "none"
                )
            }

            onProgress?("Running external setup command…")
            let setupEnv = options.environment
            do {
                let result = try await commandRunner.run(
                    command: draft.setup.command,
                    workingDirectory: setupDir,
                    environment: setupEnv,
                    timeout: options.setupTimeout
                )
                if result.timedOut || result.exitCode != 0 {
                    return makeResult(
                        .setupFailed(exitCode: result.exitCode, output: result.combinedOutput),
                        backend: "none"
                    )
                }
            } catch {
                return makeResult(
                    .setupFailed(exitCode: -1, output: error.localizedDescription),
                    backend: "none"
                )
            }
        }

        if Task.isCancelled {
            return makeResult(.error("Replay was cancelled."), backend: "none")
        }

        // Step 4: Create browser driver and guarantee close() on every return path.
        let driver: any QARegressionBrowserDriver
        do {
            driver = try await driverFactory.makeDriver()
        } catch {
            return makeResult(.error("Could not start replay browser: \(error.localizedDescription)"), backend: "none")
        }

        let backend = driver.backendName
        let outcome = await runInBrowser(
            driver: driver,
            draft: draft,
            options: options,
            approvalAlreadyChecked: approvalChecked,
            checkProductionApproval: checkProductionApproval,
            onProgress: onProgress
        )
        await driver.close()
        return makeResult(outcome, backend: backend)
    }

    /// Resolves `relativeDirectory` safely inside `projectRoot`, rejecting absolute paths or `..` escapes.
    static func resolveSetupWorkingDirectory(_ relativeDirectory: String, projectRoot: URL) -> URL? {
        let rootStandard = projectRoot.standardizedFileURL
        let rootResolved = rootStandard.resolvingSymlinksInPath()
        let trimmed = relativeDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." {
            return rootStandard
        }
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            return nil
        }
        let components = trimmed.split(separator: "/")
        if components.contains("..") {
            return nil
        }

        let candidateStandard = rootStandard.appendingPathComponent(trimmed, isDirectory: true).standardizedFileURL
        let candidateResolved = candidateStandard.resolvingSymlinksInPath()

        func isContained(_ child: URL, within parent: URL) -> Bool {
            let parentPath = parent.path
            let childPath = child.path
            if childPath == parentPath { return true }
            let prefix = parentPath.hasSuffix("/") ? parentPath : parentPath + "/"
            return childPath.hasPrefix(prefix)
        }

        guard isContained(candidateStandard, within: rootStandard),
              isContained(candidateResolved, within: rootResolved) else {
            return nil
        }
        return candidateStandard
    }

    private func runInBrowser(
        driver: any QARegressionBrowserDriver,
        draft: QARegressionDraft,
        options: QARegressionReplayOptions,
        approvalAlreadyChecked: Bool,
        checkProductionApproval: () -> String?,
        onProgress: (@Sendable (String) -> Void)?
    ) async -> QARegressionVerification.Outcome {
        do {
            try await driver.configure(rendering: draft.effectiveRendering, faults: draft.faults)
        } catch {
            return .error("Could not configure replay browser: \(error.localizedDescription)")
        }

        var approvalChecked = approvalAlreadyChecked

        // Step 5: Execute recorded browser steps in order.
        for (index, step) in draft.steps.enumerated() {
            if Task.isCancelled {
                return .error("Replay was cancelled.")
            }
            if draft.requiresProductionApproval && step.changesData != .no && !approvalChecked {
                if let reason = checkProductionApproval() {
                    return .approvalBlocked(reason: reason)
                }
                approvalChecked = true
            }

            onProgress?("Step \(index + 1)/\(draft.steps.count): \(step.actionSummary)")
            do {
                try await driver.perform(step, baseURL: draft.targetURL, environment: options.environment)
            } catch {
                return .stepFailed(
                    stepIndex: index,
                    stepDescription: step.actionSummary,
                    error: error.localizedDescription
                )
            }
        }

        if Task.isCancelled {
            return .error("Replay was cancelled.")
        }

        // Step 6: Evaluate measurable expectation (DEC-019).
        onProgress?("Checking expected result…")
        switch draft.expectation {
        case .behavioral(let assertion):
            do {
                let result = try await driver.evaluate(assertion, baseURL: draft.targetURL)
                switch result {
                case .failed(let detail):
                    return .reproducedFailure(detail: detail)
                case .passed(let detail):
                    return .passedUnexpectedly(detail: detail)
                case .error(let message):
                    return .error(message)
                }
            } catch {
                return .error(error.localizedDescription)
            }

        case .visual(let visual):
            guard let referencePNG = visual.referenceImagePNG, !referencePNG.isEmpty else {
                return .error("Approved reference screenshot data is missing.")
            }
            do {
                let actualPNG = try await driver.captureRegion(visual.region, rendering: visual.rendering)
                let comparison = QAVisualDiff.compare(
                    actualPNG: actualPNG,
                    referencePNG: referencePNG,
                    tolerance: visual.tolerance
                )
                if !comparison.matched {
                    return .reproducedFailure(detail: comparison.reason, visualDiff: comparison)
                }
                return .passedUnexpectedly(detail: comparison.reason, visualDiff: comparison)
            } catch {
                return .error("Could not capture region for visual comparison: \(error.localizedDescription)")
            }

        case .none:
            return .error("No measurable expectation defined.")
        }
    }
}
