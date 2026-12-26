import XCTest
@testable import MarkViewCore

final class EntryScenariosTests: XCTestCase {
    private func find(_ texts: [String: String]) -> [EntryScenario] {
        EntryScenarios.find(SourceCodeIndex.analyze(texts: texts)) { texts[$0] ?? "" }
    }

    func testButtonIsFollowedThroughTypedPropertiesToTheStore() throws {
        let found = find([
            "view.swift": """
            struct SaveView: View {
                let model: DocumentModel
                var body: some View {
                    Button("Save") { model.save() }
                }
            }
            """,
            "model.swift": """
            final class DocumentModel {
                let store: DocumentStore
                func save() { store.write() }
            }
            final class DocumentStore {
                func write() { run("INSERT INTO documents VALUES (1)") }
            }
            """
        ])
        let save = try XCTUnwrap(found.first)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(save.kind, .ui)
        XCTAssertEqual(save.title, "Button “Save”")
        XCTAssertEqual(save.steps.map(\.call), ["Button “Save”", "save", "write"])
        XCTAssertEqual(save.steps.last?.path, "model.swift")
        XCTAssertEqual(save.steps.last?.line, 3)
        XCTAssertEqual(save.touches.map(\.resource), ["database"])
    }

    func testRoutesCommandsMessagesAndTimersEachStartAScenario() {
        let found = find([
            "server.js": """
            function createOrder(req) { saveOrder(req); }
            function saveOrder(order) { db.query("SELECT id FROM orders"); }
            app.post('/orders', createOrder);
            bus.on('order.paid', function (e) { saveOrder(e); });
            setInterval(saveOrder, 1000);
            const sample = "app.get('/not-real', createOrder)";
            """,
            "tool.py": """
            @cli.command("sync")
            def sync_all():
                push()

            def push():
                pass

            if __name__ == "__main__":
                sync_all()
            """
        ])
        XCTAssertEqual(found.map(\.kind), [.program, .route, .cli, .event, .job])
        XCTAssertEqual(found.map(\.title), ["Program start · tool.py", "Request /orders", "Command “sync”",
                                            "On message “order.paid”", "Timer → saveOrder"])
        XCTAssertEqual(found[1].steps.map(\.call), ["createOrder", "saveOrder"])
        XCTAssertEqual(found[1].line, 3)
        XCTAssertEqual(found[2].steps.map(\.call), ["sync_all", "push"])
    }

    func testEveryEntryPointIsKeptAndTestFilesAreNot() {
        let buttons = (1...9).map { "Button(\"B\($0)\") { }" }.joined(separator: "\n")
        let found = find([
            "many.swift": "struct Many: View {\n    var body: some View {\n\(buttons)\n    }\n}",
            "check.swift": "import XCTest\nfunc main() {}"
        ])
        XCTAssertEqual(found.count, 9)
        XCTAssertTrue(found.allSatisfy { $0.kind == .ui })
    }
}
