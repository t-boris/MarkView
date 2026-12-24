import AppKit
import SwiftUI

// MARK: - Section 5: Review & Export

extension QARegressionExportView {
    var reviewAndExportSection: some View {
        let previewText = currentPreviewText

        return sectionCard(title: "5. Review & Export", subtitle: "Inspect the generated Playwright test and local/CI instructions before exporting into your repository.") {
            VStack(alignment: .leading, spacing: 10) {
                previewTabPicker
                previewPane(previewText)
                exportFolderField

                if !model.draft.canExport {
                    problemList(model.draft.exportBlockingReasons)
                }

                if let exportError = model.exportError {
                    Text(exportError)
                        .uiFont(size: 11)
                        .foregroundColor(palette.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                exportButtonRow

                if let exportedURL = model.exportedSpecURL, let bundle = model.exportedBundle {
                    exportSuccessBanner(specURL: exportedURL, bundle: bundle)
                }
            }
        }
    }

    private var currentPreviewText: String {
        guard let preview = model.previewBundle else { return "// Preview unavailable." }
        let fileName: String
        switch previewTab {
        case .spec: fileName = preview.specFileName
        case .readme: fileName = QARegressionExporter.readmeFileName
        }
        return preview.files.first(where: { $0.relativePath == fileName })?.text ?? ""
    }

    private var previewTabPicker: some View {
        Picker("Preview", selection: $previewTab) {
            ForEach(PreviewTab.allCases) { tab in
                Text(tab.title).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 360)
    }

    private func previewPane(_ previewText: String) -> some View {
        ScrollView([.horizontal, .vertical]) {
            Text(previewText)
                .uiFont(size: 11, design: .monospaced)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .frame(minHeight: 170, maxHeight: 240)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgInput))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border))
    }

    private var exportFolderField: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Export folder (relative to project root)")
                .uiFont(size: 10.5, weight: .medium)
                .foregroundColor(palette.textDim)
            TextField("tests/qa-regression/my-finding", text: $model.draft.exportRelativeDirectory)
                .textFieldStyle(.roundedBorder)
                .uiFont(size: 11.5, design: .monospaced)
                .accessibilityLabel("Export folder path")
        }
    }

    private var exportButtonRow: some View {
        HStack(spacing: 10) {
            Button {
                model.exportTest()
            } label: {
                Label("Export Playwright Test", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.draft.canExport || model.projectRoot == nil || model.isReplaying)
            .accessibilityLabel("Export Playwright Test")

            if model.projectRoot == nil {
                Text("Open a project folder to export files.")
                    .uiFont(size: 10.5)
                    .foregroundColor(palette.orange)
            }
        }
    }

    private func exportSuccessBanner(specURL: URL, bundle: QARegressionExportBundle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            exportedPathRow(specURL)

            commandRow(label: "Local command", command: bundle.localRunCommand)
            commandRow(label: "CI command", command: bundle.ciRunCommand)

            if let copiedLabel {
                Text("Copied \(copiedLabel) to clipboard.")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.green.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.green.opacity(0.45)))
    }

    private func exportedPathRow(_ specURL: URL) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(palette.green)
                .uiFont(size: 13)
            Text("Exported to \(model.exportedSpecRelativePath ?? specURL.path)")
                .uiFont(size: 11.5, weight: .semibold)
                .foregroundColor(palette.green)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([specURL])
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            .controlSize(.small)
            .accessibilityLabel("Reveal exported test in Finder")
        }
    }

    private func commandRow(label: String, command: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .uiFont(size: 10, weight: .semibold)
                    .foregroundColor(palette.textDim)
                Spacer()
                copyButton(label: label, command: command)
            }
            Text(command)
                .uiFont(size: 10.5, design: .monospaced)
                .textSelection(.enabled)
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 4).fill(palette.bgInput))
        }
    }

    private func copyButton(label: String, command: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            copiedLabel = label.lowercased()
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .uiFont(size: 10)
        .accessibilityLabel("Copy \(label)")
    }
}
