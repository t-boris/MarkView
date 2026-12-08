import SwiftUI
import PDFKit

struct PDFReaderView: View {
    @Environment(\.palette) private var palette
    let url: URL
    @ObservedObject var reader: PDFReaderController
    var citationHost: (any PDFCitationHost)? = nil
    @State private var sidebar = true
    @State private var navigation = "Pages"
    @State private var pageInput = ""
    @State private var query = ""
    @State private var password = ""
    @State private var showingCiteSheet = false
    @State private var citeSheetSelection: PDFCitationSelection?
    @State private var savedCitation: (citation: PDFCitation, destination: PDFCitationDestination)?
    @FocusState private var searchFocused: Bool

    private var eligibility: PDFCitationEligibility {
        PDFCitationEligibility.evaluate(
            pdfURL: url,
            allowsCopying: reader.canCopy,
            locked: reader.locked,
            projectRoot: citationHost?.projectRoot
        )
    }

    private var citeHelpText: String {
        if !eligibility.isEligible {
            return eligibility.unavailableReason ?? "Citation unavailable"
        }
        if reader.currentSelection == nil {
            return "Select text on a page to cite it."
        }
        return "Cite selected passage in a research note or requirement"
    }

    var body: some View {
        VStack(spacing: 0) {
            if reader.document != nil, !reader.locked {
                controls
                Divider()
                search
                Divider()
                citationBanner
                HSplitView {
                    if sidebar {
                        navigationPanel.frame(minWidth: 130, idealWidth: 180, maxWidth: 280)
                    }
                    PDFReaderCanvas(reader: reader)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                status
            }
        }
        .background(palette.bg)
        .onAppear { syncCitationEligibility() }
        .task(id: url) {
            await reader.load(url)
            syncCitationEligibility()
        }
        .task(id: query) {
            if !query.isEmpty {
                do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            }
            if !Task.isCancelled { reader.search(query) }
        }
        .onChange(of: url) { _ in
            savedCitation = nil
            syncCitationEligibility()
        }
        .onChange(of: reader.loading) { _ in syncCitationEligibility() }
        .onChange(of: reader.locked) { _ in syncCitationEligibility() }
        .onChange(of: reader.canCopy) { _ in syncCitationEligibility() }
        .onChange(of: citationHost?.projectRoot) { _ in syncCitationEligibility() }
        .onChange(of: reader.pageNumber) { pageInput = String($0) }
        .onChange(of: reader.findRequest) { _ in searchFocused = true }
        .onChange(of: reader.citeRequest) { _ in openCiteSheet() }
        .onChange(of: reader.activeCitation) { _ in savedCitation = nil }
        .onChange(of: reader.citationNotice) { _ in savedCitation = nil }
        .sheet(isPresented: $showingCiteSheet, onDismiss: { citeSheetSelection = nil }) {
            if let selection = citeSheetSelection ?? reader.currentSelection, let host = citationHost {
                PDFCitationSheet(
                    pdfURL: url,
                    relativePath: eligibility.relativePath ?? url.lastPathComponent,
                    selection: selection,
                    allowsCopying: reader.canCopy,
                    host: host,
                    onSaved: { citation, destination in
                        savedCitation = (citation: citation, destination: destination)
                        showingCiteSheet = false
                    },
                    onCancel: { showingCiteSheet = false }
                )
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            icon("sidebar.left", "Show thumbnails and outline") { sidebar.toggle() }
            icon("chevron.left", "Previous page") { reader.go(to: reader.pageNumber - 1) }
                .disabled(reader.pageNumber <= 1)
            TextField("Page", text: $pageInput)
                .textFieldStyle(.roundedBorder)
                .frame(width: 50)
                .accessibilityLabel("Go to page")
                .onSubmit {
                    if let number = Int(pageInput) { reader.go(to: number) }
                    pageInput = String(reader.pageNumber)
                }
                .onAppear { pageInput = String(reader.pageNumber) }
            Text("of \(reader.pageCount)").uiFont(size: 11)
            icon("chevron.right", "Next page") { reader.go(to: reader.pageNumber + 1) }
                .disabled(reader.pageNumber >= reader.pageCount)
            Spacer(minLength: 4)
            Button { openCiteSheet() } label: {
                Label("Cite…", systemImage: "quote.opening")
                    .labelStyle(.titleAndIcon)
                    .uiFont(size: 11)
            }
            .disabled(!eligibility.isEligible || reader.currentSelection == nil)
            .help(citeHelpText)
            icon("minus.magnifyingglass", "Zoom out") { reader.zoom(by: 1 / 1.25) }
            Text("\(Int((reader.zoom * 100).rounded()))%")
                .uiFont(size: 10, design: .monospaced).frame(minWidth: 40)
            icon("plus.magnifyingglass", "Zoom in") { reader.zoom(by: 1.25) }
            Button("Fit Page") { reader.setFit(.page) }
            Button("Fit Width") { reader.setFit(.width) }
        }
        .buttonStyle(.borderless)
        .foregroundColor(palette.text)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(palette.bgSidebar)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Button { searchFocused = true } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.plain)
                .keyboardShortcut("f", modifiers: .command)
                .help("Find in PDF")
            TextField("Find in PDF", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .onSubmit { reader.nextMatch(1) }
            if !query.isEmpty {
                if reader.searching { ProgressView().controlSize(.small) }
                Text(reader.matches.isEmpty ? "No matches" : "\(reader.matchIndex + 1) of \(reader.matches.count)")
                    .uiFont(size: 10).fixedSize()
                icon("chevron.up", "Previous match") { reader.nextMatch(-1) }
                    .disabled(reader.matches.isEmpty)
                icon("chevron.down", "Next match") { reader.nextMatch(1) }
                    .disabled(reader.matches.isEmpty)
                icon("xmark", "Clear search") { query = "" }
            }
            if !reader.canCopy {
                Text("Copying restricted").uiFont(size: 10).help("The PDF's permissions do not allow copying.")
            }
        }
        .foregroundColor(palette.textDim)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(palette.bgSidebar)
    }

    @ViewBuilder
    private var citationBanner: some View {
        if let notice = reader.citationNotice {
            switch notice {
            case .needsReview(let citation, let reason):
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(palette.orange)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Citation needs review")
                                .uiFont(size: 12, weight: .semibold)
                                .foregroundColor(palette.textBright)
                            Text(citation.id)
                                .uiFont(size: 10, design: .monospaced)
                                .foregroundColor(palette.textDim)
                        }
                        Text(reason.message)
                            .uiFont(size: 11)
                            .foregroundColor(palette.text)
                        Text("Original p. \(citation.page): “\(singleLinePreview(citation.quote))”")
                            .uiFont(size: 11)
                            .foregroundColor(palette.textDim)
                            .lineLimit(2)
                        let contextPreview = singleLinePreview(citation.surroundingText)
                        if !contextPreview.isEmpty {
                            Text("Context: \(contextPreview)")
                                .uiFont(size: 10)
                                .foregroundColor(palette.textDim)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 8)
                    icon("xmark", "Dismiss citation notice") { reader.clearCitationNotice() }
                        .foregroundColor(palette.textDim)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(palette.bgBanner.overlay(palette.orange.opacity(0.14)))
                Divider()
            case .relocated(let citation, let toPage):
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(palette.accent)
                    Text("Relocated citation to page \(toPage) (originally page \(citation.page))")
                        .uiFont(size: 11)
                        .foregroundColor(palette.text)
                    Spacer(minLength: 8)
                    icon("xmark", "Dismiss citation notice") { reader.clearCitationNotice() }
                        .foregroundColor(palette.textDim)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(palette.bgBanner)
                Divider()
            }
        } else if let saved = savedCitation {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(palette.green)
                Text("Saved \(saved.citation.id) to \(saved.destination.objectID) (\(saved.destination.objectTitle))")
                    .uiFont(size: 11)
                    .foregroundColor(palette.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("Open Note") {
                    citationHost?.openNote(saved.destination.url)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                icon("xmark", "Dismiss saved confirmation") { savedCitation = nil }
                    .foregroundColor(palette.textDim)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(palette.bgBanner)
            Divider()
        }
    }

    private var navigationPanel: some View {
        VStack(spacing: 0) {
            Picker("Navigation", selection: $navigation) {
                Text("Pages").tag("Pages")
                Text("Outline").tag("Outline")
            }
            .pickerStyle(.segmented).labelsHidden().padding(6)
            if navigation == "Pages" {
                PDFReaderThumbnails(reader: reader)
            } else if reader.outline.isEmpty {
                Text("No document outline").uiFont(size: 11).foregroundColor(palette.textDim)
                    .padding()
                Spacer()
            } else {
                List {
                    OutlineGroup(reader.outline, children: \.children) { item in
                        Button { reader.go(to: item.destination) } label: {
                            Text(item.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .disabled(item.destination == nil)
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .background(palette.bgSidebar)
    }

    private var status: some View {
        VStack(spacing: 12) {
            Spacer()
            if reader.loading {
                ProgressView("Opening PDF...")
            } else if reader.locked {
                Image(systemName: "lock.doc").font(.system(size: 30))
                Text("This PDF is password-protected.")
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder).frame(width: 240)
                    .onSubmit { unlock() }
                if let error = reader.error { Text(error).font(.caption) }
                Button("Unlock PDF") { unlock() }.disabled(password.isEmpty)
            } else if let error = reader.error {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 30))
                if case .needsReview(let citation, let reason) = reader.citationNotice {
                    Text("Citation \(citation.id) needs review")
                        .uiFont(size: 13, weight: .semibold)
                        .foregroundColor(palette.textBright)
                    Text(reason.message).multilineTextAlignment(.center).frame(maxWidth: 450)
                } else {
                    Text(error).multilineTextAlignment(.center).frame(maxWidth: 450)
                }
                Button("Retry") { reader.startLoad(url) }
            } else {
                ProgressView("Opening PDF...")
            }
            Spacer()
        }
        .foregroundColor(palette.textDim)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func syncCitationEligibility() {
        _ = reader.updateCitationEligibility(for: url, projectRoot: citationHost?.projectRoot)
    }

    private func openCiteSheet() {
        syncCitationEligibility()
        guard eligibility.isEligible, let selection = reader.currentSelection, citationHost != nil else { return }
        citeSheetSelection = selection
        showingCiteSheet = true
    }

    private func singleLinePreview(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func unlock() {
        let value = password
        password = ""
        reader.startLoad(url, password: value)
    }

    private func icon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).uiFont(size: 11) }
            .buttonStyle(.borderless).help(help).accessibilityLabel(help)
    }
}

private struct PDFCitationSheet: View {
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

            destinationList

            if let saveError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(palette.red)
                    Text(saveError)
                        .uiFont(size: 11)
                        .foregroundColor(palette.red)
                        .lineLimit(3)
                }
            }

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
        .padding(16)
        .frame(minWidth: 540, idealWidth: 580, minHeight: 460, idealHeight: 520)
        .background(palette.bg)
        .foregroundColor(palette.text)
        .onAppear {
            destinations = host.destinations()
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
            VStack(spacing: 8) {
                Spacer()
                Text("No existing research notes or requirements found in this project.")
                    .uiFont(size: 12)
                    .foregroundColor(palette.textDim)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
        } else if filteredDestinations.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                Text("No matching research notes or requirements.")
                    .uiFont(size: 12)
                    .foregroundColor(palette.textDim)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filteredDestinations) { destination in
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
                }
                .padding(4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
        }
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

private struct PDFReaderCanvas: NSViewRepresentable {
    @ObservedObject var reader: PDFReaderController

    func makeNSView(context: Context) -> PDFReaderPDFView {
        let view = PDFReaderPDFView(frame: .zero)
        view.document = reader.document
        reader.attach(view)
        return view
    }

    func updateNSView(_ view: PDFReaderPDFView, context: Context) {
        if view.document !== reader.document { view.document = reader.document }
        reader.attach(view)
    }
}

private struct PDFReaderThumbnails: NSViewRepresentable {
    @ObservedObject var reader: PDFReaderController

    func makeNSView(context: Context) -> PDFThumbnailView {
        let view = PDFThumbnailView(frame: .zero)
        view.thumbnailSize = NSSize(width: 105, height: 140)
        return view
    }

    func updateNSView(_ view: PDFThumbnailView, context: Context) {
        // Both views are created in the same update; the deferred binding also handles
        // the sidebar being mounted before the canvas.
        DispatchQueue.main.async { [weak view, weak reader] in
            guard let view, let reader else { return }
            reader.bindThumbnails(view)
        }
    }
}
