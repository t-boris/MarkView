import Foundation

/// How proposed layers differ from the saved ones, for the person who decides whether to replace them: new, removed and
/// renamed layers, folders that were added, moved or left out, and changes of the order and of the pure flag.
public struct AuditLayersDifference: Equatable, Sendable {
    /// What happened to one folder of a proposed layer.
    public enum FolderMark: Equatable, Sendable {
        case same, added
        case moved(from: String)
    }

    /// A folder the saved layer has and the proposed one does not.
    public struct Gone: Equatable, Hashable, Sendable {
        public let pattern: String
        /// The proposed layer that has it now, or nil when none does.
        public let movedTo: String?
    }

    /// One proposed layer beside the saved layer it stands for.
    public struct Layer: Equatable, Sendable {
        /// The place of its saved layer, or nil for a new layer.
        public let saved: Int?
        public let renamedFrom: String?
        /// The marks of its folders, in the order of its paths.
        public let folders: [FolderMark]
        public let gone: [Gone]
        public let pureChanged: Bool
        public let orderChanged: Bool

        public var isNew: Bool { saved == nil }
        public var foldersChanged: Bool { !isNew && (!gone.isEmpty || folders.contains { $0 != .same }) }
        public var isSame: Bool { !isNew && renamedFrom == nil && !foldersChanged && !pureChanged && !orderChanged }

        /// How the layer differs from the saved one, in tags beside its name.
        public var remarks: [Remark] {
            if isNew { return [Remark(kind: .added, text: "new layer")] }
            if isSame { return [Remark(kind: .same, text: "same as saved")] }
            return [
                renamedFrom.map { Remark(kind: .changed, text: "renamed from \($0)") },
                foldersChanged ? Remark(kind: .changed, text: "folders changed") : nil,
                orderChanged ? Remark(kind: .changed, text: "order changed") : nil,
                pureChanged ? Remark(kind: .changed, text: "pure flag changed") : nil,
            ].compactMap { $0 }
        }
    }

    /// A saved layer that no proposed layer stands for.
    public struct Removed: Equatable, Sendable, Identifiable {
        /// Its place among the saved layers.
        public let id: Int
        public let name: String
        public let folders: [Gone]
    }

    /// A short remark on a difference, for a tag.
    public struct Remark: Equatable, Hashable, Sendable {
        /// What a remark says, for its colour.
        public enum Kind: Sendable { case added, changed, removed, same }

        public let kind: Kind
        public let text: String
    }

    /// One entry for each proposed layer, in its order.
    public let layers: [Layer]
    public let removed: [Removed]

    /// Compares `proposed` with `saved`. A layer is the saved layer of the same name; of the rest, two that share at
    /// least half of their folders are one layer that was renamed.
    public init(proposed: AuditRules, saved: AuditRules) {
        let origins = Self.origins(of: proposed.layers, in: saved.layers)
        let inOrder = Self.longestRise(origins.compactMap { $0 })
        /// The proposed layer, other than the one that stands for `origin`, that has the folder.
        func holder(of pattern: String, besides origin: Int) -> String? {
            proposed.layers.indices.first { origins[$0] != origin && proposed.layers[$0].holds(pattern) }
                .map { proposed.layers[$0].name }
        }
        func gone(_ index: Int, from layer: AuditLayer?) -> [Gone] {
            saved.layers[index].paths.filter { layer?.holds($0) != true }.map { Gone(pattern: $0, movedTo: holder(of: $0, besides: index)) }
        }
        func mark(_ pattern: String, origin: Int?) -> FolderMark {
            if let origin, saved.layers[origin].holds(pattern) { return .same }
            // It was moved only when the layer it was in gave it up.
            let before = saved.layers.indices.first { index in
                saved.layers[index].holds(pattern)
                    && !proposed.layers.indices.contains { origins[$0] == index && proposed.layers[$0].holds(pattern) }
            }
            return before.map { .moved(from: saved.layers[$0].name) } ?? .added
        }
        layers = zip(proposed.layers, origins).map { layer, origin in
            let before = origin.map { saved.layers[$0] }
            return Layer(saved: origin,
                         renamedFrom: before.flatMap { Self.name($0) == Self.name(layer) ? nil : $0.name },
                         folders: layer.paths.map { mark($0, origin: origin) },
                         gone: origin.map { gone($0, from: layer) } ?? [],
                         pureChanged: before.map { ($0.pure == true) != (layer.pure == true) } ?? false,
                         orderChanged: origin.map { !inOrder.contains($0) } ?? false)
        }
        removed = saved.layers.indices.filter { !origins.contains($0) }.map {
            Removed(id: $0, name: saved.layers[$0].name, folders: gone($0, from: nil))
        }
    }

    /// The differences counted, for one line above the layers.
    public var summary: [Remark] {
        let marks = layers.flatMap(\.folders)
        let moved = marks.filter { if case .moved = $0 { return true } else { return false } }.count
        let changed = layers.filter { !$0.isNew }
        let remarks = [
            Self.counted(layers.filter(\.isNew).count, "new layer", "new layers", .added),
            Self.counted(removed.count, "layer removed", "layers removed", .removed),
            Self.counted(changed.filter { $0.renamedFrom != nil }.count, "renamed", "renamed", .changed),
            changed.contains(where: \.orderChanged) ? Remark(kind: .changed, text: "order changed") : nil,
            Self.counted(changed.filter(\.pureChanged).count, "pure flag changed", "pure flags changed", .changed),
            Self.counted(marks.filter { $0 == .added }.count, "folder added", "folders added", .added),
            Self.counted(moved, "folder moved", "folders moved", .changed),
            Self.counted(changed.flatMap(\.gone).filter { $0.movedTo == nil }.count, "folder left out", "folders left out", .removed),
        ].compactMap { $0 }
        if remarks.isEmpty { return [Remark(kind: .same, text: "no differences")] }
        let layersKept = removed.isEmpty && layers.allSatisfy { !$0.isNew && $0.renamedFrom == nil && !$0.orderChanged && !$0.pureChanged }
        return layersKept ? remarks + [Remark(kind: .same, text: "names, order and pure flags unchanged")] : remarks
    }

    private static func counted(_ count: Int, _ one: String, _ many: String, _ kind: Remark.Kind) -> Remark? {
        count == 0 ? nil : Remark(kind: kind, text: "\(count) \(count == 1 ? one : many)")
    }

    // MARK: Which saved layer a proposed one is

    private static func name(_ layer: AuditLayer) -> String { layer.name.trimmingCharacters(in: .whitespaces) }

    private static func origins(of proposed: [AuditLayer], in saved: [AuditLayer]) -> [Int?] {
        var origins: [Int?] = Array(repeating: nil, count: proposed.count)
        var free = Set(saved.indices)
        for (index, layer) in proposed.enumerated() {
            guard let same = saved.indices.first(where: { free.contains($0) && name(saved[$0]) == name(layer) }) else { continue }
            origins[index] = same
            free.remove(same)
        }
        // The pairs that share the most folders are matched first.
        var pairs: [(share: Double, proposed: Int, saved: Int)] = []
        for index in proposed.indices where origins[index] == nil {
            let folders = self.folders(of: proposed[index])
            for old in free.sorted() {
                let before = self.folders(of: saved[old])
                let shared = folders.intersection(before).count, all = folders.union(before).count
                if shared > 0, shared * 2 >= all { pairs.append((Double(shared) / Double(all), index, old)) }
            }
        }
        for pair in pairs.sorted(by: { ($1.share, $0.proposed, $0.saved) < ($0.share, $1.proposed, $1.saved) })
        where origins[pair.proposed] == nil && free.contains(pair.saved) {
            origins[pair.proposed] = pair.saved
            free.remove(pair.saved)
        }
        return origins
    }

    private static func folders(of layer: AuditLayer) -> Set<String> { Set(layer.paths.map(AuditLayerMatcher.folder(of:))) }

    /// The largest set of layers that kept their order among themselves: the others are the ones that moved.
    private static func longestRise(_ values: [Int]) -> Set<Int> {
        var best: [[Int]] = []
        for (index, value) in values.enumerated() {
            let before = best[..<index].filter { ($0.last ?? value) < value }.max { $0.count < $1.count } ?? []
            best.append(before + [value])
        }
        return Set(best.max { $0.count < $1.count } ?? [])
    }
}
