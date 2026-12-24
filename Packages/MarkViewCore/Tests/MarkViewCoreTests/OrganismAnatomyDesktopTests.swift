import Foundation
import XCTest
@testable import MarkViewCore

extension OrganismAnatomyTests {
    // MARK: - Test 3: Native Desktop App + Cross-Language Bridge + External Exchanges

    func testNativeDesktopAppAnatomyCrossBoundaryBridgeAndExchanges() throws {
        let arranged = try arrangeAnatomy(files: Self.desktopAppFiles)
        let anatomy = arranged.anatomy
        // Archetype & physiological organs.
        XCTAssertEqual(anatomy.profile.archetype, .desktopApp)
        XCTAssertEqual(anatomy.organs["mod:Views/Editor"]?.system, .sensory)
        XCTAssertEqual(anatomy.organs["mod:Resources/Editor/js"]?.system, .sensory)
        XCTAssertEqual(anatomy.organs["mod:Bridge"]?.system, .circulatory)
        XCTAssertEqual(anatomy.organs["mod:Models/Workspace"]?.system, .nervous)
        XCTAssertEqual(anatomy.organs["mod:Models/Database"]?.system, .digestive)
        XCTAssertEqual(anatomy.organs["mod:Models/Runner"]?.system, .muscular)
        XCTAssertEqual(anatomy.organs["mod:Core"]?.system, .skeletal)

        assertDesktopChannels(anatomy)
        assertDesktopExternalExchanges(anatomy)

        // Anatomical layout checks.
        assertNoOrganOverlaps(arranged.layout)
        XCTAssertGreaterThan(
            arranged.layout.modulePositions["mod:Views/Editor"]?.position.y ?? -100,
            arranged.layout.modulePositions["mod:Models/Database"]?.position.y ?? 100
        )
        XCTAssertLessThan(arranged.layout.modulePositions["mod:Core"]?.position.z ?? 100, 0)
    }

    private func assertDesktopChannels(_ anatomy: OrganismAnatomy) {
        // Synthetic Swift Bridge <-> JS Editor bridge channel must exist!
        let bridgeChannel = anatomy.channels.first {
            $0.sourceModuleId == "mod:Bridge" && $0.targetModuleId == "mod:Resources/Editor/js"
        }
        XCTAssertNotNil(bridgeChannel, "Expected synthetic cross-language bridge channel from Bridge to JS Editor")
        XCTAssertEqual(bridgeChannel?.primaryProtocol, .bridge)
        XCTAssertEqual(bridgeChannel?.isBidirectional, true)

        // Protocols across channels.
        let primaryProtocols = Set(anatomy.channels.map(\.primaryProtocol))
        XCTAssertTrue(primaryProtocols.contains(.bridge))
        XCTAssertTrue(primaryProtocols.contains(.storage))
        XCTAssertTrue(primaryProtocols.contains(.ipcQueue))
        XCTAssertTrue(primaryProtocols.contains(.inProcess))
    }

    private func assertDesktopExternalExchanges(_ anatomy: OrganismAnatomy) {
        // External boundary exchanges.
        let exchanges = anatomy.externalExchanges
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .user && $0.dataFormat.contains("SwiftUI") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .database && $0.dataFormat.contains("SQL") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .subprocess && $0.dataFormat.contains("PTY") }))
        XCTAssertTrue(exchanges.contains(where: { $0.peerKind == .externalApi && $0.dataFormat.contains("HTTPS") }))

        for ex in exchanges {
            XCTAssertFalse(ex.evidence.isEmpty)
            XCTAssertGreaterThan(ellipsoidNorm(ex.position, envelope: anatomy.bodyBounds), 1.05)
        }
    }
}

extension OrganismAnatomyTests {
    /// A native desktop app whose Swift bridge talks to a JavaScript editor page.
    private static let desktopAppFiles: [String: String] = [
        "App/DesktopApp.swift": """
        import SwiftUI

        @main
        struct DesktopApp: App {
            var body: some Scene {
                WindowGroup {
                    EditorView()
                }
            }
        }
        """,
        "Views/Editor/EditorView.swift": """
        import SwiftUI

        struct EditorView: View {
            let coordinator = WorkspaceCoordinator()
            let bridge = WebViewBridge()

            var body: some View {
                Text(coordinator.title)
            }
        }
        """,
        "Bridge/WebViewBridge.swift": """
        import WebKit

        final class WebViewBridge {
            var webView: WKWebView?
            let coordinator = WorkspaceCoordinator()

            func pushDocument(_ markdown: String) {
                let script = JS.call("mvBridge.render", args: [markdown])
                _ = script
            }
        }
        """,
        "Resources/Editor/js/markview-bridge.js": """
        window.mvBridge = {
            send(type, payload) {
                window.webkit.messageHandlers.markview.postMessage({ type, payload });
            },
            render(markdown) {
                document.getElementById("root").textContent = markdown;
            }
        };
        """,
        "Models/Workspace/WorkspaceCoordinator.swift": """
        import Foundation

        final class WorkspaceCoordinator {
            let title = "Workspace"
            let database = SemanticDatabase()
            let runner = GitRunner()
            let github = GitHubClient()
            let record = CoreDocument(id: "1")

            func syncAll() {
                database.save(record)
                runner.runStatus(record)
                github.fetchPR(record)
            }
        }
        """,
        "Models/Database/SemanticDatabase.swift": """
        import Foundation

        final class SemanticDatabase {
            func save(_ doc: CoreDocument) {
                let sql = "INSERT INTO documents (id) VALUES (?)"
                _ = ("sqlite3_exec", sql, doc.id)
            }
        }
        """,
        "Models/Runner/GitRunner.swift": """
        import Foundation

        final class GitRunner {
            func runStatus(_ doc: CoreDocument) {
                let spec = SubprocessSpec(executable: "git", arguments: ["status", doc.id])
                _ = Subprocess.runBlocking(spec)
            }
        }
        """,
        "Models/Remote/GitHubClient.swift": """
        import Foundation

        final class GitHubClient {
            func fetchPR(_ doc: CoreDocument) {
                let url = URL(string: "https://api.github.com/repos/org/repo/pulls/" + doc.id)!
                _ = URLSession.shared.dataTask(with: url)
            }
        }
        """,
        "Core/CoreDocument.swift": """
        import Foundation

        struct CoreDocument: Sendable {
            let id: String
        }
        """,
    ]
}
