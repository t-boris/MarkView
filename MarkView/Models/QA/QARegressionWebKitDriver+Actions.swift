import AppKit
import Foundation
import WebKit

// Carrying out one recorded step in the replay browser.

extension QARegressionWebKitDriver {
    func perform(_ step: QARecordedStep, baseURL: String, environment: [String: String]) async throws {
        guard !closed else { throw QARegressionReplayError.driverClosed }

        switch step.kind {
        case .navigate:
            try await navigate(to: step.value, baseURL: baseURL)
        case .click:
            try await performClick(locator: requiredLocator(of: step), allowHiddenFileInput: step.valueKind == .fileUpload)
        case .fill:
            try await performFillStep(step, environment: environment)
        case .select:
            try await performSelect(step)
        case .key:
            try await pressKey(step.value)
        case .scroll:
            try await scroll(step)
        case .wait:
            let ms = min(max(step.amount, 0), 30_000)
            try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
        case .inspect, .http:
            throw QARegressionReplayError.unsupportedStep("Step kind \"\(step.kind.rawValue)\" is not supported in browser regression replay.")
        }
    }

    private func requiredLocator(of step: QARecordedStep) throws -> QALocatorSpec {
        guard let locator = step.locator, !locator.isEmpty else {
            throw QARegressionReplayError.missingLocator(step.actionSummary)
        }
        return locator
    }

    private func navigate(to value: String, baseURL: String) async throws {
        let url = try resolveURL(value, baseURL: baseURL)
        session.load(url)
        await BrowserAgentExecutor.settle(session, started: true)
        if let loadError = session.loadError {
            throw QARegressionReplayError.driverError("Could not load \(url.absoluteString): \(loadError)")
        }
    }

    private func performFillStep(_ step: QARecordedStep, environment: [String: String]) async throws {
        let locator = try requiredLocator(of: step)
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
    }

    private func performSelect(_ step: QARecordedStep) async throws {
        let locator = try requiredLocator(of: step)
        let payload: [String: Any] = [
            "op": "select",
            "locator": Self.locatorPayload(locator),
            "value": step.value
        ]
        _ = try await runTargetOperationWithRetry(payload: payload, locatorSummary: locator.summary)
        await BrowserAgentExecutor.settle(session, started: false)
    }

    private func pressKey(_ value: String) async throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw QARegressionReplayError.driverError("Key step is missing a key name.")
        }
        let reply = await BrowserAgentExecutor.run("browser_press_key", ["key": key], in: session)
        if reply.isError {
            throw QARegressionReplayError.driverError(reply.text)
        }
    }

    private func scroll(_ step: QARecordedStep) async throws {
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
    }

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

    private static func windowPoint(_ point: CGPoint, in web: WKWebView) -> CGPoint {
        let scale = web.pageZoom * web.magnification
        var local = CGPoint(x: point.x * scale, y: point.y * scale)
        if !web.isFlipped {
            local.y = web.bounds.height - local.y
        }
        return web.convert(local, to: nil)
    }
}
