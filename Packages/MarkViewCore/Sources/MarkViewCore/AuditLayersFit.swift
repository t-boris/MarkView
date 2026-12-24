import Foundation

/// How layers that are being edited fit the project's files: how many files each layer holds, which files are in no layer,
/// and which folder patterns match nothing. It keeps what it learned about a pattern, so an edit looks only at new ones.
public struct AuditLayersFit: Sendable {
    /// The number of source files of each layer, in the layers' order.
    public private(set) var counts: [Int] = []
    /// The source files of no layer.
    public private(set) var unassigned: [String] = []
    private let sources: [AuditFile]
    /// Every file of the project, source or not: a folder of pictures is empty for the check and still exists.
    private let projectFiles: [String]
    private var matches: [String: Bool] = [:]

    /// `sources` are the measured files; `projectFiles` are the paths of all files, for telling a pattern that matches nothing.
    public init(sources: [AuditFile], projectFiles: [String]) {
        self.sources = sources
        self.projectFiles = projectFiles
    }

    /// The same project files with the source files of a newer check.
    public func with(sources: [AuditFile]) -> AuditLayersFit {
        AuditLayersFit(sources: sources, projectFiles: projectFiles)
    }

    /// Looks at the files again for changed layers, with the matching the layer check uses.
    public mutating func update(_ rules: AuditRules) {
        (counts, unassigned) = AuditLayers.assignment(rules, files: sources)
        for pattern in Set(rules.layers.flatMap(\.paths)) where matches[pattern] == nil {
            matches[pattern] = matchesAFile(pattern)
        }
    }

    private func matchesAFile(_ pattern: String) -> Bool {
        guard let expression = AuditLayerMatcher.expression(pattern) else { return false }
        func isMatch(_ path: String) -> Bool {
            expression.firstMatch(in: path, options: [], range: NSRange(path.startIndex..., in: path)) != nil
        }
        return sources.contains { isMatch($0.path) } || projectFiles.contains(where: isMatch)
    }

    /// Whether a pattern matches a file of the project; a pattern that was not looked at yet is not accused.
    public func matchesNothing(_ pattern: String) -> Bool { matches[pattern] == false }

    /// Most source files are in no layer, or one layer holds everything: worth a remark, never a refusal.
    public var isCoarse: Bool {
        let assigned = counts.reduce(0, +)
        return counts.count == 1 || unassigned.count > assigned
    }

    /// What does not fit, for the person to see before saving: patterns without a file, folders of several layers, and the
    /// number of source files in no layer. The layers are named from the outermost in, as the editor shows them.
    public func warnings(for rules: AuditRules) -> [AuditLayersWarning] {
        let shown = rules.layers.reversed()
        var found = shown.flatMap { layer in
            layer.paths.filter(matchesNothing).map { AuditLayersWarning.matchesNoFile(pattern: $0, layer: layer.name) }
        }
        var seen: Set<String> = []
        for pattern in shown.flatMap(\.paths) where seen.insert(AuditLayerMatcher.folder(of: pattern)).inserted {
            let owners = shown.filter { $0.holds(pattern) }.map(\.name)
            if owners.count > 1 { found.append(.inSeveralLayers(pattern: pattern, layers: owners)) }
        }
        if !unassigned.isEmpty { found.append(.filesInNoLayer(unassigned.count)) }
        return found
    }
}

/// One thing about proposed layers that does not fit the project's files. It never stops the person from saving.
public enum AuditLayersWarning: Equatable, Hashable, Sendable {
    case matchesNoFile(pattern: String, layer: String)
    case inSeveralLayers(pattern: String, layers: [String])
    case filesInNoLayer(Int)

    /// The folder pattern the warning is about.
    public var pattern: String? {
        switch self {
        case .matchesNoFile(let pattern, _), .inSeveralLayers(let pattern, _): return pattern
        case .filesInNoLayer: return nil
        }
    }

    /// The warning in words, after its pattern when it has one.
    public var text: String {
        switch self {
        case .matchesNoFile(_, let layer):
            return "(\(Self.title(layer))) matches no file in the project."
        case .inSeveralLayers(_, let layers):
            let names = layers.map(Self.title)
            let list = names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
            return "is claimed by \(names.count == 2 ? "two" : "\(names.count)") layers: \(list)."
        case .filesInNoLayer(let count):
            return count == 1 ? "1 source file is assigned to no layer; it is listed at the bottom."
                : "\(count.formatted()) source files are assigned to no layer; they are listed at the bottom."
        }
    }

    /// The other layers that claim a folder of `layer`, in words, or nil when none does.
    public static func others(sharing pattern: String, with layer: String, in warnings: [AuditLayersWarning]) -> String? {
        let folder = AuditLayerMatcher.folder(of: pattern)
        for case .inSeveralLayers(let shared, let layers) in warnings where AuditLayerMatcher.folder(of: shared) == folder {
            let others = layers.filter { $0 != layer }.map(title)
            return others.isEmpty ? nil : others.joined(separator: ", ")
        }
        return nil
    }

    private static func title(_ layer: String) -> String { layer.isEmpty ? "Unnamed layer" : layer }
}

extension AuditLayer {
    /// Whether one of the layer's patterns is this folder, however it is spelled: `App/UI`, `App/UI/` or `App/UI/**`.
    func holds(_ pattern: String) -> Bool {
        let folder = AuditLayerMatcher.folder(of: pattern)
        return paths.contains { AuditLayerMatcher.folder(of: $0) == folder }
    }
}
