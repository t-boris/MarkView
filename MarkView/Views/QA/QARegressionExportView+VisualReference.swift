import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension QARegressionExportView {
    func visualExpectationEditor(_ visual: QAVisualExpectation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                referencePreviewBox(visual)
                referenceImageControls(visual)
            }

            Divider()

            visualRegionEditor(visual)

            Divider()

            visualRenderingEditor(visual)

            Divider()

            visualToleranceEditor(visual)

            problemList(visual.problems)
        }
    }

    private func referenceImageControls(_ visual: QAVisualExpectation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            referenceSourceButtons(visual)

            if !visual.sourceImagePath.isEmpty {
                Text("Source: \(visual.sourceImagePath)")
                    .uiFont(size: 10, design: .monospaced)
                    .foregroundColor(palette.textDim)
                    .lineLimit(2)
            }

            referenceApprovalToggle(visual)
        }
    }

    private func referenceSourceButtons(_ visual: QAVisualExpectation) -> some View {
        HStack(spacing: 8) {
            Button {
                chooseReferenceImage()
            } label: {
                Label("Choose Reference Image…", systemImage: "photo")
            }
            .accessibilityLabel("Choose reference image")

            if model.findingFrameURL != nil,
               case .clip(let x, let y, let width, let height) = visual.region {
                Button("Crop Finding Frame") {
                    model.cropFindingFrameAsReference(x: x, y: y, width: width, height: height)
                }
                .controlSize(.small)
                .help("Crops the clip region from the run screenshot. You must still review and explicitly approve it as the expected appearance.")
            }
        }
    }

    private func referenceApprovalToggle(_ visual: QAVisualExpectation) -> some View {
        Toggle(
            isOn: Binding(
                get: { visual.approved },
                set: { model.setVisualReferenceApproved($0) }
            )
        ) {
            Text("I approve this reference image as showing the expected appearance of the affected region")
                .uiFont(size: 11, weight: .medium)
                .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
        .disabled(visual.referenceImagePNG == nil || visual.referenceImagePNG?.isEmpty == true)
        .accessibilityLabel("Approve reference image")
    }

    private func referencePreviewBox(_ visual: QAVisualExpectation) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(palette.bgInput)
                if let png = visual.referenceImagePNG, let image = NSImage(data: png) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(4)
                } else {
                    missingReferencePlaceholder
                }
            }
            .frame(width: 200, height: 116)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(visual.approved ? palette.green : palette.border))

            if let png = visual.referenceImagePNG, let size = QAVisualDiff.imageSize(of: png) {
                Text("\(size.width) × \(size.height) px · \(visual.approved ? "Approved" : "Awaiting approval")")
                    .uiFont(size: 10)
                    .foregroundColor(visual.approved ? palette.green : palette.orange)
            }
        }
    }

    private var missingReferencePlaceholder: some View {
        VStack(spacing: 4) {
            Image(systemName: "photo.badge.plus")
                .uiFont(size: 18)
                .foregroundColor(palette.textDim)
            Text("No reference image")
                .uiFont(size: 10)
                .foregroundColor(palette.textDim)
        }
    }

    // MARK: - File Chooser (View-only AppKit panel)

    private func chooseReferenceImage() {
        let panel = NSOpenPanel()
        panel.title = "Choose Visual Reference Screenshot"
        panel.message = "Select a PNG or JPEG showing the expected appearance of the affected region."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg]
        if let root = model.projectRoot {
            panel.directoryURL = root
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url) else { return }
        model.setVisualReferenceImage(data, sourcePath: url.path)
    }
}
