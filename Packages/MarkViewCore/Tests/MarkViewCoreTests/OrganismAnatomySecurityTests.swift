import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismAnatomyTests {
    // MARK: - Test 7: Security Controls, Boundary Shields & Unprotected Exposure Gaps (DEC-019)

    func testSecurityAnalyzerDetectsControlsProtectedBoundariesAndExposureGaps() throws {
        let base = OrganismModelBuilder.buildFromFiles(
            snapshotId: OrganismSnapshotIdentity.liveWorkspaceId(),
            sourceKind: .liveWorkspace,
            gitRevision: String(repeating: "0", count: 40),
            files: Self.securityFiles
        )
        let enriched = OrganismAnatomyAnalyzer.enrich(model: base, files: Self.securityFiles)
        let sec = try XCTUnwrap(enriched.anatomy?.security, "Expected security posture to be populated")

        assertSecurityControls(sec)
        assertSecurityBoundaries(sec)
    }

    private func assertSecurityControls(_ sec: OrganismSecurityPosture) {
        let controlIds = Set(sec.controls.map(\.id))
        XCTAssertTrue(controlIds.contains("sec:csp"), "Expected CSP control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:sandbox-origin"), "Expected Sandbox/Origin control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:xss-sanitize"), "Expected XSS Sanitization control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:contract-validation"), "Expected Contract Validation control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:path-containment"), "Expected Path Containment control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:secrets-crypto"), "Expected Keychain/Secrets control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:auth-access"), "Expected Auth/Bearer control: \(controlIds)")
        XCTAssertTrue(controlIds.contains("sec:tls-https"), "Expected TLS/HTTPS control: \(controlIds)")

        // Every control must cite exact source evidence.
        for ctrl in sec.controls {
            XCTAssertFalse(ctrl.evidence.isEmpty, "Control \(ctrl.id) must cite source evidence")
            XCTAssertFalse(ctrl.moduleIds.isEmpty, "Control \(ctrl.id) must map to owning modules")
        }
    }

    private func assertSecurityBoundaries(_ sec: OrganismSecurityPosture) {
        // Exposed unauthenticated HTTP handler must be flagged as exposed with an actionable gap summary.
        let httpBoundary = sec.boundaryAssessments.first { $0.peerKind == .networkClient }
        XCTAssertEqual(httpBoundary?.status, .exposed, "Unauthenticated plaintext HTTP handler must be flagged exposed")
        XCTAssertNotNil(httpBoundary?.gapSummary)
        XCTAssertTrue(sec.exposedModuleIds.contains("mod:Server"))

        // Outbound API with Keychain + Bearer + HTTPS must be protected.
        let apiBoundary = sec.boundaryAssessments.first { $0.peerKind == .externalApi }
        XCTAssertEqual(apiBoundary?.status, .protected, "Vaulted HTTPS Bearer outbound API must be protected")
    }
}

extension OrganismAnatomyTests {
    /// One guarded page and bridge, a vaulted outbound call and an open plaintext HTTP handler.
    private static let securityFiles: [String: String] = [
        "Resources/Editor/index.html": """
        <!DOCTYPE html>
        <html>
        <head>
          <meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'self'">
        </head>
        <body>
          <iframe sandbox="allow-scripts"></iframe>
        </body>
        </html>
        """,
        "Resources/Editor/js/sanitize.js": """
        function renderMarkdown(raw) {
          const safe = DOMPurify.sanitize(raw);
          window.mvBridge.send("doc", { html: safe });
          return safe;
        }
        """,
        "Bridge/BridgeGuard.swift": """
        import Foundation
        import WebKit
        final class BridgeGuard {
          let bridge = TypedWebBridge()
          func openFile(_ target: URL, root: URL) -> Bool {
            guard ProjectPaths.containsStrictly(target, root: root) else { return .forbidden }
            return true
          }
        }
        """,
        "Models/Secrets/Vault.swift": """
        import Foundation
        final class Vault {
          func loadKey() {
            _ = SecItemCopyMatching([:] as CFDictionary, nil)
            let perms = 0o600
            _ = (perms, "https://api.example.com/v1/sync")
            var req = URLRequest(url: URL(string: "https://api.example.com/v1/sync")!)
            req.setValue("Bearer token", forHTTPHeaderField: "Authorization")
            _ = URLSession.shared.dataTask(with: req)
          }
        }
        """,
        "Server/ExposedHandler.go": """
        package server
        import "net/http"
        func HandlePublic(w http.ResponseWriter, r *http.Request) {
          http.HandleFunc("/public", HandlePublic)
          _ = http.ListenAndServe(":8080", nil)
        }
        """,
    ]
}
