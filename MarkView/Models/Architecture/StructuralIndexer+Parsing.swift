import Foundation

extension StructuralIndexer {
    struct ParsedSymbol {
        let id: String
        let moduleId: String
        let documentId: String
        let name: String
        let kind: String
        let lineStart: Int?
        let lineEnd: Int?
        let context: String?
    }
    struct ParsedRelation {
        let id: String
        let sourceId: String
        let targetId: String
        let type: String
        let sourceDoc: String
        let evidence: String
    }
    struct ParsedDoc {
        let docId: String
        let moduleId: String
        let filePath: String
        let contentHash: String
        let content: String
        let mtime: Int?
        let symbols: [ParsedSymbol]
        let relations: [ParsedRelation]
        let ftsTitle: String
    }

    /// The symbols and relations of one Markdown file: its headings, links and fenced code blocks.
    struct MarkdownStructureParser {
        let docId: String
        let moduleId: String
        let url: URL
        let root: URL
        private(set) var symbols: [ParsedSymbol] = []
        private(set) var relations: [ParsedRelation] = []
        private var headingStack: [String] = []

        private static let linkExpression = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)]+)\)"#)

        init(docId: String, moduleId: String, url: URL, root: URL) {
            self.docId = docId
            self.moduleId = moduleId
            self.url = url
            self.root = root
        }

        mutating func parse(_ content: String) {
            for (index, line) in content.components(separatedBy: "\n").enumerated() {
                parseHeading(line, number: index + 1)
                parseLinks(line, number: index + 1)
                parseCodeFence(line, number: index + 1)
            }
        }

        private mutating func parseHeading(_ line: String, number: Int) {
            guard line.range(of: #"^(#{1,6})\s+(.+)"#, options: .regularExpression) != nil else { return }
            let level = line.prefix(while: { $0 == "#" }).count
            let text = String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces)
            while headingStack.count >= level { headingStack.removeLast() }
            headingStack.append(text)
            let symId = "sym_h_\(StructuralIndexer.fnv1a("\(docId):\(number):\(text)"))"
            symbols.append(ParsedSymbol(id: symId, moduleId: moduleId, documentId: docId,
                                        name: text, kind: "heading", lineStart: number, lineEnd: number,
                                        context: headingStack.joined(separator: " > ")))
        }

        private mutating func parseLinks(_ line: String, number: Int) {
            guard let expression = Self.linkExpression else { return }
            let nsLine = line as NSString
            let matches = expression.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            for match in matches where match.numberOfRanges >= 3 {
                addLink(text: nsLine.substring(with: match.range(at: 1)), target: nsLine.substring(with: match.range(at: 2)),
                        number: number)
            }
        }

        private mutating func addLink(text: String, target: String, number: Int) {
            if target.hasPrefix("http") || target.hasPrefix("#") || target.hasPrefix("mailto:") { return }
            let targetURL = URL(fileURLWithPath: target, relativeTo: url.deletingLastPathComponent())
            let targetId = SemanticDatabase.documentId(for: targetURL, root: root)
            let relId = "rel_\(StructuralIndexer.fnv1a("\(docId)→\(targetId)"))"
            relations.append(ParsedRelation(id: relId, sourceId: docId, targetId: targetId,
                                            type: "links_to", sourceDoc: docId, evidence: text))
            let symId = "sym_l_\(StructuralIndexer.fnv1a("\(docId):\(number):\(target)"))"
            symbols.append(ParsedSymbol(id: symId, moduleId: moduleId, documentId: docId,
                                        name: text, kind: "link", lineStart: number, lineEnd: number,
                                        context: target))
        }

        private mutating func parseCodeFence(_ line: String, number: Int) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("```") else { return }
            let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            guard !language.isEmpty, !language.hasPrefix("```") else { return }
            let symId = "sym_c_\(StructuralIndexer.fnv1a("\(docId):\(number)"))"
            symbols.append(ParsedSymbol(id: symId, moduleId: moduleId, documentId: docId,
                                        name: language, kind: "code_block", lineStart: number, lineEnd: nil, context: nil))
        }
    }
}
