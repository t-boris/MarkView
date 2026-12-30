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
    /// The usual time of a work is the median of its recent calls that ended well: this project's when it has enough of them,
    /// else every project's; a work with too few calls has none. Only the end of the log is read.
    func testTheUsualTimeOfAWorkComesFromTheCallLog() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ai-usual-" + UUID().uuidString, isDirectory: true)
        let log = folder.appendingPathComponent("ai-calls.jsonl")
        defer { AICallLog.waitForPendingWrites(); try? FileManager.default.removeItem(at: folder) }
        func call(_ label: String, _ seconds: Double, in project: String, outcome: String = "ok") {
            AICallLog.record(AICallLog.Entry(timestamp: Date(timeIntervalSince1970: 1_800_000_000), project: project, label: label,
                                             tool: "claude", model: "m", effort: "medium", seconds: seconds, inputTokens: 1,
                                             outputTokens: 1, costUSD: nil, outcome: outcome), to: log)
        }
        XCTAssertNil(AICallLog.usualSeconds(of: "intake:feature", project: "/a", from: log), "no log, no usual time")
        call("intake:feature", 400, in: "/a")
        call("intake:feature:1a2b3c4d", 120, in: "/a")
        call("intake:feature:5e6f7a8b", 60, in: "/a")
        call("intake:feature:9c0d1e2f", 90, in: "/a")
        call("intake:feature:00000000", 900, in: "/a", outcome: "failed")
        call("intake:quick-feature:11111111", 10, in: "/a")
        call("intake:quick-feature:22222222", 12, in: "/a")
        call("intake:quick-feature:33333333", 30, in: "/a")
        call("intake:feature:44444444", 20, in: "/b")
        call("intake:feature:55555555", 40, in: "/b")
        AICallLog.waitForPendingWrites()
        XCTAssertEqual(AICallLog.usualSeconds(of: "intake:feature", project: "/a", from: log), 105,
                       "the middle of this project's calls that ended well: 60, 90, 120, 400")
        XCTAssertEqual(AICallLog.usualSeconds(of: "intake:feature", project: "/b", from: log), 75,
                       "a project with too few calls of its own is told every project's: 20, 40, 60, 90, 120, 400")
        XCTAssertEqual(AICallLog.usualSeconds(of: "intake:quick-feature", project: "/a", from: log), 12,
                       "a work is not another whose name begins the same")
        XCTAssertNil(AICallLog.usualSeconds(of: "intake:bug", project: "/a", from: log))
        XCTAssertNil(AICallLog.usualSeconds(of: "intake:feature", project: "/b", from: log, enough: 7))
        // The end of the log only: the last five lines whole and a part of the line before them, which is left out.
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        let lastFive = lines.suffix(5).reduce(0) { $0 + $1.utf8.count + 1 }
        XCTAssertEqual(AICallLog.usualSeconds(of: "intake:quick-feature", project: "/a", from: log, recent: lastFive + 20), 12)
        XCTAssertNil(AICallLog.usualSeconds(of: "intake:quick-feature", project: "/a", from: log, recent: lastFive - 1),
                     "a line cut by where the reading starts is not a call")
        XCTAssertNil(AICallLog.usualSeconds(of: "intake:feature", project: "/a", from: log, recent: lastFive + 20),
                     "the older calls are not read")
    }

    func testAICallLogWrites() throws {
        func check(_ condition: Bool, _ message: String, line: UInt = #line) {
            XCTAssertTrue(condition, message, line: line)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ai-call-log-" + UUID().uuidString, isDirectory: true)
        let logURL = folder.appendingPathComponent("ai-calls.jsonl")
        defer { AICallLog.waitForPendingWrites(); try? FileManager.default.removeItem(at: folder) }
        func entry(_ label: String) -> AICallLog.Entry {
            AICallLog.Entry(timestamp: Date(timeIntervalSince1970: 1_800_000_000), project: "demo", label: label, tool: "claude", model: "m",
                            effort: "low", seconds: 1.5, inputTokens: 10, outputTokens: 20, costUSD: nil, outcome: "ok")
        }

        /// `record` writes on its own queue: wait until the log shows `count` entries (or give up after five seconds).
        func entries(waitingFor count: Int) -> [AICallLog.Entry] {
            var found = AICallLog.read(from: logURL)
            let deadline = Date().addingTimeInterval(5)
            while found.count < count && Date() < deadline { Thread.sleep(forTimeInterval: 0.02); found = AICallLog.read(from: logURL) }
            return found
        }

        check(logURL.path.hasPrefix(folder.path), "the log lives under the temporary folder")
        check(AICallLog.read(from: logURL).isEmpty, "a log that does not exist yet reads as empty")

        // The first call creates the folder and the file; the next ones follow in order.
        AICallLog.record(entry("first"), to: logURL)
        AICallLog.record(entry("second"), to: logURL)
        AICallLog.record(entry("third"), to: logURL)
        check(entries(waitingFor: 3).map(\.label) == ["first", "second", "third"], "the calls are written in order")
        let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        check(text.hasSuffix("\n") && text.split(separator: "\n").count == 3, "one line per call")

        // Many threads at once: the file is neither cut nor does a call overwrite another.
        DispatchQueue.concurrentPerform(iterations: 8) { thread in
            for call in 0..<25 { AICallLog.record(entry("t\(thread)-c\(call)"), to: logURL) }
        }
        let all = entries(waitingFor: 3 + 200)
        check(all.count == 203 && Set(all.map(\.label)).count == 203, "200 calls from 8 threads are all in the log, once each (\(all.count))")
        check(Array(all.prefix(3).map(\.label)) == ["first", "second", "third"], "the earlier calls stay in front")

        // A log that cannot be written keeps what it holds; the call is dropped, and the next one that can be written follows.
        let before = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        chmod(logURL.path, 0o444)
        AICallLog.record(entry("dropped"), to: logURL)
        AICallLog.waitForPendingWrites()
        chmod(logURL.path, 0o644)
        check((try? String(contentsOf: logURL, encoding: .utf8)) == before, "a log the file system refuses is left as it was")
        AICallLog.record(entry("after"), to: logURL)
        let last = entries(waitingFor: 204)
        check(last.count == 204 && last.last?.label == "after" && !last.contains { $0.label == "dropped" }, "the next call is added after the old lines")

    }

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
