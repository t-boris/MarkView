import AppKit
import XCTest
@testable import MarkView

extension EditorHostTests {
    @MainActor
    func testQAGraphWheelDetachesAndReleasesAfterWindowChanges() async {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        weak var released: QAGraphWheelView?
        do {
            let wheel = QAGraphWheelView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            released = wheel
            window.contentView?.addSubview(wheel)
            wheel.removeFromSuperview()
            window.contentView?.addSubview(wheel)
            wheel.removeFromSuperview()
        }
        await Task.yield()
        XCTAssertNil(released)
        window.close()
    }

    @MainActor
    func testClusterNamingSchemaIncludesGroupsOnlyForSingleBatch() throws {
        let single = ArchitectureStore.clusterNamingSchema(single: true)
        let multi = ArchitectureStore.clusterNamingSchema(single: false)
        let singleProperties = try XCTUnwrap(single["properties"] as? [String: Any])
        let multiProperties = try XCTUnwrap(multi["properties"] as? [String: Any])
        XCTAssertEqual(Set(singleProperties.keys), ["clusters", "system", "subsystems"])
        XCTAssertEqual(Set(multiProperties.keys), ["clusters"])
        XCTAssertEqual(Set(try XCTUnwrap(single["required"] as? [String])), ["clusters", "system", "subsystems"])
        XCTAssertEqual(try XCTUnwrap(multi["required"] as? [String]), ["clusters"])
    }

    @MainActor
    func testPrototypeWaiterTimesOutAndCancels() async throws {
        let timed = PrototypeWaiter<String?>()
        do {
            _ = try await timed.wait(within: 0.03, timeoutMessage: "test timeout")
            XCTFail("An unanswered call must time out")
        } catch let error as PrototypeScreenshots.Failure {
            XCTAssertEqual(error, .timedOut("test timeout"))
        }
        timed.finish(.success("late"))
        do {
            _ = try await timed.wait(within: 1, timeoutMessage: "unused")
            XCTFail("A late result must not replace the timeout")
        } catch let error as PrototypeScreenshots.Failure {
            XCTAssertEqual(error, .timedOut("test timeout"))
        }

        let cancelled = PrototypeWaiter<Void>()
        let task = Task { @MainActor in try await cancelled.wait(within: 10, timeoutMessage: "unused") }
        await Task.yield()
        task.cancel()
        do {
            try await task.value
            XCTFail("A cancelled call must stop waiting")
        } catch is CancellationError {}
        cancelled.finish(.success(()))
    }

    @MainActor
    func testPrototypeScreenshotRendersLocalPage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("markview-screenshot-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "<html><body><h1>Prototype</h1></body></html>".write(to: folder.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        let png = try await PrototypeScreenshots().capture(.init(site: folder, screen: nil, page: nil))
        XCTAssertNotNil(NSImage(data: png))
    }

    @MainActor
    func testStudioPageCallCompletesOrCancelsOnce() async throws {
        let completed = StudioPageCall()
        let answer: StudioPageValue = try await withCheckedThrowingContinuation { continuation in
            XCTAssertTrue(completed.begin(continuation))
            completed.finish(.success("answer"))
            completed.cancel()
        }
        XCTAssertEqual(answer.value as? String, "answer")

        let cancelled = StudioPageCall()
        do {
            let _: StudioPageValue = try await withCheckedThrowingContinuation { continuation in
                XCTAssertTrue(cancelled.begin(continuation))
                cancelled.cancel()
                cancelled.finish(.success("too late"))
            }
            XCTFail("Cancellation must finish the call")
        } catch is CancellationError {
            // Expected: a late WebKit reply cannot resume the continuation a second time.
        }

        let cancelledBeforeStart = StudioPageCall()
        cancelledBeforeStart.cancel()
        do {
            let _: StudioPageValue = try await withCheckedThrowingContinuation { continuation in
                XCTAssertFalse(cancelledBeforeStart.begin(continuation))
            }
            XCTFail("Cancellation before start must finish the call")
        } catch is CancellationError {}
    }
}
