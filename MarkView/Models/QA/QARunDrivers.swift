import Foundation

// End-to-End QA: what a run is given to work with and what it tells: the players' browsers or applications, the API executor, the
// assistant, and the events the observer receives.

/// One browser (or application) session that belongs to one player. Sessions of different players never share cookies or storage.
protocol QAActorDriver: AnyObject, Sendable {
    func open(_ address: String) async throws
    func observe() async throws -> QAObservation
    /// Does what the action says and answers, in a few words, what came of it. A failed action throws.
    func perform(_ action: QAAction) async throws -> String
    func screenshot() async -> Data?
    func inputMark(for action: QAAction) async -> QAInputMark
    /// Captures live DOM locator candidates and field metadata for a web action right before execution.
    func recordedTarget(for action: QAAction) async -> QARecordedTargetCapture?
    /// Makes the session's requests fail, wait or answer with a status; the fault is armed before the page loads.
    func arm(_ fault: QAFault) async throws
    /// How many requests the armed faults have met so far.
    func faultHits() async -> Int
    /// What the page shows by measure (small text, low contrast, clipped content…) for the review; nil when it cannot be measured.
    func measure() async -> QAPageEvidence?
    func close() async
    func sessionIdentity() async -> String?
}

extension QAActorDriver {
    func sessionIdentity() async -> String? { nil }
    func measure() async -> QAPageEvidence? { nil }
    func inputMark(for action: QAAction) async -> QAInputMark { QAInputMark(kind: action.kind, direction: action.direction) }
    func recordedTarget(for action: QAAction) async -> QARecordedTargetCapture? { nil }
}

struct QADriverRequest: Sendable {
    /// Nil for the session that prepares data and is nobody's.
    var actor: QAActor?
    var app: QAApp
    /// Where the application is, in the chosen environment: a web address, or the bundle identifier of the installed application.
    var address: String
    var login: QALoginReference?
    var startupPolicy: QANativeStartupPolicy = .launch
}

/// API steps execute the saved request once and check its response without an assistant deciding the verdict.
protocol QAAPIExecuting: AnyObject, Sendable {
    func execute(_ request: QAAPIRequest) async throws -> QAAPIResult
}

protocol QADriverFactory: AnyObject, Sendable {
    func makeDriver(_ request: QADriverRequest) async throws -> QAActorDriver
}

/// The assistant: one structured answer to one prompt. What it costs is the caller's to account for.
protocol QAAssistant: AnyObject, Sendable {
    func decide(system: String, prompt: String, schema: [String: Any], isolation: isolated (any Actor)?) async throws -> Any?
}

/// One look at an actor's page. `isNew` when it is a screen that actor had not shown before (REQ-008): only such a screen is measured and
/// worth a review.
struct QAScreenEvent {
    var branch: String
    var node: String?
    var actor: String?
    var observation: QAObservation
    var isNew: Bool
    var png: Data?
    var evidence: QAPageEvidence?
    /// What the step has cost so far, and what the branch has cost up to now.
    var stepEffort: QAEffort
    var branchEffort: QAEffort
}

enum QARunEvent {
    case runStarted(id: String, branches: [String])
    case branchStarted(branch: String, label: String)
    case narration(QATimelineEntry)
    /// What an actor's page showed at one turn.
    case screen(QAScreenEvent)
    case paused(branch: String, Bool)
    /// The target and a clean picture immediately before input; failed attempts reuse that same picture.
    case input(branch: String, actor: String?, mark: QAInputMark, png: Data?)
    case nodeStarted(branch: String, node: String, actor: String?, title: String)
    case nodeFinished(branch: String, node: String, effort: QAEffort)
    case branchFinished(QACheckResult)
    case runFinished(QARunRecord)
}

protocol QARunObserver: AnyObject, Sendable {
    func handle(_ event: QARunEvent)
}
