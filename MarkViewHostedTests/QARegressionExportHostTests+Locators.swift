import Foundation
import Network
import WebKit
import XCTest
@testable import MarkView

// MARK: - 1. Live WebKit locator capture, ambiguity detection, and secret redaction

extension QARegressionExportHostTests {
    @MainActor
    func testWebActorRecordsStableLocatorsAmbiguityAndSecretRedaction() async throws {
        let server = RegressionFixtureServer()
        server.register("/locators", html: Self.locatorCapturePage)
        let baseURL = try await server.start()
        defer { server.stop() }

        let pageURL = baseURL.absoluteString + "/locators?token=secret-session-token&view=orders"
        let request = QADriverRequest(
            actor: QAActor(id: "buyer", name: "Buyer", app: "shop"),
            app: QAApp(id: "shop", name: "Shop"),
            address: baseURL.absoluteString,
            login: nil
        )
        let actor = QAWebActor(request: request, credentials: QACredentials(username: nil, password: nil))

        do {
            try await actor.open(pageURL)
            _ = try await actor.observe()

            try await checkTestIDLocator(actor)
            try await checkAmbiguousLocator(actor)
            try await checkSecretFieldIsRedacted(actor)
            try await checkLabeledInputLocator(actor)

            await actor.close()
        } catch {
            await actor.close()
            throw error
        }
    }

    @MainActor
    private func elementRef(_ actor: QAWebActor, selector: String, index: Int = 0) async throws -> String {
        let raw = try await actor.session.webView.callAsyncJavaScript(
            "const nodes = document.querySelectorAll(sel); return nodes[idx] ? nodes[idx].getAttribute('data-mv-ref') : null;",
            arguments: ["sel": selector, "idx": index],
            in: nil,
            contentWorld: .page
        )
        return try XCTUnwrap(raw as? String, "Expected data-mv-ref on \(selector)[\(index)]")
    }

    @MainActor
    private func checkTestIDLocator(_ actor: QAWebActor) async throws {
        // 1a. Unique data-testid button chooses .testId uniquely and preserves .role candidate.
        let submitRef = try await elementRef(actor, selector: "[data-testid=\"submit-order\"]")
        let submitCaptureRaw = await actor.recordedTarget(for: QAAction(kind: .click, ref: submitRef))
        let submitCapture = try XCTUnwrap(submitCaptureRaw)
        let submitLocator = try XCTUnwrap(submitCapture.locator)
        XCTAssertEqual(submitLocator.strategy, .testId)
        XCTAssertEqual(submitLocator.value, "submit-order")
        XCTAssertEqual(submitLocator.attribute, "data-testid")
        XCTAssertEqual(submitLocator.matchCount, 1)
        XCTAssertFalse(submitLocator.isAmbiguous)
        XCTAssertTrue(submitLocator.isStable)
        XCTAssertTrue(
            submitLocator.candidates.contains {
                $0.strategy == .role && $0.role == "button" && $0.value == "Submit order" && $0.matchCount == 1
            },
            "Expected unique .role candidate alongside .testId"
        )
        XCTAssertFalse(submitCapture.pageURL.contains("secret-session-token"), "Sensitive query parameter must be scrubbed")
        XCTAssertTrue(submitCapture.pageURL.contains("view=orders"))
        XCTAssertFalse(submitLocator.candidates.contains { $0.value.contains("data-mv-ref") })
    }

    @MainActor
    private func checkAmbiguousLocator(_ actor: QAWebActor) async throws {
        // 1b. Duplicate buttons flag ambiguity with matchCount == 2.
        let duplicateRef = try await elementRef(actor, selector: ".duplicates button", index: 0)
        let duplicateCaptureRaw = await actor.recordedTarget(for: QAAction(kind: .click, ref: duplicateRef))
        let duplicateCapture = try XCTUnwrap(duplicateCaptureRaw)
        let duplicateLocator = try XCTUnwrap(duplicateCapture.locator)
        XCTAssertTrue(duplicateLocator.isAmbiguous)
        XCTAssertEqual(duplicateLocator.matchCount, 2)
        XCTAssertEqual(duplicateLocator.strategy, .role)
        XCTAssertEqual(duplicateLocator.role, "button")
        XCTAssertEqual(duplicateLocator.value, "Duplicate Action")
    }

    @MainActor
    private func checkSecretFieldIsRedacted(_ actor: QAWebActor) async throws {
        // 1c. Password field flags isSecretField and sanitizes to QA_PASSWORD env var without storing literal password.
        let passwordRef = try await elementRef(actor, selector: "input[type=\"password\"]")
        let passwordCaptureRaw = await actor.recordedTarget(for: QAAction(kind: .fill, ref: passwordRef, text: "hunter2!secret"))
        let passwordCapture = try XCTUnwrap(passwordCaptureRaw)
        XCTAssertTrue(passwordCapture.isSecretField)
        XCTAssertEqual(passwordCapture.fieldName, "account_password")

        let sanitized = QASecretGuard.sanitizeInputValue(
            "hunter2!secret",
            isSecretField: passwordCapture.isSecretField,
            fieldName: passwordCapture.fieldName
        )
        XCTAssertEqual(sanitized.kind, .envVar)
        XCTAssertEqual(sanitized.envVarName, QASecretGuard.defaultPasswordEnv)
        XCTAssertTrue(sanitized.redacted)
        XCTAssertTrue(sanitized.value.isEmpty)
        XCTAssertFalse(sanitized.value.contains("hunter2"))
    }

    @MainActor
    private func checkLabeledInputLocator(_ actor: QAWebActor) async throws {
        // 1d. Labeled text input records stable role & label candidates and is not flagged secret.
        let noteRef = try await elementRef(actor, selector: "#note")
        let noteCaptureRaw = await actor.recordedTarget(for: QAAction(kind: .fill, ref: noteRef, text: "Leave at door"))
        let noteCapture = try XCTUnwrap(noteCaptureRaw)
        let noteLocator = try XCTUnwrap(noteCapture.locator)
        XCTAssertFalse(noteCapture.isSecretField)
        XCTAssertEqual(noteLocator.matchCount, 1)
        XCTAssertFalse(noteLocator.isAmbiguous)
        XCTAssertTrue(noteLocator.isStable)
        XCTAssertTrue(
            noteLocator.candidates.contains {
                $0.strategy == .label && $0.value == "Order note" && $0.matchCount == 1
            },
            "Expected unique .label candidate for associated <label for=\"note\">"
        )
        let plainInput = QASecretGuard.sanitizeInputValue(
            "Leave at door",
            isSecretField: noteCapture.isSecretField,
            fieldName: noteCapture.fieldName
        )
        XCTAssertEqual(plainInput.kind, .plain)
        XCTAssertEqual(plainInput.value, "Leave at door")
        XCTAssertFalse(plainInput.redacted)
    }

    private static let locatorCapturePage = """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>Locator Capture Fixture</title>
          <style>
            body { margin: 16px; font: 16px/1.4 -apple-system, sans-serif; }
            button, input { display: inline-block; margin: 6px; padding: 6px 10px; }
          </style>
        </head>
        <body>
          <button data-testid="submit-order">Submit order</button>
          <div class="duplicates">
            <button>Duplicate Action</button>
            <button>Duplicate Action</button>
          </div>
          <div>
            <input type="password" name="account_password">
          </div>
          <div>
            <label for="note">Order note</label>
            <input id="note" type="text">
          </div>
        </body>
        </html>
        """
}
