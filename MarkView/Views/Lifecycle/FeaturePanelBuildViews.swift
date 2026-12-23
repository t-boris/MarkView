import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Build stage (spec §24–26): the requirements and the issue plan.

struct BuildStageView: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    @ObservedObject var store: FeatureStore
    let feature: Feature
    @EnvironmentObject private var flow: FeatureFlowCoordinator

    var body: some View {
        let approved = feature.list(.requirement).filter { $0.status == "approved" }
        let issues = feature.planIssues
        let covered = Set(issues.flatMap(\.requirements))
        let missing = approved.filter { !covered.contains($0.id) }
        VStack(alignment: .leading, spacing: 10) {
            planRow(approvedCount: approved.count, hasPlan: !issues.isEmpty)
            implementRow
            unapprovedWarning
            if !issues.isEmpty {
                coverage(approved: approved, missing: missing)
                epic(issues)
                createIssuesRow(approved: approved, missing: missing, issues: issues)
            }
        }
    }

    private func planRow(approvedCount: Int, hasPlan: Bool) -> some View {
        HStack {
            Text("\(approvedCount) approved of \(feature.list(.requirement).filter { $0.status != "rejected" }.count) requirements")
                .uiFont(size: 10).foregroundColor(palette.textDim)
            Spacer()
            if assistant.isRunning("decompose:" + feature.slug) {
                Working(text: "Planning…")
            } else {
                planButton(hasPlan: hasPlan)
            }
        }
    }

    private func planButton(hasPlan: Bool) -> some View {
        SmallButton(title: hasPlan ? "Re-plan" : "Propose plan", icon: "sparkles", prominent: !hasPlan) {
            assistant.start("decompose:" + feature.slug) { await $0.decompose(feature.slug) }
        }
    }

    private var implementRow: some View {
        HStack {
            Text("Hand the specification to the AI terminal to implement.").uiFont(size: 10).foregroundColor(palette.textDim)
            Spacer()
            SmallButton(title: "Implement with AI", icon: "hammer") { flow.implementWithAI(feature.folder) }
        }
    }

    @ViewBuilder
    private var unapprovedWarning: some View {
        let unapproved = feature.activeRequirements.filter { ["draft", "review"].contains($0.status) }
        if !unapproved.isEmpty {
            HStack(alignment: .top, spacing: 6) {
                Text("\(unapproved.count) requirement\(unapproved.count == 1 ? "" : "s") not approved yet. The plan uses approved ones; without any it uses all non-rejected.")
                    .uiFont(size: 9).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                SmallButton(title: "Approve all", icon: "checkmark.seal") { store.approveRequirements(feature.slug) }
            }
        }
    }

    private func coverage(approved: [FeatureObject], missing: [FeatureObject]) -> some View {
        PanelSection(title: "Implementation coverage") {
            Text("\(approved.count - missing.count) / \(approved.count) requirements covered")
                .uiFont(size: 10, weight: .semibold).foregroundColor(missing.isEmpty ? palette.green : palette.orange)
            if !missing.isEmpty { uncovered(missing) }
        }
    }

    @ViewBuilder
    private func uncovered(_ missing: [FeatureObject]) -> some View {
        Text("Missing: " + missing.map(\.id).joined(separator: ", ")).uiFont(size: 10).foregroundColor(palette.orange)
        FlowButtons {
            ForEach(missing) { RequirementChip(id: $0.id, title: $0.title, from: nil) }
        }
    }

    private func epic(_ issues: [PlannedIssue]) -> some View {
        PanelSection(title: "Epic" + (feature.epic.map { " · #\($0)" } ?? "")) {
            ForEach(issues) { issue in
                IssuePlanCard(store: store, feature: feature, issue: issue)
            }
        }
    }

    private func createIssuesRow(approved: [FeatureObject], missing: [FeatureObject], issues: [PlannedIssue]) -> some View {
        HStack {
            Spacer()
            if assistant.isRunning("issues:" + feature.slug) {
                Working(text: "Creating GitHub issues…")
            } else if issues.contains(where: { $0.github == nil }) {
                createIssuesButton(approved: approved, missing: missing)
            }
        }
    }

    private func createIssuesButton(approved: [FeatureObject], missing: [FeatureObject]) -> some View {
        SmallButton(title: "Approve & create GitHub issues", icon: "arrow.up.forward.square", prominent: true) {
            assistant.start("issues:" + feature.slug) { await $0.createIssues(feature.slug) }
        }
        .disabled(!missing.isEmpty && !approved.isEmpty)
        .help(missing.isEmpty ? "Create the issues and the epic on GitHub" : "Cover every approved requirement first")
    }
}

/// A requirement that can be dragged between planned issues.
struct RequirementChip: View {
    @Environment(\.palette) private var palette
    let id: String
    let title: String
    /// The issue it is dragged from (nil = not in the plan).
    let from: String?

    var body: some View {
        Text(id).uiFont(size: 9, weight: .semibold, design: .monospaced)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .background(palette.selection.opacity(0.5)).cornerRadius(3)
            .foregroundColor(palette.textBright)
            .help(title)
            .onDrag { NSItemProvider(object: "\(from ?? "")|\(id)" as NSString) }
    }
}

struct IssuePlanCard: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    @ObservedObject var store: FeatureStore
    let feature: Feature
    let issue: PlannedIssue
    @State private var targeted = false
    @State private var pulls: [(number: Int, title: String, url: String)] = []
    /// Raised by "Pull requests": the read for each request is the card's own `.task`, and ends with the card.
    @State private var pullRequestAsks = 0

    var body: some View {
        FeatureCard {
            titleRow
            Text(issue.summary).uiFont(size: 10).foregroundColor(palette.text).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            references
            pullRequestLinks
        }
        .task(id: pullRequestAsks) {
            guard pullRequestAsks > 0, let number = issue.github else { return }
            pulls = await assistant.pullRequests(closing: number)
        }
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(targeted ? palette.blue : Color.clear, lineWidth: 2))
        .onDrop(of: [UTType.plainText], isTargeted: $targeted) { drop($0) }
    }

    private var titleRow: some View {
        HStack(spacing: 4) {
            Text(issue.id).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
            Text(issue.title).uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright).lineLimit(2)
            Spacer()
            if let number = issue.github {
                Button("#\(number)") { openIssue(number) }.buttonStyle(.link).uiFont(size: 10)
            }
        }
    }

    /// The requirements (draggable) and decisions the issue covers.
    private var references: some View {
        FlowButtons {
            ForEach(issue.requirements, id: \.self) { requirementChip($0) }
            ForEach(issue.decisions, id: \.self) { id in
                Text(id).uiFont(size: 9, design: .monospaced).foregroundColor(palette.purple)
            }
        }
    }

    private func requirementChip(_ id: String) -> some View {
        RequirementChip(id: id, title: feature.object(id)?.title ?? id, from: issue.id)
            .contextMenu { Button("Remove from \(issue.id)") { move(id, from: issue.id, to: nil) } }
    }

    @ViewBuilder
    private var pullRequestLinks: some View {
        if issue.github != nil {
            if pulls.isEmpty {
                Button("Pull requests") { pullRequestAsks += 1 }
                    .buttonStyle(.link).uiFont(size: 9)
            }
            ForEach(pulls, id: \.number) { pr in
                Button("PR #\(pr.number) \(pr.title)") { openLink(pr.url) }
                    .buttonStyle(.link).uiFont(size: 9)
            }
        }
    }

    private func openLink(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    /// A requirement chip dropped on this card moves to its issue.
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let text = value as? String else { return }
            let parts = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return }
            Task { @MainActor in move(parts[1], from: parts[0].isEmpty ? nil : parts[0], to: issue.id) }
        }
        return true
    }

    /// Move a requirement between planned issues (spec §25).
    private func move(_ id: String, from source: String?, to target: String?) {
        guard source != target, let feature = store.feature(feature.slug) else { return }
        var issues = feature.planIssues
        if let source, let i = issues.firstIndex(where: { $0.id == source }) { issues[i].requirements.removeAll { $0 == id } }
        if let target, let i = issues.firstIndex(where: { $0.id == target }), !issues[i].requirements.contains(id) {
            issues[i].requirements.append(id)
        }
        let title = feature.planFront.string("title").isEmpty ? feature.title : feature.planFront.string("title")
        store.savePlan(feature.slug, title: title, issues: issues, epic: feature.epic)
    }

    private func openIssue(_ number: Int) {
        if let slug = assistant.gitHubClient()?.repo.slug, let url = URL(string: "https://github.com/\(slug)/issues/\(number)") {
            NSWorkspace.shared.open(url)
        }
    }
}
