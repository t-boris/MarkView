import SwiftUI
import PDFKit

struct PDFReaderView: View {
    @Environment(\.palette) var palette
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
    @State var savedCitation: (citation: PDFCitation, destination: PDFCitationDestination)?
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
                documentView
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
            citeSheet
        }
    }

    @ViewBuilder
    private var documentView: some View {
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
    }

    @ViewBuilder
    private var citeSheet: some View {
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
                outlineList
            }
        }
        .background(palette.bgSidebar)
    }

    private var outlineList: some View {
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

    private func unlock() {
        let value = password
        password = ""
        reader.startLoad(url, password: value)
    }

    func icon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).uiFont(size: 11) }
            .buttonStyle(.borderless).help(help).accessibilityLabel(help)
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
