import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The selection, folded to its tag on request so the conversation keeps the room.
struct UIStudioSelectionHeader: View {
    @Environment(\.palette) private var palette
    @Environment(\.windowCommands) private var window
    @ObservedObject var session: StudioSession
    @WindowStorage(Setting.uiStudioSelectionExpanded) private var selectionExpanded: Bool

    var body: some View {
        if let selection = session.selection {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    foldButton(selection)
                    selectionButtons
                }
                if selectionExpanded { selectionDetails(selection) }
            }
            .padding(10)
        } else {
            Text(session.mode == .select
                 ? "Click an element in the preview. In Select mode a click selects; it does not run the element's action. Escape ends selecting."
                 : "Nothing is selected: a request is about the whole page. To point at one element, choose Select in the toolbar and click it.")
                .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }
    }

    private func foldButton(_ selection: StudioSelectionContext) -> some View {
        Button { selectionExpanded.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: selectionExpanded ? "chevron.down" : "chevron.right").uiFont(size: 9)
                    .foregroundColor(palette.textDim).frame(width: 10)
                Text(selection.tag).uiFont(size: 12, weight: .semibold, design: .monospaced).foregroundColor(palette.text)
                    .lineLimit(selectionExpanded ? 2 : 1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(selectionExpanded ? "Hide the element's details" : "Show the element's details: source, picture, route, revision")
    }

    private var selectionButtons: some View {
        HStack(spacing: 8) {
            Button { session.selectParent() } label: { Image(systemName: "arrow.up.left") }.help("Select the parent element")
            Button { session.selectChild() } label: { Image(systemName: "arrow.down.right") }.help("Select a child element")
            Button { session.clearSelection() } label: { Image(systemName: "xmark.circle") }.help("Clear the selection")
        }
        .buttonStyle(.plain).foregroundColor(palette.textDim).uiFont(size: 11).disabled(session.busy != nil)
    }

    private func selectionDetails(_ selection: StudioSelectionContext) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let image = selection.imagePath {
                StudioCaptureImage(url: URL(fileURLWithPath: image)).frame(maxHeight: 120)
            }
            FactRows(rows: selectionRows(selection))
            sourceLink(selection)
            if let boundary = selection.boundary {
                Text(boundary).uiFont(size: 10).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let snippet = selection.snippet { sourceAround(snippet) }
        }
    }

    @ViewBuilder private func sourceLink(_ selection: StudioSelectionContext) -> some View {
        if let path = selection.sourcePath {
            Button {
                window?.openFile(session.root.appendingPathComponent(path), line: selection.line)
            } label: {
                Label("Open \(path)\(selection.line.map { ":\($0)" } ?? "")", systemImage: "doc.text")
            }
            .buttonStyle(.plain).foregroundColor(palette.blue).uiFont(size: 10)
        }
    }

    private func sourceAround(_ snippet: String) -> some View {
        DisclosureGroup("Source around the element") {
            ScrollView(.horizontal) {
                Text(snippet).uiFont(size: 10, design: .monospaced).foregroundColor(palette.text).textSelection(.enabled)
            }
        }
        .uiFont(size: 10).foregroundColor(palette.textDim)
    }

    private func selectionRows(_ selection: StudioSelectionContext) -> [(String, String)] {
        var rows: [(String, String)] = [("Source", selection.mappingDescription)]
        if let component = selection.component { rows.append(("Component", component)) }
        if selection.instanceCount > 1 { rows.append(("Instance", "\(selection.instanceIndex + 1) of \(selection.instanceCount)")) }
        rows.append(("Route", selection.route))
        rows.append(("Scenario", session.scenario.name))
        if let revision = selection.revision { rows.append(("Revision", revision.label)) }
        if selection.revalidated { rows.append(("Checked", "after the last change")) }
        return rows
    }
}
