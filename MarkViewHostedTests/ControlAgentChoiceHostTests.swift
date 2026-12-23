import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// How the control tools choose a window and a terminal, send keys, cut output and say what to do next.
struct ControlAgentChoiceChecks: ConditionFirstChecks {
    private let a = "3F2A9C41-0000-4000-8000-000000000001", b = "B07E55D2-0000-4000-8000-000000000002", c = "B07E1111-0000-4000-8000-000000000003"

    private var windows: [(id: String, title: String, project: String?)] {
        [
            (a, "MarkView 4.55 — shop", "/Users/me/work/shop"),
            (b, "MarkView 4.55 — blog", "/Users/me/work/blog"),
            (c, "MarkView 4.55", nil),
        ]
    }

    func windowByQuery() {
        check(ControlAgentTools.pickWindow("3f2a", among: windows, callerFolder: nil) == .one(0), "a window by the start of its id")
        check(ControlAgentTools.pickWindow("3F2A9C41-0000", among: windows, callerFolder: nil) == .one(0), "a window by its full id, upper case")
        check(ControlAgentTools.pickWindow("b07e", among: windows, callerFolder: nil) == .many([1, 2]), "an id start shared by two windows is ambiguous")
        check(ControlAgentTools.pickWindow("/Users/me/work/blog", among: windows, callerFolder: nil) == .one(1), "a window by its project folder")
        check(ControlAgentTools.pickWindow("/Users/me/work/blog/", among: windows, callerFolder: nil) == .one(1), "…with a trailing slash")
        check(ControlAgentTools.pickWindow("shop", among: windows, callerFolder: nil) == .one(0), "a window by its project's name")
        check(ControlAgentTools.pickWindow("blog", among: windows, callerFolder: nil) == .one(1), "…or a part of its title")
        check(ControlAgentTools.pickWindow("work", among: windows, callerFolder: nil) == .many([0, 1]), "a part of a folder shared by two projects is ambiguous")
        check(ControlAgentTools.pickWindow("zzz", among: windows, callerFolder: nil) == .none, "no match")
    }

    func windowWithoutQuery() {
        check(ControlAgentTools.pickWindow("", among: windows, callerFolder: nil) == .many([0, 1, 2]), "several windows and no query: ambiguous")
        check(ControlAgentTools.pickWindow("", among: [windows[1]], callerFolder: nil) == .one(0), "one window needs no query")
        check(ControlAgentTools.pickWindow("", among: [], callerFolder: nil) == .none, "no window at all")
        check(ControlAgentTools.pickWindow("", among: windows, callerFolder: "/Users/me/work/shop/src") == .one(0), "no query: the window whose project holds the caller's folder")
        check(ControlAgentTools.pickWindow("", among: windows, callerFolder: "/Users/me/work/shopping") == .many([0, 1, 2]), "…a sibling folder with the same prefix is not inside it")
        check(ControlAgentTools.pickWindow("", among: [(a, "x", "/Users/me/work"), (b, "y", "/Users/me/work/shop")], callerFolder: "/Users/me/work/shop/app") == .one(1),
              "…the deepest project wins")
        check(ControlAgentTools.shortID(a) == "3f2a9c41" && ControlAgentTools.shortID("ABC") == "abc", "the short id is eight characters, lower case")
    }

    func terminals() {
        let terminals: [(id: String, tool: String, title: String)] = [
            ("11111111-0000-4000-8000-000000000001", "claude", "Claude Code · opus"),
            ("22222222-0000-4000-8000-000000000002", "codex", "Codex · gpt-5"),
            ("33333333-0000-4000-8000-000000000003", "claude", "Claude Code 2 · sonnet"),
        ]
        check(ControlAgentTools.pickTerminal("2222", among: terminals, shown: nil) == .one(1), "a terminal by the start of its id")
        check(ControlAgentTools.pickTerminal("codex", among: terminals, shown: nil) == .one(1), "a terminal by its tool")
        check(ControlAgentTools.pickTerminal("claude", among: terminals, shown: nil) == .many([0, 2]), "a tool run twice is ambiguous")
        check(ControlAgentTools.pickTerminal("code 2", among: terminals, shown: nil) == .one(2), "a terminal by a part of its title")
        check(ControlAgentTools.pickTerminal("", among: terminals, shown: "33333333-0000-4000-8000-000000000003") == .one(2), "no query: the shown terminal")
        check(ControlAgentTools.pickTerminal("", among: terminals, shown: nil) == .many([0, 1, 2]), "…none shown and several: ambiguous")
        check(ControlAgentTools.pickTerminal("", among: [terminals[1]], shown: nil) == .one(0), "one terminal needs no query")
        check(ControlAgentTools.pickTerminal("", among: [], shown: nil) == .none, "no terminal")
    }

    func keysAndWaits() {
        check(ControlAgentTools.keyNames.allSatisfy { ControlAgentTools.keyBytes[$0] != nil } && ControlAgentTools.keyBytes.count == ControlAgentTools.keyNames.count, "every key has its bytes")
        check(ControlAgentTools.keyBytes["enter"] == "\r" && ControlAgentTools.keyBytes["escape"] == "\u{1b}" && ControlAgentTools.keyBytes["ctrl-c"] == "\u{03}" && ControlAgentTools.keyBytes["down"] == "\u{1b}[B",
              "enter, escape, ctrl-c and the arrows are the terminal's own bytes")
        check(ControlAgentTools.keyBytes["ctrl-d"] == nil && ControlAgentTools.keyBytes["a"] == nil, "no key outside the list (no EOF, no letters)")
        check(ControlAgentTools.seconds(nil) == 30 && ControlAgentTools.seconds(5) == 5 && ControlAgentTools.seconds(-3) == 0 && ControlAgentTools.seconds(9999) == 90 && ControlAgentTools.seconds(12.7) == 12,
              "a wait is clamped to 0…90 seconds")
        check(ControlAgentTools.seconds(nil, default: 4) == 4, "…with a default")
    }

    func outputTail() {
        check(ControlAgentTools.tail("a\nb\nc\nd\n\n   \n", lines: 2) == "c\nd", "the tail is the last lines without blank ones at the end")
        check(ControlAgentTools.tail("a\n\n\n\nb\n\n\nc\n", lines: 10) == "a\n\nb\n\nc", "a run of blank lines shows as one")
        check(ControlAgentTools.tail("\n\na\n\n\nb", lines: 2) == "\nb", "the tail counts the collapsed lines")
        check(ControlAgentTools.tail("one  \ntwo", lines: 10) == "one\ntwo", "…trailing spaces cut")
        check(ControlAgentTools.tail(String(repeating: "x", count: 50), lines: 5, maxCharacters: 10) == "…" + String(repeating: "x", count: 10), "…and the characters limited")
        check(ControlAgentTools.tail("", lines: 5) == "", "…of nothing is nothing")
    }

    private func advice(_ configure: (inout ControlAgentTools.FlowSnapshot) -> Void) -> String {
        var snapshot = ControlAgentTools.FlowSnapshot(slug: "orders", status: "exploring")
        configure(&snapshot)
        return ControlAgentTools.advice(snapshot)
    }

    func adviceUntilReview() {
        check(advice { $0.running = ["answer"]; $0.openQuestions = 3 }.contains("wait_s"), "a running step is waited for before anything else")
        check(advice { $0.openQuestions = 2 }.contains("markview_flow_answer") && advice { $0.openQuestions = 2 }.contains("2 open question"), "open questions: answer them")
        check(advice { _ in }.contains("step: \"explore\""), "nothing open and not understood: ask the next round")
        check(advice { $0.understood = true; $0.draftRequirements = 4 }.contains("\"review\"") && advice { $0.understood = true }.contains("by_user: true"), "understood: review, with the person's word")
    }

    func adviceAfterReview() {
        check(advice { $0.pastExplore = true; $0.openFindings = 5; $0.requirements = 4 }.contains("5 open finding"), "past Explore with findings: resolve")
        check(advice { $0.pastExplore = true; $0.requirements = 4 }.contains("\"plan\""), "reviewed: plan")
        check(advice { $0.pastExplore = true; $0.requirements = 4; $0.planIssues = 3; $0.issuesFiled = 1; $0.gitHubReady = true }.contains("\"issues\""), "a plan not yet filed: file it")
        check(advice { $0.pastExplore = true; $0.requirements = 4; $0.planIssues = 3; $0.issuesFiled = 1; $0.gitHubReady = false }.contains("markview_flow_implement"), "without GitHub: implement")
        check(advice { $0.pastExplore = true; $0.requirements = 4; $0.planIssues = 3; $0.issuesFiled = 3; $0.gitHubReady = true }.contains("markview_flow_implement"), "filed: implement")
        check(advice { $0.status = "building"; $0.implementationStarted = true; $0.pastExplore = true }.contains("markview_agent_wait"), "implementation started (any status with that role): follow the agent")
        check(advice { $0.pastExplore = true }.contains("no requirements"), "reviewed but empty: say so")
    }

    /// Every check of these rules, in order.
    func run() {
        windowByQuery()
        windowWithoutQuery()
        terminals()
        keysAndWaits()
        outputTail()
        adviceUntilReview()
        adviceAfterReview()
    }
}
