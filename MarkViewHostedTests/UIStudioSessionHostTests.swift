// A real UI Studio session (StudioSession) against a real development server (python3 -m http.server) in a git project:
// readiness, simulated shared state and Reset, selection that finds the source, a read-only question, a verified source
// change, selective undo with an independent and an overlapping later edit, a change that breaks the build and leaves a
// stale preview, preparation of an unknown request, captures and their comparison, feature export with package
// revalidation, and the server ownership rules on close. The assistant is answered by the isolated test fixture.
import AppKit
import WebKit
import MarkViewCore
import XCTest
@testable import MarkView

final class UIStudioSessionHostTests: XCTestCase {
    @MainActor private func withAssistant(_ work: () async -> Void) async {
        studioAssistant.reset()
        let previousTimeout = StudioSession.expectedStateTimeout
        StudioSession.expectedStateTimeout = 1
        AIAssistantRunner.setTestRunner(studioAssistant.run)
        defer { StudioSession.expectedStateTimeout = previousTimeout; AIAssistantRunner.setTestRunner(nil) }
        await work()
    }

    @MainActor func testSession() async {
        studioAssistant.reset()
        await runUIStudioSession()
    }

    @MainActor func testSessionCollectsItsChangesInAPullRequest() async {
        studioAssistant.reset()
        await runUIStudioSessionPullRequest()
    }

    @MainActor func testSessionSelectionAndRecording() async {
        studioAssistant.reset()
        await runUIStudioSessionSelectionAndRecording()
    }

    @MainActor func testSessionContextChanges() async {
        studioAssistant.reset()
        await runUIStudioSessionContextChanges()
    }

    @MainActor func testSessionImagesBrowserAndStandIns() async {
        studioAssistant.reset()
        await runUIStudioSessionImagesBrowserAndStandIns()
    }

    @MainActor func testEnvironmentAndNetworking() async {
        await withAssistant {
            await environmentMapChecks()
            await routeMapChecks()
            await externalServerCheck()
        }
    }

    @MainActor func testServerRequestsAndLogging() async {
        await withAssistant {
            await serverRequestChecks()
            await lateRuleChecks()
        }
    }

    @MainActor func testServerClockAndLogging() async {
        await withAssistant {
            await serverClockChecks()
            await logChecks()
        }
    }

    @MainActor func testAuthenticationAndRecovery() async {
        await withAssistant {
            await authChecks()
            await authWithoutRealKeyChecks()
            await ipcSessionChecks()
        }
    }

    @MainActor func testRecoveryFixDataAndDynamicServer() async {
        await withAssistant {
            await fixDataChecks()
            await hashRouteChecks()
            await dependencyInstallChecks()
            await dynamicServerChecks()
        }
    }

    @MainActor func testAutoRepair() async {
        await withAssistant { await autoRepairChecks() }
    }

    @MainActor func testEnvironmentReview() async {
        await withAssistant { await environmentReviewChecks() }
    }

    @MainActor func testScreenPreparationAndSignInRepair() async {
        await withAssistant {
            await screenPreparationChecks()
            await placeholderScreenChecks()
        }
    }

    @MainActor func testSignInRepair() async {
        await withAssistant {
            await signInRepairChecks()
        }
    }

    @MainActor func testServerOfAnotherProject() async {
        await withAssistant { await foreignServerChecks() }
    }

    @MainActor func testPreviewConfiguration() async {
        await withAssistant { await previewConfigurationChecks() }
    }

    @MainActor func testScreensSideBySide() async {
        await withAssistant { await sideBySideScreenChecks() }
    }
}
