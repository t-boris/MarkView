import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The external generative model that draws static illustrations (DEC-004): OpenAI's image generation, called with the OpenAI key
/// MarkView already keeps in the Keychain for dictation. It is used only when the person turned it on
/// (`Setting.presentationIllustrations`): the key was given for dictation, and a picture costs money. Only the short description
/// the assistant wrote for the picture is sent, never project files. Turned off or without a key, no illustration is asked for and
/// the slides show without one.
enum PresentationIllustrator {
    /// Draws one picture for a description and returns its PNG data.
    typealias Illustrate = @Sendable (String) async throws -> Data

    enum Failure: LocalizedError {
        case refused(Int)
        case unreadable

        var errorDescription: String? {
            switch self {
            case .refused(let status): return "The image service answered with status \(status)."
            case .unreadable: return "The image service returned no picture."
            }
        }
    }

    static let model = "gpt-image-1"
    /// The largest picture that is kept.
    static let maxBytes = 12 * 1024 * 1024
    private static let endpoint = "https://api.openai.com/v1/images/generations"
    private static let style = "A clean, friendly editorial illustration in soft flat colours, with no text, letters or logos in it. "

    /// The illustrator of this Mac, or nil when illustrations are turned off or no key for the image service is stored. The
    /// Keychain is read off the main thread, and only when illustrations are on.
    nonisolated static func configured() async -> Illustrate? {
        guard Settings.standard.value(Setting.presentationIllustrations), let key = WhisperClient.loadAPIKey(), !key.isEmpty else {
            return nil
        }
        return { description in try await draw(description, apiKey: key) }
    }

    private static func draw(_ description: String, apiKey: String) async throws -> Data {
        guard let url = URL(string: endpoint) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "prompt": style + description, "size": "1536x1024", "quality": "low", "n": 1
        ] as [String: Any])
        let (body, response) = try await URLSession.shared.data(for: request)
        // The body of a refusal can repeat the request: only the status is reported.
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw Failure.refused((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return try picture(in: body)
    }

    /// The PNG in the service's answer: `data[0].b64_json`, and really a PNG of a size worth keeping.
    static func picture(in body: Data) throws -> Data {
        guard let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let first = (root["data"] as? [[String: Any]])?.first,
              let encoded = first["b64_json"] as? String,
              let image = Data(base64Encoded: encoded),
              image.count <= maxBytes, image.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { throw Failure.unreadable }
        return image
    }
}

/// Generates one complete deck: reads the project, asks the project's assistant, checks the answer and has the illustrations drawn
/// (REQ-001 to REQ-003). Nothing is written to disk here; the caller saves a deck only when the whole of it came back.
@MainActor
struct PresentationGenerator {
    typealias Runner = AIOperation<CLICompletion.Request, PresentationDeckAnswer.Parsed>.Runner

    /// One generated deck and the pictures its slides name.
    struct Generated {
        var deck: PresentationDeck
        var media: [(file: String, data: Data)]
    }

    enum Failure: LocalizedError {
        case nothingToRead

        var errorDescription: String? {
            "The project has no documents or code a presentation could be made from (files ignored by version control and "
                + "secret-like files are never read)."
        }
    }

    var runner: Runner = AIAssistantRunner.run
    /// The illustrator to use; nil asks this Mac's own (`PresentationIllustrator.configured`).
    var illustrator: (@Sendable () async -> PresentationIllustrator.Illustrate?)?

    /// The deck of `topic` (the overview when nil) for the project at `root`. `deckID` names the deck the result is for, so its
    /// pictures get file names of their own.
    func generate(root: URL, aiProject: URL?, topic: String?, knownTopics: [String], deckID: String) async throws -> Generated {
        let digest = await PresentationProjectScan.digest(root: root, topic: topic)
        try Task.checkCancellation()
        guard !digest.included.isEmpty else { throw Failure.nothingToRead }
        let illustrate = await (illustrator ?? PresentationIllustrator.configured)()
        let order = PresentationPrompt.Order(project: root.lastPathComponent, topic: topic, knownTopics: knownTopics,
                                             illustrations: illustrate != nil, language: ActionOutputLanguage.explanationLine())
        // The assistant reads nothing by itself (no readable folder): what it knows of the project is the digest.
        var request = CLICompletion.Request(project: aiProject ?? root, prompt: PresentationPrompt.prompt(order, digest: digest),
                                            systemPrompt: PresentationPrompt.system, jsonSchema: PresentationPrompt.schema)
        request.effort = "medium"
        request.timeout = 900
        let offer = PresentationDeckAnswer.Offer(topic: topic, media: digest.media, included: Array(digest.included.keys))
        var limits = PresentationDeckAnswer.Limits()
        if illustrate == nil { limits.maxIllustrations = 0 }
        let operation = AIOperation<CLICompletion.Request, PresentationDeckAnswer.Parsed>(
            name: topic == nil ? "presentation:overview" : "presentation:topic", maxRepairAttempts: 2,
            parse: { result in
                let json = AIJSONSalvage.extractJSONString(from: AIJSONSalvage.answerText(result))
                return try PresentationDeckAnswer.parse(json, offer: offer, limits: limits)
            },
            runner: runner)
            .validating { _, parsed, _ in
                try PresentationDeckAnswer.validateProgression(parsed.slides, topic: topic)
            }
            .repairing { context in
                var next = context.original
                next.prompt = """
                    \(context.original.prompt)

                    IMPORTANT — Your previous deck failed progression validation:
                    Error: \(context.error.localizedDescription)

                    Reorder and rewrite the deck so it moves strictly from general to specific:
                    1. Opening "overview" slides establish the big picture, purpose, and main relationships in plain language \
                    (no source file paths, line numbers, or code declarations).
                    2. Middle "architecture" slides explain the logical parts and how they connect before code details.
                    3. Final "implementation" slides cover internal design and code grounded in those logical parts.

                    Previous response:
                    \(context.previousAnswer.prefix(2000))

                    Return ONLY valid JSON matching the required schema with no markdown prose or commentary.
                    """
                return next
            }
        let parsed = try await operation.execute(request).output
        try Task.checkCancellation()

        var slides = parsed.slides
        var media: [(file: String, data: Data)] = []
        for index in slides.indices {
            guard slides[index].visual?.kind == .illustration, let prompt = slides[index].visual?.prompt, let illustrate else { continue }
            do {
                let data = try await illustrate(prompt)
                let file = "\(deckID)-\(UUID().uuidString.prefix(8)).png"
                media.append((file, data))
                slides[index].visual?.file = file
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // The slide keeps its text and shows without the picture.
                AppLog.store.error("Presentations: an illustration was not drawn: \(error.localizedDescription)")
            }
            try Task.checkCancellation()
        }
        let sources = parsed.sources.compactMap { path in
            digest.included[path].map { DeckSource(path: path, fingerprint: PresentationSources.fingerprint($0)) }
        }
        let deck = PresentationDeck(id: deckID, topic: topic, title: parsed.title, slides: slides, sources: sources, generatedAt: Date())
        return Generated(deck: deck, media: media)
    }
}
