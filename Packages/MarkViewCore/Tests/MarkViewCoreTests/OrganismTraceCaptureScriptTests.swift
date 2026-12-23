import Foundation
import XCTest
@testable import MarkViewCore

/// One repository and set of spans the capture script packages.
private struct CaptureScript {
    let url: URL
    let repo: URL
    let spans: URL
    let startNs: Int64

    func package(into out: URL, name: String, recordingId: String) -> SubprocessResult {
        Subprocess.runBlocking(SubprocessSpec(
            executable: url.path,
            arguments: [
                "--repo", repo.path,
                "--spans", spans.path,
                "--out", out.path,
                "--name", name,
                "--recording-id", recordingId,
                "--start-unix-nano", String(startNs),
                "--overwrite",
            ],
            timeout: 20
        ))
    }
}

extension OrganismTraceAndComparisonTests {
    // MARK: - Test 5: End-to-End Interoperability with tools/organism/capture-recording.sh

    func testCaptureScriptInteroperabilityForCommittedAndUntrackedLocalEdits() throws {
        let scriptURL = try captureScriptURL()
        let (script, cleanCommit) = try prepareCapture(script: scriptURL)

        try assertCommittedCapture(script, commit: cleanCommit)
        try assertLocalEditsCapture(script, commit: cleanCommit)
    }

    private func captureScriptURL() throws -> URL {
        let scriptURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // MarkViewCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // MarkViewCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("tools/organism/capture-recording.sh")
        guard FileManager.default.isExecutableFile(atPath: scriptURL.path) else {
            throw XCTSkip("tools/organism/capture-recording.sh not present")
        }
        return scriptURL
    }

    private func prepareCapture(script scriptURL: URL) throws -> (script: CaptureScript, commit: String) {
        let (repo, commit) = try createPaymentGoRepo(name: "capture-cli")
        try writeFile(".gitignore", content: "\(ProjectPaths.localFolderName)/\n", in: repo)
        let cleanCommit = try commitAll("Ignore local folder", in: repo)
        XCTAssertNotEqual(commit, cleanCommit)

        let baseNs: Int64 = 1_733_840_000_000_000_000
        let rawSpansURL = try makeTempBundleDir(name: "raw-spans").appendingPathComponent("spans.json")
        try writeJSON(
            makeOTLPPayload(
                serviceName: "payment-service",
                extraResourceAttrs: [otlpAttr("markview.git.commit", string: cleanCommit)],
                spans: [
                    TraceSpan(
                        spanId: "e000000000000001",
                        name: "gateway.charge",
                        baseNs: baseNs,
                        startMs: 10,
                        endMs: 40,
                        attributes: [
                            otlpAttr("code.file.path", string: "internal/adapter/gateway.go"),
                            otlpAttr("code.function.name", string: "Charge"),
                        ]
                    ).json,
                ]
            ),
            to: rawSpansURL
        )
        return (CaptureScript(url: scriptURL, repo: repo, spans: rawSpansURL, startNs: baseNs), cleanCommit)
    }

    private func assertCommittedCapture(_ script: CaptureScript, commit cleanCommit: String) throws {
        // 1. Package clean committed bundle with capture-recording.sh and import directly.
        let committedOut = try makeTempBundleDir(name: "cli-committed")
        let res1 = script.package(into: committedOut, name: "CLI Committed", recordingId: "cli-committed-1")
        XCTAssertTrue(res1.succeeded, "capture-recording.sh committed failed: \(res1.stderr)")
        let importedCommitted = try OrganismTraceImporter.importRecording(bundleURL: committedOut, repoRoot: script.repo)
        XCTAssertEqual(importedCommitted.sourceKind, .committed)
        XCTAssertEqual(importedCommitted.snapshotId, OrganismSnapshotIdentity.committedId(gitRevision: cleanCommit))
    }

    private func assertLocalEditsCapture(_ script: CaptureScript, commit cleanCommit: String) throws {
        // 2. Add an untracked Go file, package local-edits bundle with capture-recording.sh, and import directly!
        let repo = script.repo
        let untrackedPath = "internal/adapter/experimental_retry.go"
        let untrackedCode = "package adapter\n\nfunc ExperimentalRetry() bool {\n    return true\n}\n"
        try writeFile(untrackedPath, content: untrackedCode, in: repo)

        let localOut = try makeTempBundleDir(name: "cli-local")
        let res2 = script.package(into: localOut, name: "CLI Local Edits", recordingId: "cli-local-1")
        XCTAssertTrue(res2.succeeded, "capture-recording.sh local-edits failed: \(res2.stderr)")
        let importedLocal = try OrganismTraceImporter.importRecording(bundleURL: localOut, repoRoot: repo)
        XCTAssertEqual(importedLocal.sourceKind, .localEdits)
        XCTAssertTrue(importedLocal.snapshotId.hasPrefix("local:\(cleanCommit):"))

        // Verify the captured untracked file was persisted under the local-edits snapshot!
        let savedUntracked = try XCTUnwrap(
            OrganismStorage.capturedSourceFileURL(
                snapshotId: importedLocal.snapshotId,
                relativePath: untrackedPath,
                in: repo
            )
        )
        XCTAssertEqual(try String(contentsOf: savedUntracked, encoding: .utf8), untrackedCode)
    }
}
