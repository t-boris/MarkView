import Foundation

/// Research maps (feature mind-map, DEC-006, DEC-007, DEC-009): the Markdown format of a map, its
/// parsing that tolerates edits made in a text editor, and every rule of the map (cascade delete,
/// duplicate connections, recursive layout; in the other `ResearchMap*.swift` files of the model). The map view in the
/// editor page only draws a snapshot of this model and sends operations; nothing else implements
/// the format. Pure (Foundation, FrontMatter and ResearchDocument), so `tools/tests` can compile it alone.
///
/// File layout: front matter (`type: research-map`, id, title, question, created, status, incomplete,
/// targets, attachments, web_queries), `# title`, `## Question`, `## Map` (nested list of
/// `[Title](#id)`), `## Connections` (`[A](#id) ↔ [B](#id)`), `## Nodes` (one `### Title {#id}` section
/// per node: property list, description, `#### Evidence`). Sections the app does not know are kept.
struct ResearchMap: Equatable {
    // MARK: Types

    enum Status: String {
        case researching, complete, incomplete
    }

    typealias Label = ResearchDocument.Label

    struct Evidence: Equatable {
        var label: Label
        var text: String
        /// A repository path (`path` or `path:line`), a URL, or empty.
        var source: String
    }

    struct Node: Equatable {
        var id: String
        /// Empty for the root.
        var parent: String
        var title: String
        var tags: [String] = []
        /// `#rrggbb` or empty.
        var color = ""
        /// A built-in icon id (`ResearchMap.iconIDs`), one emoji, or empty (REQ-008, DEC-011).
        var icon = ""
        /// A picture shown small beside the icon: a path inside the project (relative to the map file, no `..`) or an
        /// `https` address; empty for none (REQ-017, DEC-018).
        var image = ""
        /// The badge shown before the title, 1 to `numberLimit`: step order, phase number (REQ-008).
        var number: Int?
        /// A shape id from `ResearchMap.shapes`, or empty for the default rounded rectangle (REQ-009, DEC-012).
        var shape = ""
        /// Minimum width and height in map pixels (`widthRange`, `heightRange`); nil means automatic (REQ-009, DEC-012).
        var width: Int?
        var height: Int?
        /// "diagram" or "image": the card shows the first Mermaid block or Markdown image of the description instead of the
        /// title; empty for a text node (REQ-012, DEC-013).
        var visual = ""
        /// Markdown source of the description.
        var description = ""
        /// The node's own layout preset id, or empty (inherits).
        var layout = ""
        /// Manual position (centre, absolute map coordinates).
        var x: Int?
        var y: Int?
        var evidence: [Evidence] = []
    }

    struct Link: Equatable {
        var from: String
        var to: String
    }

    /// An operation the map refuses; the message is shown to the person as it is.
    struct Rejection: Error, Equatable {
        var message: String
    }

    /// A node the AI proposes (see `ResearchMapRun`).
    struct Draft {
        var title: String
        var description = ""
        var tags: [String] = []
        var evidence: [Evidence] = []
        /// Only set when the order of the nodes matters (steps, phases).
        var number: Int?
    }

    // MARK: Fields

    /// Front matter as read, so keys the app does not know survive a rewrite.
    var front = FrontMatter()
    var id = ""
    var created = ""
    var question = ""
    var status = Status.researching
    /// Why the research stopped (only while `status` is `.incomplete`).
    var incompleteReason = ""
    var targets: [String] = []
    var attachments: [String] = []
    var webQueries: [String] = []
    /// Outline (pre-)order, the root first. Children of a node keep their relative order.
    var nodes: [Node] = []
    var links: [Link] = []
    /// `##` sections the app does not know, verbatim (heading line included), in file order.
    var extraSections: [String] = []

    /// Equal when the map says the same; the front matter's unknown keys and order do not count.
    static func == (a: ResearchMap, b: ResearchMap) -> Bool {
        a.id == b.id && a.created == b.created && a.question == b.question && a.status == b.status
            && a.incompleteReason == b.incompleteReason && a.targets == b.targets && a.attachments == b.attachments
            && a.webQueries == b.webQueries && a.nodes == b.nodes && a.links == b.links && a.extraSections == b.extraSections
    }

    // MARK: Detection

    static func isMap(_ text: String) -> Bool {
        FrontMatter.split(text).0.string("type") == "research-map"
    }

    /// A new map: one root node named after the question, research running.
    static func new(id: String, question: String, created: String, targets: [String], attachments: [String]) -> ResearchMap {
        var map = ResearchMap()
        map.id = id
        map.created = created
        map.question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        map.targets = targets
        map.attachments = attachments
        map.nodes = [Node(id: "n1", parent: "", title: clean(title: firstLine(map.question)))]
        if map.nodes[0].title.isEmpty { map.nodes[0].title = "Research" }
        return map
    }

    // MARK: Queries

    var root: Node? { nodes.first }
    var title: String { root?.title ?? "" }

    func node(_ id: String) -> Node? { nodes.first { $0.id == id } }

    func index(of id: String) -> Int? { nodes.firstIndex { $0.id == id } }

    func children(of id: String) -> [Node] { nodes.filter { $0.parent == id } }

    /// Ids of every descendant of `id`, in outline order.
    func descendants(of id: String) -> [String] {
        var found = Set([id])
        var result: [String] = []
        for node in nodes where found.contains(node.parent) && !found.contains(node.id) {
            found.insert(node.id)
            result.append(node.id)
        }
        return result
    }

    /// Levels below the root (the root is 0).
    func depth(of id: String) -> Int {
        var depth = 0
        var current = node(id)
        while let node = current, !node.parent.isEmpty, depth <= nodes.count {
            depth += 1
            current = self.node(node.parent)
        }
        return depth
    }

    /// Whether `id` is `ancestor` or lies under it.
    func isInSubtree(_ id: String, of ancestor: String) -> Bool {
        id == ancestor || descendants(of: ancestor).contains(id)
    }

    func hasLink(_ a: String, _ b: String) -> Bool {
        links.contains { ($0.from == a && $0.to == b) || ($0.from == b && $0.to == a) }
    }

    /// `n<highest number + 1>`.
    func nextID() -> String {
        var highest = 0
        for node in nodes {
            if node.id.hasPrefix("n"), let number = Int(node.id.dropFirst()) { highest = max(highest, number) }
        }
        return "n\(highest + 1)"
    }
}
