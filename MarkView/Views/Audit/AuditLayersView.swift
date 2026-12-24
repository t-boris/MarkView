import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What the Architecture screen shows while the dependency rule cannot be checked (Project Audit, REQ-004): the proposal
/// while the project declares no layers, or why its layers file cannot be used.
struct AuditLayersView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    @State private var proposalHidden = false
    @State private var editing = false

    var body: some View {
        Group { content }
            .sheet(isPresented: $editing) { AuditLayersEditor(host: host, run: run) { editing = false } }
    }

    @ViewBuilder
    private var content: some View {
        if let problem = run.rulesProblem {
            box {
                Text("The layers file cannot be used").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
                Text(problem).uiFont(size: 12).foregroundColor(palette.orange)
                Text("Nothing is checked until the layers are valid. Edit them here, or correct the file and check again.")
                    .uiFont(size: 12).foregroundColor(palette.text)
                Button("Edit layers…") { editing = true }.controlSize(.small)
            }
        } else if let proposal = run.proposal {
            if proposalHidden {
                Text("The dependency rule is not checked: no layers are declared for this project.").uiFont(size: 12).foregroundColor(palette.text)
                Button("Show the proposal") { proposalHidden = false }.controlSize(.small).padding(.top, 6)
            } else {
                proposed(proposal)
            }
        }
    }

    // MARK: Proposal

    private func proposed(_ proposal: AuditRules) -> some View {
        box {
            Text("No layers are declared for this project").uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
            Text("The dependency rule needs to know which folders are inner and which are outer. This is a proposal from the folder "
                 + "structure and the imports; nothing is checked until you accept or edit it. Inner layers come first: a layer must "
                 + "not depend on a layer below it, and a pure layer must not use UI, storage, network or process frameworks. "
                 + "A file belongs to the layer of the longest path that matches it.")
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            Text(proposal.text()).uiFont(size: 11, design: .monospaced).foregroundColor(palette.text).textSelection(.enabled)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgInput).cornerRadius(4)
            let unassigned = run.proposalUnassigned ?? 0
            Text("Saved as \(AuditRules.fileName) in the project folder. \(unassigned.formatted()) \(unassigned == 1 ? "file matches" : "files match") no layer.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
            HStack(spacing: 8) {
                Button("Accept and check") { host.acceptProposal() }.controlSize(.small).keyboardShortcut(.defaultAction)
                Button("Edit layers…") { editing = true }.controlSize(.small)
                Button("Not now") { proposalHidden = true }.controlSize(.small)
            }
            .disabled(host.isBusy)
        }
    }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(14).frame(maxWidth: 860, alignment: .leading)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
            .cornerRadius(6)
    }
}

/// The layers of a project edited in the app instead of in the rules file (Project Audit, REQ-004): what a layer is, the
/// layers in the order of the picture, the folders of each moved between them, and the files that are in none. Saving
/// writes the rules file and checks the project.
struct AuditLayersEditor: View {
    struct Draft: Identifiable, Equatable {
        let id = UUID()
        var name: String
        var pure: Bool
        var paths: [String]
    }

    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    let close: () -> Void
    /// Inner first, as the rules file has them; the screen shows the outer layer on top, as the picture does.
    @State private var layers: [Draft] = []
    @State private var counts: [Int] = []
    @State private var unassigned: [String] = []
    @State private var typed: [UUID: String] = [:]
    private static let foldersShown = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            explanation.padding(16)
            Divider().background(palette.border)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(layers.reversed()) { layer in card(layer) }
                    Button("Add a layer") { layers.append(Draft(name: "", pure: false, paths: [])) }.controlSize(.small)
                    loose
                }
                .padding(16)
            }
            Divider().background(palette.border)
            footer.padding(12)
        }
        .frame(width: 780, height: 660)
        .background(palette.bg)
        .onAppear {
            layers = host.rulesDraft().layers.map { Draft(name: $0.name, pure: $0.pure == true, paths: $0.paths) }
            recount()
        }
        .onChange(of: layers.map(\.paths)) { _ in recount() }
    }

    private var rules: AuditRules {
        AuditRules(layers: layers.map { AuditLayer(name: $0.name.trimmingCharacters(in: .whitespaces), paths: $0.paths, pure: $0.pure ? true : nil) })
    }

    private func recount() {
        let spread = AuditLayers.assignment(rules, files: run.files)
        counts = spread.counts
        unassigned = spread.unassigned
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Layers").uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
            Text("A layer is a group of folders. The layers are stacked as in the picture: code may use the layers below its own, never "
                 + "the ones above. The bottom layer is the core of the project and knows nothing of the rest; the top one is what the person "
                 + "sees. Every use that points up is a problem in the Audit. A file belongs to the layer whose folder matches it most "
                 + "exactly, so a layer can take one folder out of a folder of another layer.")
                .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: A layer

    private func card(_ layer: Draft) -> some View {
        let index = layers.firstIndex { $0.id == layer.id } ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Layer name", text: binding(layer).name).textFieldStyle(.roundedBorder).frame(width: 190)
                Text(position(index)).uiFont(size: 11).foregroundColor(palette.textDim)
                Text("\((index < counts.count ? counts[index] : 0).formatted()) files").uiFont(size: 11).foregroundColor(palette.textDim).monospacedDigit()
                Spacer(minLength: 8)
                Toggle("Pure", isOn: binding(layer).pure).toggleStyle(.checkbox).uiFont(size: 11)
                    .help("A pure layer must not use UI, storage, network or process frameworks")
                Button("Up") { move(index, by: 1) }.controlSize(.small).disabled(index == layers.count - 1).help("Make this layer more outer")
                Button("Down") { move(index, by: -1) }.controlSize(.small).disabled(index == 0).help("Make this layer more inner")
                Button("Delete") { layers.removeAll { $0.id == layer.id } }.controlSize(.small)
                    .help("Remove the layer; its folders become files in no layer")
            }
            ForEach(layer.paths, id: \.self) { path in folderRow(path, of: layer) }
            if layer.paths.isEmpty {
                Text("No folders yet: add one below, or from the files in no layer.").uiFont(size: 11).foregroundColor(palette.orange)
            }
            addRow(layer)
        }
        .padding(10)
        .background(palette.bgSidebar)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border, lineWidth: 1))
        .cornerRadius(6)
    }

    private func position(_ index: Int) -> String {
        if layers.count < 2 { return "" }
        if index == layers.count - 1 { return "top: may use every layer below" }
        if index == 0 { return "bottom: uses no other layer" }
        return "may use the layers below"
    }

    private func folderRow(_ path: String, of layer: Draft) -> some View {
        HStack(spacing: 8) {
            Text(path).uiFont(size: 11.5, design: .monospaced).foregroundColor(palette.text).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Menu("Move to") {
                ForEach(layers.reversed().filter { $0.id != layer.id }) { other in
                    Button(other.name.isEmpty ? "Unnamed layer" : other.name) {
                        remove(path, from: layer)
                        add(path, to: other)
                    }
                }
            }
            .menuStyle(.borderlessButton).fixedSize().uiFont(size: 11)
            Button("Remove") { remove(path, from: layer) }.controlSize(.mini).help("Take the folder out of the layer")
        }
        .padding(.leading, 6)
    }

    private func addRow(_ layer: Draft) -> some View {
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
        for path in unassigned {
            let folders = (path as NSString).deletingLastPathComponent.split(separator: "/").prefix(3)
            counts[folders.isEmpty ? path : folders.joined(separator: "/") + "/**", default: 0] += 1
        }
        return counts.map { (pattern: $0.key, count: $0.value) }.sorted { ($1.count, $0.pattern) < ($0.count, $1.pattern) }
    }

    @ViewBuilder
    private var loose: some View {
        let folders = looseFolders
        VStack(alignment: .leading, spacing: 6) {
            Text("Files in no layer · \(unassigned.count.formatted())").uiFont(size: 13, weight: .semibold)
                .foregroundColor(unassigned.isEmpty ? palette.green : palette.textBright)
            Text(unassigned.isEmpty ? "Every file of the project is in a layer."
                 : "These files are not checked against the rule. Put their folder into a layer.")
                .uiFont(size: 11).foregroundColor(palette.textDim)
            ForEach(folders.prefix(Self.foldersShown), id: \.pattern) { folder in
                HStack(spacing: 8) {
                    Text(folder.pattern).uiFont(size: 11.5, design: .monospaced).foregroundColor(palette.text).lineLimit(1).truncationMode(.middle)
                    Text("\(folder.count) \(folder.count == 1 ? "file" : "files")").uiFont(size: 11).foregroundColor(palette.textDim)
                    Spacer(minLength: 8)
                    Menu("Add to layer") {
                        ForEach(layers.reversed()) { layer in
                            Button(layer.name.isEmpty ? "Unnamed layer" : layer.name) { add(folder.pattern, to: layer) }
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize().uiFont(size: 11).disabled(layers.isEmpty)
                }
            }
            if folders.count > Self.foldersShown {
                Text("and \(folders.count - Self.foldersShown) more folders").uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
        .padding(.top, 8)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let problem = rules.problem {
                Text(problem.message.replacingOccurrences(of: AuditRules.fileName + ": ", with: "").replacingOccurrences(of: AuditRules.fileName + " ", with: "It "))
                    .uiFont(size: 11).foregroundColor(palette.orange).lineLimit(2)
            } else {
                Text("Saved as \(AuditRules.fileName) in the project folder, to be committed with the project.")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            }
            Spacer(minLength: 8)
            Button("Open the file") {
                host.editRules()
                close()
            }
            .controlSize(.small).help("Edit \(AuditRules.fileName) as text instead")
            Button("Cancel") { close() }.controlSize(.small).keyboardShortcut(.cancelAction)
            Button("Save and check") {
                host.saveRules(rules)
                close()
            }
            .controlSize(.small).keyboardShortcut(.defaultAction).disabled(rules.problem != nil || host.isBusy)
        }
    }

    // MARK: Edits

    private func binding(_ layer: Draft) -> Binding<Draft> {
        Binding(get: { layers.first { $0.id == layer.id } ?? layer },
                set: { changed in
                    if let index = layers.firstIndex(where: { $0.id == layer.id }) { layers[index] = changed }
                })
    }

    private func move(_ index: Int, by step: Int) {
        guard layers.indices.contains(index), layers.indices.contains(index + step) else { return }
        layers.swapAt(index, index + step)
    }

    private func add(_ path: String, to layer: Draft) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }), !layers[index].paths.contains(path) else { return }
        layers[index].paths.append(path)
    }

    private func remove(_ path: String, from layer: Draft) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        layers[index].paths.removeAll { $0 == path }
    }

    private func addTyped(to layer: Draft) {
        let path = (typed[layer.id] ?? "").trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return }
        add(path, to: layer)
        typed[layer.id] = ""
    }
}
