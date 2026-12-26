import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

/// Session store (Q-005).
extension LifecycleContextChecks {
    final class Ticker {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    }

    func lines(of url: URL) -> [String] {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func sessionStoreKeepsAttachmentsAndSightings() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lifecycle-sessions-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ticker = Ticker()
        let store = SessionLinkStore(projectRoot: folder, now: { ticker.now })
        check("the file lives under .dde/lifecycle", store.url.path.hasSuffix(".dde/lifecycle/sessions.jsonl"))
        check("an absent file reads as empty", store.all().isEmpty && store.attachments(for: "export-pdf").isEmpty)
        attachingIsIdempotent(store, ticker: ticker)
        callsStampAttachedSessions(store, ticker: ticker)
        repeatedAndUnattachedCallsAreNotWritten(store, ticker: ticker)
        linksSurviveARestartAndAreValidated(store, ticker: ticker)
        aLargeLogFoldsQuickly(folder.appendingPathComponent("large.jsonl"), ticker: ticker)
    }

    private func aLargeLogFoldsQuickly(_ url: URL, ticker: Ticker) {
        let at = ISO8601DateFormatter().string(from: ticker.now)
        let attach = (0..<3000).map { "{\"op\":\"attach\",\"at\":\"\(at)\",\"session\":\"bulk\",\"issue\":\"feature-\($0)\",\"kind\":\"feature\",\"tool\":\"x\",\"via\":\"attached\"}" }
        let seen = (0..<3000).map { "{\"op\":\"seen\",\"at\":\"\(at)\",\"session\":\"bulk\",\"issue\":\"feature-\($0)\"}" }
        try! Data(((attach + seen).joined(separator: "\n") + "\n").utf8).write(to: url)
        let store = SessionLinkStore(url: url)
        let started = Date()
        let grouped = store.attachmentsByIssue()
        let seconds = Date().timeIntervalSince(started)
        check("every link of a large log is read, with its sighting", grouped.count == 3000 && grouped["feature-17"]?.first?.lastSeen != nil)
        check("a large log is grouped in one pass, not once an issue (\(seconds) s)", seconds < 5)
        check("the grouped links equal the links of one issue", grouped["feature-2999"] == store.attachments(for: "Feature-2999"))
    }

    private func attachingIsIdempotent(_ store: SessionLinkStore, ticker: Ticker) {
        let first = try! store.attach(issue: "export-pdf", kind: .feature, session: "s1", tool: "Claude Code", via: .attached)
        check("attach returns the link", first.issue == "export-pdf" && first.kind == .feature && first.session == "s1" && first.tool == "Claude Code"
              && first.via == .attached && first.since == t0 && first.lastSeen == nil)
        check("attach writes one line", lines(of: store.url).count == 1)
        ticker.advance(120)
        let again = try! store.attach(issue: "export-pdf", kind: .feature, session: "s1", tool: "codex", via: .handoff)
        check("attaching twice is idempotent", again == first && lines(of: store.url).count == 1)
        check("the first attachment keeps its way and time", again.via == .attached && again.since == t0)
        check("the same issue in other letters is the same link", (try! store.attach(issue: " Export-PDF ", kind: .feature, session: "s1", tool: "x", via: .attached)) == first)
        check("a stored link equals the returned one", store.attachments(for: "export-pdf") == [first])
        otherSessionsAndIssuesAreSeparateLinks(store, first: first)
    }

    private func otherSessionsAndIssuesAreSeparateLinks(_ store: SessionLinkStore, first: SessionAttachment) {
        let second = try! store.attach(issue: "export-pdf", kind: .feature, session: "s2", tool: "codex", via: .handoff)
        check("another session is another link", store.attachments(for: "export-pdf") == [first, second] && second.since == t0.addingTimeInterval(120))
        let other = try! store.attach(issue: "BUG-012", kind: .bug, session: "s1", tool: "Claude Code", via: .attached)
        check("one session can work on two issues", store.all().count == 3 && store.attachments(for: "BUG-012") == [other] && store.attachments(for: "nothing").isEmpty)
        check("an empty tool is recorded as unknown", (try! store.attach(issue: "f2", kind: .feature, session: "s3", tool: "  ", via: .attached)).tool == "unknown")
    }

    private func callsStampAttachedSessions(_ store: SessionLinkStore, ticker: Ticker) {
        // Observable participation.
        ticker.advance(60)
        check("a call for an attached issue is associated", store.noteCall(issue: "export-pdf", session: "s1") == true)
        let afterCall = store.attachments(for: "export-pdf")
        check("it stamps that attachment only", afterCall[0].lastSeen == ticker.now && afterCall[1].lastSeen == nil)
        check("another issue of the same session is not stamped", store.attachments(for: "BUG-012")[0].lastSeen == nil)
        check("a call about an issue the session did not attach to is not associated", store.noteCall(issue: "unrelated", session: "s1") == false)
        check("and stamps nothing", store.attachments(for: "export-pdf")[0].lastSeen == ticker.now && store.attachments(for: "BUG-012")[0].lastSeen == nil)
        aCallWithoutAnIssueStampsTheWholeSession(store, ticker: ticker)
    }

    private func aCallWithoutAnIssueStampsTheWholeSession(_ store: SessionLinkStore, ticker: Ticker) {
        ticker.advance(120)
        check("a call without an issue is session-wide", store.noteCall(issue: nil, session: "s1") == true)
        check("it stamps every attachment of the session", store.attachments(for: "BUG-012")[0].lastSeen == ticker.now && store.attachments(for: "export-pdf")[0].lastSeen == ticker.now)
        check("other sessions are untouched", store.attachments(for: "export-pdf")[1].lastSeen == nil)
    }

    private func repeatedAndUnattachedCallsAreNotWritten(_ store: SessionLinkStore, ticker: Ticker) {
        // Throttle: a busy session does not grow the file with every call.
        let before = lines(of: store.url).count
        ticker.advance(10)
        check("a call right after another is still associated", store.noteCall(issue: nil, session: "s1") == true)
        check("but it is not written again", lines(of: store.url).count == before)
        ticker.advance(SessionLinkStore.seenThrottle + 1)
        store.noteCall(issue: nil, session: "s1")
        check("a later call is written", lines(of: store.url).count == before + 1 && store.attachments(for: "BUG-012")[0].lastSeen == ticker.now)

        // A call from a session that never attached is not recorded.
        ticker.advance(5)
        check("an unattached session's call is not associated", store.noteCall(issue: "export-pdf", session: "stranger") == false)
        check("it creates no attachment", store.all().count == 4 && store.attachments(for: "export-pdf").count == 2)
        check("it writes nothing", lines(of: store.url).count == before + 1)
        check("a call with an empty session is ignored", store.noteCall(issue: "export-pdf", session: "  ") == false)
    }

    private func linksSurviveARestartAndAreValidated(_ store: SessionLinkStore, ticker: Ticker) {
        // A new store on the same file sees the same links.
        let reopened = SessionLinkStore(url: store.url, now: { ticker.now })
        check("the links survive a restart", reopened.all() == store.all())

        // Validation.
        var rejectedEmptySession = false, rejectedEmptyIssue = false
        do { _ = try store.attach(issue: "export-pdf", kind: .feature, session: "  ", tool: "x", via: .attached) } catch { rejectedEmptySession = (error as? SessionLinkError) == .missing("The session") }
        do { _ = try store.attach(issue: "", kind: .feature, session: "s9", tool: "x", via: .attached) } catch { rejectedEmptyIssue = (error as? SessionLinkError) == .missing("The issue") }
        check("an empty session cannot attach", rejectedEmptySession && store.attachments(for: "export-pdf").count == 2)
        check("an empty issue cannot attach", rejectedEmptyIssue && store.all().count == 4)

        // Start evidence read back from the file.
        if case .attached(let session, _)? = SessionAttachment.startEvidence(store.attachments(for: "export-pdf")) {
            check("the stored links give start evidence", session == "s1")
        } else { check("the stored links give start evidence", false) }
    }

    func damagedAndUnwritableSessionFiles() {
        // A damaged line is skipped, a cut-off line does not swallow the next record, and an unwritable file is an error.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lifecycle-sessions-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ticker = Ticker()
        let store = SessionLinkStore(projectRoot: folder, now: { ticker.now })
        try! store.attach(issue: "export-pdf", kind: .feature, session: "s1", tool: "Claude Code", via: .handoff)
        var handle = try! FileHandle(forWritingTo: store.url)
        handle.seekToEndOfFile()
        handle.write(Data("{ damaged line\n".utf8))
        try? handle.close()
        ticker.advance(60)
        try! store.attach(issue: "export-pdf", kind: .feature, session: "s2", tool: "codex", via: .attached)
        check("a damaged line is skipped", store.all().map(\.session) == ["s1", "s2"] && lines(of: store.url).count == 3)

        handle = try! FileHandle(forWritingTo: store.url)
        handle.seekToEndOfFile()
        handle.write(Data("{\"op\":\"attach\",\"sess".utf8))   // cut off, no newline
        try? handle.close()
        ticker.advance(60)
        let after = try! store.attach(issue: "export-pdf", kind: .feature, session: "s3", tool: "cline", via: .attached)
        let reread = SessionLinkStore(url: store.url).all()
        check("a record after a cut-off line is not lost", reread.map(\.session) == ["s1", "s2", "s3"] && reread.last == after)
        check("the handoff way is kept in the file", reread[0].via == .handoff && reread[1].via == .attached)

        let blocker = folder.appendingPathComponent("blocker")
        try! Data("x".utf8).write(to: blocker)
        let broken = SessionLinkStore(url: blocker.appendingPathComponent("sub/sessions.jsonl"))
        var failed = false
        do { _ = try broken.attach(issue: "export-pdf", kind: .feature, session: "s1", tool: "x", via: .attached) } catch { failed = true }
        check("a link that cannot be written is an error, not a silent success", failed && broken.all().isEmpty)
        check("a sighting that cannot be written is not associated", broken.noteCall(issue: "export-pdf", session: "s1") == false)
    }
}
