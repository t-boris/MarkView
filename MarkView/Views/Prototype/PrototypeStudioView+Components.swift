import SwiftUI

/// The parts of the original interface the prototype carries over: its themes and its source components.
extension PrototypeStudioView {
    private static let defaultThemeTag = "\u{0}default"
    private static let originalLookTag = "\u{0}original"

    /// The theme picker of a prototype whose original has themes: Studio sets the root attribute of the preview itself, so it works
    /// whatever the generated screens do (REQ-002, DEC-001).
    func themePicker(_ themes: PrototypeFiles.ThemeRecord) -> some View {
        let selection = Binding<String>(
            get: { themes.chosen.map { $0.isEmpty ? Self.originalLookTag : $0 } ?? Self.defaultThemeTag },
            set: { tag in
                session.chooseTheme(tag == Self.defaultThemeTag ? nil : (tag == Self.originalLookTag ? "" : tag))
            })
        return Menu {
            Picker("Theme", selection: selection) {
                Text(themes.defaultID.map { "Default (\($0))" } ?? "Default").tag(Self.defaultThemeTag)
                ForEach(themes.ids, id: \.self) { Text($0).tag($0) }
                Text("Original look").tag(Self.originalLookTag)
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            Label("Theme: \(themes.effective ?? "original")", systemImage: "paintpalette")
        }
        .controlSize(.small).menuIndicator(.hidden).fixedSize()
        .help("The themes of the original interface, found in its stylesheets. The choice is applied to the preview and remembered with the prototype.")
    }

    /// The Components list (REQ-007, DEC-005): every source component the prototype reproduces, with the screens
    /// that use it. Selecting one outlines its instances in the preview; each offers its source file and its
    /// isolated view when the generation produced one.
    var componentsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Source components the prototype reproduces. Select one to outline its instances in the preview; pointing at an element selects its component.")
                    .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)
                ForEach(session.manifest.components, id: \.path) { component in
                    componentRow(component)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(width: 400)
        .frame(maxHeight: 360)
    }

    private func componentRow(_ component: PrototypeFiles.Component) -> some View {
        let selected = session.selectedComponent == component.path
        let screens = component.screens.count
        let usage = screens == 0 ? "no screen names it" : "\(screens) screen\(screens == 1 ? "" : "s")"
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(component.label).uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
                Text(usage).uiFont(size: 10).foregroundColor(palette.textDim)
                Spacer()
                if let state = session.syncStatus?.units.first(where: { $0.unit.id == component.path }) { stateBadge(state) }
                if selected, let count = session.highlightedInstances {
                    Text(count == 0 ? "not on this page" : "\(count) on this page").uiFont(size: 10).foregroundColor(palette.blue)
                }
            }
            Text(component.path).uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim).lineLimit(1)
                .help(component.screens.isEmpty ? component.path : "Used by: \(component.screens.joined(separator: ", "))")
            if selected { componentActions(component.path) }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(selected ? palette.selection.opacity(0.5) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { session.selectedComponent = selected ? nil : component.path }
    }

    /// "Open source" and "View alone" for a component path (the pick card and the Components list share them).
    @ViewBuilder
    func componentActions(_ path: String) -> some View {
        HStack(spacing: 8) {
            Button("Open source") {
                if let url = session.sourceURL(of: path) { window?.openFile(url, line: nil) }
            }
            .disabled(session.sourceURL(of: path) == nil)
            .help(session.sourceURL(of: path) == nil ? "\(path) is not in the project any more" : "Open \(path) in an editor tab")
            if let page = session.component(at: path)?.page {
                Button(session.shownPage == page ? "Back to the screens" : "View alone") {
                    session.show(page: session.shownPage == page ? nil : page)
                    showingComponents = false
                }
                .help("Show only this component, rendered with simulated data (\(page))")
            }
        }
        .controlSize(.small)
    }
}
