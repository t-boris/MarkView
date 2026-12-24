import SwiftUI

/// The feature panel's line about the HTML preview (feature required-html-previews-for-ui-features): what the feature records
/// about changing the UI, whether the overview's link opens the preview, and the ways to open it and to have it generated.
struct FeaturePreviewRow: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @ObservedObject var store: FeatureStore
    let feature: Feature

    private enum Record: String, CaseIterable, Identifiable {
        case unrecorded, yes, no
        var id: String { rawValue }
        var title: String {
            switch self {
            case .unrecorded: return "Not recorded"
            case .yes: return "Yes"
            case .no: return "No"
            }
        }
        var value: Bool? {
            switch self {
            case .unrecorded: return nil
            case .yes: return true
            case .no: return false
            }
        }
        init(_ value: Bool?) {
            switch value {
            case true?: self = .yes
            case false?: self = .no
            case nil: self = .unrecorded
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            controlsRow(changesUI: FeaturePreview.changesUI(feature.front))
            if let detail {
                Text(detail.text).uiFont(size: 9).foregroundColor(detail.problem ? palette.orange : palette.textDim)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }

    private func controlsRow(changesUI: Bool?) -> some View {
        HStack(spacing: 6) {
            Text("Changes the UI").uiFont(size: 10).foregroundColor(palette.textDim)
            Picker("", selection: Binding(get: { Record(changesUI) }, set: { store.setChangesUI(feature.slug, $0.value) })) {
                ForEach(Record.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden().controlSize(.mini).fixedSize()
            .help("A feature that changes what a user sees needs an HTML preview, stored in its folder and linked from its overview, before it is ready or handed to implementation")
            Spacer()
            if changesUI == true, feature.front.string("intake") != FeaturePreview.uiStudioIntake {
                previewControls
            }
        }
    }

    @ViewBuilder
    private var previewControls: some View {
        let key = "preview:" + feature.slug
        if assistant.isRunning(key) {
            Working(text: "Drawing the preview…")
        } else {
            previewButtons(key: key)
        }
    }

    @ViewBuilder
    private func previewButtons(key: String) -> some View {
        let check = FeaturePreview.check(overview: feature.overviewBody, folder: feature.folder)
        if check.file != nil {
            SmallButton(title: "Open preview", icon: "safari") { flow.openPreview(of: feature.folder) }
        }
        SmallButton(title: check.file == nil ? "Generate preview" : "Update preview", icon: "sparkles",
                    prominent: check.problem != nil) {
            assistant.start(key) { await $0.generatePreview(feature.slug) }
        }
    }

    /// What the preview check says now, as the transition to Ready and the hand-off will read it.
    private var detail: (text: String, problem: Bool)? {
        switch store.lifecycle.previewEvidence(.feature, feature.slug) {
        case .broken(let problem)?: return (problem, true)
        case .working(let link)?: return ("Preview: \(link)", false)
        case .notRequired(let why)?: return FeaturePreview.changesUI(feature.front) == false ? nil : ("No preview needed: \(why).", false)
        case nil: return nil
        }
    }
}
