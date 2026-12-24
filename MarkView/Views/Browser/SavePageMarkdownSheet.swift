import AppKit
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// "Save Page": a Markdown document of the selection or the page, or a PDF of the page; which folder
/// of the project, and the file name.
struct SavePageMarkdownSheet: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: BrowserSession
    @State var mode: PageCapture.Mode
    @State var format: PageFormat
    let root: URL?
    let onSaved: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var selection: PageCapture?
    @State private var page: PageCapture?
    @State private var folders: [String] = []
    @State private var folder = WebClip.defaultFolder
    /// A folder chosen with "Other…" (absolute), used instead of `folder`.
    @State private var otherFolder: URL?
    @State private var fileName = ""
    @State private var nameEdited = false
    @State private var error: String?
    @State private var loading = true
    @State private var saving = false

    private var ext: String { format == .pdf ? "pdf" : "md" }
    private var capture: PageCapture? { mode == .selection ? selection : page }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Save Page").uiFont(size: 14, weight: .semibold)
            formatPicker
            contentPicker
            folderRow
            nameRow
            contentPreview
            if let error {
                Text(error).uiFont(size: 11).foregroundColor(palette.red)
            }
            buttonRow
        }
        .padding(18)
        .frame(width: 560)
        .task { await load() }
    }

    private var formatPicker: some View {
        Picker("Format", selection: $format) {
            Text("Markdown").tag(PageFormat.markdown)
            Text("PDF").tag(PageFormat.pdf)
        }
        .pickerStyle(.segmented)
        .onChange(of: format) { new in
            if new == .pdf { mode = .page }
            switchExtension()
        }
    }

    private var contentPicker: some View {
        Picker("Content", selection: $mode) {
            Text("Selected text").tag(PageCapture.Mode.selection)
            Text("Whole page").tag(PageCapture.Mode.page)
        }
        .pickerStyle(.segmented)
        .disabled(format == .pdf)
        .onChange(of: mode) { _ in updateName() }
    }

    private var folderRow: some View {
        HStack {
            Text("Folder").frame(width: 70, alignment: .leading)
            Picker("", selection: folderChoice) {
                ForEach(folders, id: \.self) { Text($0).tag($0) }
                if let otherFolder { Text(otherFolder.path).tag("\u{0}other") }
                Divider()
                Text("Other…").tag("\u{0}other")
            }
            .labelsHidden()
        }
    }

    /// The picked folder of the project, or the marker of a folder chosen with "Other…".
    private var folderChoice: Binding<String> {
        Binding(get: { otherFolder == nil ? folder : "\u{0}other" },
                set: { value in
                    if value == "\u{0}other" { chooseFolder() }
                    else { folder = value; otherFolder = nil }
                })
    }

    private var nameRow: some View {
        HStack {
            Text("File name").frame(width: 70, alignment: .leading)
            TextField(format == .pdf ? "name.pdf" : "name.md", text: typedName)
                .textFieldStyle(.roundedBorder)
                .disabled(loading)
        }
    }

    private var typedName: Binding<String> {
        Binding(get: { fileName }, set: { name in
            // The field writes its value back when it gets focus; only a change is an edit.
            guard name != fileName else { return }
            fileName = name
            nameEdited = true
        })
    }

    /// What will be saved, or why there is nothing to save.
    @ViewBuilder
    private var contentPreview: some View {
        if loading {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 160)
        } else if format == .pdf {
            Text("A PDF of the whole page as it is shown now, in A4 pages.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
                .frame(maxWidth: .infinity, minHeight: 160)
        } else if let capture, !capture.markdown.isEmpty {
            markdownPreview(capture.markdown)
        } else {
            Text(mode == .selection ? "Nothing is selected on the page. Select text first, or save the whole page."
                                    : "The page has no readable content yet.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
                .frame(maxWidth: .infinity, minHeight: 160)
        }
    }

    private func markdownPreview(_ markdown: String) -> some View {
        ScrollView {
            Text(preview(markdown))
                .uiFont(size: 11, design: .monospaced)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(8)
        }
        .frame(height: 220)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.bg))
    }

    private var buttonRow: some View {
        HStack {
            if let capture, format == .markdown { Text("\(capture.markdown.count) characters").uiFont(size: 10).foregroundColor(palette.textDim) }
            if saving { ProgressView().controlSize(.small) }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save") { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(cannotSave)
        }
    }

    private var cannotSave: Bool {
        saving || loading || WebClip.sanitizedName(fileName, ext: ext) == nil
            || (format == .markdown && capture?.markdown.isEmpty != false)
    }

    private func preview(_ markdown: String) -> String {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
        let head = lines.prefix(60).joined(separator: "\n")
        return lines.count > 60 ? head + "\n…" : head
    }

    private func load() async {
        if let root {
            folders = await Task.detached { WebClip.suggestedFolders(root: root) }.value
        }
        do {
            selection = try await session.capture(.selection)
            page = try await session.capture(.page)
            if mode == .selection && selection?.hasSelection != true { mode = .page }
        } catch {
            self.error = error.localizedDescription
        }
        if root == nil, otherFolder == nil {
            otherFolder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        }
        loading = false
        updateName()
    }

    private func updateName() {
        guard !nameEdited, let capture else { return }
        fileName = WebClip.fileName(title: WebClip.title(of: capture), url: capture.url, date: FeatureStore.today, ext: ext)
    }

    /// The format changed: a generated name follows it, a typed name only swaps `.md` and `.pdf`.
    private func switchExtension() {
        if !nameEdited { updateName(); return }
        let old = format == .pdf ? ".md" : ".pdf"
        if fileName.lowercased().hasSuffix(old) { fileName = String(fileName.dropLast(old.count)) + "." + ext }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = root == nil ? "Where to save the Markdown document" : "A folder of the project"
        panel.directoryURL = otherFolder ?? root
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let root, !WebClip.isInside(url, root: root) {
            error = "Choose a folder inside the project (\(root.lastPathComponent))."
            return
        }
        error = nil
        otherFolder = url
    }

    /// The folder chosen with "Other…", or else the picked folder of the project.
    private var targetFolder: URL? {
        if let otherFolder { return otherFolder }
        return root?.appendingPathComponent(folder, isDirectory: true)
    }

    private func save() {
        guard let name = WebClip.sanitizedName(fileName, ext: ext), let target = targetFolder else { return }
        error = nil
        if format == .pdf {
            savePDF(to: target, name: name)
            return
        }
        guard let capture else { return }
        let title = WebClip.title(of: capture)
        let text = WebClip.document(capture, mode: mode, title: title, date: FeatureStore.today)
        writeReportingFailure(Data(text.utf8), to: target, name: name)
    }

    private func savePDF(to target: URL, name: String) {
        saving = true
        session.startPagePDF { result in
            saving = false
            switch result {
            case .success(let data): writeReportingFailure(data, to: target, name: name)
            case .failure(let failure) where failure is CancellationError: break
            case .failure(let failure): self.error = "Could not save: \(failure.localizedDescription)"
            }
        }
    }

    private func writeReportingFailure(_ data: Data, to target: URL, name: String) {
        do {
            try write(data, to: target, name: name)
        } catch {
            self.error = "Could not save: \(error.localizedDescription)"
        }
    }

    private func write(_ data: Data, to target: URL, name: String) throws {
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let url = WebClip.freeURL(in: target, name: name) { FileManager.default.fileExists(atPath: $0.path) }
        try AtomicFile.create(data, to: url)
        onSaved(url)
        dismiss()
    }
}
