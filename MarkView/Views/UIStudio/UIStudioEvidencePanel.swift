import SwiftUI

// MARK: - Evidence

struct UIStudioEvidencePanel: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @State private var chosen: [String] = []
    @State private var showDifference = false
    @State private var title = ""
    @State private var summary = ""
    @State private var exported: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let comparison = session.comparison { comparisonView(comparison) }

                captureList

                exportForm

                featurePackages
            }
            .padding(10)
        }
        .task { await session.revalidatePackages() }
    }

    @ViewBuilder private var captureList: some View {
        StudioSectionTitle("Captures")
        Text("Choose two captures to compare them.").uiFont(size: 10).foregroundColor(palette.textDim)
        ForEach(session.captures.reversed()) { capture in captureRow(capture) }
        Button("Compare") {
            guard chosen.count == 2 else { return }
            let ordered = session.captures.filter { chosen.contains($0.id) }.map(\.id)
            session.compare(ordered[0], ordered[1])
        }
        .controlSize(.small).disabled(chosen.count != 2)
        .help("Compare in this panel; the arrow in the comparison opens it at the size of the whole tab")
    }

    private func captureRow(_ capture: StudioCapture) -> some View {
        HStack(spacing: 6) {
            Toggle("", isOn: chosenForComparison(capture.id))
                .labelsHidden().toggleStyle(.checkbox)
                    StudioCaptureImage(url: session.url(of: capture)).frame(width: 64, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(capture.label).uiFont(size: 10).foregroundColor(palette.text).lineLimit(1)
                        Text("\(capture.revision.label) · \(capture.rendering.viewport.width)×\(capture.rendering.viewport.height) · \(capture.rendering.colorScheme)")
                            .uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1)
                    }
        }
    }

    /// At most two captures are chosen: choosing a third drops the one chosen first.
    private func chosenForComparison(_ id: String) -> Binding<Bool> {
        Binding(get: { chosen.contains(id) }, set: { on in
            chosen.removeAll { $0 == id }
            if on { chosen.append(id) }
            if chosen.count > 2 { chosen.removeFirst() }
        })
    }

    @ViewBuilder private var exportForm: some View {
        StudioSectionTitle("Export as a feature")
        if session.exportableOperations.isEmpty {
            Text("Applied or kept changes can be exported with their code changes, revisions, scenario, captures and checks.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        } else {
            TextField("Feature title", text: $title).textFieldStyle(.roundedBorder).uiFont(size: 11)
            TextField("What the change does", text: $summary, axis: .vertical).textFieldStyle(.roundedBorder).uiFont(size: 11)
                .lineLimit(2...5)
            ForEach(session.exportableOperations) { operation in exportToggle(operation) }
            Button("Export feature") {
                session.exportFeature(title: title, summary: summary, operations: Array(exported))
                exported = []
            }
            .controlSize(.small)
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || exported.isEmpty || session.busy != nil)
        }
    }

    private func exportToggle(_ operation: StudioOperation) -> some View {
        Toggle(isOn: Binding(get: { exported.contains(operation.id) }, set: { on in
            if on { exported.insert(operation.id) } else { exported.remove(operation.id) }
        })) {
            Text(operation.request).uiFont(size: 10).lineLimit(2)
        }
        .toggleStyle(.checkbox)
    }

    @ViewBuilder private var featurePackages: some View {
        if !session.packages.isEmpty {
            StudioSectionTitle("Feature packages")
            ForEach(session.packages) { package in packageRow(package) }
        }
    }

    private func packageRow(_ package: StudioPackage) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(package.title).uiFont(size: 11).foregroundColor(palette.text)
                Spacer()
                Text(package.status == .current ? "current" : "needs revalidation").uiFont(size: 9, weight: .semibold)
                    .foregroundColor(package.status == .current ? palette.green : palette.orange)
            }
            if !package.changedSince.isEmpty {
                Text("Changed since export: " + package.changedSince.joined(separator: ", ")).uiFont(size: 9)
                    .foregroundColor(palette.orange).lineLimit(3)
            }
            if !package.featureSlug.isEmpty {
                Button("Show feature \(package.featureSlug)") { flow.showFeatureContext(package.featureSlug) }
                    .buttonStyle(.plain).foregroundColor(palette.blue).uiFont(size: 10)
            }
        }
    }

    private func comparisonView(_ comparison: StudioSession.Comparison) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Comparison").uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
                Spacer()
                Picker("", selection: $showDifference) {
                    Text("Side by side").tag(false)
                    Text("Difference").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                Button { session.comparisonEnlarged = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(.plain).help("Open the comparison at the size of the whole tab")
                Button { session.comparison = nil; session.comparisonEnlarged = false } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
            if !comparison.reasons.isEmpty {
                ForEach(comparison.reasons, id: \.self) { reason in
                    Label(reason, systemImage: "exclamationmark.triangle").uiFont(size: 10).foregroundColor(palette.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let ratio = comparison.changedRatio {
                Text(String(format: "%.2f %% of the pixels changed", ratio * 100)).uiFont(size: 10).foregroundColor(palette.textDim)
            }
            comparisonPictures(comparison)
        }
        .padding(8).background(palette.bg).cornerRadius(6)
    }

    @ViewBuilder private func comparisonPictures(_ comparison: StudioSession.Comparison) -> some View {
        if showDifference {
            if let diff = comparison.diffFile {
                StudioCaptureImage(url: diff)
            } else {
                Text("These captures have different sizes, so there is no pixel difference.").uiFont(size: 10).foregroundColor(palette.textDim)
            }
        } else {
            HStack(alignment: .top, spacing: 4) {
                picture("Before", url: session.url(of: comparison.before))
                picture("After", url: session.url(of: comparison.after))
            }
        }
    }

    private func picture(_ label: String, url: URL) -> some View {
        VStack(spacing: 2) {
            Text(label).uiFont(size: 9).foregroundColor(palette.textDim)
            StudioCaptureImage(url: url)
        }
    }
}
