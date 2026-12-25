import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

private func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(condition, message, file: file, line: line)
}

/// The rules of the discussion store: the prompt and parser, the scope, the schema-versioned files and the items of a discussion.
@MainActor
enum DiscussionStoreChecks {
    static func promptAndParser() {
        let d = Discussion(slug: "s", title: "Offline mode", createdAt: Date(), updatedAt: Date())
        let prompt = DiscussionPrompt.prompt(discussion: d, question: "What about sync?", scope: "Folder Sources/Sync", language: "Write in German.")
        check(prompt.contains("# Discussion: Offline mode") && prompt.contains("What about sync?") && prompt.contains("Write in German.") && prompt.contains("Folder Sources/Sync"), "the prompt carries the title, the question, the scope and the language line")
        check(DiscussionPrompt.system.contains("```mermaid") && DiscussionPrompt.system.contains("discussion-notes"), "the system prompt names the visuals and the notes block")
        let reply = """
        Short answer.

        ```mermaid
        flowchart LR
          A --> B
        ```

        ```discussion-notes
        {"decisions": ["Use a queue", " "], "open_questions": ["Who owns retries?"]}
        ```
        """
        let parsed = DiscussionPrompt.parse(reply)
        check(parsed?.answer.hasSuffix("```") == true && parsed?.answer.contains("discussion-notes") == false, "the notes block is removed from what is shown, the diagram stays")
        check(parsed?.decisions == ["Use a queue"] && parsed?.openQuestions == ["Who owns retries?"], "decisions and open questions are read from the notes block")
        check(DiscussionPrompt.parse("Just text, no notes.")?.answer == "Just text, no notes." && DiscussionPrompt.parse("Just text, no notes.")?.decisions.isEmpty == true, "an answer without notes is still an answer")
        check(DiscussionPrompt.parse("Text\n```discussion-notes\n{broken")?.answer == "Text" && DiscussionPrompt.parse("Text\n```discussion-notes\n{broken")?.decisions.isEmpty == true, "a broken notes block is dropped, not shown")
        check(DiscussionPrompt.parse("   ") == nil && DiscussionPrompt.parse("```discussion-notes\n{}\n```") == nil, "nothing to show is nil")
        check(DiscussionPrompt.status(read: "/a/b/Models/File.swift") == "Reading File.swift", "status line for a file being read")
        check(DiscussionPrompt.system.contains("```slides") && DiscussionPrompt.system.contains("visual-first"), "the default system prompt supports visual-first responses and inline slides")
        let architect = DiscussionParticipant.presets[0]
        let marketer = DiscussionParticipant.presets[2]
        let panelPrompt = DiscussionPrompt.system(for: architect, visualFirst: true, illustrations: true)
        check(panelPrompt.contains("Architect") && panelPrompt.contains("```image") && panelPrompt.contains("```slides"), "participant system prompt includes role focus, slides, and image block when enabled")
        var panelDiscussion = d
        panelDiscussion.participants = [architect, marketer]
        let roundPrompt = DiscussionPrompt.prompt(
            discussion: panelDiscussion,
            question: "How should we launch?",
            scope: "Whole project",
            language: "Write in English.",
            participant: marketer,
            roundReplies: [DiscussionReply(participantID: architect.id, authorName: architect.name, authorRole: architect.specialty, authorColor: architect.color, answer: "Scale via stateless workers.")]
        )
        check(roundPrompt.contains("## Panel participants") && roundPrompt.contains("## Earlier perspectives on this message") && roundPrompt.contains("Respond strictly as **Marketer**"), "panel prompt carries roster, prior expert perspective, and persona instruction")
    }

    static func scope() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("discussion-scope-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiscussionStore()
        store.setRoot(root)
        let slug = store.create(title: "Sync", scope: "Sources/Sync")!
        check(store.selected?.scopeLabel == "Sync" && store.selected?.scope == "Sources/Sync", "a discussion remembers its scope")
        store.setScope(slug, to: "")
        check(store.selected?.scopeLabel == "Whole project", "an empty scope is the whole project")
        store.setScope(slug, to: "README.md")
        let again = DiscussionStore()
        again.setRoot(root)
        check(again.selected?.scope == "README.md", "the scope is saved")
    }

    /// The file of each discussion is a schema-versioned store (AR-36): a discussion saved before it still loads, one that cannot be read
    /// stays on disk and its folder name stays taken, a newer one is never replaced.
    static func schemaVersionedFiles() {
        let root = StoreFixture.folder("discussion-store")
        defer { try? FileManager.default.removeItem(at: root) }
        let base = DiscussionStore.base(root: root)
        let legacy = base.appendingPathComponent("offline/discussion.json")
        let damaged = base.appendingPathComponent("broken/discussion.json")
        let newer = base.appendingPathComponent("future/discussion.json")
        let newerText = StoreFixture.newerFile(payload: #"{"slug":"future"}"#)
        writeStoreFixtures(legacy: legacy, damaged: damaged, newer: newer, newerText: newerText)
        let store = DiscussionStore()
        store.setRoot(root)
        unreadableFilesAreReported(store, legacy: legacy, damaged: damaged, newer: (newer, newerText))
        aChangeWritesTheEnvelope(store, root: root, legacy: legacy, damaged: damaged)
    }

    private static func writeStoreFixtures(legacy: URL, damaged: URL, newer: URL, newerText: String) {
        StoreFixture.write("""
        {
          "createdAt" : "2026-11-01T10:00:00Z",
          "items" : [ { "id" : "A1", "kind" : "decision", "text" : "Documents only", "turn" : 1 } ],
          "scope" : "Sources/Sync",
          "slug" : "offline",
          "title" : "Offline mode",
          "turns" : [ { "answer" : "Documents and the index.", "createdAt" : "2026-11-01T10:05:00Z", "followUps" : ["How do conflicts resolve?"], "id" : 1, "question" : "Which data?" } ],
          "updatedAt" : "2026-11-01T10:05:00Z"
        }
        """, to: legacy)
        StoreFixture.write("{ \"slug\": \"broken\", \"turns\": [", to: damaged)
        StoreFixture.write(newerText, to: newer)
    }

    private static func unreadableFilesAreReported(_ store: DiscussionStore, legacy: URL, damaged: URL, newer: (url: URL, text: String)) {
        let loaded = store.discussions.first { $0.slug == "offline" }
        check(store.discussions.count == 1 && loaded?.title == "Offline mode" && loaded?.turns.first?.answer == "Documents and the index."
              && loaded?.items.first?.text == "Documents only" && loaded?.scope == "Sources/Sync", "legacy file: the discussion loads intact")
        check(StoreFixture.envelope(legacy) == nil, "legacy file: it is left as written until a change is saved")
        check(store.lastError?.contains("\"broken\"") == true && store.lastError?.contains("\"future\"") == true && store.lastError?.contains("newer") == true,
              "unreadable files: the problems are shown, one per file")
        check(StoreFixture.bytes(damaged) == Data("{ \"slug\": \"broken\", \"turns\": [".utf8) && StoreFixture.bytes(newer.url) == Data(newer.text.utf8),
              "unreadable files: loading leaves them as they are")
    }

    private static func aChangeWritesTheEnvelope(_ store: DiscussionStore, root: URL, legacy: URL, damaged: URL) {
        store.rename("offline", to: "Offline mode, renamed")
        check(StoreFixture.envelope(legacy)?.schema == 1 && StoreFixture.backups(of: legacy).isEmpty, "legacy file: the next change writes the envelope, with no backup")
        let again = DiscussionStore()
        again.setRoot(root)
        check(again.discussions.first?.title == "Offline mode, renamed" && again.discussions.first?.turns.count == 1, "legacy file: the envelope reloads")

        check(store.create(title: "Broken") == "broken-2" && store.create(title: "Future") == "future-2",
              "unreadable files: a new discussion never takes the folder of one that cannot be read")
        check(StoreFixture.bytes(damaged) == Data("{ \"slug\": \"broken\", \"turns\": [".utf8) && StoreFixture.backups(of: damaged).isEmpty, "unreadable files: still untouched")
    }

    static func itemsOfADiscussion() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("discussion-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiscussionStore()
        check(store.create(title: "Offline mode") == nil, "no project, no discussion")
        store.setRoot(root)
        check(store.create(title: "   ") == nil, "an empty title is refused")
        let slug = store.create(title: "Offline mode for the editor!")
        check(slug == "offline-mode-for-the-editor", "slug from the title: \(String(describing: slug))")
        check(store.create(title: "Offline mode for the editor") == "offline-mode-for-the-editor-2", "slugs stay unique")
        answersBecomeTurns(store, slug: slug!)
        itemsMoveAndAreEdited(store, slug: slug!)
        savedDiscussionsAreReadAndDeleted(store, root: root, slug: slug!)
        aLongDiscussionKeepsItsNewestTurns()
    }

    private static func answersBecomeTurns(_ store: DiscussionStore, slug: String) {
        let turn = store.addTurn(slug, question: "Which data must work offline?", reply: DiscussionPrompt.Answer(
            answer: "Documents and the index.", decisions: ["Documents only", "documents only", "  "],
            openQuestions: ["Sync back when online?"], followUps: ["How do conflicts resolve?"]))
        check(turn?.id == 1, "first turn is 1")
        let discussion = store.discussions.first { $0.slug == slug }!
        check(discussion.items(.decision).count == 1 && discussion.items(.question).count == 1, "decisions are deduplicated, blanks dropped")
        let note = try? String(contentsOf: store.noteURL(slug, turn: 1)!, encoding: .utf8)
        check(note?.hasPrefix("# Which data must work offline?") == true && note?.contains("- How do conflicts resolve?") == true, "the answer is a note with the follow-ups")
        check(store.addTurn(slug, question: "Q2", reply: DiscussionPrompt.Answer(answer: "A2", decisions: [], openQuestions: []))?.id == 2, "turns count up")
    }

    private static func itemsMoveAndAreEdited(_ store: DiscussionStore, slug: String) {
        let decisionID = store.discussions.first { $0.slug == slug }!.items(.question)[0].id
        store.move(slug, item: decisionID, to: .decision)
        store.edit(slug, item: decisionID, text: "Sync back when online: yes")
        store.addItem(slug, kind: .rejected, text: "Full database copy")
        let edited = store.discussions.first { $0.slug == slug }!
        check(edited.items(.decision).count == 2 && edited.items(.rejected).count == 1 && edited.items(.question).isEmpty, "items move between kinds and can be added")
        check(edited.items.first { $0.id == decisionID }?.text == "Sync back when online: yes", "an item can be edited")
        store.remove(slug, item: decisionID)
        check(store.discussions.first { $0.slug == slug }!.items.count == 2, "an item can be removed")

        let context = store.discussions.first { $0.slug == slug }!.context()
        check(context.contains("Q1: Which data must work offline?") && context.contains("## Decided") && context.contains("Full database copy"), "the context lists answers, decisions and rejected options")
        check(Discussion(slug: "x", title: "x", createdAt: Date(), updatedAt: Date()).context() == "(nothing discussed yet)", "an empty discussion says so")
    }

    private static func savedDiscussionsAreReadAndDeleted(_ store: DiscussionStore, root: URL, slug: String) {
        let again = DiscussionStore()
        again.setRoot(root)
        check(again.discussions.count == 2 && again.discussions.first { $0.slug == slug }?.turns.count == 2, "a second store reads what was saved")
        check(String(data: (try? Data(contentsOf: again.folder(slug)!.appendingPathComponent("discussion.json"))) ?? Data(), encoding: .utf8)?.contains("Documents and the index.") == true, "the file holds the answer")

        store.delete(slug)
        check(!FileManager.default.fileExists(atPath: store.folder(slug)!.path) && store.discussions.count == 1, "delete removes the folder")
    }

    private static func aLongDiscussionKeepsItsNewestTurns() {
        var long = Discussion(slug: "l", title: "l", createdAt: Date(), updatedAt: Date())
        for n in 1...10 { long.turns.append(DiscussionTurn(id: n, question: "q\(n)", answer: String(repeating: "x", count: 6_000), createdAt: Date())) }
        check(long.context(answerBudget: 12_000).count < 14_500 && long.context().contains("Q10:"), "a long discussion keeps the newest turns inside the budget")
    }
}
