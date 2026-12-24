import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Review stage (spec §12–14, §17): the findings, their resolutions and what is left to settle before the build.

struct ReviewStageView: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    @ObservedObject var store: FeatureStore
    let feature: Feature

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            titleRow
            if !feature.outdatedRequirements.isEmpty {
                OutdatedRequirementsBanner(store: store, feature: feature)
            }
            if feature.activeRequirements.count > 30 { consolidationBanner }
            let open = feature.list(.finding).filter { !$0.isClosed }
            decideAllSection(open)
            summarySection(open)
            findingCards(open)
            BeforeBuildSection(store: store, feature: feature)
        }
    }

    private var titleRow: some View {
        HStack {
            Text("Is the specification complete, consistent and ready?").uiFont(size: 10).foregroundColor(palette.textDim)
            Spacer()
            reviewControl
        }
    }

    @ViewBuilder
    private var reviewControl: some View {
        if assistant.isRunning("review:" + feature.slug) {
            Working(text: "Reviewing the specification from every perspective — about a minute…")
        } else {
            SmallButton(title: "Run review", icon: "sparkles", prominent: true) {
                assistant.start("review:" + feature.slug) { await $0.review(feature.slug) }
            }
        }
    }

    private var consolidationBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(feature.activeRequirements.count) requirements — too many to review or build well.")
                .uiFont(size: 10, weight: .semibold).foregroundColor(palette.orange)
            consolidationControl
        }
        .padding(8).background(palette.orange.opacity(0.08)).cornerRadius(5)
    }

    @ViewBuilder
    private var consolidationControl: some View {
        if assistant.isRunning("consolidate:" + feature.slug) {
            Working(text: "Merging overlapping requirements into a compact set — a few minutes for large specs…")
        } else {
            SmallButton(title: "Consolidate requirements", icon: "arrow.triangle.merge", prominent: true) {
                assistant.start("consolidate:" + feature.slug) { await $0.consolidateRequirements(feature.slug) }
            }
            .help("Merge duplicates and refinements; merged files stay with status superseded")
        }
    }

    @ViewBuilder
    private func decideAllSection(_ open: [FeatureObject]) -> some View {
        if assistant.isRunning("decideall:" + feature.slug) {
            let progress = assistant.decideProgress[feature.slug]
            Working(text: "AI is resolving the findings itself — \(progress?.done ?? 0) of \(progress?.total ?? open.count) done…")
        } else if !open.isEmpty {
            decideAllOffer(count: open.count)
        }
    }

    private func decideAllOffer(count: Int) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("Too many to go through? AI resolves every open finding itself; its decisions are proposed, to accept or change.")
                .uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            SmallButton(title: "Decide all for me (\(count))", icon: "wand.and.stars", prominent: true) {
                assistant.start("decideall:" + feature.slug) { await $0.decideAllFindings(feature.slug) }
            }
        }
    }

    /// The open findings counted by category.
    private func summarySection(_ open: [FeatureObject]) -> some View {
        PanelSection(title: "Review") {
            let counts = Dictionary(grouping: open) { $0.front.string("category") }
            ForEach(FeatureVocabulary.findingCategories, id: \.self) { category in
                if let items = counts[category] { categoryRow(category, count: items.count) }
            }
            if open.isEmpty { Text(feature.list(.finding).isEmpty ? "No review yet." : "All findings are closed.").uiFont(size: 10).foregroundColor(palette.textDim) }
        }
    }

    private func categoryRow(_ category: String, count: Int) -> some View {
        HStack {
            Text(FeatureVocabulary.label(category)).uiFont(size: 10).foregroundColor(palette.text)
            Spacer()
            Text("\(count)").uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim)
        }
    }

    private func findingCards(_ open: [FeatureObject]) -> some View {
        ForEach(FeatureVocabulary.severities, id: \.self) { severity in
            ForEach(open.filter { $0.front.string("severity") == severity }) { finding in
                FindingCard(store: store, feature: feature, finding: finding)
            }
        }
    }
}

/// A finding with its lifecycle actions (spec §14).
struct FindingCard: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    @ObservedObject var store: FeatureStore
    let feature: Feature
    let finding: FeatureObject
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @State private var own = ""
    /// What was just asked for this finding, shown at once.
    @State private var started: String?


    var body: some View {
        FeatureCard {
            badges
            explanation
            ResolutionOptions(store: store, feature: feature, finding: finding)
            if let started, assistant.isRunning("chat:" + feature.slug) {
                Working(text: started)
            }
            if !isResolving { actions }
        }
    }

    private var badges: some View {
        HStack(spacing: 4) {
            Text(finding.front.string("severity").uppercased()).uiFont(size: 8, weight: .bold)
                .foregroundColor(["blocker", "high"].contains(finding.front.string("severity")) ? palette.red : palette.orange)
            Text(FeatureVocabulary.label(finding.front.string("category")).uppercased()).uiFont(size: 8).foregroundColor(palette.textDim)
            Spacer()
            Text(finding.id).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
        }
    }

    @ViewBuilder
    private var explanation: some View {
        Text(finding.title).uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright).fixedSize(horizontal: false, vertical: true)
        let quote = finding.front.string("quote")
        if !quote.isEmpty {
            Text("“\(quote)”").uiFont(size: 10, italic: true).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
        let detail = finding.section("Finding")
        if !detail.isEmpty { Text(detail).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true) }
        let interpretations = finding.front.strings("interpretations")
        if !interpretations.isEmpty {
            ForEach(interpretations, id: \.self) { Text("• " + $0).uiFont(size: 10).foregroundColor(palette.text) }
        }
        Text(finding.front.strings("perspectives").joined(separator: " · ")).uiFont(size: 9).foregroundColor(palette.cyan)
    }

    private var isResolving: Bool {
        assistant.isRunning("resolve:" + finding.id) || assistant.isRunning("resolveopts:" + finding.id)
            || assistant.isRunning("decideall:" + feature.slug)
    }

    private var actions: some View {
        FlowButtons {
            SmallButton(title: "Decide for me", icon: "wand.and.stars") {
                assistant.start("resolve:" + finding.id) { await $0.resolve(feature.slug, finding: finding.id, with: "", delegated: true) }
            }
            .help("AI chooses the resolution itself; the decision is recorded as proposed")
            if (finding.front["options"]?.list ?? []).isEmpty { resolveButton }
            SmallButton(title: "Discuss") { discuss() }
            SmallButton(title: "Edit Requirement") { openTarget() }
            SmallButton(title: "Accept Risk") { store.setStatus(finding.id, in: feature.slug, to: "accepted-risk") }
            SmallButton(title: "Dismiss") { store.setStatus(finding.id, in: feature.slug, to: "dismissed") }
        }
    }

    private var resolveButton: some View {
        SmallButton(title: "Resolve", icon: "sparkles", prominent: true) {
            assistant.start("resolveopts:" + finding.id) { await $0.resolutionOptions(feature.slug, finding: finding.id) }
        }
    }

    private func discuss() {
        started = "Sent to the discussion — the reply appears at the top of this panel…"
        assistant.start("chat:" + feature.slug) { await $0.chat(feature.slug, message: "Let's discuss \(finding.id): \(finding.title)") }
    }

    private func openTarget() {
        let target = finding.front.strings("refs").first ?? ""
        if let object = feature.object(target) {
            flow.open(object.url)
        } else if let root = store.root, !target.isEmpty, !target.contains("..") {
            let url = root.appendingPathComponent(target)
            if FileManager.default.fileExists(atPath: url.path) { flow.open(url); return }
            flow.open(finding.url)
        } else {
            flow.open(finding.url)
        }
    }
}

/// The ways to resolve a finding (AI-proposed), as buttons, plus the user's own answer.
struct ResolutionOptions: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    @ObservedObject var store: FeatureStore
    let feature: Feature
    let finding: FeatureObject
    @State private var own = ""
    /// The resolution just chosen, shown at once while the decision is written.
    @State private var chosen: String?

    var body: some View {
        let options = finding.front["options"]?.list ?? []
        if assistant.isRunning("resolve:" + finding.id) {
            resolving
        } else if assistant.isRunning("resolveopts:" + finding.id) {
            Working(text: "Looking for ways to resolve \(finding.id)…")
        } else if !options.isEmpty {
            choices(options)
        }
    }

    private var resolving: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let chosen { chosenRow(chosen) }
            Working(text: chosen == nil ? "AI is choosing how to resolve \(finding.id)…" : "Recording the decision and closing \(finding.id)…")
        }
    }

    private func chosenRow(_ resolution: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Image(systemName: "checkmark.circle.fill").uiFont(size: 10).foregroundColor(palette.green)
            Text(resolution).uiFont(size: 10, weight: .medium).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choices(_ options: [YAMLValue]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let question = finding.front.string("resolution_question")
            if !question.isEmpty { Text(question).uiFont(size: 10, weight: .semibold).foregroundColor(palette.yellow) }
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in optionRow(option) }
            ownAnswerRow
        }
    }

    private func optionRow(_ option: YAMLValue) -> some View {
        let text = option["text"]?.string ?? ""
        return VStack(alignment: .leading, spacing: 1) {
            SmallButton(title: option["label"]?.string ?? "Option", prominent: true) {
                chosen = (option["label"]?.string ?? "") + " — " + text
                resolve(with: text)
            }
            Text(text).uiFont(size: 9).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            let consequence = option["consequence"]?.string ?? ""
            if !consequence.isEmpty { Text("→ " + consequence).uiFont(size: 9).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var ownAnswerRow: some View {
        HStack(spacing: 4) {
            TextField("Another way…", text: $own).textFieldStyle(.plain).uiFont(size: 10)
                .padding(4).background(palette.bgInput).cornerRadius(3)
            SmallButton(title: "Use") { useOwnAnswer() }
        }
    }

    private func useOwnAnswer() {
        let text = own.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        own = ""
        chosen = text
        resolve(with: text)
    }

    private func resolve(with text: String) {
        assistant.start("resolve:" + finding.id) { await $0.resolve(feature.slug, finding: finding.id, with: text) }
    }
}

/// What is left to settle besides the findings above: blocking and open questions, the AI's
/// proposed decisions to confirm, open assumptions and research gaps. Hidden when nothing is left.
struct BeforeBuildSection: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    @ObservedObject var store: FeatureStore
    let feature: Feature

    var body: some View {
        let open = OpenItems(feature)
        if !open.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                counts(open)
                if !open.blocking.isEmpty { QuestionRound(store: store, feature: feature, questions: open.blocking) }
                ForEach(open.proposed) { decision in proposedCard(decision) }
                if !open.assumptions.isEmpty { assumptionsSection(open.assumptions) }
                if !open.gaps.isEmpty { gapsSection(open.gaps) }
                if !open.otherQuestions.isEmpty { QuestionRound(store: store, feature: feature, questions: open.otherQuestions) }
            }
        }
    }

    private func counts(_ open: OpenItems) -> some View {
        PanelSection(title: "Before Build") {
            summary("Blocking questions", open.blocking.count, palette.red)
            summary("Open questions", open.otherQuestions.count, palette.yellow)
            summary("Decisions to confirm", open.proposed.count, palette.yellow)
            summary("Open assumptions", open.assumptions.count, palette.yellow)
            summary("Research gaps", open.gaps.count, palette.textDim)
        }
    }

    private func proposedCard(_ decision: FeatureObject) -> some View {
        FeatureCard {
            HStack {
                Text(decision.id).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                Text("PROPOSED").uiFont(size: 8, weight: .bold).foregroundColor(palette.yellow)
            }
            Text(decision.title).uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright)
            Text(decision.section("Decision")).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            HStack {
                SmallButton(title: "Accept", prominent: true) { store.setStatus(decision.id, in: feature.slug, to: "accepted") }
                SmallButton(title: "Reject") { store.rejectDecision(decision.id, in: feature.slug) }
            }
        }
    }

    private func assumptionsSection(_ assumptions: [(String, String)]) -> some View {
        PanelSection(title: "Open assumptions") {
            ForEach(assumptions, id: \.1) { item in assumptionRow(note: item.0, claim: item.1) }
        }
    }

    private func assumptionRow(note: String, claim: String) -> some View {
        HStack(alignment: .top) {
            Text("• \(claim)").uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            SmallButton(title: "Ask") { ask(note: note, claim: claim) }
        }
    }

    /// Turns an open assumption of a research note into a question of the feature.
    private func ask(note: String, claim: String) {
        store.create(.question, in: feature.slug, FeatureObjectDraft(
            title: "Is it true that: \(claim)",
            fields: [("q_type", .string("clarification")), ("blocking", .list([])),
                     ("sources", .list([.string(note)]))],
            body: "## Question\n\nConfirm or correct the assumption from \(note):\n\n> \(claim)\n",
            provenance: "Derived from \(note)"))
    }

    private func gapsSection(_ gaps: [(dimension: String, state: String)]) -> some View {
        PanelSection(title: "Research gaps") {
            ForEach(gaps, id: \.dimension) { gap in gapRow(gap.dimension) }
        }
    }

    private func gapRow(_ dimension: String) -> some View {
        HStack {
            Text(dimension).uiFont(size: 10).foregroundColor(palette.text)
            Spacer()
            SmallButton(title: "Research", icon: "globe") {
                assistant.start("research:" + feature.slug) {
                    await $0.research(feature.slug, topic: "\(dimension) for \(feature.title)")
                }
            }
        }
    }

    private func summary(_ title: String, _ count: Int, _ color: Color) -> some View {
        HStack {
            Text(title).uiFont(size: 10).foregroundColor(palette.text)
            Spacer()
            Text("\(count)").uiFont(size: 10, weight: .semibold, design: .monospaced).foregroundColor(count > 0 ? color : palette.textDim)
        }
    }
}

/// What a feature still has open besides its findings.
private struct OpenItems {
    let blocking: [FeatureObject]
    let otherQuestions: [FeatureObject]
    /// The research note's id and the claim.
    let assumptions: [(String, String)]
    let proposed: [FeatureObject]
    let gaps: [(dimension: String, state: String)]

    init(_ feature: Feature) {
        blocking = feature.list(.question).filter { $0.isBlocking && !$0.isClosed }
        otherQuestions = feature.list(.question).filter { !$0.isBlocking && $0.status == "open" }
        assumptions = feature.list(.research).flatMap(Self.openAssumptions)
        proposed = feature.list(.decision).filter { $0.status == "proposed" }
        gaps = feature.understanding.filter { $0.state == "unknown" }
    }

    var isEmpty: Bool {
        blocking.isEmpty && otherQuestions.isEmpty && proposed.isEmpty && assumptions.isEmpty && gaps.isEmpty
    }

    private static func openAssumptions(of note: FeatureObject) -> [(String, String)] {
        let claims = note.front["claims"]?.list ?? []
        return claims.filter { $0["kind"]?.string == "open-assumption" }.compactMap { $0["text"]?.string }.map { (note.id, $0) }
    }
}
