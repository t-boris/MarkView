import Foundation
import WebKit

// Talking to the page: the driver script, its typed answer and the retry until an element appears.

extension QARegressionWebKitDriver {
    func runTargetOperationWithRetry(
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

    func invokeDriverScript(_ payload: [String: Any]) async throws -> DriverJSResponse {
        guard !closed else { throw QARegressionReplayError.driverClosed }
        let rawResult: Any?
        do {
            rawResult = try await session.webView.callAsyncJavaScript(
                QARegressionDriverScript.source,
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

    static func locatorPayload(_ locator: QALocatorSpec) -> [String: Any] {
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

    struct DriverJSResponse: Decodable {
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
}
