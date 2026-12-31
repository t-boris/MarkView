import Foundation

/// Everything MarkView asks an assistant to do, one entry per operation: the name a person knows it by, the screen that shows
/// its result beside others. What a call is, is declared here and never read from the text of a name.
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
    /// Where its result is read; nil when a job files it under a document or the feature shows the assumptions itself.
    var screen: AssistantWork.Screen? { entry.screen }

    private struct Entry {
        let title: String
        let screen: AssistantWork.Screen?

        init(_ title: String, _ screen: AssistantWork.Screen?) {
            self.title = title
            self.screen = screen
        }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private var entry: Entry {
        switch self {
        case .xrayInterpretation: return Entry("X-Ray interpretation", .xray)
        case .xrayActions: return Entry("X-Ray actions", .xray)
        case .xraySystemBoundary: return Entry("X-Ray system boundary", .xray)
        case .xraySystemInventory: return Entry("X-Ray system inventory", .xray)
        case .xrayDeployment: return Entry("X-Ray deployment", .xray)
        case .xrayBook: return Entry("X-Ray book", .xray)
        case .xrayLink: return Entry("X-Ray link", .xray)
        case .xrayDescribe: return Entry("X-Ray description", .xray)
        case .xraySearch: return Entry("X-Ray search", .xray)
        case .xrayFinding: return Entry("X-Ray finding", .xray)
        case .xrayPrQuestion: return Entry("Pull request question", .xray)
        case .xrayPrReview: return Entry("Pull request review", .xray)
        case .xrayPrAnalysis: return Entry("Change analysis", .xray)
        case .xrayPrFile: return Entry("Changed file notes", .xray)
        case .xrayOutline: return Entry("Document outline", .xray)
        case .codeArchitecture: return Entry("X-Ray code analysis", .xray)
        case .codeSequence: return Entry("X-Ray trace", .xray)
        case .codeQuestion: return Entry("Code question", .xray)
        case .processDiscovery: return Entry("Process discovery", .xray)
        case .processGraph: return Entry("Process diagram", .xray)
        case .processTranslation: return Entry("Process translation", .xray)
        case .changeReview: return Entry("Change review", .changeReview)
        case .importance: return Entry("File importance", .xray)
        case .searchTerms: return Entry("Search", .xray)
        case .understand: return Entry("Explanation", .xray)
        case .understandScope: return Entry("Explanation", .xray)
        case .selectionAction: return Entry("Selection", .xray)
        case .explainFile: return Entry("Explain file", nil)
        case .livingQuestion: return Entry("Living question", nil)
        case .livingRating: return Entry("Living rating", nil)
        case .livingExplain: return Entry("Living explanation", nil)
        case .livingNames: return Entry("Living names", nil)
        case .auditLayers: return Entry("Audit: define layers", nil)
        case .auditOwnRules: return Entry("Audit: check own rules", nil)
        case .auditRulesReview: return Entry("Audit: review the rules", nil)
        case .auditSlice: return Entry("Audit: read a slice", nil)
        case .auditFindings: return Entry("Audit: check findings", nil)
        case .diagram: return Entry("Diagram", nil)
        case .codeMap: return Entry("Code map", nil)
        case .auditPlan: return Entry("Audit plan", nil)
        case .critic: return Entry("Critic", nil)
        case .translateChunk: return Entry("Translation", nil)
        case .pdfBook: return Entry("Book PDF", nil)
        case .presentationOverview: return Entry("Presentation", .presentations)
        case .presentationTopic: return Entry("Presentation", .presentations)
        case .discussion: return Entry("Discussion", .discussions)
        case .researchPlan: return Entry("Research plan", nil)
        case .researchBranch: return Entry("Research branch", nil)
        case .researchMap: return Entry("Research map", nil)
        case .researchVerify: return Entry("Research check", nil)
        case .researchFollowup: return Entry("Research follow-up", nil)
        case .researchRetry: return Entry("Research retry", nil)
        case .researchComment: return Entry("Research comment", nil)
        case .mapReport: return Entry("Research report", nil)
        case .mapTranslate: return Entry("Map translation", nil)
        case .mapDraw: return Entry("Map drawing", nil)
        case .mapReportDiagram: return Entry("Research diagram", nil)
        case .insightSkeleton: return Entry("Insight", .insight)
        case .insightClassify: return Entry("Insight", .insight)
        case .insightSection: return Entry("Insight", .insight)
        case .insightSectionRetry: return Entry("Insight", .insight)
        case .intakeFeature: return Entry("New feature", nil)
        case .intakeQuickFeature: return Entry("New feature", nil)
        case .intakeBug: return Entry("New bug", nil)
        case .explore: return Entry("Feature questions", nil)
        case .answer: return Entry("Feature answers", nil)
        case .decide: return Entry("Feature decisions", nil)
        case .decideall: return Entry("Feature decisions", nil)
        case .options: return Entry("Options", nil)
        case .pros: return Entry("Pros and cons", nil)
        case .resolveopts: return Entry("Resolution options", nil)
        case .resolve: return Entry("Resolution", nil)
        case .featureResearch: return Entry("Feature research", nil)
        case .featureAction: return Entry("Feature text action", nil)
        case .createRequirement: return Entry("New requirement", nil)
        case .createDecision: return Entry("New decision", nil)
        case .createQuestion: return Entry("New question", nil)
        case .featureChat: return Entry("Feature discussion", nil)
        case .consolidate: return Entry("Feature cleanup", nil)
        case .outdated: return Entry("Outdated records", nil)
        case .featureReview: return Entry("Requirements review", nil)
        case .criteria: return Entry("Acceptance criteria", nil)
        case .decompose: return Entry("Implementation plan", nil)
        case .applyChanges: return Entry("Agreed changes", nil)
        case .ingest: return Entry("Source facts", nil)
        case .featurePreview: return Entry("HTML preview", nil)
        case .basketSuggest: return Entry("Similar bugs", nil)
        case .discussBug: return Entry("Bug discussion", nil)
        case .bugInvestigation: return Entry("Bug investigation", nil)
        case .validityBug: return Entry("Bug validity", nil)
        case .prototypePlan: return Entry("Prototype plan", .prototype)
        case .prototypeFoundation: return Entry("Prototype foundation", .prototype)
        case .prototypeScreen: return Entry("Prototype screen", .prototype)
        case .prototypeComponent: return Entry("Prototype component", .prototype)
        case .prototypeRevise: return Entry("Prototype revision", .prototype)
        case .prototypeSpec: return Entry("Prototype specification", .prototype)
        case .prototypeHandoff: return Entry("Prototype hand-off", .prototype)
        case .uiStudioPrepare: return Entry("UI Studio", .uiStudio)
        case .uiStudioStart: return Entry("UI Studio", .uiStudio)
        case .uiStudioEdit: return Entry("UI Studio", .uiStudio)
        case .uiStudioFixData: return Entry("UI Studio", .uiStudio)
        case .uiStudioDatabaseSeed: return Entry("UI Studio", .uiStudio)
        case .uiStudioReview: return Entry("UI Studio", .uiStudio)
        case .uiStudioScreens: return Entry("UI Studio", .uiStudio)
        case .uiStudioScreen: return Entry("UI Studio", .uiStudio)
        case .uiStudioMap: return Entry("UI Studio", .uiStudio)
        case .uiStudioMapRefill: return Entry("UI Studio", .uiStudio)
        case .uiStudioMapGroup: return Entry("UI Studio", .uiStudio)
        case .qaGenerate: return Entry("QA scenarios", .qa)
        case .qaDiscuss: return Entry("QA discussion", .qa)
        case .qaSummary: return Entry("QA discussion", .qa)
        case .qaReview: return Entry("QA review", .qa)
        case .qaStep: return Entry("QA run", .qa)
        case .cockpitPlan: return Entry("Cockpit plan", .cockpit)
        case .cockpitSupervisor: return Entry("Cockpit supervisor", .cockpit)
        case .cockpitSupervisorDecision: return Entry("Cockpit supervisor decision", .cockpit)
        case .cockpitSupervisorConversation: return Entry("Cockpit supervisor conversation", .cockpit)
        case .projectOperations: return Entry("Project operations", .deployments)
        case .deploymentsAsk: return Entry("Deployments", .deployments)
        case .githubExplainFailure: return Entry("Failed run explanation", nil)
        }
    }
}
