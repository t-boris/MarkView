import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The layers of a project edited in the app instead of in the rules file (Project Audit, REQ-004): what a layer is, the
/// layers in the order of the picture, the folders of each moved between them, and the files that are in none. With a
/// `review` it shows an assistant's proposal in full: the reason for each layer, what does not fit the project's files,
/// and how it differs from the saved layers. Only saving writes the rules file; it checks the project at once.
struct AuditLayersEditor: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    /// The proposal in review, or nil when the person opened their own layers.
    let review: AuditHost.LayersReview?
    let close: () -> Void
    /// Inner first, as the rules file has them; the screen shows the outer layer on top, as the picture does.
    @State private var draft = AuditLayersDraft(AuditRules(layers: []))
    @State private var fit = AuditLayersFit(sources: [], projectFiles: [])
    @State private var typed: [UUID: String] = [:]
    /// Why the rules file that saving replaces cannot be read.
    @State private var replaced: String?
    /// Why the last Save did not save.
    @State private var failure: String?
    private static let foldersShown = 40

    var body: some View {
        let rules = draft.rules
        let difference = review?.saved.map { AuditLayersDifference(proposed: rules, saved: $0) }
        let warnings = review == nil ? [] : fit.warnings(for: rules)
        VStack(alignment: .leading, spacing: 0) {
            top(difference).padding(16)
            Divider().background(palette.border)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !warnings.isEmpty { warningsBox(warnings) }
                    ForEach(Array(draft.layers.enumerated().reversed()), id: \.element.id) { index, layer in
                        card(layer, at: index, difference: difference?.layers[index], warnings: warnings)
                    }
                    Button("Add a layer") { draft.addLayer() }.controlSize(.small)
                    ForEach(difference?.removed ?? []) { layer in removedCard(layer) }
                    loose
                }
                .padding(16)
            }
            Divider().background(palette.border)
            footer(rules).padding(12)
        }
        .frame(width: 780, height: 660)
        .background(palette.bg)
        .onAppear(perform: load)
        .onChange(of: draft.layers.map(\.paths)) { _ in fit.update(draft.rules) }
        // A check that was running when the editor opened has finished, or a watched file was looked at: the date alone
        // does not tell two checks of one second apart.
        .onChange(of: host.stage == nil) { _ in readFiles() }
        .onChange(of: host.lastCheck) { _ in readFiles() }
    }

    /// Counts again with the source files of the newest check.
    private func readFiles() {
        guard let files = host.run?.files else { return }
        fit = fit.with(sources: files)
        fit.update(draft.rules)
    }

    private func load() {
        draft = review.map { AuditLayersDraft($0.answer) } ?? AuditLayersDraft(host.rulesDraft())
        fit = AuditLayersFit(sources: run.files, projectFiles: review?.projectFiles ?? [])
        fit.update(draft.rules)
        if case .unusable(let problem) = host.declaredLayers { replaced = problem.message }
    }

    // MARK: What is shown

    private func top(_ difference: AuditLayersDifference?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Layers").uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
            Text("A layer is a group of folders. The layers are stacked as in the picture: code may use the layers below its own, never "
                 + "the ones above. The bottom layer is the core of the project and knows nothing of the rest; the top one is what the person "
                 + "sees. A file belongs to the layer whose folder matches it most exactly.")
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            if let review {
                origin(review, difference).padding(.top, 4)
                AssumptionsBox(assumptions: review.assumptions)
            }
        }
    }

    /// Whose proposal this is, and how it differs from the saved layers.
    private func origin(_ review: AuditHost.LayersReview, _ difference: AuditLayersDifference?) -> some View {
        TintedBox(tint: palette.accent) {
            (Text("Proposed by \(review.run.reader.title) from the code\(review.run.mode.map { " · \($0.rawValue)" } ?? ""). ").fontWeight(.semibold)
                + Text("The proposal is shown in full, exactly as the assistant gave it. Rename, reorder, add or remove layers, change folders "
                       + "and the pure flag before saving. The reasons are saved with the layers. Nothing is written until you press Save "
                       + "and check."))
                .uiFont(size: 11.5).foregroundColor(palette.textBright).fixedSize(horizontal: false, vertical: true)
            if fit.isCoarse {
                Text("The answer is well formed, so it is shown as it is. Change it here, or cancel and ask again"
                     + (review.saved == nil ? " or use the rough draft." : "."))
                    .uiFont(size: 11.5).foregroundColor(palette.textBright).fixedSize(horizontal: false, vertical: true)
            }
            if let difference {
                FlowLayout(spacing: 6) {
                    Text("Compared with the saved layers:").uiFont(size: 11.5).foregroundColor(palette.textBright)
                    ForEach(difference.summary, id: \.self) { AuditTag(text: $0.text, color: color(of: $0.kind)) }
                }
            }
        }
    }

    private func color(of kind: AuditLayersDifference.Remark.Kind) -> Color {
        switch kind {
        case .added: return palette.green
        case .changed: return palette.yellow
        case .removed: return palette.red
        case .same: return palette.textDim
        }
    }

    private func warningsBox(_ warnings: [AuditLayersWarning]) -> some View {
        TintedBox(tint: palette.orange) {
            Label("\(warnings.count) \(warnings.count == 1 ? "warning" : "warnings") from checking the proposal against the project's files",
                  systemImage: "exclamationmark.triangle")
                .uiFont(size: 11.5, weight: .semibold).foregroundColor(palette.orange)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
                    Text(Self.line(warning)).uiFont(size: 11.5).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Warnings do not block saving: you can fix them here or save as it is.").uiFont(size: 11.5).foregroundColor(palette.text)
        }
    }

    /// The warning with its folder pattern set as code.
    private static func line(_ warning: AuditLayersWarning) -> AttributedString {
        guard let pattern = warning.pattern else { return AttributedString("• " + warning.text) }
        // Set by its key: the dynamic-member form captures a key path that is not Sendable.
        let code = AttributedString(NSAttributedString(string: shown(pattern),
                                                       attributes: [.inlinePresentationIntent: InlinePresentationIntent.code.rawValue]))
        return AttributedString("• ") + code + AttributedString(" " + warning.text)
    }

    private static func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count.formatted()) files" }

    /// A pattern as a row shows it; one without text is still a row.
    private static func shown(_ pattern: String) -> String {
        pattern.trimmingCharacters(in: .whitespaces).isEmpty ? "(empty pattern)" : pattern
    }

    // MARK: A layer

    private func card(_ layer: AuditLayersDraft.Layer, at index: Int, difference: AuditLayersDifference.Layer?,
                      warnings: [AuditLayersWarning]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            cardHeader(layer, at: index, marks: difference?.remarks ?? [])
            if let reason = layer.reason { AuditLayerReason(text: reason, reader: review?.run.reader.name) }
            ForEach(Array(layer.folders.enumerated()), id: \.element.id) { place, folder in
                folderRow(folder, of: layer, mark: difference?.folders[place], warnings: warnings)
            }
            ForEach(difference?.gone ?? [], id: \.self) { gone in goneRow(gone) { draft.keep(gone.pattern, in: layer.id) } }
            if layer.folders.isEmpty {
                Text("No folders yet: add one below, or from the files in no layer.").uiFont(size: 11).foregroundColor(palette.orange)
            }
            addRow(layer)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgSidebar)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(difference?.isNew == true ? palette.green.opacity(0.5) : palette.border, lineWidth: 1))
        .cornerRadius(6)
    }

    private func tags(_ marks: [AuditLayersDifference.Remark]) -> some View {
        ForEach(marks, id: \.self) { AuditTag(text: $0.text, color: color(of: $0.kind)).fixedSize() }
    }

    @ViewBuilder
    private func cardHeader(_ layer: AuditLayersDraft.Layer, at index: Int, marks: [AuditLayersDifference.Remark]) -> some View {
        // Two tags fit beside the name; more go below it.
        let fits = marks.count <= 2
        HStack(spacing: 8) {
            TextField("Layer name", text: binding(layer, \.name)).textFieldStyle(.roundedBorder).frame(width: 150)
            if fits { tags(marks) }
            Text(position(index)).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1).help(position(index))
            Text(Self.files(index < fit.counts.count ? fit.counts[index] : 0)).uiFont(size: 11).foregroundColor(palette.textDim)
                .monospacedDigit().fixedSize()
            Spacer(minLength: 0)
            Toggle("Pure", isOn: binding(layer, \.pure)).toggleStyle(.checkbox).uiFont(size: 11).fixedSize()
                .help("A pure layer must not use UI, storage, network or process frameworks")
            Button("Up") { draft.moveLayer(layer.id, by: 1) }.controlSize(.small).fixedSize()
                .disabled(index == draft.layers.count - 1).help("Make this layer more outer")
            Button("Down") { draft.moveLayer(layer.id, by: -1) }.controlSize(.small).fixedSize()
                .disabled(index == 0).help("Make this layer more inner")
            Button("Delete") { draft.removeLayer(layer.id) }.controlSize(.small).fixedSize()
                .help("Remove the layer; its folders become files in no layer")
        }
        if !fits { FlowLayout(spacing: 6) { tags(marks) } }
    }

    private func position(_ index: Int) -> String {
        if draft.layers.count < 2 { return "the only layer" }
        if index == draft.layers.count - 1 { return "top: may use every layer below" }
        if index == 0 { return "bottom: uses no other layer" }
        return "may use the layers below"
    }

    // MARK: A folder

    private func pattern(_ text: String) -> some View {
        Text(Self.shown(text)).uiFont(size: 11.5, design: .monospaced).lineLimit(1).truncationMode(.middle)
    }

    private func folderRow(_ folder: AuditLayersDraft.Folder, of layer: AuditLayersDraft.Layer, mark: AuditLayersDifference.FolderMark?,
                           warnings: [AuditLayersWarning]) -> some View {
        HStack(spacing: 8) {
            pattern(folder.pattern).foregroundColor(palette.text)
            if review != nil, fit.matchesNothing(folder.pattern) { AuditTag(text: "⚠ matches no file", color: palette.orange).fixedSize() }
            if let others = AuditLayersWarning.others(sharing: folder.pattern, with: layer.name, in: warnings) {
                AuditTag(text: "⚠ also in \(others)", color: palette.orange).fixedSize()
            }
            switch mark {
            case .added: AuditTag(text: "added", color: palette.green).fixedSize()
            case .moved(let from): AuditTag(text: "moved from \(from)", color: palette.yellow).fixedSize()
            case .same, nil: EmptyView()
            }
            Spacer(minLength: 8)
            Menu("Move to") {
                ForEach(draft.layers.reversed().filter { $0.id != layer.id }) { other in
                    Button(other.name.isEmpty ? "Unnamed layer" : other.name) { draft.moveFolder(folder, to: other.id) }
                }
            }
            .menuStyle(.borderlessButton).fixedSize().uiFont(size: 11).disabled(draft.layers.count < 2)
            Button("Remove") { draft.removeFolder(folder.id) }.controlSize(.mini).help("Take the folder out of the layer")
        }
        .padding(.leading, 6)
    }

    /// A folder of the saved layer that the proposal left out or moved, with the way back.
    private func goneRow(_ gone: AuditLayersDifference.Gone, keep: (() -> Void)?) -> some View {
        HStack(spacing: 8) {
            pattern(gone.pattern).strikethrough().foregroundColor(palette.textDim)
            AuditTag(text: "in the saved layers, not in the proposal" + (gone.movedTo.map { ": moved to \($0.isEmpty ? "an unnamed layer" : $0)" } ?? ""),
                     color: palette.red).fixedSize()
            Spacer(minLength: 8)
            if let keep { Button("Keep here", action: keep).controlSize(.mini).help("Leave the folder where the saved layers have it") }
        }
        .padding(.leading, 6)
    }

    /// A saved layer the proposal does not have.
    private func removedCard(_ layer: AuditLayersDifference.Removed) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(layer.name).uiFont(size: 13).strikethrough().foregroundColor(palette.textDim)
                AuditTag(text: "removed: in the saved layers, not in the proposal", color: palette.red)
                Spacer(minLength: 8)
                Button("Keep layer") {
                    if let saved = review?.saved { draft.keepLayer(layer.id, of: saved) }
                }
                .controlSize(.small).help("Put the saved layer back with its folders")
            }
            ForEach(layer.folders, id: \.self) { goneRow($0, keep: nil) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.red.opacity(0.4), lineWidth: 1))
    }

    private func addRow(_ layer: AuditLayersDraft.Layer) -> some View {
        HStack(spacing: 8) {
            TextField("Folder, e.g. App/UI/**", text: Binding(get: { typed[layer.id] ?? "" }, set: { typed[layer.id] = $0 }))
                .textFieldStyle(.roundedBorder).uiFont(size: 11).frame(width: 300)
                .onSubmit { addTyped(to: layer) }
            Button("Add folder") { addTyped(to: layer) }.controlSize(.small)
                .disabled((typed[layer.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.leading, 6)
    }

    // MARK: Files in no layer

    /// The files of no layer by their folder, at most three folders deep, the largest group first.
    private var looseFolders: [(pattern: String, count: Int)] {
        var counts: [String: Int] = [:]
        for path in fit.unassigned {
            let folders = (path as NSString).deletingLastPathComponent.split(separator: "/").prefix(3)
            counts[folders.isEmpty ? path : folders.joined(separator: "/") + "/**", default: 0] += 1
        }
        return counts.map { (pattern: $0.key, count: $0.value) }.sorted { ($1.count, $0.pattern) < ($0.count, $1.pattern) }
    }

    @ViewBuilder
    private var loose: some View {
        let folders = looseFolders
        let isWarning = review != nil && !fit.unassigned.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if isWarning { Image(systemName: "exclamationmark.triangle").uiFont(size: 12).foregroundColor(palette.orange) }
                Text("Files in no layer · \(fit.unassigned.count.formatted())").uiFont(size: 13, weight: .semibold)
                    .foregroundColor(fit.unassigned.isEmpty ? palette.green : palette.textBright)
            }
            Text(fit.unassigned.isEmpty ? "Every file of the project is in a layer."
                 : "These files are not checked against the rule. Put their folder into a layer.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
            ForEach(folders.prefix(Self.foldersShown), id: \.pattern) { folder in looseRow(folder.pattern, count: folder.count) }
            if folders.count > Self.foldersShown {
                Text("and \(folders.count - Self.foldersShown) more folders").uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
        .padding(isWarning ? 10 : 0).frame(maxWidth: .infinity, alignment: .leading)
        .overlay { if isWarning { RoundedRectangle(cornerRadius: 6).stroke(palette.orange.opacity(0.5), lineWidth: 1) } }
        .padding(.top, 8)
    }

    private func looseRow(_ folder: String, count: Int) -> some View {
        HStack(spacing: 8) {
            pattern(folder).foregroundColor(palette.text)
            Text(Self.files(count)).uiFont(size: 11).foregroundColor(palette.textDim)
            Spacer(minLength: 8)
            Menu("Add to layer") {
                ForEach(draft.layers.reversed()) { layer in
                    Button(layer.name.isEmpty ? "Unnamed layer" : layer.name) { draft.add(folder, to: layer.id) }
                }
            }
            .menuStyle(.borderlessButton).fixedSize().uiFont(size: 11).disabled(draft.layers.isEmpty)
        }
    }

    // MARK: Saving

    private func footer(_ rules: AuditRules) -> some View {
        HStack(spacing: 8) {
            footnote(rules).uiFont(size: 11).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Open the file") {
                host.editRules()
                close()
            }
            .disabled(!canOpenFile).help("Edit \(AuditRules.fileName) as text instead")
            Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
            Button("Save and check") { save(rules) }
                .keyboardShortcut(.defaultAction).disabled(rules.problem != nil || !host.canChangeLayers)
        }
        .controlSize(.small)
    }

    /// A proposal in review is not the draft from the folders: opening the file must not write that draft first.
    private var canOpenFile: Bool {
        host.canChangeLayers && (review == nil || review?.saved != nil || replaced != nil)
    }

    /// What saving does, or why it cannot be done now.
    private func footnote(_ rules: AuditRules) -> some View {
        if let problem = rules.problem {
            let text = problem.message.replacingOccurrences(of: AuditRules.fileName + ": ", with: "").replacingOccurrences(of: AuditRules.fileName + " ", with: "It ")
            return Text(text).foregroundColor(palette.orange)
        }
        if let failure { return Text(failure).foregroundColor(palette.orange) }
        if !host.canChangeLayers { return Text("The project is being checked. You can save when the check has finished.").foregroundColor(palette.orange) }
        if let replaced { return Text("\(replaced) Saving replaces that file.").foregroundColor(palette.orange) }
        return Text("Saved as \(AuditRules.fileName) in the project folder, to be committed with the project.").foregroundColor(palette.textDim)
    }

    /// The editor stays open when nothing was saved, so that a proposal is not lost to a full disk.
    private func save(_ rules: AuditRules) {
        guard host.saveRules(rules) else {
            failure = host.problem ?? "The layers were not saved."
            return
        }
        close()
    }

    // MARK: Edits

    private func binding<Value>(_ layer: AuditLayersDraft.Layer, _ field: WritableKeyPath<AuditLayersDraft.Layer, Value>) -> Binding<Value> {
        Binding(get: { (draft.layers.first { $0.id == layer.id } ?? layer)[keyPath: field] },
                set: { value in
                    if let index = draft.layers.firstIndex(where: { $0.id == layer.id }) { draft.layers[index][keyPath: field] = value }
                })
    }

    private func addTyped(to layer: AuditLayersDraft.Layer) {
        draft.add(typed[layer.id] ?? "", to: layer.id)
        typed[layer.id] = ""
    }
}

/// Why folders are one layer at this place, in the words saved with the layers.
struct AuditLayerReason: View {
    let text: String
    /// Whose words they are, while the proposal is reviewed.
    var reader: String?
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(reader.map { "WHY, ACCORDING TO \($0.uppercased())" } ?? "WHY").uiFont(size: 10, weight: .semibold).foregroundColor(palette.accent)
            Text(text).uiFont(size: 11.5).foregroundColor(palette.textBright).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.accent.opacity(0.12))
        .overlay(alignment: .leading) { Rectangle().fill(palette.accent).frame(width: 3) }
        .cornerRadius(4)
    }
}
