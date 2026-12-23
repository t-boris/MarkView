import Foundation

/// What the views, the tests and the other parts read from the session, forwarded to the part that owns it, and what the session derives from its scenario.
extension StudioSession {
    var screens: [StudioScreen] { screenBook.entries.map(\.screen) }

    /// Unsaved editor buffers of files in the project (path relative to the root → text).
    func editorBuffers() -> [String: String] { windowServices?.studioEditorBuffers(root: root) ?? [:] }

    /// Counts an assistant run in the workspace's usage.
    func recordUsage(_ input: Int, _ output: Int, _ cost: Double) { windowServices?.studioRecordUsage(input, output, cost) }

    func openFile(_ url: URL) { windowServices?.studioOpenFile(url) }

    func featureStore() -> FeatureStore? { windowServices?.studioFeatureStore() }

    var busy: String? { workStore.busy }

    var busyDetail: String {
        get { workStore.busyDetail }
        set { workStore.busyDetail = newValue }
    }

    var pendingTurn: PendingTurn? {
        get { workStore.pendingTurn }
        set { workStore.pendingTurn = newValue }
    }

    func runWork(_ title: String, pending: PendingTurn? = nil, _ work: @escaping @MainActor (StudioSession) async -> Void) {
        workStore.runWork(title, pending: pending, work)
    }

    func awaitWork() async { await workStore.awaitWork() }

    func showBusyDetail(_ text: String) { workStore.showBusyDetail(text) }

    func cancelWork() { workStore.cancelWork() }

    /// The one way a part starts a task that goes on after its call: the task holds this session until it ends (see `StudioWork.startPartTask`).
    @discardableResult
    func startPartTask(_ body: @escaping @MainActor (StudioSession) async -> Void) -> Task<Void, Never> { workStore.startPartTask(body) }

    func progress(_ activity: CLICompletion.Activity) { workStore.progress(activity) }

    var history: [StudioOperation] { historyStore.history }

    var conversation: [StudioOperation] { historyStore.conversation }

    func clearConversation() { historyStore.clearConversation() }

    func keep(_ id: String) { historyStore.keep(id) }

    func replace(_ operation: StudioOperation) { historyStore.replace(operation) }

    var undoConflicts: [String: [(path: String, merged: String)]] { changeFlow.undoConflicts }

    func change(_ text: String, attachments: [ImageAttachment] = [], clarification: String? = nil,
                replacing pending: StudioOperation? = nil, destination: StudioScreen? = nil) {
        changeFlow.change(text, attachments: attachments, clarification: clarification, replacing: pending, destination: destination)
    }

    func answerClarification(_ operation: StudioOperation, choice: String, attachments: [ImageAttachment] = []) {
        changeFlow.answerClarification(operation, choice: choice, attachments: attachments)
    }

    func undo(_ id: String) { changeFlow.undo(id) }

    func resolveUndoConflictInEditor(_ id: String) { changeFlow.resolveUndoConflictInEditor(id) }

    var captures: [StudioCapture] { captureStore.captures }

    var comparison: Comparison? {
        get { captureStore.comparison }
        set { captureStore.comparison = newValue }
    }

    var comparisonEnlarged: Bool {
        get { captureStore.comparisonEnlarged }
        set { captureStore.comparisonEnlarged = newValue }
    }

    func captureNow() { captureStore.captureNow() }

    func compare(_ beforeID: String, _ afterID: String, enlarge: Bool = false) { captureStore.compare(beforeID, afterID, enlarge: enlarge) }

    func url(of capture: StudioCapture) -> URL { captureStore.url(of: capture) }

    var packages: [StudioPackage] { packageStore.packages }

    var exportableOperations: [StudioOperation] { packageStore.exportableOperations }

    func exportFeature(title: String, summary: String, operations ids: [String]) {
        packageStore.exportFeature(title: title, summary: summary, operations: ids)
    }

    func revalidatePackages() async { await packageStore.revalidatePackages() }

    var requests: [RequestRecord] { requestPath.requests }

    var rulesArrivedLate: Bool {
        get { requestPath.rulesArrivedLate }
        set { requestPath.rulesArrivedLate = newValue }
    }

    var servedAnswers: [StudioDataFix.Served] { requestPath.servedAnswers }

    var servedRules: [String] { requestPath.servedRules }

    var mode: Mode {
        get { elementPicker.mode }
        set { elementPicker.mode = newValue }
    }

    var selection: StudioSelectionContext? { elementPicker.selection }

    func setMode(_ next: Mode) { elementPicker.setMode(next) }

    func selectParent() { elementPicker.selectParent() }

    func selectChild() { elementPicker.selectChild() }

    func clearSelection() { elementPicker.clearSelection() }

    var title: String { "UI Studio" + (target.map { " — \($0.label)" } ?? "") }

    var viewport: StudioViewport { scenario.viewport }

    var presets: [StudioScenario] { StudioScenarioCompatibility.presets(spec: spec, base: scenarioBase) }

    var appFolder: URL { target?.folder ?? root }

    var isPreparing: Bool { preparation.records.values.contains { $0.status == .preparing || $0.status == .waiting } }

    private var scenarioBase: StudioScenario {
        var base = scenario
        base.data = nil
        base.overrides = []
        base.steps = []
        base.expectedPath = nil
        base.expectedSelector = nil
        return base
    }
}
