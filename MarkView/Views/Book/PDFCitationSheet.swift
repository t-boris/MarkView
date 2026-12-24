import SwiftUI

/// Saves the selected passage of a PDF as a citation into a research note or a requirement of the project.
struct PDFCitationSheet: View {
    private enum KindFilter: String, CaseIterable {
        case all = "All"
        case researchNotes = "Research Notes"
        case requirements = "Requirements"
    }

    @Environment(\.palette) private var palette
    let pdfURL: URL
    let relativePath: String
    let selection: PDFCitationSelection
    let allowsCopying: Bool
    let host: any PDFCitationHost
    let onSaved: (PDFCitation, PDFCitationDestination) -> Void
    let onCancel: () -> Void

    @State private var destinations: [PDFCitationDestination] = []
    @State private var searchText = ""
    @State private var kindFilter: KindFilter = .all
    @State private var selectedID: String?
    @State private var saveError: String?

    private var surroundingContext: String {
        let before = selection.prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = selection.suffix.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (before.isEmpty, after.isEmpty) {
        case (true, true): return ""
        case (false, true): return "…\(selection.prefix)\(selection.quote)"
        case (true, false): return "\(selection.quote)\(selection.suffix)…"
        case (false, false): return "…\(selection.prefix)\(selection.quote)\(selection.suffix)…"
        }
    }

    private var filteredDestinations: [PDFCitationDestination] {
        let byKind = destinations.filter { destination in
            switch kindFilter {
            case .all: return true
            case .researchNotes: return destination.kind == .researchNote
            case .requirements: return destination.kind == .requirement
            }
        }
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return byKind }
        return byKind.filter { destination in
            destination.objectID.localizedCaseInsensitiveContains(needle)
                || destination.objectTitle.localizedCaseInsensitiveContains(needle)
                || destination.featureTitle.localizedCaseInsensitiveContains(needle)
                || destination.featureSlug.localizedCaseInsensitiveContains(needle)
                || destination.kind.label.localizedCaseInsensitiveContains(needle)
        }
    }

    private var selectedDestination: PDFCitationDestination? {
        guard let selectedID else { return nil }
        return filteredDestinations.first { $0.id == selectedID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cite PDF Passage")
                .uiFont(size: 15, weight: .semibold)
                .foregroundColor(palette.textBright)

            passagePreview

            filterBar

            destinationList

            if let saveError {
                saveFailure(saveError)
            }

            buttonRow
        }
        .padding(16)
        .frame(minWidth: 540, idealWidth: 580, minHeight: 460, idealHeight: 520)
        .background(palette.bg)
        .foregroundColor(palette.text)
        .onAppear {
            destinations = host.destinations()
        }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            TextField("Filter research notes and requirements…", text: $searchText)
                .textFieldStyle(.roundedBorder)
            Picker("Destination type", selection: $kindFilter) {
                ForEach(KindFilter.allCases, id: \.self) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
        }
    }

    private func saveFailure(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(palette.red)
            Text(message)
                .uiFont(size: 11)
                .foregroundColor(palette.red)
                .lineLimit(3)
        }
    }

    private var buttonRow: some View {
        HStack {
            Spacer()
            Button("Cancel") { onCancel() }
                .keyboardShortcut(.cancelAction)
            Button("Save Citation") {
                if let chosen = selectedDestination {
                    save(to: chosen)
                }
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(selectedDestination == nil)
        }
    }

    private var passagePreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(relativePath)
                    .uiFont(size: 11, design: .monospaced)
                    .foregroundColor(palette.textDim)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text("Page \(selection.page)")
                    .uiFont(size: 11, weight: .medium)
                    .foregroundColor(palette.accent)
            }
            Text("“\(selection.quote)”")
                .uiFont(size: 12)
                .foregroundColor(palette.textBright)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            if !surroundingContext.isEmpty {
                Text(surroundingContext)
                    .uiFont(size: 11)
                    .foregroundColor(palette.textDim)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgSidebar)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
        .cornerRadius(6)
    }

    @ViewBuilder
    private var destinationList: some View {
        if destinations.isEmpty {
            emptyList {
                Text("No existing research notes or requirements found in this project.")
                    .uiFont(size: 12)
                    .foregroundColor(palette.textDim)
                    .multilineTextAlignment(.center)
            }
        } else if filteredDestinations.isEmpty {
            emptyList {
                Text("No matching research notes or requirements.")
                    .uiFont(size: 12)
                    .foregroundColor(palette.textDim)
            }
        } else {
            listBox(destinationScroll)
        }
    }

    private var destinationScroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(filteredDestinations) { destination in
                    selectableRow(destination)
                }
            }
            .padding(4)
        }
    }

    /// A click chooses the destination; a double click saves to it at once.
    private func selectableRow(_ destination: PDFCitationDestination) -> some View {
        destinationRow(destination)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                selectedID = destination.id
                save(to: destination)
            }
            .onTapGesture {
                selectedID = destination.id
                saveError = nil
            }
    }

    private func emptyList<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        listBox(VStack(spacing: 8) {
            Spacer()
            content()
            Spacer()
        })
    }

    /// The bordered area the list, or the reason there is none, fills.
    private func listBox<Content: View>(_ content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
    }

    private func destinationRow(_ destination: PDFCitationDestination) -> some View {
        let isSelected = selectedID == destination.id
        return HStack(spacing: 8) {
            Text(destination.objectID)
                .uiFont(size: 11, weight: .semibold, design: .monospaced)
                .foregroundColor(palette.accent)
                .frame(minWidth: 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(destination.objectTitle)
                    .uiFont(size: 12, weight: .medium)
                    .foregroundColor(palette.textBright)
                    .lineLimit(1)
                Text(destination.featureTitle)
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(destination.kind.label)
                .uiFont(size: 10, weight: .medium)
                .foregroundColor(destination.kind == .researchNote ? palette.blue : palette.purple)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background((destination.kind == .researchNote ? palette.blue : palette.purple).opacity(0.14))
                .cornerRadius(4)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isSelected ? palette.selection : Color.clear)
        .cornerRadius(4)
    }

    private func save(to destination: PDFCitationDestination) {
        saveError = nil
        do {
            let saved = try host.saveCitation(selection, from: pdfURL, allowsCopying: allowsCopying, to: destination)
            onSaved(saved, destination)
        } catch {
            saveError = error.localizedDescription
        }
    }
}
