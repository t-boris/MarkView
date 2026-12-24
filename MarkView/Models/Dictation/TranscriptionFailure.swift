import Foundation

/// A failed transcription explained for people: what went wrong, what to do next, and a short
/// technical tag (HTTP status, OpenAI error code) for bug reports — never the raw response body,
/// which is JSON and can echo part of the API key (BUG-009). Pure, so it is testable on its own.
struct TranscriptionFailure: Equatable, Error {
    var problem: String
    var nextStep: String
    var tag: String?
    /// The fix is in DDE Settings (API key or model): the field offers to open them.
    var fixInSettings = false

    var message: String {
        "\(problem) \(nextStep)" + (tag.map { " (\($0))" } ?? "")
    }

    private static let retryOrTest = "Try again; if it keeps failing, run \u{201C}Record 3s and transcribe\u{201D} in DDE Settings."

    static let missingKey = TranscriptionFailure(
        problem: "No OpenAI API key is set.", nextStep: "Add one in DDE Settings.", fixInSettings: true)

    static let unreadableResponse = TranscriptionFailure(
        problem: "OpenAI answered, but not with a transcript.", nextStep: retryOrTest, tag: "HTTP 200", fixInSettings: true)

    // MARK: macOS built-in recognition (no OpenAI key)

    /// Speech Recognition access was refused; it is separate from the microphone.
    static let speechDenied = TranscriptionFailure(
        problem: "MarkView is not allowed to use speech recognition.",
        nextStep: "Allow it in System Settings \u{2192} Privacy & Security \u{2192} Speech Recognition, or add an OpenAI key in DDE Settings.")

    /// The language has no on-device model on this Mac. `name` is the language as people read it.
    static func languageNotInstalled(_ name: String) -> TranscriptionFailure {
        TranscriptionFailure(
            problem: "Built-in speech recognition for \(name) is not available on this Mac.",
            nextStep: "Turn on Dictation and add the language in System Settings \u{2192} Keyboard \u{2192} Dictation (it downloads once), or choose another language in DDE Settings.",
            fixInSettings: true)
    }

    /// macOS could not recognize the recording; `domain` and `code` are the tag for bug reports.
    static func recognition(domain: String, code: Int) -> TranscriptionFailure {
        TranscriptionFailure(problem: "macOS could not recognize the recording.",
                             nextStep: "Check that Dictation is on in System Settings \u{2192} Keyboard \u{2192} Dictation. " + retryOrTest,
                             tag: "\(domain) \(code)", fixInSettings: true)
    }

    /// The microphone delivered silence (the loudest point of the recording was `peakDB` dBFS): muted,
    /// or another input device than the one being spoken into.
    static func silence(peakDB: Int) -> TranscriptionFailure {
        TranscriptionFailure(
            problem: "Nothing was recorded: the microphone delivered silence.",
            nextStep: "Check that the right input is chosen and not muted in System Settings \u{2192} Sound \u{2192} Input, then speak closer to it.",
            tag: "peak \(peakDB) dB")
    }

    /// The recording was transcribed but holds no words. `language` is what the built-in recognition
    /// listened for (nil for OpenAI, which detects it): it understands one language at a time.
    static func noSpeech(language: String?) -> TranscriptionFailure {
        guard let language else {
            return TranscriptionFailure(problem: "No speech recognized.", nextStep: "Speak a little louder or closer to the microphone.")
        }
        return TranscriptionFailure(
            problem: "No speech recognized in \(language).",
            nextStep: "Speak a little closer. Built-in recognition understands one language at a time: if you spoke another one, choose it in DDE Settings \u{2192} Voice input (an OpenAI key detects the language by itself).",
            fixInSettings: true)
    }

    /// A non-200 answer from /v1/audio/transcriptions. OpenAI's body is
    /// `{"error": {"message", "type", "code", "param"}}`; only `code` (or `type`) is used.
    static func http(status: Int, body: Data, model: String) -> TranscriptionFailure {
        let code = errorCode(in: body)
        let tag = (["HTTP \(status)"] + [code].compactMap { $0 }).joined(separator: " \u{00B7} ")
        let refusal = Refusal(status: status, code: code, model: model, tag: tag)
        return refusal.account ?? refusal.access ?? refusal.recording ?? refusal.service
    }

    /// One non-200 answer, read in the order of the properties below: the first that knows it wins.
    private struct Refusal {
        let status: Int
        let code: String?
        let model: String
        let tag: String

        private func failure(_ problem: String, _ nextStep: String, settings: Bool = false) -> TranscriptionFailure {
            TranscriptionFailure(problem: problem, nextStep: nextStep, tag: tag, fixInSettings: settings)
        }

        /// The key, the account or where it is used from.
        var account: TranscriptionFailure? {
            switch (status, code) {
            case (401, _), (_, "invalid_api_key"):
                return failure("OpenAI rejected the API key.", "Check or replace the key in DDE Settings.", settings: true)
            case (_, "insufficient_quota"):
                return failure("The OpenAI account has run out of credit.",
                               "Add credit or raise the limit at platform.openai.com (Settings \u{2192} Billing), then dictate again.")
            case (429, _):
                return failure("OpenAI is limiting requests right now.", "Wait a minute and dictate again.")
            case (_, "unsupported_country_region_territory"):
                return failure("OpenAI does not offer its API in this country or region.",
                               "Transcription is not available from this network.")
            default:
                return nil
            }
        }

        /// What the key may use.
        var access: TranscriptionFailure? {
            switch (status, code) {
            case (404, _), (_, "model_not_found"):
                return failure("The transcription model \(model) is not available for this API key.",
                               "Choose another model in DDE Settings.", settings: true)
            case (403, _):
                return failure("This API key is not allowed to use \(model).",
                               "Choose another model in DDE Settings, or check the key\u{2019}s permissions at platform.openai.com.", settings: true)
            default:
                return nil
            }
        }

        /// The audio itself.
        var recording: TranscriptionFailure? {
            switch (status, code) {
            case (413, _):
                return failure("The recording is too large for OpenAI.", "Dictate in shorter parts.")
            case (_, "audio_too_short"):
                return failure("The recording is too short to transcribe.", "Record a little longer.")
            default:
                return nil
            }
        }

        /// Nothing more exact is known than the class of the status.
        var service: TranscriptionFailure {
            switch status {
            case 400..<500:
                return failure("OpenAI could not process the recording.", TranscriptionFailure.retryOrTest, settings: true)
            case 500..<600:
                return failure("OpenAI\u{2019}s transcription service is having trouble.",
                               "Try again in a minute; status.openai.com lists outages.")
            default:
                return failure("Transcription failed.", TranscriptionFailure.retryOrTest, settings: true)
            }
        }
    }

    /// The request never got an HTTP answer.
    static func network(_ error: Error) -> TranscriptionFailure {
        guard let urlError = error as? URLError else {
            return TranscriptionFailure(problem: "The request to OpenAI failed.", nextStep: retryOrTest, fixInSettings: true)
        }
        let tag = "URLError \(urlError.code.rawValue)"
        switch urlError.code {
        case .timedOut:
            return TranscriptionFailure(problem: "OpenAI took too long to answer.",
                                        nextStep: "Try again, or dictate in shorter parts.", tag: tag)
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed:
            return TranscriptionFailure(problem: "MarkView cannot reach OpenAI.",
                                        nextStep: "Check the internet connection, then dictate again.", tag: tag)
        default:
            return TranscriptionFailure(problem: "The request to OpenAI failed.",
                                        nextStep: "Check the internet connection, then dictate again.", tag: tag)
        }
    }

    /// OpenAI's machine-readable error code (or type), when the body is an OpenAI error object.
    /// Anything that is not a short snake_case identifier is dropped, so no free text leaks out.
    private static func errorCode(in body: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let error = json["error"] as? [String: Any] else { return nil }
        for key in ["code", "type"] {
            if let value = error[key] as? String, isIdentifier(value) { return value }
        }
        return nil
    }

    private static func isIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 64
            && value.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }
}
