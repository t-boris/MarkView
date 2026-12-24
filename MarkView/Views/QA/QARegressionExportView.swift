import SwiftUI

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-016..DEC-019):
// Sheet for reviewing recorded web steps, resolving missing or ambiguous locators, defining a behavioral
// or approved regional visual expectation, configuring external setup and single-use production approval,
// replaying against the buggy revision, and exporting a standalone Playwright test bundle.

/// Owns the export model for the lifetime of a sheet presentation.
struct QARegressionExportSheet: View {
    @StateObject private var model: QARegressionExportModel
    let onClose: () -> Void

    init(
        origin: QARegressionOrigin,
        projectRoot: URL?,
        bugFiler: QABugFiler?,
        onExported: @escaping (String) -> Void,
        onClose: @escaping () -> Void
    ) {
        _model = StateObject(wrappedValue: QARegressionExportModel(
            origin: origin,
            projectRoot: projectRoot,
            bugFiler: bugFiler,
            onExported: onExported
        ))
        self.onClose = onClose
    }

    var body: some View {
        QARegressionExportView(model: model, onClose: onClose)
    }
}

struct QARegressionExportView: View {
    enum PreviewTab: String, CaseIterable, Identifiable {
        case spec
        case readme

        var id: String { rawValue }

        var title: String {
            switch self {
            case .spec: return "Playwright Test"
            case .readme: return "Local & CI Run Instructions"
            }
        }
    }

    @Environment(\.palette) var palette
    @ObservedObject var model: QARegressionExportModel
    let onClose: () -> Void

    @State var previewTab: PreviewTab = .spec
    @State var copiedLabel: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView { sections }
        }
        .frame(minWidth: 780, idealWidth: 880, minHeight: 620, idealHeight: 740)
        .background(palette.bg)
        .foregroundStyle(palette.text)
        .onDisappear { model.cancel() }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let scopeProblem = model.draft.scopeProblem {
                scopeBanner(scopeProblem)
            }
            stepsSection
            expectationSection
            externalSetupSection
            verificationSection
            reviewAndExportSection
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            headerTitles
            Spacer(minLength: 8)
            Button("Close") {
                model.cancel()
                onClose()
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close regression export sheet")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(palette.bgSidebar)
    }

    private var headerTitles: some View {
        VStack(alignment: .leading, spacing: 5) {
            titleRow
            findingRow
        }
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            Label("Save as regression test", systemImage: "testtube.2")
                .uiFont(size: 14, weight: .semibold)
            targetBadge
            if let bugID = model.draft.linkedBugID, !bugID.isEmpty {
                pill(bugID, tint: palette.blue, icon: "ladybug.fill")
                    .help(model.draft.linkedBugPath ?? "Linked bug report")
            }
        }
    }

    private var findingRow: some View {
        HStack(spacing: 6) {
            Text(model.draft.finding.title.isEmpty ? model.draft.finding.id : model.draft.finding.title)
                .uiFont(size: 12, weight: .medium)
                .lineLimit(2)
            pill(
                "\(model.draft.finding.kind.rawValue) · \(model.draft.finding.severity.rawValue)",
                tint: model.draft.finding.isDefect ? palette.red : palette.orange,
                icon: nil
            )
        }
    }

    private var targetBadge: some View {
        let kind = model.draft.targetKind
        let tint: Color
        switch kind {
        case .local: tint = palette.green
        case .development: tint = palette.blue
        case .production: tint = palette.orange
        }
        let label = model.draft.targetName.isEmpty ? kind.rawValue : "\(model.draft.targetName) · \(kind.rawValue)"
        return pill(label, tint: tint, icon: kind == .production ? "exclamationmark.shield.fill" : "globe")
    }

    private func scopeBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(palette.orange)
                .uiFont(size: 13)
            VStack(alignment: .leading, spacing: 2) {
                Text("Outside single-user, single-browser web scope")
                    .uiFont(size: 11.5, weight: .semibold)
                    .foregroundColor(palette.orange)
                Text(message)
                    .uiFont(size: 11)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.orange.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.orange.opacity(0.5)))
    }
}
