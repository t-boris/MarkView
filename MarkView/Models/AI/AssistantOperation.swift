#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Everything MarkView asks an assistant to do, one entry per operation: the name a person knows it by, the screen that shows
/// its result, and the type of work it is. The usage ledger files every call under its operation, so what a call was is
/// declared here and never read from the text of a name.
///
/// The raw value is the id kept in stored records; it never changes once shipped. A new operation is a new case and its line in
/// `entry`; the compiler refuses one without the other.
enum AssistantOperation: String, CaseIterable, Sendable {
    // X-Ray
    case xrayInterpretation = "xray-interpretation"
    case xrayActions = "xray-actions"
    case xraySystemBoundary = "xray-system-boundary"
    case xraySystemInventory = "xray-system-inventory"
    case xrayDeployment = "xray-deployment"
    case xrayBook = "xray-book"
    case xrayLink = "xray-link"
    case xrayDescribe = "xray-describe"
    case xraySearch = "xray-search"
    case xrayFinding = "xray-finding"
    case xrayPrQuestion = "xray-pr-question"
    case xrayPrReview = "xray-pr-review"
    case xrayPrAnalysis = "xray-pr-analysis"
    case xrayPrFile = "xray-pr-file"
    case xrayOutline = "xray-outline"
    case codeArchitecture = "code-architecture"
    case codeSequence = "code-sequence"
    case codeQuestion = "code-question"
    case processDiscovery = "process-discovery"
    case processGraph = "process-graph"
    case processTranslation = "process-translation"
    case changeReview = "change-review"
    case importance = "importance"
    case searchTerms = "search-terms"
    case understand = "understand"
    case understandScope = "understand-scope"
    case selectionAction = "selection-action"
    case explainFile = "explain-file"
    case livingQuestion = "living-question"
    case livingRating = "living-rating"
    case livingExplain = "living-explain"
    case livingNames = "living-names"
    // Project audit
    case auditLayers = "Audit: define layers"
    case auditOwnRules = "Audit: check own rules"
    case auditRulesReview = "Audit: review the rules"
    case auditSlice = "Audit: read a slice"
    case auditFindings = "Audit: check findings"
    // Documents and diagrams of the workspace
    case diagram = "diagram"
    case codeMap = "codemap"
    case auditPlan = "audit"
    case critic = "critic"
    case translateChunk = "translate-chunk"
    case pdfBook = "pdf-book"
    case presentationOverview = "presentation:overview"
    case presentationTopic = "presentation:topic"
    case discussion = "discussion"
    // Research
    case researchPlan = "research:plan"
    case researchBranch = "research:branch"
    case researchMap = "research:map"
    case researchVerify = "research:verify"
    case researchFollowup = "research:followup"
    case researchRetry = "research:retry"
    case researchComment = "research:comment"
    case mapReport = "map-report"
    case mapTranslate = "map-translate"
    case mapDraw = "map-draw"
    case mapReportDiagram = "map-report-diagram"
    case insightSkeleton = "insight-skeleton"
    case insightClassify = "insight-classify"
    case insightSection = "insight-section"
    case insightSectionRetry = "insight-section-retry"
    // Features and bugs
    case intakeFeature = "intake:feature"
    case intakeQuickFeature = "intake:quick-feature"
    case intakeBug = "intake:bug"
    case explore = "explore"
    case answer = "answer"
    case decide = "decide"
    case decideall = "decideall"
    case options = "options"
    case pros = "pros"
    case resolveopts = "resolveopts"
    case resolve = "resolve"
    case featureResearch = "research"
    case featureAction = "action"
    case createRequirement = "create-req"
    case createDecision = "create-dec"
    case createQuestion = "create-q"
    case featureChat = "chat"
    case consolidate = "consolidate"
    case outdated = "outdated"
    case featureReview = "review"
    case criteria = "criteria"
    case decompose = "decompose"
    case applyChanges = "apply"
    case ingest = "ingest"
    case featurePreview = "preview"
    case basketSuggest = "basket:suggest"
    case discussBug = "discuss:bug"
    case bugInvestigation = "bug"
    case validityBug = "validity:bug"
    // Prototype and UI Studio
    case prototypePlan = "prototype:plan"
    case prototypeFoundation = "prototype:foundation"
    case prototypeScreen = "prototype:screen"
    case prototypeComponent = "prototype:component"
    case prototypeRevise = "prototype:revise"
    case prototypeSpec = "prototype:spec"
    case prototypeHandoff = "prototype:handoff"
    case uiStudioPrepare = "ui-studio:prepare"
    case uiStudioStart = "ui-studio:start"
    case uiStudioEdit = "ui-studio:edit"
    case uiStudioFixData = "ui-studio:fix-data"
    case uiStudioDatabaseSeed = "ui-studio:database-seed"
    case uiStudioReview = "ui-studio:review"
    case uiStudioScreens = "ui-studio:screens"
    case uiStudioScreen = "ui-studio:screen"
    case uiStudioMap = "ui-studio:map"
    case uiStudioMapRefill = "ui-studio:map-refill"
    case uiStudioMapGroup = "ui-studio:map-group"
    // QA
    case qaGenerate = "qa-generate"
    case qaDiscuss = "qa-discuss"
    case qaSummary = "qa-summary"
    case qaReview = "qa-review"
    case qaStep = "qa-step"
    // Cockpit
    case cockpitPlan = "cockpit-plan"
    case cockpitSupervisor = "cockpit-supervisor"
    case cockpitSupervisorDecision = "cockpit-supervisor-decision"
    case cockpitSupervisorConversation = "cockpit-supervisor-conversation"
    // Delivery
    case projectOperations = "project-operations"
    case deploymentsAsk = "deployments-ask"
    case githubExplainFailure = "github-explain-failure"
}

extension AssistantOperation {
    /// The operation as the person knows it.
    var title: String { entry.title }

    /// The title of the operation whose calls the usage ledger stores under `id`; nil for an id that is no operation of this
    /// list (the calls of a session, an operation a later MarkView added).
    static func title(ofStored id: String) -> String? { stored[id]?.title }

    private static let stored = Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0) })
    /// Where its result is read; nil when a job files it under a document or the feature shows the assumptions itself.
    var screen: AssistantWork.Screen? { entry.screen }
    /// The type of work a call of it is.
    var work: UsageWork { entry.work }

    private struct Entry {
        let title: String
        let screen: AssistantWork.Screen?
        let work: UsageWork

        init(_ title: String, _ screen: AssistantWork.Screen?, _ work: UsageWork) {
            self.title = title
            self.screen = screen
            self.work = work
        }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private var entry: Entry {
        switch self {
        case .xrayInterpretation: return Entry("X-Ray interpretation", .xray, .analysis)
        case .xrayActions: return Entry("X-Ray actions", .xray, .analysis)
        case .xraySystemBoundary: return Entry("X-Ray system boundary", .xray, .analysis)
        case .xraySystemInventory: return Entry("X-Ray system inventory", .xray, .analysis)
        case .xrayDeployment: return Entry("X-Ray deployment", .xray, .analysis)
        case .xrayBook: return Entry("X-Ray book", .xray, .analysis)
        case .xrayLink: return Entry("X-Ray link", .xray, .analysis)
        case .xrayDescribe: return Entry("X-Ray description", .xray, .analysis)
        case .xraySearch: return Entry("X-Ray search", .xray, .analysis)
        case .xrayFinding: return Entry("X-Ray finding", .xray, .review)
        case .xrayPrQuestion: return Entry("Pull request question", .xray, .review)
        case .xrayPrReview: return Entry("Pull request review", .xray, .review)
        case .xrayPrAnalysis: return Entry("Change analysis", .xray, .review)
        case .xrayPrFile: return Entry("Changed file notes", .xray, .review)
        case .xrayOutline: return Entry("Document outline", .xray, .analysis)
        case .codeArchitecture: return Entry("X-Ray code analysis", .xray, .analysis)
        case .codeSequence: return Entry("X-Ray trace", .xray, .analysis)
        case .codeQuestion: return Entry("Code question", .xray, .analysis)
        case .processDiscovery: return Entry("Process discovery", .xray, .analysis)
        case .processGraph: return Entry("Process diagram", .xray, .analysis)
        case .processTranslation: return Entry("Process translation", .xray, .documents)
        case .changeReview: return Entry("Change review", .changeReview, .review)
        case .importance: return Entry("File importance", .xray, .analysis)
        case .searchTerms: return Entry("Search", .xray, .analysis)
        case .understand: return Entry("Explanation", .xray, .analysis)
        case .understandScope: return Entry("Explanation", .xray, .analysis)
        case .selectionAction: return Entry("Selection", .xray, .analysis)
        case .explainFile: return Entry("Explain file", nil, .analysis)
        case .livingQuestion: return Entry("Living question", nil, .analysis)
        case .livingRating: return Entry("Living rating", nil, .analysis)
        case .livingExplain: return Entry("Living explanation", nil, .analysis)
        case .livingNames: return Entry("Living names", nil, .analysis)
        case .auditLayers: return Entry("Audit: define layers", nil, .analysis)
        case .auditOwnRules: return Entry("Audit: check own rules", nil, .analysis)
        case .auditRulesReview: return Entry("Audit: review the rules", nil, .analysis)
        case .auditSlice: return Entry("Audit: read a slice", nil, .analysis)
        case .auditFindings: return Entry("Audit: check findings", nil, .analysis)
        case .diagram: return Entry("Diagram", nil, .documents)
        case .codeMap: return Entry("Code map", nil, .analysis)
        case .auditPlan: return Entry("Audit plan", nil, .analysis)
        case .critic: return Entry("Critic", nil, .review)
        case .translateChunk: return Entry("Translation", nil, .documents)
        case .pdfBook: return Entry("Book PDF", nil, .documents)
        case .presentationOverview: return Entry("Presentation", .presentations, .documents)
        case .presentationTopic: return Entry("Presentation", .presentations, .documents)
        case .discussion: return Entry("Discussion", .discussions, .conversation)
        case .researchPlan: return Entry("Research plan", nil, .research)
        case .researchBranch: return Entry("Research branch", nil, .research)
        case .researchMap: return Entry("Research map", nil, .research)
        case .researchVerify: return Entry("Research check", nil, .research)
        case .researchFollowup: return Entry("Research follow-up", nil, .research)
        case .researchRetry: return Entry("Research retry", nil, .research)
        case .researchComment: return Entry("Research comment", nil, .research)
        case .mapReport: return Entry("Research report", nil, .research)
        case .mapTranslate: return Entry("Map translation", nil, .documents)
        case .mapDraw: return Entry("Map drawing", nil, .research)
        case .mapReportDiagram: return Entry("Research diagram", nil, .research)
        case .insightSkeleton: return Entry("Insight", .insight, .analysis)
        case .insightClassify: return Entry("Insight", .insight, .analysis)
        case .insightSection: return Entry("Insight", .insight, .analysis)
        case .insightSectionRetry: return Entry("Insight", .insight, .analysis)
        case .intakeFeature: return Entry("New feature", nil, .planning)
        case .intakeQuickFeature: return Entry("New feature", nil, .planning)
        case .intakeBug: return Entry("New bug", nil, .planning)
        case .explore: return Entry("Feature questions", nil, .planning)
        case .answer: return Entry("Feature answers", nil, .planning)
        case .decide: return Entry("Feature decisions", nil, .planning)
        case .decideall: return Entry("Feature decisions", nil, .planning)
        case .options: return Entry("Options", nil, .planning)
        case .pros: return Entry("Pros and cons", nil, .planning)
        case .resolveopts: return Entry("Resolution options", nil, .planning)
        case .resolve: return Entry("Resolution", nil, .planning)
        case .featureResearch: return Entry("Feature research", nil, .research)
        case .featureAction: return Entry("Feature text action", nil, .planning)
        case .createRequirement: return Entry("New requirement", nil, .planning)
        case .createDecision: return Entry("New decision", nil, .planning)
        case .createQuestion: return Entry("New question", nil, .planning)
        case .featureChat: return Entry("Feature discussion", nil, .conversation)
        case .consolidate: return Entry("Feature cleanup", nil, .planning)
        case .outdated: return Entry("Outdated records", nil, .planning)
        case .featureReview: return Entry("Requirements review", nil, .review)
        case .criteria: return Entry("Acceptance criteria", nil, .planning)
        case .decompose: return Entry("Implementation plan", nil, .planning)
        case .applyChanges: return Entry("Agreed changes", nil, .planning)
        case .ingest: return Entry("Source facts", nil, .planning)
        case .featurePreview: return Entry("HTML preview", nil, .design)
        case .basketSuggest: return Entry("Similar bugs", nil, .planning)
        case .discussBug: return Entry("Bug discussion", nil, .conversation)
        case .bugInvestigation: return Entry("Bug investigation", nil, .fixing)
        case .validityBug: return Entry("Bug validity", nil, .fixing)
        case .prototypePlan: return Entry("Prototype plan", .prototype, .design)
        case .prototypeFoundation: return Entry("Prototype foundation", .prototype, .design)
        case .prototypeScreen: return Entry("Prototype screen", .prototype, .design)
        case .prototypeComponent: return Entry("Prototype component", .prototype, .design)
        case .prototypeRevise: return Entry("Prototype revision", .prototype, .design)
        case .prototypeSpec: return Entry("Prototype specification", .prototype, .design)
        case .prototypeHandoff: return Entry("Prototype hand-off", .prototype, .design)
        case .uiStudioPrepare: return Entry("UI Studio", .uiStudio, .design)
        case .uiStudioStart: return Entry("UI Studio", .uiStudio, .design)
        case .uiStudioEdit: return Entry("UI Studio", .uiStudio, .design)
        case .uiStudioFixData: return Entry("UI Studio", .uiStudio, .design)
        case .uiStudioDatabaseSeed: return Entry("UI Studio", .uiStudio, .design)
        case .uiStudioReview: return Entry("UI Studio", .uiStudio, .review)
        case .uiStudioScreens: return Entry("UI Studio", .uiStudio, .design)
        case .uiStudioScreen: return Entry("UI Studio", .uiStudio, .design)
        case .uiStudioMap: return Entry("UI Studio", .uiStudio, .design)
        case .uiStudioMapRefill: return Entry("UI Studio", .uiStudio, .design)
        case .uiStudioMapGroup: return Entry("UI Studio", .uiStudio, .design)
        case .qaGenerate: return Entry("QA scenarios", .qa, .testing)
        case .qaDiscuss: return Entry("QA discussion", .qa, .testing)
        case .qaSummary: return Entry("QA discussion", .qa, .testing)
        case .qaReview: return Entry("QA review", .qa, .testing)
        case .qaStep: return Entry("QA run", .qa, .testing)
        case .cockpitPlan: return Entry("Cockpit plan", .cockpit, .planning)
        case .cockpitSupervisor: return Entry("Cockpit supervisor", .cockpit, .review)
        case .cockpitSupervisorDecision: return Entry("Cockpit supervisor decision", .cockpit, .review)
        case .cockpitSupervisorConversation: return Entry("Cockpit supervisor conversation", .cockpit, .conversation)
        case .projectOperations: return Entry("Project operations", .deployments, .delivery)
        case .deploymentsAsk: return Entry("Deployments", .deployments, .delivery)
        case .githubExplainFailure: return Entry("Failed run explanation", nil, .delivery)
        }
    }
}
