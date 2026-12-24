import Foundation
@testable import MarkView

/// The structured answers of review rounds: the first run, and one run per file of a sweep.
extension PrototypeAssistantFixture {
    static func reviseAnswer(_ request: Request, variant: String) async throws -> [String: Any] {
        // A request for many files (BUG-051): the first run lists them; one run per file follows.
        if request.label.hasPrefix("prototype:revise:") {
            return try await fileRevision(request, variant: variant)
        }
        guard request.label == "prototype:revise" else { throw try unexpectedRequest() }
        if variant.hasPrefix("sweep") { return sweepListing() }
        if variant == "explain" {
            return ["summary": "The prototype is already in English.", "screens": [], "files": [], "edits": [], "delete": [], "remaining": []]
        }
        if variant == "silent" {
            return ["summary": "  ", "screens": [], "files": [], "edits": [], "delete": [], "remaining": []]
        }
        return ["summary": "Updated", "screens": ["Home"], "files": [], "delete": [],
                  "edits": [["path": "index.html", "find": variant == "runtime" ? "<title>Fixture</title>" : "Fixture title",
                             "replace": variant == "runtime" ? "<title>Revised fixture</title>" : "Revised fixture"]]]
    }

    private static func sweepListing() -> [String: Any] {
        // Repeats, a path with the prototype folder, a file that does not exist and one outside the site are listed too.
        let site = "docs/prototypes/fixture/site/"
        return ["summary": "Listed the files.", "screens": [], "files": [], "edits": [], "delete": [],
                  "remaining": ["index.html", "app.js", "app.js", "data.js", "styles.css", site + "screens/home.js",
                                "screens/ghost.js", "../outside.js"]]
    }

    private static func fileRevision(_ request: Request, variant: String) async throws -> [String: Any] {
        let path = String(request.label.dropFirst("prototype:revise:".count))
        if variant == "sweep-all-fail" { throw try failure("fixture: the run for \(path) failed") }
        if variant == "sweep-slow" { try await Task.sleep(nanoseconds: 3_000_000_000) }
        func answer(edits: [[String: String]] = [], delete: [String] = []) -> [String: Any] {
            ["summary": "Revised \(path)", "screens": [], "files": [], "edits": edits, "delete": delete, "remaining": []]
        }
        switch path {
        case "index.html":
            return answer(edits: [["path": "index.html", "find": "Fixture title", "replace": "Titre du fixture"]])
        case "data.js":
            // The first answer does not match the file; the retry carries the reason and is right.
            let retry = request.prompt.contains("could not be applied")
            return answer(edits: [["path": "data.js", "find": retry ? "window.DB = {}" : "window.DBB = {}", "replace": "window.DB = { ok: 1 }"]])
        case "styles.css":
            // A run owns its file: the edit of another file and the delete are not applied.
            return answer(edits: [["path": "styles.css", "find": "black", "replace": "navy"],
                                    ["path": "index.html", "find": "Fixture title", "replace": "WRONG"]], delete: ["app.js"])
        case "screens/home.js":
            throw try failure("fixture: home cannot be revised")
        default:
            return answer()
        }
    }
}
