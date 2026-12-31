import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func expect<T: Equatable>(_ actual: T, _ expected: T, _ name: String, line: UInt = #line) {
    XCTAssertEqual(actual, expected, name, line: line)
}
private let hour: TimeInterval = 3600, day: TimeInterval = 86_400
private let now = Date(timeIntervalSince1970: 1_790_000_000)
private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private func date(_ string: String) -> Date { OfficialUsageParser.isoDate(string)! }

private func window(_ id: String, _ percent: Double, resets: TimeInterval?, duration: TimeInterval? = 5 * hour) -> QuotaWindow {
    QuotaWindow(id: id, label: id, title: id, percentUsed: percent, resetsAt: resets.map { now.addingTimeInterval($0) },
                duration: duration, source: .official)
}

private let session = window("session", 40, resets: 2 * hour)
private let weekly = window("weekly", 70, resets: 3 * day, duration: 7 * day)
private let hourly = FallbackLimit(value: 1000, anchor: date("2026-09-01T10:00:00Z"), period: .hours(5))
private let weeklyLimit = FallbackLimit(value: 10, anchor: date("2026-09-07T00:00:00Z"), period: .days(7))
private let monthly = FallbackLimit(value: 100, anchor: date("2026-01-31T09:00:00Z"), period: .months(1))
private let today = 1234
private let logged = AgentUsageState.LocalUsage(limitUsage: today, today: today)

private func antigravityJSON(_ groups: String) -> String {
    #"{"conversation_id":"","status":"SUCCESS","response":"x","duration_seconds":0,"num_turns":0,"usage":{"total_tokens":0},"command":{"name":"usage","data":{"description":"d","groups":[\#(groups)]}}}"#
}
private let antigravityGroups = """
{"name":"Gemini Models","description":"Models within this group: Gemini 4 Hydrogen, Gemini 3.8 Flash","buckets":[
  {"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1,"reset_time":"2026-11-22T03:19:24Z"},
  {"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,"reset_time":"2026-11-15T08:19:24Z"}]},
{"name":"Claude and GPT models","description":"Models within this group: Claude Opus 5.5","buckets":[
  {"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1,"reset_time":"2026-11-22T03:19:24Z"},
  {"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,"reset_time":"2026-11-15T08:19:24Z"}]},
{"name":"Gemini 4 Argon","description":"Argon quota is separate.","buckets":[
  {"id":"gemini-argon-wtu-weekly","name":"Gemini 4 Argon Weekly Limit","description":"You have used some.","window":"weekly","remaining_fraction":0.9298666715621948,"reset_time":"2026-11-22T03:10:56Z"}]}
"""
private let antigravityData = Data(antigravityJSON(antigravityGroups).utf8)
private let antigravity = AntigravityUsage.parse(antigravityData) ?? []

// Copilot (DEC-021): `copilot --headless --no-auto-update --log-level none --log-dir /dev/null --stdio`
// (Content-Length framed JSON-RPC 2.0 responses for `connect`, `account.getQuota`, `account.getCurrentAuth`, seen 2026-11-18)
private func copilotFramed(_ bodies: [String]) -> String {
    bodies.map { body in "Content-Length: \(body.utf8.count)\r\n\r\n\(body)" }.joined()
}
private let copilotConnect = #"{"jsonrpc":"2.0","id":1,"result":{"ok":true,"protocolVersion":4,"version":"1.0.114"}}"#
private let copilotAuth = """
{"jsonrpc":"2.0","id":3,"result":{"authInfo":{"type":"gh-cli","host":"https://github.com","login":"t-boris",\
"copilotUser":{"login":"t-boris","copilot_plan":"individual","quota_reset_date":"2026-12-01",\
"quota_reset_date_utc":"2026-12-01T00:00:00.000Z","token_based_billing":true,\
"quota_snapshots":{"chat":{"entitlement":0,"percent_remaining":100,"quota_id":"chat","unlimited":true,"quota_reset_at":0,"token_based_billing":true},\
"completions":{"entitlement":0,"percent_remaining":100,"quota_id":"completions","unlimited":true,"quota_reset_at":0,"token_based_billing":true},\
"premium_interactions":{"entitlement":1500,"percent_remaining":25.9,"quota_id":"premium_interactions","quota_remaining":389.1,"remaining":389,"unlimited":false,"timestamp_utc":"2026-11-18T20:01:29.205Z","has_quota":true,"quota_reset_at":0,"token_based_billing":true}}}}}}
"""
private let copilotQuota = """
{"jsonrpc":"2.0","id":2,"result":{"quotaSnapshots":{\
"chat":{"isUnlimitedEntitlement":true,"entitlementRequests":0,"usedRequests":0,"remainingPercentage":100,"resetDate":"2026-11-18T20:01:29.205Z","tokenBasedBilling":true},\
"completions":{"isUnlimitedEntitlement":true,"entitlementRequests":0,"usedRequests":0,"remainingPercentage":100,"resetDate":"2026-11-18T20:01:29.205Z","tokenBasedBilling":true},\
"premium_interactions":{"isUnlimitedEntitlement":false,"entitlementRequests":1500,"usedRequests":1112,"remainingPercentage":25.9,"resetDate":"2026-11-18T20:01:29.205Z","tokenBasedBilling":true}}}}
"""
private let copilotStdout = copilotFramed([copilotConnect, copilotAuth, copilotQuota])
private let copilot = CopilotUsage.parse(Data(copilotStdout.utf8)) ?? []

extension EditorHostTests {
    func testAgentUsageParsing() throws {
        assertLevelsAndHeadlineWindow()
        assertFallbackWindows()
        assertStatePrecedence()
        assertClaudeResponse()
        assertCodexResponse()
        assertAntigravityBuckets()
        assertAntigravityEdgeBuckets()
        assertAntigravityRunMeanings()
        assertCopilotPlan()
        assertCopilotRateLimits()
        assertCopilotFreeTierAndClamping()
        assertCopilotRunMeanings()
        assertAgentFacts()
        assertFormatting()
    }

    private func assertLevelsAndHeadlineWindow() {
        // Levels (DEC-008): normal < 80, warning 80..<95, critical >= 95
        expect(UsageLevel(percent: 0), .normal, "0% normal")
        expect(UsageLevel(percent: 79.99), .normal, "79.99% normal")
        expect(UsageLevel(percent: 80), .warning, "80% warning")
        expect(UsageLevel(percent: 94.99), .warning, "94.99% warning")
        expect(UsageLevel(percent: 95), .critical, "95% critical")
        expect(UsageLevel(percent: 100), .critical, "100% critical")
        expect(UsageLevel(percent: 130), .critical, "over limit critical")

        // Headline window (DEC-009): highest percent; tie → later reset
        expect(QuotaWindow.headline(of: [session, weekly])?.id, "weekly", "highest percent wins")
        let tieShort = window("short", 50, resets: hour)
        let tieLong = window("long", 50, resets: 5 * day)
        expect(QuotaWindow.headline(of: [tieLong, tieShort])?.id, "long", "tie: later reset wins")
        expect(QuotaWindow.headline(of: [tieShort, tieLong])?.id, "long", "tie: order does not matter")
        expect(QuotaWindow.headline(of: [window("noReset", 50, resets: nil), tieShort])?.id, "short", "tie: a known reset beats none")
        expect(QuotaWindow.headline(of: [])?.id, nil, "no windows")

        // Remaining and pace
        expect(session.remainingPercent, 60, "remaining percent")
        expect(window("over", 120, resets: hour).remainingPercent, 0, "remaining never negative")
        // 5h window resetting in 2h: 60% elapsed
        expect(session.elapsedFraction(now: now).map { ($0 * 100).rounded() }, 60, "elapsed share")
        expect(session.pace(now: now), .under, "40% used at 60% elapsed: under pace")
        expect(window("w", 62, resets: 2 * hour).pace(now: now), .on, "within 5 points: on pace")
        expect(window("w", 90, resets: 2 * hour).pace(now: now), .ahead, "ahead of pace")
        expect(window("w", 90, resets: nil).pace(now: now), nil, "no pace without reset")
    }

    // Fallback windows (DEC-014)
    private func assertFallbackWindows() {
        let w1 = hourly.window(containing: date("2026-09-01T16:30:00Z"), calendar: utc)
        expect(w1.start, date("2026-09-01T15:00:00Z"), "5h window start")
        expect(w1.end, date("2026-09-01T20:00:00Z"), "5h window end")
        let atBoundary = hourly.window(containing: date("2026-09-01T20:00:00Z"), calendar: utc)
        expect(atBoundary.start, date("2026-09-01T20:00:00Z"), "boundary belongs to the next window")
        let beforeAnchor = hourly.window(containing: date("2026-09-01T08:00:00Z"), calendar: utc)
        expect(beforeAnchor.start, date("2026-09-01T05:00:00Z"), "anchor in the future: earlier window")
        expect(beforeAnchor.end, date("2026-09-01T10:00:00Z"), "anchor in the future: ends at the anchor")

        let w2 = weeklyLimit.window(containing: date("2026-09-26T12:00:00Z"), calendar: utc)
        expect(w2.start, date("2026-09-21T00:00:00Z"), "weekly window start")
        expect(w2.end, date("2026-09-28T00:00:00Z"), "weekly window end")

        let feb = monthly.window(containing: date("2026-03-01T00:00:00Z"), calendar: utc)
        expect(feb.start, date("2026-02-28T09:00:00Z"), "Jan 31 + 1 month clamps to Feb 28")
        expect(feb.end, date("2026-03-31T09:00:00Z"), "clamping does not accumulate: Mar 31")
        let apr = monthly.window(containing: date("2026-04-15T00:00:00Z"), calendar: utc)
        expect(apr.start, date("2026-03-31T09:00:00Z"), "Mar 31 window")
        expect(apr.end, date("2026-04-30T09:00:00Z"), "Apr 30 clamp")

        let estimate = hourly.quotaWindow(consumed: 850, now: date("2026-09-01T16:30:00Z"), calendar: utc)
        expect(estimate.percentUsed, 85, "estimated percent")
        expect(estimate.source, .estimated, "estimated source")
        expect(estimate.remainingAmount, 150, "remaining tokens")
        expect(estimate.resetsAt, date("2026-09-01T20:00:00Z"), "estimated reset")
        expect(estimate.label, "5h", "estimated label")
        expect(FallbackLimit(value: 0, anchor: now, period: .hours(5)).isValid, false, "zero limit invalid")
        expect(FallbackLimit(value: 5, anchor: now, period: .days(0)).isValid, false, "zero period invalid")

        // Limit round-trips through UserDefaults JSON
        let encoded = try! JSONEncoder().encode(monthly)
        expect(try! JSONDecoder().decode(FallbackLimit.self, from: encoded), monthly, "limit Codable round trip")
        // A limit an earlier version saved in USD is no limit: its 10 dollars are never read as 10 tokens.
        let inDollars = String(decoding: encoded, as: UTF8.self).replacingOccurrences(of: "\"tokens\"", with: "\"usd\"")
        expect(inDollars.contains("\"unit\":\"usd\""), true, "the saved record names its unit")
        expect(try? JSONDecoder().decode(FallbackLimit.self, from: Data(inDollars.utf8)), nil, "a limit saved in USD is not read")
    }

    // State precedence (DEC-012)
    private func assertStatePrecedence() {
        expect(AgentUsageState.resolve(official: [session], limit: hourly, local: logged, now: now),
               .official([session]), "official first")
        if case .userLimit(let w) = AgentUsageState.resolve(
            official: [], limit: hourly,
            local: .init(limitUsage: 500, today: today), now: now) {
            expect(w.percentUsed, 50, "user limit second")
        } else { expect("other", "userLimit", "user limit second") }
        expect(AgentUsageState.resolve(official: nil, limit: nil, local: logged, now: now),
               .noLimit(today: today), "no limit third")
        expect(AgentUsageState.resolve(official: nil, limit: hourly, local: .init(error: "broken"), now: now),
               .unavailable(reason: "broken"), "unreadable logs: unavailable, never zero")
        expect(AgentUsageState.unavailable(reason: "x").headline, nil, "unavailable has no headline")
    }

    // Claude official response (shape seen 2026-09-26)
    private func assertClaudeResponse() {
        let claudeJSON = """
        {"five_hour":{"utilization":19.0,"resets_at":"2026-09-26T22:59:59.760104+00:00"},
         "seven_day":{"utilization":13.0,"resets_at":"2026-10-02T18:59:59.760125+00:00"},
         "limits":[{"kind":"session","group":"session","percent":19,"severity":"normal","resets_at":"2026-09-26T22:59:59.760104+00:00","scope":null,"is_active":true},
                   {"kind":"weekly_all","group":"weekly","percent":13,"resets_at":"2026-10-02T18:59:59.760125+00:00","scope":null},
                   {"kind":"weekly_scoped","group":"weekly","percent":0,"resets_at":"2026-10-02T19:00:00+00:00","scope":{"model":{"id":null,"display_name":"Fable"},"surface":null}}]}
        """
        let claude = ClaudeUsage.parse(Data(claudeJSON.utf8)) ?? []
        expect(claude.map(\.label), ["5h", "week", "Fable wk"], "claude limits labels")
        expect(claude.map(\.percentUsed), [19, 13, 0], "claude limits percents")
        expect(claude.first?.resetsAt.map { Int($0.timeIntervalSince1970) }, Int(date("2026-09-26T22:59:59Z").timeIntervalSince1970),
               "six-digit fractional seconds parse")
        expect(QuotaWindow.headline(of: claude)?.id, "session", "claude headline")
        expect(claude.map(\.modelScope), [nil, nil, "Fable"], "claude scoped window keeps its model")
        let legacy = ClaudeUsage.parse(Data("""
        {"five_hour":{"utilization":42.5,"resets_at":"2026-09-26T22:59:59Z"},"seven_day":null,"seven_day_opus":{"utilization":5,"resets_at":null}}
        """.utf8)) ?? []
        expect(legacy.map(\.id), ["five_hour", "seven_day_opus"], "claude legacy keys")
        expect(legacy.map(\.modelScope), [nil, "Opus"], "claude legacy scoped window")
        expect(ClaudeUsage.parse(Data(#"{"error":{"type":"authentication_error"}}"#.utf8)) == nil, true, "claude error body unrecognised")
    }

    // Codex official response (shape seen 2026-09-26)
    private func assertCodexResponse() {
        let codexJSON = """
        {"plan_type":"prolite","rate_limit":{"allowed":true,"limit_reached":false,
         "primary_window":{"used_percent":1,"limit_window_seconds":604800,"reset_after_seconds":592301,"reset_at":1791050407},
         "secondary_window":{"used_percent":55.5,"limit_window_seconds":18000,"reset_after_seconds":600}}}
        """
        let codex = CodexUsage.parse(Data(codexJSON.utf8), now: now) ?? []
        expect(codex.map(\.label), ["week", "5h"], "codex labels")
        expect(codex.first?.resetsAt, Date(timeIntervalSince1970: 1_791_050_407), "codex reset_at")
        expect(codex.last?.resetsAt, now.addingTimeInterval(600), "codex reset_after_seconds fallback")
        expect(QuotaWindow.headline(of: codex)?.id, "secondary_window", "codex headline")
        expect(CodexUsage.parse(Data(#"{"rate_limit":{"primary_window":null,"secondary_window":null}}"#.utf8), now: now) == nil,
               true, "codex without windows unrecognised")
    }

    // Antigravity (DEC-020): `agy --output-format json -p "/usage"`, shape seen 2026-11-14 (descriptions shortened)
    private func assertAntigravityBuckets() {
        expect(antigravity.map(\.id), ["gemini-weekly", "gemini-5h", "3p-weekly", "3p-5h", "gemini-argon-wtu-weekly"], "antigravity bucket ids")
        expect(antigravity.map(\.label), ["Gemini wk", "Gemini 5h", "Claude and GPT wk", "Claude and GPT 5h", "Gemini 4 Argon wk"],
               "antigravity labels carry the group, without the word models")
        expect(antigravity.map(\.title).last, "Gemini 4 Argon · Weekly", "antigravity title")
        expect(antigravity.map(\.title).first, "Gemini Models · Weekly", "antigravity title keeps the full group name")
        expect(antigravity.map { ($0.percentUsed * 10).rounded() / 10 }, [0, 0, 0, 0, 7.0], "antigravity percent used is 1 - remaining fraction")
        expect(antigravity.map { $0.duration ?? -1 }, [7 * day, 5 * hour, 7 * day, 5 * hour, 7 * day], "antigravity window lengths")
        expect(antigravity.map { $0.resetsAt == nil }, [true, true, true, true, false], "a bucket nobody used has no reset time (agy reports now + window)")
        expect(antigravity.last?.resetsAt, date("2026-11-22T03:10:56Z"), "a used bucket keeps its reset time")
        expect(antigravity.map { $0.modelScope ?? "" }, ["Gemini Models", "Gemini Models", "Claude and GPT models", "Claude and GPT models", "Gemini 4 Argon"],
               "antigravity group is the scope")
        expect(antigravity.allSatisfy { $0.source == .official }, true, "antigravity is official data")
        expect(QuotaWindow.headline(of: antigravity)?.id, "gemini-argon-wtu-weekly", "antigravity headline is the most used window")
        expect(antigravity.last?.pace(now: date("2026-11-19T03:10:56Z")), .under, "7% used with 4 of 7 days gone: under pace")
        expect(antigravity.last?.pace(now: date("2026-11-15T03:10:56Z")), .ahead, "7% used before the window has started to run: ahead")
        expect(antigravity.first?.pace(now: now), nil, "an unused bucket has no pace")
    }

    private func assertAntigravityEdgeBuckets() {
        let exhausted = AntigravityUsage.parse(Data(antigravityJSON(#"""
        {"name":"Gemini Models","buckets":[{"id":"a","window":"5h","remaining_fraction":0,"reset_time":"2026-11-15T08:19:24Z"},
         {"id":"b","window":"weekly","remaining_fraction":-0.2,"reset_time":"2026-11-22T03:19:24Z"},
         {"id":"c","window":"weekly","remaining_fraction":1.3,"reset_time":"2026-11-22T03:19:24Z"},
         {"id":"d","window":"daily","remaining_fraction":0.5,"reset_time":"2026-11-15T03:19:24Z"},
         {"id":"e","window":"5h","reset_time":"2026-11-15T03:19:24Z"}]}
        """#).utf8)) ?? []
        expect(exhausted.map(\.id), ["a", "b", "c", "d"], "a bucket without a fraction is skipped")
        expect(exhausted.map(\.percentUsed), [100, 100, 0, 50], "fractions are clamped to 0...100% used")
        expect(exhausted.first?.level, .critical, "an exhausted bucket is critical")
        expect(exhausted.first?.resetsAt, date("2026-11-15T08:19:24Z"), "an exhausted bucket keeps its reset time")
        expect(exhausted.last?.label, "Gemini daily", "unknown window kind keeps its name")
        expect(exhausted.last?.duration, nil, "unknown window kind has no length")
        let unnamed = AntigravityUsage.parse(Data(antigravityJSON(#"{"buckets":[{"window":"5h","remaining_fraction":0.4,"reset_time":"2026-11-15T08:19:24Z"}]}"#).utf8)) ?? []
        expect(unnamed.map(\.id), ["0_0_5h"], "bucket without an id gets a stable one")
        expect(unnamed.map(\.label), ["Group 1 5h"], "group without a name")
        expect(AntigravityUsage.parse(Data("{}".utf8)) == nil, true, "antigravity: empty object unrecognised")
        expect(AntigravityUsage.parse(Data(antigravityJSON("").utf8)) == nil, true, "antigravity: no groups unrecognised")
        expect(AntigravityUsage.parse(Data(antigravityJSON(#"{"name":"G","buckets":[]}"#).utf8)) == nil, true, "antigravity: no buckets unrecognised")
        expect(AntigravityUsage.parse(Data("Authentication required".utf8)) == nil, true, "antigravity: text unrecognised")
    }

    // What one `agy` run means (exit -1: could not start, -2: stopped at our timeout)
    private func assertAntigravityRunMeanings() {
        let signInPrompt = "Authentication required. Please visit the URL to log in:\n  https://accounts.google.com/o/oauth2/auth?client_id=x\n\nWaiting for authentication (timeout 60s)..."
        expect(AntigravityUsage.interpret(exitCode: 0, stdout: String(data: antigravityData, encoding: .utf8)!, stderr: ""),
               .windows(antigravity), "a good answer gives the windows")
        expect(AntigravityUsage.interpret(exitCode: -2, stdout: signInPrompt, stderr: ""), .signedOut, "sign-in prompt cut at our timeout is signed out")
        expect(AntigravityUsage.interpret(exitCode: 1, stdout: "", stderr: "Error: authentication failed or timed out"), .signedOut, "authentication failed is signed out")
        expect(AntigravityUsage.interpret(exitCode: -2, stdout: "", stderr: ""), .failed("agy did not answer in time"), "timeout without output")
        expect(AntigravityUsage.interpret(exitCode: -1, stdout: "", stderr: "no such file"), .failed("could not start the agy command"), "could not start")
        expect(AntigravityUsage.interpret(exitCode: 0, stdout: "{\"status\":\"SUCCESS\"}", stderr: ""), .failed("response not recognised"), "unknown json")
        expect(AntigravityUsage.interpret(exitCode: 2, stdout: "boom", stderr: ""), .failed("response not recognised"), "other failure")
    }

    private func assertCopilotPlan() {
        expect(copilot.map(\.id), ["plan"], "copilot monthly plan window id")
        expect(copilot.map(\.label), ["plan"], "copilot monthly plan label")
        expect(copilot.map(\.title), ["Plan (1,112 / 1,500 AIC)"], "copilot plan title includes used / limit AI credits")
        expect(copilot.map { ($0.percentUsed * 10).rounded() / 10 }, [74.1], "copilot percent used is 100 - remainingPercentage")
        expect(copilot.first?.resetsAt, date("2026-12-01T00:00:00Z"), "copilot monthly reset comes from quota_reset_date_utc")
        expect(copilot.first?.duration, 30 * day, "copilot November billing cycle is 30 days")
        expect(copilot.first?.start, date("2026-11-01T00:00:00Z"), "copilot window start is the beginning of the UTC month")
        expect(copilot.first?.pace(now: date("2026-11-18T12:00:00Z")), .ahead, "74.1% used on Nov 18 (58% elapsed) is ahead of pace")
    }

    // Copilot with 5-hour session and weekly rate limits plus legacy premium-request billing
    private func assertCopilotRateLimits() {
        let copilotWithLimitsJSON = """
        {"authInfo":{"copilotUser":{"quota_reset_date":"2026-12-01","token_based_billing":false,\
        "quota_snapshots":{"premium_interactions":{"entitlement":300,"percent_remaining":60,"quota_remaining":180,"unlimited":false,"token_based_billing":false},\
        "5hour-session-ratelimits":{"percent_remaining":85,"quota_reset_at":1795046400,"unlimited":false},\
        "weekly-session-ratelimits":{"percent_remaining":20,"quota_reset_at":1795564800,"unlimited":false}}}}}
        """
        let copilotWithLimits = CopilotUsage.parse(Data(copilotWithLimitsJSON.utf8)) ?? []
        expect(copilotWithLimits.map(\.id), ["plan", "session", "weekly"], "copilot plan + session + weekly windows")
        expect(copilotWithLimits.map(\.label), ["plan", "5h", "week"], "copilot labels")
        expect(copilotWithLimits.map(\.title), ["Plan (120 / 300 premium requests)", "5-hour session", "Weekly"], "copilot legacy billing and rate-limit titles")
        expect(copilotWithLimits.map(\.percentUsed), [40, 15, 80], "copilot percents")
        expect(copilotWithLimits.map(\.resetsAt), [date("2026-12-01T00:00:00Z"), Date(timeIntervalSince1970: 1_795_046_400), Date(timeIntervalSince1970: 1_795_564_800)],
               "copilot date-only plan reset and epoch rate-limit resets")
        expect(copilotWithLimits.map(\.duration), [30 * day, 5 * hour, 7 * day], "copilot window durations")
        expect(QuotaWindow.headline(of: copilotWithLimits)?.id, "weekly", "copilot headline is the most constrained window")
    }

    // Copilot Free tier (only finite chat quota, limited_user_reset_date) and clamping
    private func assertCopilotFreeTierAndClamping() {
        let copilotFree = CopilotUsage.parse(Data("""
        {"copilotUser":{"limited_user_reset_date":"2026-12-15T00:00:00Z",\
        "quota_snapshots":{"chat":{"entitlement":50,"percent_remaining":60,"remaining":30,"unlimited":false}}}}
        """.utf8)) ?? []
        expect(copilotFree.map(\.id), ["plan"], "copilot free chat quota becomes the plan window")
        expect(copilotFree.map(\.title), ["Plan (20 / 50 chat requests)"], "copilot free title")
        expect(copilotFree.first?.resetsAt, date("2026-12-15T00:00:00Z"), "copilot free limited_user_reset_date")

        let copilotClamped = CopilotUsage.parse(Data("""
        {"quotaSnapshots":{"premium_interactions":{"isUnlimitedEntitlement":false,"entitlementRequests":100,"usedRequests":120,"remainingPercentage":-15},\
        "session":{"isUnlimitedEntitlement":false,"entitlementRequests":0,"usedRequests":0,"remainingPercentage":120}}}
        """.utf8)) ?? []
        expect(copilotClamped.map(\.percentUsed), [100, 0], "copilot percentages are clamped to 0...100% used")
        expect(copilotClamped.last?.resetsAt, nil, "copilot untouched session rate limit without epoch reset has no reset time")
        expect(CopilotUsage.parse(Data(#"{"quotaSnapshots":{"chat":{"isUnlimitedEntitlement":true,"remainingPercentage":100}}}"#.utf8)) == nil,
               true, "copilot unlimited-only response produces no finite quota window")
        expect(CopilotUsage.parse(Data("{}".utf8)) == nil, true, "copilot empty object unrecognised")
    }

    private func assertCopilotRunMeanings() {
        let copilotSignedOut = copilotFramed([
            copilotConnect,
            #"{"jsonrpc":"2.0","id":3,"result":{}}"#,
            #"{"jsonrpc":"2.0","id":2,"error":{"code":-32603,"message":"Request account.getQuota failed with message: Not authenticated. Please authenticate first."}}"#,
        ])
        expect(CopilotUsage.interpret(exitCode: 0, stdout: copilotStdout, stderr: ""), .windows(copilot), "copilot good response gives windows")
        expect(CopilotUsage.interpret(exitCode: 0, stdout: copilotSignedOut, stderr: ""), .signedOut, "copilot unauthenticated response is signed out")
        expect(CopilotUsage.interpret(exitCode: 0, stdout: copilotFramed([copilotConnect, #"{"jsonrpc":"2.0","id":3,"result":{}}"#]), stderr: ""),
               .signedOut, "copilot empty authInfo result is signed out")
        expect(CopilotUsage.interpret(exitCode: -2, stdout: "", stderr: ""), .failed("copilot did not answer in time"), "copilot timeout")
        expect(CopilotUsage.interpret(exitCode: -1, stdout: "", stderr: "no such file"), .failed("could not start the copilot command"), "copilot could not start")
        expect(CopilotUsage.interpret(exitCode: 0, stdout: copilotConnect, stderr: ""), .failed("response not recognised"), "copilot connect-only response unrecognised")
        let payloadText = String(data: CopilotUsage.requestPayload, encoding: .utf8) ?? ""
        expect(payloadText.contains(#""method":"connect""#) && payloadText.contains(#""method":"account.getQuota""#)
               && payloadText.contains(#""method":"account.getCurrentAuth""#), true, "copilot request payload frames connect, getQuota and getCurrentAuth")
    }

    // The agents and what differs between them
    private func assertAgentFacts() {
        expect(CLITool.usageTracked.map(\.rawValue), ["claude", "codex", "copilot", "antigravity"], "agents in bar order")
        expect(AgentUsageBar.columns(for: []).map { $0.map(\.rawValue) }, [], "empty usage bar has no columns")
        expect(AgentUsageBar.columns(for: [.claude]).map { $0.map(\.rawValue) }, [["claude"]], "single agent takes one column")
        expect(AgentUsageBar.columns(for: [.claude, .codex]).map { $0.map(\.rawValue) }, [["claude", "codex"]],
               "two agents stack in one two-row column")
        expect(AgentUsageBar.columns(for: [.claude, .codex, .copilot]).map { $0.map(\.rawValue) }, [["claude", "codex"], ["copilot"]],
               "three agents take two columns of at most two rows")
        expect(AgentUsageBar.columns(for: CLITool.usageTracked).map { $0.map(\.rawValue) },
               [["claude", "codex"], ["copilot", "antigravity"]],
               "four agents form a two-by-two grid of two-row columns")
        expect(CLITool.usageTracked.map(\.hasLocalLogs), [true, true, false, false], "only Claude and Codex have local logs")
        expect(CLITool.copilot.displayName, "Copilot", "copilot name")
        expect(CLITool.copilot.dataDirectoryName, ".copilot", "copilot data directory")
        expect(Setting.usageHidden(CLITool.copilot.rawValue).name, "settings.usage.copilot.hidden", "copilot hide key")
        expect(CLITool.antigravity.displayName, "Antigravity", "antigravity name")
        expect(CLITool.antigravity.dataDirectoryName, ".gemini/antigravity-cli", "antigravity data directory")
        expect(Setting.usageHidden(CLITool.antigravity.rawValue).name, "settings.usage.antigravity.hidden", "antigravity hide key")
        expect(CLITool.usageTracked.map { $0.signedOutInterval ?? -1 }, [-1, -1, -1, 1800], "only Antigravity waits longer (30 minutes) while signed out")
        expect(AgentUsageState.resolve(official: antigravity, limit: nil, local: .init(), now: now).headline?.id,
               "gemini-argon-wtu-weekly", "antigravity official state")
    }

    // Formatting
    private func assertFormatting() {
        expect(UsageFormat.tokens(950), "950", "tokens plain")
        expect(UsageFormat.tokens(12_345), "12.3K", "tokens K")
        expect(UsageFormat.tokens(1_234_567), "1.2M", "tokens M")
        expect(UsageFormat.tokens(345_000_000), "345M", "tokens large M")
        expect(UsageFormat.countdown(30), "<1m", "countdown seconds")
        expect(UsageFormat.countdown(45 * 60), "45m", "countdown minutes")
        expect(UsageFormat.countdown(92 * 60), "1h32m", "countdown hours")
        expect(UsageFormat.countdown(2 * hour), "2h", "countdown whole hours")
        expect(UsageFormat.countdown(6 * day + 4 * hour + 59), "6d 4h", "countdown days")
        expect(UsageFormat.ago(10), "just now", "ago now")
        expect(UsageFormat.ago(3 * 60), "3 min ago", "ago minutes")
    }
}

private extension CLITool {
    static var claude: CLITool { CLITool(rawValue: "claude")! }
    static var codex: CLITool { CLITool(rawValue: "codex")! }
    static var copilot: CLITool { CLITool(rawValue: "copilot")! }
    static var antigravity: CLITool { CLITool(rawValue: "antigravity")! }
}
