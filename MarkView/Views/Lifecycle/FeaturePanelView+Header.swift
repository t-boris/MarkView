import SwiftUI

// The header of the Feature panel for the active feature: title and its actions, priority, status, stages and readiness.

extension FeaturePanelView {
    func header(_ feature: Feature) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            titleRow(feature)
            stagePicker(feature)
            readinessSummary(feature)
            if showConditions { readinessList(feature) }
            CycleTimeLink(kind: .feature, issue: feature.slug)
            if let root = store.root { TaskUsageLine(task: .feature(feature.slug), root: root) }
            if feature.isStructured { FeaturePreviewRow(store: store, feature: feature) }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(palette.bg)
    }

    /// The title with the feature's actions, and the dialogs and sheet they open.
    private func titleRow(_ feature: Feature) -> some View {
        titleControls(feature)
            .confirmationDialog("Start \(feature.title) over?", isPresented: $confirmRestart) {
                Button("Start over from the overview", role: .destructive) { restart(feature.slug) }
            } message: {
                Text("Requirements, questions, decisions, findings, research, the plan and the discussion go to the Trash. The idea (overview) and the attached sources stay; discovery starts again.")
            }
            .confirmationDialog("Delete \(feature.title)?", isPresented: $confirmDelete) {
                Button("Move the feature to the Trash", role: .destructive) { store.deleteFeature(feature.slug) }
            } message: {
                deletionWarning(feature)
            }
            .sheet(isPresented: cleanupPresented) {
                FeatureCleanupSheet(store: store, slug: feature.slug, selected: cleanup ?? []) { cleanup = nil }
            }
    }

    private func titleControls(_ feature: Feature) -> some View {
        HStack(spacing: 6) {
            Text(feature.title).uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright).lineLimit(1)
            Spacer()
            SmallButton(title: "Clean up", icon: "trash") { cleanup = Set(FeatureCleanup.allCases) }
                .help("Delete outdated requirements, answered questions, closed findings and cancelled decisions")
            if feature.isStructured, !store.hasImplementationStarted(feature) {
                SmallButton(title: "Start over", icon: "arrow.counterclockwise") { confirmRestart = true }
                    .help("Start the feature again from its overview: everything produced from it goes to the Trash")
            }
            deletionMenu(feature)
            FeaturePriorityMenu(store: store, feature: feature)
            FeatureStatusMenu(store: store, feature: feature)
        }
    }

    private func deletionMenu(_ feature: Feature) -> some View {
        Menu {
            Button("Delete Feature…") { confirmDelete = true }
                .disabled(store.hasImplementationStarted(feature))
            if store.hasImplementationStarted(feature) {
                Text("Implementation started — start over and delete are off")
            }
        } label: {
            Image(systemName: "ellipsis.circle").uiFont(size: 11)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Delete this feature")
    }

    private func restart(_ slug: String) {
        guard store.restartFeature(slug) else { return }
        stage = .explore
        assistant.start("explore:" + slug) { await $0.exploreNext(slug) }
    }

    private func deletionWarning(_ feature: Feature) -> Text {
        let issues = feature.planIssues.compactMap(\.github).map { "#\($0)" }
        return Text("The whole folder \(store.relativePath(feature.folder)) goes to the Trash (restorable)." + (issues.isEmpty ? "" : " Its GitHub issues (\(issues.joined(separator: ", "))) stay open on GitHub."))
    }

    private var cleanupPresented: Binding<Bool> {
        Binding(get: { cleanup != nil }, set: { if !$0 { cleanup = nil } })
    }

    private func stagePicker(_ feature: Feature) -> some View {
        HStack(spacing: 2) {
            ForEach(FeatureStage.allCases, id: \.self) { item in
                stageButton(item, feature)
                if item != .build { Text("→").uiFont(size: 8).foregroundColor(palette.textDim) }
            }
        }
    }

    private func stageButton(_ item: FeatureStage, _ feature: Feature) -> some View {
        Button(action: { select(item, feature) }) {
            Text(item.rawValue.uppercased())
                .uiFont(size: 9, weight: stage == item ? .bold : .regular, design: .monospaced)
                .frame(maxWidth: .infinity).padding(.vertical, 3)
                .foregroundColor(stage == item ? palette.textBright : palette.textDim)
                .background(stage == item ? palette.bgActive : Color.clear).cornerRadius(3)
        }.buttonStyle(.plain)
    }

    private func select(_ item: FeatureStage, _ feature: Feature) {
        // Leaving Explore once discovery is done approves the requirements.
        if stage == .explore, item != .explore, feature.discoveryDone { store.finishExplore(feature.slug) }
        stage = item
    }

    private func readinessSummary(_ feature: Feature) -> some View {
        Button(action: { showConditions.toggle() }) {
            HStack(spacing: 6) {
                Text("Readiness").uiFont(size: 10).foregroundColor(palette.textDim)
                ReadinessBar(value: feature.readiness)
                Text("\(feature.readiness)%").uiFont(size: 10, design: .monospaced).foregroundColor(palette.text)
            }
        }.buttonStyle(.plain).help("Calculated from explicit conditions — click for details")
    }

    private func readinessList(_ feature: Feature) -> some View {
        ForEach(feature.readinessConditions) { c in
            HStack(spacing: 4) {
                Image(systemName: c.met ? "checkmark.circle.fill" : "circle").uiFont(size: 9)
                    .foregroundColor(c.met ? palette.green : palette.textDim)
                Text(c.name).uiFont(size: 10).foregroundColor(palette.text)
                Spacer()
                Text("\(c.done)/\(c.total)").uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
            }
        }
    }
}

/// The feature's priority in the panel header (BUG-152): none, or one of `FeatureVocabulary.featurePriorities`. A value written
/// by hand that is not one of them (p0–p3) is shown as it is.
private struct FeaturePriorityMenu: View {
    @ObservedObject var store: FeatureStore
    let feature: Feature

    var body: some View {
        let current = feature.front.string(FeatureVocabulary.priorityKey).trimmingCharacters(in: .whitespaces).lowercased()
        Menu {
            Button((current.isEmpty ? "✓ " : "") + "No Priority") { store.setPriority(feature.slug, nil) }
            Divider()
            ForEach(FeatureVocabulary.featurePriorities, id: \.self) { value in
                Button((value == current ? "✓ " : "") + FeatureVocabulary.label(value)) { store.setPriority(feature.slug, value) }
            }
        } label: {
            Text(current.isEmpty ? "Priority" : FeatureVocabulary.label(current)).uiFont(size: 10, weight: current.isEmpty ? .regular : .semibold)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Feature priority — the Issues list sorts by it")
    }
}
