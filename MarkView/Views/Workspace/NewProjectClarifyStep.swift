import SwiftUI

// MARK: - Step 2 of a new project: clarification

/// Step 2: the adaptive dialogue (REQ-002) — the brief so far, the current question with the
/// discovery's own card, and what still blocks confirmation (DEC-016).
struct ClarifyStep: View {
    @Environment(\.palette) private var palette
    @ObservedObject var flow: NewProjectFlow
    @ObservedObject var store: FeatureStore
    let workspaceManager: WorkspaceManager

    var body: some View {
        if let feature = flow.feature {
            ClarifyContent(flow: flow, store: store, assistant: flow.assistant, feature: feature)
                .environmentObject(flow.assistant)
                .environmentObject(workspaceManager)
        } else if flow.working {
            VStack(spacing: 8) {
                Spacer()
                ProgressView()
                Text("Reading your idea and preparing the first questions…").uiFont(.caption).foregroundColor(palette.textDim)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("The idea is saved, but it has not been analyzed yet.").uiFont(.caption)
                Text(flow.draft?.idea ?? "").uiFont(.caption).foregroundColor(palette.textDim).lineLimit(6)
                Button("Analyze Again") { flow.startAnalyze() }
                Spacer()
            }
        }
    }
}

private struct ClarifyContent: View {
    @Environment(\.palette) private var palette
    @ObservedObject var flow: NewProjectFlow
    @ObservedObject var store: FeatureStore
    @ObservedObject var assistant: FeatureAssistant
    let feature: Feature

    private var slug: String { feature.slug }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                BriefSummary(feature: feature, goal: flow.goal, compact: false)
                if let error = assistant.error {
                    Text(error).uiFont(.caption).foregroundColor(.red).textSelection(.enabled)
                }
                KeptAssumptionsView(project: store.root, place: .file(feature.folder, in: store.root))
                nextStep
                confirmation
            }
            .padding(.trailing, 6)
        }
        .frame(minHeight: 320)
    }

    /// What AI is doing, else the questions to answer, else the offer to ask more.
    @ViewBuilder private var nextStep: some View {
        if assistant.isRunning("decide:" + slug) {
            Working(text: "AI is deciding the remaining questions…")
        } else if assistant.isRunning("explore:" + slug) {
            Working(text: "Looking at what is still unclear…")
        } else if !feature.openQuestions.isEmpty {
            // What blocks the brief comes first (DEC-016); the round answers all at once.
            QuestionRound(store: store, feature: feature, questions: feature.openQuestions)
        } else if !feature.isUnderstood {
            askMore("No open question.", color: palette.textDim, prominent: true)
        } else {
            askMore("The project is clear enough to confirm.", color: palette.green, prominent: false)
        }
    }

    private func askMore(_ note: String, color: Color, prominent: Bool) -> some View {
        HStack {
            Text(note).uiFont(size: 10).foregroundColor(color)
            Spacer()
            SmallButton(title: "Ask more questions", icon: "sparkles", prominent: prominent) {
                assistant.start("explore:" + slug) { await $0.exploreNext(slug) }
            }
        }
    }

    @ViewBuilder
    private var confirmation: some View {
        let blockers = ProjectConfirmation.blockers(flow.openQuestions)
        let later = flow.openQuestions.count - blockers.count
        VStack(alignment: .leading, spacing: 4) {
            if flow.goal.isEmpty {
                Text("The goal is not written yet.").uiFont(size: 10).foregroundColor(palette.orange)
            }
            if !blockers.isEmpty {
                Text("Answer before confirming (needed for the brief):").uiFont(size: 10, weight: .semibold).foregroundColor(palette.orange)
                ForEach(blockers, id: \.id) { q in
                    Text("• \(q.id) \(q.title)").uiFont(size: 10).foregroundColor(palette.text)
                }
            }
            if later > 0 {
                Text("\(later) open question\(later == 1 ? "" : "s") can wait — \(later == 1 ? "it goes" : "they go") into the project for later.")
                    .uiFont(size: 10).foregroundColor(palette.textDim)
            }
            if !feature.isUnderstood && !assistant.isRunning("decide:" + slug) { decideRest }
        }
        .padding(8).background(palette.bgInput.opacity(0.5)).cornerRadius(5)
    }

    private var decideRest: some View {
        HStack(alignment: .top, spacing: 6) {
            Text("Enough questions? AI decides the rest as proposed decisions you can review in the project.")
                .uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            SmallButton(title: "Decide the rest", icon: "flag.checkered") {
                assistant.start("decide:" + slug) { await $0.decideRest(slug) }
            }
        }
    }
}

/// The brief as it will be confirmed: goal, problem, scope, requirements and decisions.
struct BriefSummary: View {
    @Environment(\.palette) private var palette
    let feature: Feature
    let goal: String
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Brief").uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright)
            field("Goal", goal)
            if !compact {
                field("Problem", ProjectFoundation.section("Problem", of: feature.overviewBody))
                field("Scope", ProjectFoundation.section("Scope", of: feature.overviewBody))
                requirementList
                decisionList
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgInput.opacity(0.5)).cornerRadius(5)
    }

    @ViewBuilder private var requirementList: some View {
        let requirements = feature.activeRequirements
        if !requirements.isEmpty {
            Text("Requirements").uiFont(size: 10, weight: .semibold).foregroundColor(palette.text)
            ForEach(requirements, id: \.id) { r in
                Text("• \(r.id) \(r.title)").uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var decisionList: some View {
        let decisions = feature.list(.decision).filter { $0.status != "superseded" && $0.status != "cancelled" }
        if !decisions.isEmpty {
            Text("Decisions").uiFont(size: 10, weight: .semibold).foregroundColor(palette.text)
            ForEach(decisions, id: \.id) { d in
                Text("• \(d.id) \(d.title)" + (d.status == "proposed" ? " (proposed)" : ""))
                    .uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func field(_ title: String, _ text: String) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).uiFont(size: 10, weight: .semibold).foregroundColor(palette.text)
                Text(text).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }
}
