import Foundation

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    if condition() {
        print("ok   [swift] \(name)")
        passed += 1
    } else {
        fputs("FAIL [swift] \(name)\n", stderr)
        exit(1)
    }
}

let now = Date(timeIntervalSince1970: 1_765_000_000)

/// Who takes part in the web scenario, and in which apps.
struct WebCast {
    var actors: [QAActor] = [QAActor(id: "user", name: "Editor", app: "web")]
    var apps: [QAApp] = [QAApp(id: "web", name: "Web App")]
}

/// Where the web scenario runs.
struct WebTarget {
    var kind: QATargetKind = .local
    var url = "http://127.0.0.1:4123/editor"
}

func makeWebScenario(
    appKind: QAAppKind = .web,
    cast: WebCast = WebCast(),
    target: WebTarget = WebTarget(),
    baseline: QACondition? = nil,
    extraCondition: QACondition? = nil
) -> QAScenario {
    let actors = cast.actors
    let apps = cast.apps
    var nodes: [QANode] = [
        QANode(id: "open", kind: .action, title: "Open editor", actor: actors.first?.id, app: apps.first?.id, changesData: .no),
        QANode(id: "submit", kind: .action, title: "Apply changes", actor: actors.last?.id, app: apps.last?.id, changesData: .yes, condition: extraCondition),
        QANode(id: "verify", kind: .check, title: "Verify label", actor: actors.first?.id, app: apps.first?.id, changesData: .no)
    ]
    if actors.count == 1 {
        nodes[1].actor = actors[0].id
    }
    return QAScenario(
        id: "editor-save-scenario",
        title: "Editor save flow",
        goal: "Ensure Save draft label is correct",
        appKind: appKind,
        apps: apps,
        targets: [
            QATarget(
                id: "t1",
                kind: target.kind,
                name: target.kind == .production ? "Production" : "Local",
                locations: ["web": QALocation(url: target.url)]
            )
        ],
        actors: actors,
        baseline: baseline,
        nodes: nodes,
        edges: [QAEdge(from: "open", to: "submit"), QAEdge(from: "submit", to: "verify")],
        start: "open",
        selected: ["open>submit>verify"],
        created: now,
        updated: now
    )
}

func makeFinding(time: Double? = 4.0) -> QAFinding {
    QAFinding(
        id: "F-001",
        node: "verify",
        branch: "open>submit>verify",
        app: "web",
        kind: .defect,
        severity: .high,
        title: "Save button shows typo Save darft",
        detail: "Clicking Apply changes renders Save darft instead of Save draft.",
        proposal: "Fix label text to Save draft.",
        isDefect: true,
        time: time
    )
}
