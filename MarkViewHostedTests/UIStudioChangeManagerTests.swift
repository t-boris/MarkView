import MarkViewCore
import XCTest
@testable import MarkView

/// The change manager: plan, write and undo of the assistant's edits, without losing anyone else's.
extension UIStudioLifetimeHostTests {
    @MainActor func testChangeManager() async throws {
        let checks = try ChangeManagerChecks(self)
        defer { checks.cleanUp() }
        let (rev1, snapshot) = await checks.revision()
        await checks.planAndUndo(snapshot)
        await checks.manualChange()
        await checks.unsavedBuffer(since: rev1)
        await checks.searchText(since: rev1)
        checks.refusedPaths()
        checks.atomicWrites()
        await checks.createdFile()
    }
}

@MainActor
private final class ChangeManagerChecks: StudioAssertionChecking {
    let fm = FileManager.default
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mv-studio-changes-" + UUID().uuidString, isDirectory: true)
    lazy var repo: URL = tmp.appendingPathComponent("app")

    init(_ test: UIStudioLifetimeHostTests) throws {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try fm.createDirectory(at: repo.appendingPathComponent("src"), withIntermediateDirectories: true)
        let card = """
        export function Card({ title }) {
          return (
            <div className="card" style={{ padding: 8 }}>
              <h3>{title}</h3>
            </div>
          );
        }

        export const footer = 'Made with care';
        """
        try card.write(to: repo.appendingPathComponent("src/Card.jsx"), atomically: true, encoding: .utf8)
        try "body { margin: 0; }\n".write(to: repo.appendingPathComponent("src/app.css"), atomically: true, encoding: .utf8)
        test.shell("git init -q && git add -A && git -c user.email=t@e -c user.name=t commit -qm init", in: repo)
    }

    func cleanUp() {
        try? fm.removeItem(at: tmp)
    }

    private func read(_ path: String) -> String { (try? String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)) ?? "<missing>" }

    func revision() async -> (StudioRevision, StudioWorkingSnapshot) {
        let (rev1, snapshot) = await StudioRevisionProbe.compute(root: repo)
        check("revision of a clean tree names the commit", rev1.head != nil && rev1.changedFiles == 0)
        return (rev1, snapshot)
    }

    func planAndUndo(_ snapshot: StudioWorkingSnapshot) async {
        do {
            let changes = try await plannedEdits(snapshot)
            try await writtenEdits(changes)
            try await undoKeepingLaterEdits(changes[0])
            await overlappingUndo(changes[0])
        } catch { check("plan and write", false, "\(error)") }
    }

    private func plannedEdits(_ snapshot: StudioWorkingSnapshot) async throws -> [StudioFileChange] {
        let edits = [StudioEdit(path: "src/Card.jsx", search: "style={{ padding: 8 }}", replace: "style={{ padding: 16 }}"),
                     StudioEdit(path: "src/Card.jsx", search: "<h3>{title}</h3>", replace: "<h3 className=\"title\">{title}</h3>")]
        let changes = try await StudioChanges.plan(edits, snapshot: snapshot)
        check("plan combines edits of one file", changes.count == 1 && changes[0].after?.contains("padding: 16") == true && changes[0].after?.contains("className=\"title\"") == true)
        return changes
    }

    private func writtenEdits(_ changes: [StudioFileChange]) async throws {
        try StudioChanges.write(changes, root: repo)
        check("AC-12 the source file changed on disk", read("src/Card.jsx").contains("padding: 16"))
        let patch = await StudioChanges.unifiedDiff(changes)
        check("the patch is a unified diff of the change", patch.contains("--- a/src/Card.jsx") && patch.contains("+    <div className=\"card\" style={{ padding: 16 }}>"), patch)
    }

    private func undoKeepingLaterEdits(_ change: StudioFileChange) async throws {
        // AC-14: an independent later edit survives the undo of the AI change.
        let independent = read("src/Card.jsx").replacingOccurrences(of: "Made with care", with: "Made with love")
        try! independent.write(to: repo.appendingPathComponent("src/Card.jsx"), atomically: true, encoding: .utf8)
        let undo = await StudioChanges.undoPlan(change, root: repo)
        if case .clean(_, let text) = undo {
            check("AC-14 undo removes the AI change", text?.contains("padding: 8") == true && text?.contains("<h3>{title}</h3>") == true)
            check("AC-14 undo keeps the independent edit", text?.contains("Made with love") == true)
        } else { check("AC-14 undo is clean", false, "\(undo)") }
    }

    private func overlappingUndo(_ change: StudioFileChange) async {
        // An overlapping later edit becomes a conflict, not a rollback.
        let overlapping = read("src/Card.jsx").replacingOccurrences(of: "padding: 16", with: "padding: 24")
        try! overlapping.write(to: repo.appendingPathComponent("src/Card.jsx"), atomically: true, encoding: .utf8)
        if case .conflict(_, let merged, let hunks) = await StudioChanges.undoPlan(change, root: repo) {
            check("an overlapping edit makes the undo a conflict with markers", hunks >= 1 && merged.contains("<<<<<<<"))
        } else { check("overlapping undo conflicts", false) }
        check("the conflict wrote nothing", read("src/Card.jsx").contains("padding: 24"))
    }

    func manualChange() async {
        // AC-13: a file changed by hand while the assistant worked is a conflict; the hand edit is kept.
        let (_, start) = await StudioRevisionProbe.compute(root: repo)
        try! "body { margin: 4px; }\n".write(to: repo.appendingPathComponent("src/app.css"), atomically: true, encoding: .utf8)
        do {
            _ = try await StudioChanges.plan([StudioEdit(path: "src/app.css", search: "margin: 4px", replace: "margin: 0")], snapshot: start)
            check("AC-13 a concurrent manual change is detected", false)
        } catch StudioChangeError.conflict(let paths) {
            check("AC-13 a concurrent manual change is detected", paths == ["src/app.css"])
            check("AC-13 the manual change is not lost", read("src/app.css").contains("margin: 4px"))
        } catch { check("AC-13 conflict", false, "\(error)") }
    }

    func unsavedBuffer(since rev1: StudioRevision) async {
        // An unsaved editor buffer counts as a change (applied editor buffers, EDIT-05).
        let (rev2, withBuffer) = await StudioRevisionProbe.compute(root: repo, editorBuffers: ["src/app.css": "body {}"])
        check("unsaved editor buffers change the revision", rev2.editorBuffers == 1 && rev2.id != rev1.id)
        do {
            _ = try await StudioChanges.plan([StudioEdit(path: "src/app.css", search: "margin: 4px", replace: "margin: 1px")], snapshot: withBuffer)
            check("an unsaved buffer is a conflict", false)
        } catch StudioChangeError.conflict { check("an unsaved buffer is a conflict", true) } catch { check("unsaved buffer", false, "\(error)") }
    }

    func searchText(since rev1: StudioRevision) async {
        let (rev3, fresh) = await StudioRevisionProbe.compute(root: repo)
        check("uncommitted changes are part of the revision", rev3.changedFiles >= 1 && rev3.id != rev1.id)
        do {
            _ = try await StudioChanges.plan([StudioEdit(path: "src/app.css", search: "nothing like this", replace: "x")], snapshot: fresh)
            check("missing search text fails", false)
        } catch StudioChangeError.notFound { check("missing search text fails", true) } catch { check("missing search", false, "\(error)") }
        do {
            _ = try await StudioChanges.plan([StudioEdit(path: "src/app.css", search: " ", replace: "  ")], snapshot: fresh)
            check("ambiguous search text fails", false)
        } catch StudioChangeError.ambiguous { check("ambiguous search text fails", true) } catch { check("ambiguous search", false, "\(error)") }
    }

    func refusedPaths() {
        for bad in ["../outside.css", "/etc/hosts", "node_modules/x/index.js", ".git/config", ".markview/studio/environment.json", "src/logo.png"] {
            check("path refused: \(bad)", StudioChanges.validatedURL(bad, root: repo) == nil)
        }
        try? fm.createSymbolicLink(at: repo.appendingPathComponent("link"), withDestinationURL: tmp)
        check("a symlink leading outside the project is refused", StudioChanges.validatedURL("link/escape.css", root: repo) == nil)
        check("a new file inside src is allowed", StudioChanges.validatedURL("src/new/Badge.css", root: repo) != nil)
    }

    func atomicWrites() {
        // Atomic writes: a failing file puts the earlier ones back.
        let good = StudioFileChange(path: "src/app.css", before: read("src/app.css"), after: "body { color: red; }\n")
        let failing = StudioFileChange(path: "../x.css", before: nil, after: "x")
        do { try StudioChanges.write([good, failing], root: repo); check("a failing write throws", false) } catch {
            check("a failing write puts earlier files back", read("src/app.css") == good.before)
        }
    }

    func createdFile() async {
        // A created file: undo removes it only while it is unchanged.
        let createdFile = StudioFileChange(path: "src/Badge.css", before: nil, after: ".badge {}\n")
        try? StudioChanges.write([createdFile], root: repo)
        if case .clean(_, let text) = await StudioChanges.undoPlan(createdFile, root: repo) { check("undo of a created file removes it", text == nil) } else { check("undo created", false) }
    }
}
