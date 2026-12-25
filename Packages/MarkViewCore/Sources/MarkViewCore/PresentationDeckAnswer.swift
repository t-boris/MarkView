import Foundation

/// Reads the assistant's answer to a deck request and keeps only what a saved deck may hold (interactive-project-presentation,
/// REQ-002). The rules are fixed here, not left to the model: the number of slides, the length of every text, the kinds of visual,
/// and that a slide shows project media only from the files the request offered. A slide whose visual breaks a rule keeps its text
/// and loses the visual; an answer without enough readable slides is rejected.
public enum PresentationDeckAnswer {
    public enum Problem: Error, Equatable, LocalizedError {
        case notJSON
        case tooFewSlides(found: Int, needed: Int)

        public var errorDescription: String? {
            switch self {
            case .notJSON:
                return "The answer is not the JSON object that was asked for."
            case .tooFewSlides(let found, let needed):
                return "The answer holds \(found) usable slides; a deck needs at least \(needed), each with a title and a paragraph."
            }
        }
    }

    public enum ProgressionProblem: Error, Equatable, LocalizedError {
        case missingOpeningOverview
        case regressedLayer(slide: Int, from: SlideLayer, to: SlideLayer)
        case implementationBeforeArchitecture(slide: Int)
        case prematureCodeDetails(slide: Int, sample: String)

        public var errorDescription: String? {
            switch self {
            case .missingOpeningOverview:
                return "Slide 1 must establish the high-level overview (layer \"overview\") before introducing logical parts or code."
            case .regressedLayer(let slide, let from, let to):
                return "Slide \(slide) moves backward from \"\(from.rawValue)\" to \"\(to.rawValue)\"; "
                    + "slides must progress from overview to architecture to implementation."
            case .implementationBeforeArchitecture(let slide):
                return "Slide \(slide) jumps to \"implementation\" before any \"architecture\" slide explains the logical parts."
            case .prematureCodeDetails(let slide, let sample):
                return "Overview slide \(slide) introduces low-level code or file path details (\"\(sample)\") "
                    + "before establishing the high-level picture and relationships."
            }
        }
    }

    public struct Limits: Sendable {
        public var minSlides = 3
        public var maxSlides = 12
        public var maxParagraphs = 4
        public var maxParagraphLength = 900
        public var maxTitleLength = 160
        public var maxKickerLength = 60
        public var maxTopics = 6
        public var maxMarkupLength = 60_000
        public var maxIllustrations = 2
        public var maxPromptLength = 600
        public var maxCaptionLength = 160

        public init() {}
    }

    /// What the request offered, which the answer may refer to.
    public struct Offer: Sendable {
        /// The topic of the deck; nil for the overview.
        public let topic: String?
        /// The project media a slide may show.
        public let media: [PresentationSources.MediaFile]
        /// The files whose content the request held.
        public let included: [String]

        public init(topic: String?, media: [PresentationSources.MediaFile], included: [String]) {
            self.topic = topic
            self.media = media
            self.included = included
        }
    }

    public struct Parsed: Equatable, Sendable {
        public let title: String
        public let slides: [PresentationSlide]
        /// The files the deck relied on, out of the ones the request held.
        public let sources: [String]
    }

    /// The deck in `json` (the answer's JSON object as text), checked against `offer`.
    public static func parse(_ json: String, offer: Offer, limits: Limits = Limits()) throws -> Parsed {
        guard let data = json.data(using: .utf8), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Problem.notJSON
        }
        var illustrations = 0
        var slides: [PresentationSlide] = []
        for raw in (root["slides"] as? [Any] ?? []).compactMap({ $0 as? [String: Any] }) {
            guard slides.count < limits.maxSlides, var slide = slide(raw, offer: offer, limits: limits) else { continue }
            if slide.visual?.kind == .illustration {
                illustrations += 1
                if illustrations > limits.maxIllustrations { slide.visual = nil }
            }
            slides.append(slide)
        }
        guard slides.count >= limits.minSlides else { throw Problem.tooFewSlides(found: slides.count, needed: limits.minSlides) }
        let title = text(root["title"], limit: limits.maxTitleLength)
        let offered = Set(offer.included)
        let named = (root["sources"] as? [Any] ?? []).compactMap { $0 as? String }.filter { offered.contains($0) }
        return Parsed(title: title.isEmpty ? (offer.topic ?? "Project overview") : title, slides: slides,
                      sources: named.isEmpty ? offer.included.sorted() : Array(Set(named)).sorted())
    }

    private static func slide(_ raw: [String: Any], offer: Offer, limits: Limits) -> PresentationSlide? {
        let title = text(raw["title"], limit: limits.maxTitleLength)
        let paragraphs = (raw["paragraphs"] as? [Any] ?? []).map { text($0, limit: limits.maxParagraphLength) }
            .filter { !$0.isEmpty }.prefix(limits.maxParagraphs)
        guard !title.isEmpty, !paragraphs.isEmpty else { return nil }
        let own = offer.topic.map(PresentationTopics.key) ?? ""
        var seen: Set<String> = [own, ""]
        let topics = (raw["topics"] as? [Any] ?? []).compactMap { ($0 as? String).flatMap(PresentationTopics.requestable) }
            .filter { seen.insert(PresentationTopics.key($0)).inserted }.prefix(limits.maxTopics)
        let layer = (raw["layer"] as? String).flatMap { SlideLayer(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
        return PresentationSlide(kicker: text(raw["kicker"], limit: limits.maxKickerLength), layer: layer, title: title,
                                 paragraphs: Array(paragraphs), topics: Array(topics),
                                 visual: visual(raw["visual"] as? [String: Any], offer: offer, limits: limits))
    }

    /// Checks that a generated deck progresses from general to specific: overview & relationships first, logical architecture next,
    /// and internal design/code only afterward, without leaking source paths or code syntax into opening overview slides.
    public static func validateProgression(_ slides: [PresentationSlide], topic: String?) throws {
        guard !slides.isEmpty else { return }
        let layered = slides.compactMap(\.layer)
        if !layered.isEmpty {
            guard slides[0].layer == .overview else { throw ProgressionProblem.missingOpeningOverview }
            var highest: SlideLayer = .overview
            var sawArchitecture = false
            for (index, slide) in slides.enumerated() {
                guard let layer = slide.layer else { continue }
                if layer < highest {
                    throw ProgressionProblem.regressedLayer(slide: index + 1, from: highest, to: layer)
                }
                if layer == .architecture { sawArchitecture = true }
                if layer == .implementation && !sawArchitecture {
                    throw ProgressionProblem.implementationBeforeArchitecture(slide: index + 1)
                }
                highest = layer
            }
        }
        // Check opening overview slides (or slide 1 when unlayered) for premature source file paths or code syntax.
        for (index, slide) in slides.enumerated() {
            let isOpeningOverview = slide.layer == .overview || (layered.isEmpty && index == 0)
            guard isOpeningOverview else { continue }
            if let leak = prematureCodeToken(in: slide.text) {
                throw ProgressionProblem.prematureCodeDetails(slide: index + 1, sample: leak)
            }
        }
    }

    private static let prematureCodePatterns: [String] = [
        // Source file paths with a directory separator and code file extension (e.g. Sources/App/Store.swift, src/index.ts).
        #"\b[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+\.(?:swift|ts|tsx|js|jsx|py|go|rs|java|kt|rb|php|cpp|hpp|c|h|cs|sql)\b(?::\d+)?"#,
        // Standalone source file with line number (e.g. Store.swift:42).
        #"\b[A-Za-z0-9_.-]+\.(?:swift|ts|tsx|js|jsx|py|go|rs|java|kt|rb|php|cpp|hpp|c|h|cs):\d+\b"#,
        // Explicit code declarations or function call signatures with arguments/types.
        #"\b(?:func|class|struct|enum|protocol|def|async\s+def|function|interface|impl)\s+[A-Za-z_][A-Za-z0-9_]*\s*[\(\{:<]"#
    ]

    private static func prematureCodeToken(in text: String) -> String? {
        for pattern in prematureCodePatterns {
            if let range = text.range(of: pattern, options: .regularExpression) {
                return String(text[range])
            }
        }
        return nil
    }

    private static func visual(_ raw: [String: Any]?, offer: Offer, limits: Limits) -> SlideVisual? {
        guard let raw, let kind = (raw["kind"] as? String).flatMap({ SlideVisual.Kind(rawValue: $0.lowercased()) }) else { return nil }
        let caption = text(raw["caption"], limit: limits.maxCaptionLength)
        switch kind {
        case .diagram, .animation:
            guard let markup = (raw["markup"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  markup.contains("<"), markup.count <= limits.maxMarkupLength else { return nil }
            return SlideVisual(kind: kind, markup: markup, caption: caption)
        case .image, .video:
            // Only a file the request offered, of the kind the slide says.
            guard let path = raw["path"] as? String,
                  offer.media.contains(where: { $0.path == path && $0.isVideo == (kind == .video) }) else { return nil }
            return SlideVisual(kind: kind, path: path, caption: caption)
        case .illustration:
            let prompt = text(raw["prompt"], limit: limits.maxPromptLength)
            return prompt.isEmpty ? nil : SlideVisual(kind: .illustration, prompt: prompt, caption: caption)
        }
    }

    /// A text field of the answer on one line of at most `limit` characters; a longer text ends at the limit with an ellipsis.
    private static func text(_ value: Any?, limit: Int) -> String {
        guard let string = value as? String else { return "" }
        let clean = string.split(whereSeparator: { $0.isNewline }).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return clean.count > limit ? String(clean.prefix(limit - 1)) + "…" : clean
    }
}

/// The page generated markup is rendered in (DEC-004): a document of its own whose content security policy allows inline styles and
/// embedded pictures and nothing else, so the markup cannot run a script, load from the network or read a file. The web view that
/// shows it has JavaScript off, no message handlers and refuses every navigation; this page is the second lock on the same door.
public enum PresentationMarkup {
    public static let contentSecurityPolicy =
        "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; form-action 'none'; base-uri 'none'"

    /// Elements that act on the document or the network even without a script: removed before the markup is placed in the page.
    private static let removed = [
        #"<script\b[^>]*>[\s\S]*?</script\s*>"#, #"<script\b[^>]*/?>"#, #"<(meta|link|base|iframe|frame|object|embed|form)\b[^>]*>"#,
        #"</(iframe|frame|object|embed|form)\s*>"#
    ]

    /// `markup` without the elements a diagram never needs.
    public static func cleaned(_ markup: String) -> String {
        removed.reduce(markup) { text, pattern in
            text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
    }

    /// The whole document for one visual.
    public static func document(for markup: String) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        <style>
        html, body { margin: 0; height: 100%; background: #ffffff; color: #1e1e1e; overflow: hidden;
          font: 13px/1.4 -apple-system, system-ui, sans-serif; }
        body { display: flex; align-items: center; justify-content: center; }
        body > svg { width: 100%; height: 100%; }
        body > * { max-width: 100%; max-height: 100%; }
        </style></head><body>\(cleaned(markup))</body></html>
        """
    }
}
