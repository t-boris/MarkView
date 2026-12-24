import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The Presentations tool (interactive-project-presentation): the project's presentations to choose from or to add to, and the
/// one being read. Opening a saved presentation generates nothing; "New presentation" always adds one.
struct PresentationsView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: PresentationsHost

    var body: some View {
        if let root = host.root {
            GeometryReader { area in
                content(root, treeWidth: Self.treeWidth(in: area.size.width))
            }
        } else {
            Text("Open a project folder to make a presentation of it.").uiFont(size: 13).foregroundColor(palette.textDim)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.bg)
        }
    }

    /// The width of the tree of decks: a quarter of the tab, so a narrow tab (side panels open) leaves the slide its room.
    static func treeWidth(in width: CGFloat) -> CGFloat {
        min(240, max(170, (width * 0.26).rounded()))
    }

    private func content(_ root: URL, treeWidth: CGFloat) -> some View {
            HStack(spacing: 0) {
                PresentationsSidebar(host: host)
                    .frame(width: treeWidth)
                Divider().overlay(palette.border)
                VStack(spacing: 0) {
                    if let problem = host.problem { problemStrip(problem) }
                    switch host.screen {
                    case .list:
                        PresentationListView(host: host)
                    case .creating:
                        PresentationCreatingView(host: host)
                    case .reader(let id):
                        if let presentation = host.presentation(id) {
                            PresentationReaderView(host: host, presentation: presentation, root: root)
                        } else {
                            PresentationListView(host: host)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(palette.bg)
    }

    private func problemStrip(_ problem: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundColor(palette.red)
            Text(problem).uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer()
            Button("Dismiss") { host.problem = nil }.buttonStyle(.plain).uiFont(size: 11).foregroundColor(palette.accent).fixedSize()
                .accessibilityLabel("Dismiss problem")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(palette.red.opacity(0.10))
    }
}

/// A new presentation whose overview is being generated: there is nothing to read yet, and nothing is saved if it is cancelled.
struct PresentationCreatingView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: PresentationsHost

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("Generating “\(host.creating?.name ?? "")” — scanning code and documentation…")
                    .uiFont(size: 13).foregroundColor(palette.accent)
                Spacer()
                Button("Cancel") { host.cancelCreation() }
                    .buttonStyle(.plain).uiFont(size: 13).foregroundColor(palette.accent)
                    .accessibilityLabel("Cancel generation")
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(palette.accent.opacity(0.12))
            PresentationSendNotice(provider: host.providerName, purpose: nil, big: true)
            HStack(spacing: 8) {
                PresentationListLink(host: host)
                Text("Project overview").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
                Spacer()
            }
            .presentationBar(palette, minHeight: 44)
            Divider().overlay(palette.border)
            PresentationStage { skeleton }
            Divider().overlay(palette.border)
            HStack {
                Button("‹ Previous") {}.buttonStyle(PresentationButtonStyle()).disabled(true)
                Spacer()
                Text("Preparing slides… existing presentations are not touched · nothing is saved if you cancel")
                    .uiFont(size: 13).foregroundColor(palette.textDim)
                Spacer()
                Button("Next ›") {}.buttonStyle(PresentationButtonStyle()).disabled(true)
            }
            .presentationBar(palette)
        }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 10) {
            bar(part: 0.4, height: 20).padding(.bottom, 8)
            bar(part: 0.9, height: 12)
            bar(part: 0.8, height: 12)
            bar(part: 0.6, height: 12)
            RoundedRectangle(cornerRadius: 4).fill(palette.bgHover).frame(height: 160).padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }

    private func bar(part: CGFloat, height: CGFloat) -> some View {
        GeometryReader { area in
            RoundedRectangle(cornerRadius: 4).fill(palette.bgHover).frame(width: area.size.width * part)
        }
        .frame(height: height)
    }
}
