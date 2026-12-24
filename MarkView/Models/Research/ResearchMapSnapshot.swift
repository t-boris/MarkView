import Foundation

// MARK: - Snapshot for the map view

extension ResearchMap {
    /// What the page needs to draw the map (DEC-009). `job` is the running AI job, if any.
    struct JobInfo: Equatable {
        var kind: String
        var label: String
        var step: String
        var startedAt: Double
    }

    func snapshot(job: JobInfo? = nil, created createdID: String = "", notice: String = "") -> [String: Any] {
        [
            "ok": true,
            "problem": "",
            "id": id,
            "title": title,
            "question": question,
            "status": status.rawValue,
            "incomplete": incompleteReason,
            "job": job.map { ["kind": $0.kind, "label": $0.label, "step": $0.step, "startedAt": $0.startedAt] as [String: Any] } ?? NSNull(),
            "webQueries": webQueries,
            "nodes": nodes.map { node -> [String: Any] in
                [
                    "id": node.id, "parent": node.parent, "title": node.title, "tags": node.tags, "color": node.color,
                    "icon": node.icon, "image": node.image, "number": node.number.map { $0 as Any } ?? NSNull(),
                    "shape": node.shape, "width": node.width.map { $0 as Any } ?? NSNull(),
                    "height": node.height.map { $0 as Any } ?? NSNull(), "visual": node.visual,
                    "description": node.description, "layout": node.layout,
                    "x": node.x.map { $0 as Any } ?? NSNull(), "y": node.y.map { $0 as Any } ?? NSNull(),
                    "evidence": node.evidence.map { ["label": $0.label.rawValue, "text": $0.text, "source": $0.source] },
                ]
            },
            "links": links.map { ["from": $0.from, "to": $0.to] },
            "layouts": Self.layouts.map { ["id": $0.id, "name": $0.name] },
            "icons": Self.iconIDs,
            "shapes": Self.shapes.map { ["id": $0.id, "name": $0.name] },
            "drawKinds": Self.drawKinds.map { ["id": $0.id, "name": $0.name, "hint": $0.hint] },
            "languages": Self.languages.map { ["code": $0.code, "name": $0.name] },
            "sizeLimits": ["width": [Self.widthRange.lowerBound, Self.widthRange.upperBound],
                           "height": [Self.heightRange.lowerBound, Self.heightRange.upperBound]],
            "created": createdID,
            "notice": notice,
        ]
    }

    /// The snapshot of a file that is not a map: the page shows the reason and the source.
    static func unreadableSnapshot(problem: String) -> [String: Any] {
        ["ok": false, "problem": problem, "id": "", "title": "", "question": "", "status": "complete", "incomplete": "",
         "job": NSNull(), "webQueries": [String](), "nodes": [Any](), "links": [Any](), "layouts": [Any](),
         "created": "", "notice": ""]
    }

    static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "null" }
        // U+2028/2029 end a line in JavaScript source.
        return text.replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
