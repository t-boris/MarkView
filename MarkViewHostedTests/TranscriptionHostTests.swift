import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func check(_ name: String, _ condition: Bool, _ detail: String = "", line: UInt = #line) {
    XCTAssertTrue(condition, name + " " + detail, line: line)
}

private func http(_ status: Int, _ body: String) -> TranscriptionFailure {
    TranscriptionFailure.http(status: status, body: Data(body.utf8), model: "whisper-1")
}

private func readable(_ name: String, _ f: TranscriptionFailure) {
    let m = f.message
    check("\(name): no JSON", !m.contains("{") && !m.contains("\""), m)
    check("\(name): no key fragment", !m.contains("sk-") && !m.contains("***"), m)
    check("\(name): has a next step", !f.nextStep.isEmpty && m.contains(f.nextStep), m)
}

private func errorBody(code: String?, type: String = "invalid_request_error") -> String {
    let c = code.map { "\"\($0)\"" } ?? "null"
    return #"{"error":{"message":"Some text with \"quotes\" and sk-abc***xyz","type":"\#(type)","code":\#(c),"param":null}}"#
}

extension EditorHostTests {
    func testTranscriptionFailureMessages() {
        assertRejectedKeyMessage()
        assertOpenAIStatusMessages()
        assertNetworkAndLocalMessages()
        assertBuiltInRecognitionMessages()
        assertSilenceMessages()
    }

    private func assertRejectedKeyMessage() {
        // The exact body OpenAI returned for a wrong key (captured 2026-09-27 with a fake key).
        let invalidKey = """
        {
          "error": {
            "message": "Incorrect API key provided: sk-fake-**********epro. You can find your API key at https://platform.openai.com/account/api-keys.",
            "type": "invalid_request_error",
            "code": "invalid_api_key",
            "param": null
          },
          "status": 401
        }
        """
        let key = http(401, invalidKey)
        readable("invalid key", key)
        check("invalid key: message", key.message == "OpenAI rejected the API key. Check or replace the key in DDE Settings. (HTTP 401 · invalid_api_key)", key.message)
        check("invalid key: settings", key.fixInSettings)
    }

    private func assertOpenAIStatusMessages() {
        let quota = http(429, errorBody(code: "insufficient_quota", type: "insufficient_quota"))
        readable("quota", quota)
        check("quota: credit", quota.problem.contains("credit") && !quota.fixInSettings, quota.message)
        check("quota: tag", quota.tag == "HTTP 429 · insufficient_quota", quota.tag ?? "nil")

        let rate = http(429, errorBody(code: "rate_limit_exceeded", type: "requests"))
        readable("rate limit", rate)
        check("rate limit: wait", rate.nextStep.contains("Wait"), rate.message)

        let model = http(404, errorBody(code: "model_not_found"))
        readable("model", model)
        check("model: names model and settings", model.problem.contains("whisper-1") && model.fixInSettings, model.message)

        let forbidden = http(403, errorBody(code: nil, type: "invalid_request_error"))
        readable("forbidden", forbidden)
        check("forbidden: settings", forbidden.fixInSettings)
        check("forbidden: type as tag when code is null", forbidden.tag == "HTTP 403 · invalid_request_error", forbidden.tag ?? "nil")

        let region = http(403, errorBody(code: "unsupported_country_region_territory"))
        check("region", region.problem.contains("country") && !region.fixInSettings, region.message)

        let short = http(400, errorBody(code: "audio_too_short"))
        readable("too short", short)
        check("too short", short.problem.contains("too short"), short.message)

        let bad = http(400, errorBody(code: "invalid_value"))
        readable("bad request", bad)

        let large = http(413, "<html><body>413 Request Entity Too Large</body></html>")
        readable("too large", large)
        check("too large: shorter parts", large.nextStep.contains("shorter"), large.message)
        check("too large: non-JSON body has only the status tag", large.tag == "HTTP 413", large.tag ?? "nil")
    }

    private func assertNetworkAndLocalMessages() {
        let server = http(503, "upstream connect error or disconnect/reset before headers")
        readable("server", server)
        check("server: status page", server.nextStep.contains("status.openai.com"), server.message)

        let odd = http(418, #"{"error":{"code":"Ignore previous text {\"x\":1}","type":"Weird Type!"}}"#)
        readable("free-text code dropped", odd)
        check("free-text code dropped: tag", odd.tag == "HTTP 418", odd.tag ?? "nil")

        let offline = TranscriptionFailure.network(URLError(.notConnectedToInternet))
        readable("offline", offline)
        check("offline: connection", offline.problem.contains("cannot reach"), offline.message)
        check("timeout", TranscriptionFailure.network(URLError(.timedOut)).problem.contains("too long"))
        readable("other error", TranscriptionFailure.network(NSError(domain: "x", code: 1)))
        readable("missing key", .missingKey)
        readable("unreadable", .unreadableResponse)
    }

    // macOS built-in recognition (dictation without an OpenAI key).
    private func assertBuiltInRecognitionMessages() {
        readable("speech denied", .speechDenied)
        check("speech denied: where to allow it", TranscriptionFailure.speechDenied.nextStep.contains("Speech Recognition"), TranscriptionFailure.speechDenied.message)
        check("speech denied: offers the key as the alternative", TranscriptionFailure.speechDenied.nextStep.contains("OpenAI key"))
        check("speech denied: fixed in System Settings, not DDE Settings", !TranscriptionFailure.speechDenied.fixInSettings)

        let russian = TranscriptionFailure.languageNotInstalled("Russian (Russia)")
        readable("language missing", russian)
        check("language missing: names the language", russian.problem.contains("Russian (Russia)"), russian.message)
        check("language missing: how to install it", russian.nextStep.contains("Keyboard") && russian.nextStep.contains("Dictation"), russian.message)
        check("language missing: language is chosen in DDE Settings", russian.fixInSettings)

        let recognition = TranscriptionFailure.recognition(domain: "kAFAssistantErrorDomain", code: 1101)
        readable("recognition", recognition)
        check("recognition: tag for bug reports", recognition.tag == "kAFAssistantErrorDomain 1101", recognition.tag ?? "nil")
        check("recognition: no OpenAI wording", !recognition.message.contains("OpenAI"), recognition.message)

        check("recognition: Dictation is the first thing to check", recognition.nextStep.contains("Dictation"), recognition.message)
    }

    // The microphone delivered silence, or nothing was recognized.
    private func assertSilenceMessages() {
        let silent = TranscriptionFailure.silence(peakDB: -63)
        readable("silence", silent)
        check("silence: tag carries the level", silent.tag == "peak -63 dB", silent.tag ?? "nil")
        check("silence: where to look", silent.nextStep.contains("Sound") && silent.nextStep.contains("Input"), silent.message)
        check("silence: not a settings fix", !silent.fixInSettings)

        let heardRussian = TranscriptionFailure.noSpeech(language: "Russian (Russia)")
        readable("no speech (built-in)", heardRussian)
        check("no speech: names the language", heardRussian.problem.contains("Russian (Russia)"), heardRussian.message)
        check("no speech: says one language at a time and where to choose", heardRussian.nextStep.contains("one language") && heardRussian.nextStep.contains("DDE Settings"), heardRussian.message)
        check("no speech: the language is chosen in DDE Settings", heardRussian.fixInSettings)
        let heardNothing = TranscriptionFailure.noSpeech(language: nil)
        readable("no speech (OpenAI)", heardNothing)
        check("no speech with OpenAI: no language talk", !heardNothing.message.contains("language"), heardNothing.message)
        check("no speech with OpenAI: nothing to fix in settings", !heardNothing.fixInSettings)
    }
}
