import Foundation

/// The layers of a project while a person edits them, inner first. Every layer and folder has an identity of its own, so
/// two with the same text stay two. It is what the editor shows; `rules` is what saving writes, without the reasons.
public struct AuditLayersDraft: Equatable, Sendable {
    /// One folder pattern of a layer.
    public struct Folder: Equatable, Identifiable, Sendable {
        public let id = UUID()
        public let pattern: String
    }

    /// One layer being edited.
    public struct Layer: Equatable, Identifiable, Sendable {
        public let id = UUID()
        public var name: String
        public var pure: Bool
        public internal(set) var folders: [Folder]
        /// Why the assistant proposed it; nil for a layer that is not from a proposal.
        public let reason: String?

        init(_ layer: AuditLayer, reason: String? = nil) {
            name = layer.name
            pure = layer.pure == true
            folders = layer.paths.map(Folder.init)
            self.reason = reason
        }

        public var paths: [String] { folders.map(\.pattern) }
    }

    public var layers: [Layer]

    /// The project's layers, or a draft to start from.
    public init(_ rules: AuditRules) {
        layers = rules.layers.map { Layer($0) }
    }

    /// An assistant's proposal in full, with its reasons.
    public init(_ answer: AuditLayersAnswer) {
        layers = answer.layers.map { Layer($0.layer, reason: $0.reason) }
    }

    /// The layers as the rules file declares them.
    public var rules: AuditRules {
        AuditRules(layers: layers.map {
            AuditLayer(name: $0.name.trimmingCharacters(in: .whitespaces), paths: $0.paths, pure: $0.pure ? true : nil)
        })
    }

    // MARK: Edits

    /// A new layer without a name or a folder, outside the others.
    public mutating func addLayer() {
        layers.append(Layer(AuditLayer(name: "", paths: [])))
    }

    public mutating func removeLayer(_ id: Layer.ID) {
        layers.removeAll { $0.id == id }
    }

    /// Moves a layer outwards (a positive step) or inwards, past its neighbour.
    public mutating func moveLayer(_ id: Layer.ID, by step: Int) {
        guard let index = layers.firstIndex(where: { $0.id == id }), layers.indices.contains(index + step) else { return }
        layers.swapAt(index, index + step)
    }

    /// Adds a folder to a layer that does not have it yet; an empty text adds nothing.
    public mutating func add(_ pattern: String, to id: Layer.ID) {
        let pattern = pattern.trimmingCharacters(in: .whitespaces)
        guard !pattern.isEmpty, let index = layers.firstIndex(where: { $0.id == id }), !layers[index].paths.contains(pattern) else { return }
        layers[index].folders.append(Folder(pattern: pattern))
    }

    public mutating func removeFolder(_ folder: Folder.ID) {
        for index in layers.indices { layers[index].folders.removeAll { $0.id == folder } }
    }

    public mutating func moveFolder(_ folder: Folder, to id: Layer.ID) {
        removeFolder(folder.id)
        add(folder.pattern, to: id)
    }

    /// Keep here: a folder of the saved layer stays in it, taken back from the layer the proposal moved it to.
    public mutating func keep(_ pattern: String, in id: Layer.ID) {
        let folder = AuditLayerMatcher.folder(of: pattern)
        for index in layers.indices where layers[index].id != id {
            layers[index].folders.removeAll { AuditLayerMatcher.folder(of: $0.pattern) == folder }
        }
        add(pattern, to: id)
    }

    /// Keep layer: a saved layer the proposal left out comes back with its folders, right outside the saved layer that was
    /// below it.
    public mutating func keepLayer(_ index: Int, of saved: AuditRules) {
        guard saved.layers.indices.contains(index) else { return }
        let origins = AuditLayersDifference(proposed: rules, saved: saved).layers.map(\.saved)
        let below = origins.lastIndex { origin in origin.map { $0 < index } ?? false }
        let layer = Layer(AuditLayer(name: saved.layers[index].name, paths: [], pure: saved.layers[index].pure))
        layers.insert(layer, at: below.map { $0 + 1 } ?? 0)
        for pattern in saved.layers[index].paths { keep(pattern, in: layer.id) }
    }
}
