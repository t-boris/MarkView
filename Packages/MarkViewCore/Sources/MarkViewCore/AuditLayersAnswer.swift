import Foundation

/// The layers an assistant proposed after reading the code: the layers as the rules file declares them, inner first,
/// each with the assistant's reason.
public struct AuditLayersAnswer: Equatable, Sendable {
    /// One proposed layer, exactly as it was answered.
    public struct Layer: Equatable, Sendable {
        public let layer: AuditLayer
        public let reason: String

        /// A layer with the reason for it.
        public init(layer: AuditLayer, reason: String) {
            self.layer = layer
            self.reason = reason
        }
    }

    /// Why an answer cannot be used, in words that follow the assistant's name and a colon.
    public struct Unusable: LocalizedError, Equatable, Sendable {
        public let message: String
        public var errorDescription: String? { message }
    }

    public let layers: [Layer]
    /// The layers with their reasons, as the rules file keeps them.
    public var rules: AuditRules {
        AuditRules(layers: layers.map { AuditLayer(name: $0.layer.name, paths: $0.layer.paths, pure: $0.layer.pure, reason: $0.reason) })
    }

    /// An answer that holds these layers, inner first.
    public init(layers: [Layer]) {
        self.layers = layers
    }

    /// Reads an answer. Only its form is judged: one that is no JSON object with layers, or has a layer without a name,
    /// a folder pattern, the pure flag or a reason, is refused as a whole. What it says about the project is not judged
    /// here, and nothing of a well-formed answer is changed or left out.
    public static func read(_ json: Data) -> Result<AuditLayersAnswer, Unusable> {
        let content: Any
        do {
            content = try JSONSerialization.jsonObject(with: json)
        } catch {
            return .failure(Unusable(message: "the answer could not be parsed."))
        }
        guard let answer = content as? [String: Any] else { return .failure(Unusable(message: "the answer could not be parsed.")) }
        guard let listed = answer["layers"] as? [Any], !listed.isEmpty else {
            return .failure(Unusable(message: "the answer contains no layers."))
        }
        var layers: [Layer] = []
        for (index, fields) in listed.enumerated() {
            switch layer(from: fields as? [String: Any] ?? [:], at: index) {
            case .success(let layer): layers.append(layer)
            case .failure(let problem): return .failure(problem)
            }
        }
        return .success(AuditLayersAnswer(layers: layers))
    }

    private static func layer(from fields: [String: Any], at index: Int) -> Result<Layer, Unusable> {
        func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        func malformed(_ what: String) -> Result<Layer, Unusable> { .failure(Unusable(message: "the answer is malformed — \(what).")) }
        guard let name = fields["name"] as? String, !isBlank(name) else { return malformed("layer \(index + 1) has no name") }
        guard let paths = fields["paths"] as? [String], paths.contains(where: { !isBlank($0) }) else {
            return malformed("the layer “\(name)” has no folder pattern")
        }
        // A number casts to Bool as well, so the type is asked for.
        guard let flag = fields["pure"] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
            return malformed("the layer “\(name)” does not say whether it is pure")
        }
        guard let reason = fields["reason"] as? String, !isBlank(reason) else { return malformed("the layer “\(name)” has no reason") }
        return .success(Layer(layer: AuditLayer(name: name, paths: paths, pure: flag.boolValue ? true : nil), reason: reason))
    }
}
