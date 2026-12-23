import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapControllerSuite {
    func checkWriterBasics(_ env: Env) {
        check(env.controller.text(of: env.map) == read(env.map), "with no tab the map's text is the disk's")
        let added = env.controller.update(env.map) { _ = try $0.addChild(parent: "n1", title: "Sessions") }
        var text = ""
        if case .done(let done) = added { text = done }
        check(text == read(env.map) && parsed(text)?.nodes.contains { $0.title == "Sessions" } == true, "a change is written to the file at once and reported as done")
        check(env.window.events.isEmpty, "with no tab open no tab is told anything")

        env.window.tabs = [.init(url: env.map, text: read(env.map), modified: false)]
        _ = env.controller.update(env.map) { _ = try $0.addChild(parent: "n1", title: "Tokens") }
        check(env.window.tab(env.map)?.text == read(env.map) && env.window.tab(env.map)?.modified == false && env.window.events == ["saved"],
              "the tab that holds the map takes the new text as saved")
    }

    func checkWriterExternalEdits(_ env: Env) {
        // A tab behind the disk (another editor saved less than two seconds ago): the change goes onto the disk text.
        var external = parsed(read(env.map))!
        _ = try? external.addChild(parent: "n1", title: "Saved elsewhere")
        write(external.markdown(), to: env.map)
        _ = env.controller.update(env.map) { _ = try $0.addChild(parent: "n1", title: "After external") }
        let titles = parsed(read(env.map))?.nodes.map(\.title) ?? []
        check(titles.contains("Saved elsewhere") && titles.contains("After external"), "a tab behind the disk never overwrites what another editor saved")

        // A tab with unsaved edits: the change goes onto the text of the tab.
        var edited = parsed(read(env.map))!
        _ = try? edited.addChild(parent: "n1", title: "Typed in the editor")
        env.window.tabs[0].text = edited.markdown()
        env.window.tabs[0].modified = true
        check(env.controller.text(of: env.map) == edited.markdown(), "a tab with unsaved edits is the map's text")
        _ = env.controller.update(env.map) { _ = try $0.addChild(parent: "n1", title: "Then by the AI") }
        let merged = parsed(read(env.map))?.nodes.map(\.title) ?? []
        check(merged.contains("Typed in the editor") && merged.contains("Then by the AI") && env.window.tab(env.map)?.modified == false,
              "a change keeps what was typed in the tab, and the map is then saved")
    }

    func checkWriterRefusals(_ env: Env) {
        let before = read(env.map)
        let tabBefore = env.window.tab(env.map)?.text
        if case .rejected(let reason) = env.controller.update(env.map, { _ = try $0.delete(id: "no-such-node") }) {
            check(!reason.isEmpty && read(env.map) == before && env.window.tab(env.map)?.text == tabBefore, "a refused change names the reason and leaves the file and the tab as they were")
        } else {
            check(false, "a refused change is reported as rejected")
        }
        let eventsBefore = env.window.events.count
        if case .done(let same) = env.controller.update(env.map, { _ in }) {
            check(same == before && read(env.map) == before && env.window.events.count == eventsBefore, "a change that changes nothing writes nothing")
        } else {
            check(false, "a no-op change is done")
        }
        if case .unreadable = env.controller.update(sandbox.appendingPathComponent("missing.md"), { _ in }) {
            check(true, "a map file that is gone is unreadable")
        } else {
            check(false, "a map file that is gone is unreadable")
        }
        let notAMap = env.project.appendingPathComponent("notes-only.md")
        write("just text\n", to: notAMap)
        if case .unreadable(let why) = env.controller.update(notAMap, { _ in }) {
            check(!why.isEmpty && read(notAMap) == "just text\n", "a file that is not a map is unreadable and untouched")
        } else {
            check(false, "a file that is not a map is unreadable")
        }
    }

    func checkPageDispatch(_ env: Env, documentID: UUID) {
        check(env.controller.handleAction("snapshot", payload: [:], documentID: UUID()) == nil, "an action for a tab that is closed is dropped")
        check(env.controller.handleAction("no-such-action", payload: [:], documentID: documentID) == nil, "an unknown action is dropped")
        check(env.window.events.contains("watch"), "an action asks the window to watch the open files for outside edits")

        let first = env.controller.handleAction("snapshot", payload: [:], documentID: documentID)
        let shot = snapshot(first)
        check(shot["ok"] as? Bool == true && (shot["nodes"] as? [[String: Any]])?.count == 1 && first?.content == read(env.map)
              && (shot["markdown"] as? String) == read(env.map),
              "the snapshot carries the nodes and the text of the tab for the Source view")
    }

    func checkPageEdits(_ env: Env, documentID: UUID) -> String {
        let added = snapshot(env.controller.handleAction("addChild", payload: ["parent": "n1", "title": "Sessions"], documentID: documentID))
        let createdID = added["created"] as? String ?? ""
        check(!createdID.isEmpty && parsed(read(env.map))?.node(createdID)?.title == "Sessions", "Add child writes the node and tells the page which one to select")

        let updated = snapshot(env.controller.handleAction("update", payload: ["id": createdID, "tags": ["auth"], "description": "How sessions end."], documentID: documentID))
        let node = parsed(read(env.map))?.node(createdID)
        check(node?.tags == ["auth"] && node?.description == "How sessions end." && updated["notice"] as? String == "", "Update sets what the page sends and leaves the rest")

        let badPosition = snapshot(env.controller.handleAction("moveVisual", payload: ["id": createdID, "x": "left", "y": 1], documentID: documentID))
        check(badPosition["notice"] as? String == "That position is not valid.", "a position that is not a number is refused at the boundary")
        _ = env.controller.handleAction("moveVisual", payload: ["id": createdID, "x": 120, "y": 80], documentID: documentID)
        check(parsed(read(env.map))?.node(createdID)?.x == 120 && parsed(read(env.map))?.node(createdID)?.y == 80, "a position is stored on the node")

        _ = env.controller.handleAction("addChild", payload: ["parent": "n1", "title": "Tokens"], documentID: documentID)
        let tokens = parsed(read(env.map))?.nodes.first { $0.title == "Tokens" }?.id ?? ""
        let linked = snapshot(env.controller.handleAction("link", payload: ["from": createdID, "to": tokens], documentID: documentID))
        check((linked["links"] as? [[String: Any]])?.count == 1, "Link adds a connection to the snapshot")
        let unlinked = snapshot(env.controller.handleAction("unlink", payload: ["from": createdID, "to": tokens], documentID: documentID))
        check((unlinked["links"] as? [[String: Any]])?.isEmpty == true, "Unlink removes it")
        _ = env.controller.handleAction("move", payload: ["id": tokens, "parent": createdID], documentID: documentID)
        check(parsed(read(env.map))?.node(tokens)?.parent == createdID, "Move makes a node the child of the one the arrow ends on")
        let refused = snapshot(env.controller.handleAction("delete", payload: ["id": "nope"], documentID: documentID))
        check(!(refused["notice"] as? String ?? "").isEmpty, "a refused action shows its reason as the notice")
        _ = env.controller.handleAction("delete", payload: ["id": tokens], documentID: documentID)
        check(parsed(read(env.map))?.node(tokens) == nil, "Delete removes the node")
        check(env.window.tab(env.map)?.text == read(env.map) && env.window.tab(env.map)?.modified == false, "the tab holds the map as the actions left it")
        return createdID
    }

    func checkPageRefusals(_ env: Env, documentID: UUID, createdID: String) {
        // Actions that would start an assistant refuse first, and start nothing.
        let nothing = { env.controller.jobs.jobs.isEmpty && env.tasks.activeCount == 0 }
        let noNote = snapshot(env.controller.handleAction("correct", payload: ["id": createdID, "note": "  "], documentID: documentID))
        check(noNote["notice"] as? String == "Say what is wrong with this node." && nothing(), "Correct without a note starts no job")
        let badExport = snapshot(env.controller.handleAction("export", payload: ["kind": "docx"], documentID: documentID))
        check(badExport["notice"] as? String == "Choose Markdown report or PDF." && nothing(), "an export that is not Markdown or PDF starts no job")
        let gone = snapshot(env.controller.handleAction("develop", payload: ["id": "n99", "direction": ""], documentID: documentID))
        check(gone["notice"] as? String == "That node no longer exists." && nothing(), "Expand topic on a node that is gone starts no job")
        let noLanguage = snapshot(env.controller.handleAction("translate", payload: ["language": " ", "mode": "copy"], documentID: documentID))
        check(noLanguage["notice"] as? String == "Choose a language." && nothing(), "Translate without a language starts no job")
    }

    func checkPageSources(_ env: Env, documentID: UUID, createdID: String) {
        // Sources of findings.
        let traversal = snapshot(env.controller.handleAction("open", payload: ["source": "../outside.txt"], documentID: documentID))
        check(traversal["notice"] as? String == "Only files inside the project can be opened." && env.window.opened.isEmpty, "a source outside the project is not opened")
        let absolute = snapshot(env.controller.handleAction("open", payload: ["source": "/etc/hosts"], documentID: documentID))
        check(absolute["notice"] as? String == "Only files inside the project can be opened." && env.window.opened.isEmpty, "an absolute source path is not opened")
        let missing = snapshot(env.controller.handleAction("open", payload: ["source": "docs/missing.md"], documentID: documentID))
        check((missing["notice"] as? String ?? "").contains("does not exist in the project") && env.window.opened.isEmpty, "a source that is not a file says so")
        let badWeb = snapshot(env.controller.handleAction("open", payload: ["source": "http://not a url"], documentID: documentID))
        check(badWeb["notice"] as? String == "That web address is not valid.", "a web address that is not valid is refused")
        let okay = snapshot(env.controller.handleAction("open", payload: ["source": "docs/notes.md:2-4"], documentID: documentID))
        check(okay["notice"] as? String == "" && env.window.opened.count == 1 && env.window.opened[0].url.lastPathComponent == "notes.md"
              && env.window.opened[0].line == 2 && env.window.opened[0].endLine == 4, "a project file with a line range opens at that range")
    }
}
