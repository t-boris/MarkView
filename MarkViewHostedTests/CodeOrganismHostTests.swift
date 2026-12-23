import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension EditorHostTests {
    func testOrganismCommandsParseAndRejectMalformedPayloads() {
        checkBoundaryAndBuildCommands()
        checkSnapshotAndCameraCommands()
        checkRecordingCommands()
        checkSourceAndMappingCommands()
    }

    private func checkBoundaryAndBuildCommands() {
        let invalid: [String: Any] = ["snapshotId": "live:workspace", "token": UUID().uuidString,
                                     "kind": "move", "source": "orders", "members": [3], "target": "risk"]
        XCTAssertNil(XRayCommand.parse("organismBoundaryPreview", payload: invalid))
        XCTAssertNil(XRayCommand.parse("organismBoundaryApply", payload: ["snapshotId": "a", "token": "../rules"]))

        XCTAssertEqual(
            XRayCommand.parse("organismBuild", payload: [:]),
            .organismBuild(mode: nil, gitRevision: nil, includeTestsAndDocs: false)
        )
        XCTAssertEqual(
            XRayCommand.parse("organismBuild", payload: ["mode": "live", "includeTestsAndDocs": true]),
            .organismBuild(mode: "live", gitRevision: nil, includeTestsAndDocs: true)
        )
        XCTAssertEqual(
            XRayCommand.parse("organismBuild", payload: ["mode": "commit", "gitRevision": "abc1234"]),
            .organismBuild(mode: "commit", gitRevision: "abc1234", includeTestsAndDocs: false)
        )
        XCTAssertNil(XRayCommand.parse("organismBuild", payload: ["mode": "invalid"]))
        XCTAssertNil(XRayCommand.parse("organismBuild", payload: ["gitRevision": "--exec=bad"]))
    }

    private func checkSnapshotAndCameraCommands() {
        XCTAssertEqual(
            XRayCommand.parse("organismSelectSnapshot", payload: ["snapshotId": "commit:abc"]),
            .organismSelectSnapshot(snapshotId: "commit:abc")
        )
        XCTAssertNil(XRayCommand.parse("organismSelectSnapshot", payload: ["snapshotId": "  "]))

        XCTAssertEqual(XRayCommand.parse("organismCaptureLocal", payload: [:]), .organismCaptureLocal)

        XCTAssertEqual(
            XRayCommand.parse("organismCamera", payload: [
                "snapshotId": "commit:abc",
                "position": ["x": 1, "y": 2, "z": 3],
                "target": ["x": 0, "y": 0, "z": 0],
                "fov": 50
            ]),
            .organismCamera(
                snapshotId: "commit:abc",
                camera: OrganismCameraState(
                    position: OrganismVec3(x: 1, y: 2, z: 3),
                    target: OrganismVec3(x: 0, y: 0, z: 0),
                    fov: 50
                )
            )
        )
        XCTAssertNil(XRayCommand.parse("organismCamera", payload: [
            "snapshotId": "commit:abc",
            "position": ["x": 1, "y": 2, "z": 3],
            "target": ["x": 0, "y": 0, "z": 0],
            "fov": 5
        ]))
    }

    private func checkRecordingCommands() {
        XCTAssertEqual(XRayCommand.parse("organismImportTrace", payload: [:]), .organismImportTrace(path: nil))
        XCTAssertEqual(
            XRayCommand.parse("organismImportTrace", payload: ["path": "/tmp/run-1"]),
            .organismImportTrace(path: "/tmp/run-1")
        )

        XCTAssertEqual(
            XRayCommand.parse("organismSelectRecording", payload: ["recordingId": "rec-1"]),
            .organismSelectRecording(recordingId: "rec-1")
        )
        XCTAssertEqual(XRayCommand.parse("organismSelectRecording", payload: [:]), .organismSelectRecording(recordingId: nil))

        XCTAssertEqual(
            XRayCommand.parse("organismCompare", payload: ["recordingIdA": "a", "recordingIdB": "b"]),
            .organismCompare(recordingIdA: "a", recordingIdB: "b")
        )
        XCTAssertNil(XRayCommand.parse("organismCompare", payload: ["recordingIdA": "a"]))
        XCTAssertEqual(
            XRayCommand.parse("organismCompareRevisions", payload: ["baseRevision": "main", "targetRevision": "live", "includeTestsAndDocs": false]),
            .organismCompareRevisions(baseRevision: "main", targetRevision: "live", includeTestsAndDocs: false)
        )
        XCTAssertEqual(
            XRayCommand.parse("organismCompareRevisions", payload: [:]),
            .organismCompareRevisions(baseRevision: nil, targetRevision: nil, includeTestsAndDocs: false)
        )
        XCTAssertNil(XRayCommand.parse("organismCompareRevisions", payload: ["baseRevision": "--evil"]))

        XCTAssertEqual(
            XRayCommand.parse("organismDeleteRecording", payload: ["recordingId": "rec-1"]),
            .organismDeleteRecording(recordingId: "rec-1")
        )
        XCTAssertNil(XRayCommand.parse("organismDeleteRecording", payload: [:]))
    }

    private func checkSourceAndMappingCommands() {
        XCTAssertEqual(
            XRayCommand.parse("organismOpenSource", payload: ["snapshotId": "commit:abc", "path": "internal/payment/handler.go", "line": 7]),
            .organismOpenSource(.init(snapshotId: "commit:abc", path: "internal/payment/handler.go", line: 7, endLine: nil))
        )
        XCTAssertNil(XRayCommand.parse("organismOpenSource", payload: ["snapshotId": "commit:abc", "path": "../secret.txt"]))
        XCTAssertNil(XRayCommand.parse("organismOpenSource", payload: ["snapshotId": "commit:abc", "path": "/etc/passwd"]))

        XCTAssertEqual(
            XRayCommand.parse("organismSearchContent", payload: ["query": "  orders.created "]),
            .organismSearchContent(query: "orders.created")
        )
        XCTAssertEqual(XRayCommand.parse("organismSearchContent", payload: ["query": ""]), .organismSearchContent(query: ""))
        XCTAssertNil(XRayCommand.parse("organismSearchContent", payload: [:]))
        XCTAssertNil(XRayCommand.parse("organismSearchContent", payload: ["query": String(repeating: "x", count: 201)]))
        checkMappingCommands()
    }

    private func checkMappingCommands() {
        XCTAssertEqual(
            XRayCommand.parse("organismSaveMapping", payload: [
                "kind": "serviceOperation",
                "service": "payment-svc",
                "operation": "POST /pay",
                "targetKind": "function",
                "filePath": "internal/payment/handler.go",
                "functionName": "Charge"
            ]),
            .organismSaveMapping(.init(
                kind: .serviceOperation,
                id: nil,
                service: "payment-svc",
                operation: "POST /pay",
                targetKind: "function",
                modulePath: nil,
                filePath: "internal/payment/handler.go",
                enclosingType: nil,
                functionName: "Charge",
                line: nil
            ))
        )
        XCTAssertNil(XRayCommand.parse("organismSaveMapping", payload: ["kind": "serviceOnly", "service": "svc"]))
        XCTAssertEqual(
            XRayCommand.parse("organismDeleteMapping", payload: ["kind": "serviceOnly", "id": "rule-1"]),
            .organismDeleteMapping(kind: .serviceOnly, id: "rule-1")
        )
    }

}
