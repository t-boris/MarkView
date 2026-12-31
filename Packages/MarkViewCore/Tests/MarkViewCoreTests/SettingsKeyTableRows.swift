import Foundation
@testable import MarkViewCore

/// The table itself: one row per persisted key, grouped by the part of the app that owns it.
extension SettingsKeyTableTests {
    func addAssistantRows(to table: inout SettingsKeyTable) {
        let dictSample: [String: Any] = ["k": "v"]
        table.row("settings.ai.backend", Setting.aiBackend, .init(.app, "String", default: ""), sample: "codex")
        table.row("settings.cli.claudeModel", Setting.cliModel("claude"), .init(.app, "String", default: ""), sample: "opus", pattern: "settings.cli.*Model")
        table.row("settings.cli.antigravityModel", Setting.cliModel("antigravity"), .init(.app, "String", default: ""), sample: "flash", pattern: "settings.cli.*Model")
        table.row("settings.xray.claudeModel", Setting.xrayModel("claude", fallback: "sonnet"), .init(.app, "String", default: "sonnet"), sample: "haiku", pattern: "settings.xray.*Model")
        table.row("settings.cli.codexPath", Setting.cliPath("codex"), .init(.app, "String", default: ""), sample: "/opt/bin/codex", pattern: "settings.cli.*Path")
        table.row("settings.cli.clineModels", Setting.cliModelList("cline"), .init(.app, "Data", default: "0 bytes"), sample: Data([1, 2, 3]), pattern: "settings.cli.*Models")
        table.row("settings.cli.extraPATH", Setting.extraPATH, .init(.app, "String", default: ""), sample: "/opt/homebrew/bin")
        table.row("xray.autoAnalyze", Setting.autoAnalyze, .init(.app, "Bool", default: "true"), sample: false)
        table.row("actions.outputLanguage", Setting.outputLanguage, .init(.app, "String", default: "document"), sample: "Russian")
        table.row("ai.customFilters", Setting.customFilters, .init(.app, "Data", default: "0 bytes"), sample: Data([9]))
        table.row("project.ai", Setting.projectAI, .init(.project, "Dictionary<String, Any>", default: "[:]"), sample: dictSample)
        table.row("research.timeoutMinutes", Setting.researchTimeoutMinutes, .init(.app, "Int", default: "20"), sample: 45)
        table.row("assistants.questionWaitMinutes", Setting.assistantQuestionWaitMinutes, .init(.app, "Int", default: "10"), sample: 25)
        table.row("research.webDisabled.abc123def456", Setting.researchWebDisabled(project: "abc123def456"), .init(.project, "Bool", default: "false"), sample: true, pattern: "research.webDisabled.*")
        table.row("lifecycle.models", Setting.lifecycleModels, .init(.app, "Array<String>", default: "[]"), sample: ["opus", "sonnet"])
        table.row("cockpit.plannerAgent.abc123def456", Setting.cockpitPlannerAgent(project: "abc123def456"), .init(.project, "String", default: ""), sample: "claude", pattern: "cockpit.plannerAgent.*")
        table.row("cockpit.plannerModel.abc123def456", Setting.cockpitPlannerModel(project: "abc123def456"), .init(.project, "String", default: ""), sample: "opus", pattern: "cockpit.plannerModel.*")
    }

    func addUsageAndDictationRows(to table: inout SettingsKeyTable) {
        table.row("settings.usage.claude.hidden", Setting.usageHidden("claude"), .init(.app, "Bool", default: "false"), sample: true, pattern: "settings.usage.*.hidden")
        table.row("settings.usage.antigravity.limit", Setting.usageLimit("antigravity"), .init(.app, "Data", default: "0 bytes"), sample: Data([7]), pattern: "settings.usage.*.limit")
        table.row("com.markview.dde.openai.apikey", Setting.legacyOpenAIKey, .init(.app, "String", default: ""), sample: "legacy")
        table.row("settings.whisper.model", Setting.whisperModel, .init(.app, "String", default: "whisper-1"), sample: "gpt-4o-transcribe")
        table.row("settings.dictation.locale", Setting.dictationLanguage, .init(.app, "String", default: ""), sample: "ru-RU")
    }

    func addGitHubAndBrowserRows(to table: inout SettingsKeyTable) {
        table.row("settings.github.enabled", Setting.gitHubEnabled, .init(.app, "Bool", default: "false"), sample: true)
        table.row("presentations.illustrations", Setting.presentationIllustrations, .init(.app, "Bool", default: "false"), sample: true)
        table.row("settings.github.idleInterval", Setting.gitHubIdleInterval, .init(.app, "Double", default: "300.0"), sample: 600.0)
        table.row("settings.github.activeInterval", Setting.gitHubActiveInterval, .init(.app, "Double", default: "30.0"), sample: 15.0)
        table.row("settings.github.notifyRuns", Setting.gitHubNotifyRuns, .init(.app, "Bool", default: "true"), sample: false)
        table.row("settings.github.autoReview", Setting.gitHubAutoReview, .init(.app, "Bool", default: "true"), sample: false)
        table.row("settings.github.configDirectory", Setting.gitHubConfigDirectory, .init(.app, "String", default: ""), sample: "/Users/x/.config/gh-work")
        table.row("browser.agentTools.codex", Setting.browserAgentTools("codex"), .init(.app, "Bool", default: "true"), sample: false, pattern: "browser.agentTools.*")
        table.row("mcp.services.codex", Setting.mcpServiceSelections("codex"), .init(.app, "Data", default: "0 bytes"), sample: Data([1, 2]), pattern: "mcp.services.*")
        table.row("mcp.services.migrated.codex", Setting.mcpServiceMigrated("codex"), .init(.app, "Bool", default: "false"), sample: true, pattern: "mcp.services.migrated.*")
        table.row("browser.openTerminalLinksInApp", Setting.openTerminalLinksInApp, .init(.app, "Bool", default: "true"), sample: false)
        table.row("browserNeverSavePasswordHosts", Setting.neverSavePasswordHosts, .init(.app, "Array<String>", default: "[]"), sample: ["example.com"])
        table.row("browserNotificationAllowedSites", Setting.notificationAllowedSites, .init(.app, "Array<String>", default: "[]"), sample: ["https://example.com"])
        table.row("browserNotificationRefusedSites", Setting.notificationRefusedSites, .init(.app, "Array<String>", default: "[]"), sample: ["https://example.com"])
    }

    func addAppearanceRows(to table: inout SettingsKeyTable) {
        let dictSample: [String: Any] = ["k": "v"]
        table.row("appFontScalePercent", Setting.fontScalePercent, .init(.app, "Int", default: "100"), sample: 120)
        table.row("theme.lastChanged.v1", Setting.themeLastChanged, .init(.app, "Data", default: "0 bytes"), sample: Data([5]))
        table.row("theme", Setting.legacyTheme, .init(.app, "String", default: ""), sample: "light")
        table.row("project.colors", Setting.projectColors, .init(.project, "Dictionary<String, Any>", default: "[:]"), sample: dictSample)
        table.row("project.colors.byFolderName", Setting.projectColorsByName, .init(.app, "Bool", default: "false"), sample: true)
        table.row("project.workspaceTransparency", Setting.projectTransparency, .init(.project, "Dictionary<String, Any>", default: "[:]"), sample: dictSample)
        table.row("pdfExport.theme", Setting.pdfTheme, .init(.app, "String", default: "paper"), sample: "midnight")
        table.row("pdfExport.paper", Setting.pdfPaper, .init(.app, "String", default: "a4"), sample: "letter")
    }

    func addWorkspaceRows(to table: inout SettingsKeyTable) {
        let dictSample: [String: Any] = ["k": "v"]
        table.row("workspace.recentProjects", Setting.recentProjects, .init(.app, "Array<String>", default: "[]"), sample: ["/work/one"])
        table.row("workspace.lastFolder", Setting.lastFolder, .init(.app, "String", default: ""), sample: "/work/one")
        table.row("fileTree.sortField", Setting.fileTreeSortField, .init(.app, "String", default: ""), sample: "modified")
        table.row("fileTree.sortAscending", Setting.fileTreeSortAscending, .init(.app, "Bool", default: "true"), sample: false)
        table.row("layout.showTOC.v3", Setting.showTOC, .init(.app, "Bool", default: "false"), sample: true)
        table.row("excludedFolders./work/one", Setting.excludedFolders(path: "/work/one"), .init(.project, "Array<String>", default: "[]"), sample: ["build"], pattern: "excludedFolders.*")
        table.row("excludedFolders.one", Setting.excludedFoldersByName("one"), .init(.project, "Array<String>", default: "[]"), sample: ["dist"], pattern: "excludedFolders.*")
        table.row("project.linkedFolders", Setting.linkedFolders, .init(.project, "Dictionary<String, Any>", default: "[:]"), sample: dictSample)
        table.row("aiTerminals.abc123def456", Setting.aiTerminals(folder: "abc123def456"), .init(.project, "Dictionary<String, Any>", default: "[:]"), sample: dictSample, pattern: "aiTerminals.*")
        table.row("newProject.parentFolder", Setting.newProjectParentFolder, .init(.app, "String", default: ""), sample: "/work")
    }

    func addPerProjectRows(to table: inout SettingsKeyTable) {
        let dictSample: [String: Any] = ["k": "v"]
        table.row("features.active.abc123def456", Setting.featureActive(project: "abc123def456"), .init(.project, "String", default: ""), sample: "login", pattern: "features.active.*")
        table.row("features.issues.filter.abc123def456", Setting.issueFilter(project: "abc123def456"), .init(.project, "Array<String>", default: "[]"), sample: ["open"], pattern: "features.issues.filter.*")
        table.row("features.issues.sort.abc123def456", Setting.issueSort(project: "abc123def456"), .init(.project, "String", default: ""), sample: "date:desc", pattern: "features.issues.sort.*")
        table.row("features.issues.archive.abc123def456", Setting.archivedIssues(project: "abc123def456"), .init(.project, "Array<String>", default: "[]"), sample: ["feature:login"], pattern: "features.issues.archive.*")
        table.row("projectOperations.fingerprints.abc123def456", Setting.operationFingerprints(project: "abc123def456"), .init(.project, "Dictionary<String, Any>", default: "[:]"), sample: dictSample, pattern: "projectOperations.fingerprints.*")
        table.row("projectOperations.rejected.abc123def456", Setting.operationsRejected(project: "abc123def456"), .init(.project, "Array<String>", default: "[]"), sample: ["h"], pattern: "projectOperations.rejected.*")
    }

    func addQAAndRemoteRows(to table: inout SettingsKeyTable) {
        table.row("qaRecordVideo", Setting.qaRecordVideo, .init(.app, "Bool", default: "true"), sample: false)
        table.row("qaReviewDepth", Setting.qaReviewDepth, .init(.app, "String", default: "screens"), sample: "steps")
        table.row("remote.relayURL", Setting.remoteRelayURL, .init(.app, "String", default: ""), sample: "https://relay.example")
        table.row("remote.deviceID", Setting.remoteDeviceID, .init(.app, "String", default: ""), sample: "6F9619FF-8B86-D011-B42D-00C04FC964FF")
    }

    /// A window's own layout and editor state (these seed the next new window; a window keeps its own value).
    func addWindowLayoutRows(to table: inout SettingsKeyTable) {
        table.row("layout.workspaceArea", Setting.layoutWorkspaceArea, .init(.window, "String", default: "Files"), sample: "Work")
        table.row("layout.workSection", Setting.layoutWorkSection, .init(.window, "String", default: "Tasks"), sample: "Git")
        table.row("layout.navigatorTab", Setting.layoutNavigatorTab, .init(.window, "String", default: "Contents"), sample: "Feature")
        table.row("layout.leftPanel", Setting.layoutLeftPanel, .init(.window, "String", default: "files"), sample: "issues")
        table.row("layout.issuesFeature", Setting.layoutIssuesFeature, .init(.window, "String", default: ""), sample: "login")
        table.row("layout.gitSection", Setting.layoutGitSection, .init(.window, "String", default: "Changes"), sample: "PRs")
        table.row("feature.stage", Setting.featureStage, .init(.window, "String", default: "Explore"), sample: "Build")
        table.row("welcomeBackdrop", Setting.welcomeBackdrop, .init(.window, "String", default: "matrix"), sample: "aurora")
        table.row("layout.leftPanelWidth", Setting.leftPanelWidth, .init(.window, "Double", default: "0.0"), sample: 300.0)
        table.row("layout.rightPanelWidth", Setting.rightPanelWidth, .init(.window, "Double", default: "0.0"), sample: 520.0)
        table.row("layout.agentsWidth", Setting.agentsWidth, .init(.window, "Double", default: "650.0"), sample: 700.0)
        table.row("layout.agentsHeight", Setting.agentsHeight, .init(.window, "Double", default: "600.0"), sample: 500.0)
        table.row("layout.agentsOffsetX", Setting.agentsOffsetX, .init(.window, "Double", default: "0.0"), sample: 12.0)
        table.row("layout.agentsOffsetY", Setting.agentsOffsetY, .init(.window, "Double", default: "0.0"), sample: 24.0)
        table.row("editorTextSizeMirror", Setting.editorTextSizeMirror, .init(.window, "Double", default: "13.0"), sample: 16.0)
        table.row("editor.markview-font-size", Setting.editorPref("markview-font-size"), .init(.window, "String", default: ""), sample: "16", pattern: "editor.*")
    }

    /// The state of a window's tool panels and views, seeded the same way.
    func addWindowPanelRows(to table: inout SettingsKeyTable) {
        table.row("prototypeChatWidth", Setting.prototypeChatWidth, .init(.window, "Double", default: "340.0"), sample: 360.0)
        table.row("prototypePickScreenshot", Setting.prototypePickScreenshot, .init(.window, "Bool", default: "true"), sample: false)
        table.row("qa.panel", Setting.qaPanel, .init(.window, "String", default: "branches"), sample: "run")
        table.row("qa.inspectorWidth", Setting.qaInspectorWidth, .init(.window, "Double", default: "380.0"), sample: 400.0)
        table.row("qa.showApps", Setting.qaShowApps, .init(.window, "Bool", default: "true"), sample: false)
        table.row("qa.showPlayers", Setting.qaShowPlayers, .init(.window, "Bool", default: "true"), sample: false)
        table.row("qa.showEnvironments", Setting.qaShowEnvironments, .init(.window, "Bool", default: "true"), sample: false)
        table.row("qa.showBaseline", Setting.qaShowBaseline, .init(.window, "Bool", default: "false"), sample: true)
        table.row("uiStudioInspectorWidth", Setting.uiStudioInspectorWidth, .init(.window, "Double", default: "380.0"), sample: 420.0)
        table.row("uiStudioSelectionExpanded", Setting.uiStudioSelectionExpanded, .init(.window, "Bool", default: "true"), sample: false)
        table.row("contents.infoExpanded", Setting.contentsInfoExpanded, .init(.window, "Bool", default: "true"), sample: false)
        table.row("fileBrowser.viewMode", Setting.fileBrowserViewMode, .init(.window, "String", default: "list"), sample: "tree")
        table.row("fileBrowser.showHidden", Setting.fileBrowserShowHidden, .init(.window, "Bool", default: "false"), sample: true)
        table.row("fileBrowser.hideIgnored", Setting.fileBrowserHideIgnored, .init(.window, "Bool", default: "false"), sample: true)
        table.row("fileBrowser.category", Setting.fileBrowserCategory, .init(.window, "String", default: "all"), sample: "folders")
        table.row("imageSlideshowSeconds", Setting.imageSlideshowSeconds, .init(.window, "Double", default: "4.0"), sample: 8.0)
        table.row("search.panelMode", Setting.searchPanelMode, .init(.window, "String", default: "Project"), sample: "Documents")
        table.row("aiUsage.scope", Setting.aiUsageScope, .init(.window, "String", default: "project"), sample: "all")
        table.row("aiUsage.period", Setting.aiUsagePeriod, .init(.window, "String", default: "7"), sample: "month")
        table.row("aiUsage.firstDay", Setting.aiUsageFirstDay, .init(.window, "Double", default: "0.0"), sample: 1_798_000_000.0)
        table.row("aiUsage.lastDay", Setting.aiUsageLastDay, .init(.window, "Double", default: "0.0"), sample: 1_798_600_000.0)
        table.row("aiUsage.measure", Setting.aiUsageMeasure, .init(.window, "String", default: "tokens"), sample: "time")
        table.row("aiUsage.step", Setting.aiUsageStep, .init(.window, "String", default: "day"), sample: "week")
        table.row("aiUsage.breakdown", Setting.aiUsageBreakdown, .init(.window, "String", default: "work"), sample: "model")
    }
}
