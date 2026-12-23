import CoreGraphics
import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif
/// The plan of a build: what the screens are, and the whole plan as JSON for the later runs.
struct PrototypePlan {
    var json: String
    var title: String
    var summary: String
    var assumptions: [String]
    /// Code mode: behaviour the prototype cannot reproduce and the plan components that have no source
    /// file. Any mode: the screens dropped past `maxScreens`.
    var gaps: [String]
    var screens: [PrototypeAI.PlannedScreen]
    /// Code mode: the original stylesheets the interface loads, project-relative and in import order; empty otherwise.
    var styles: [String]
    /// Code mode: the ids of the themes the original switches between and the one it starts with; empty otherwise.
    var themes: [String] = []
    var defaultTheme = ""

    static let maxScreens = 10
    /// A reconstruction of a window of docked widgets needs one entry per widget (BUG-050).
    static let maxCodeScreens = 40

    /// In `.code` mode the planner's gaps are kept and each screen's components are kept only when
    /// `sourceExists` finds their file, the others becoming gaps, so no link is invented (REQ-007). In
    /// `.requirements` mode there is no original to fall short of or link to: gaps and components the
    /// planner filled in anyway are dropped.
    init(structured: Any?, mode: PrototypeFiles.Mode = .requirements, sourceExists: (String) -> Bool = { _ in true }) throws {
        guard let object = structured as? [String: Any],
              let raw = object["screens"] as? [[String: Any]], !raw.isEmpty else {
            throw CLICompletion.Failure.invalidOutput(AssistantProviderRegistry.defaultTool, "the plan has no screens")
        }
        let limit = mode == .code ? Self.maxCodeScreens : Self.maxScreens
        var reader = ScreenReader(mode: mode)
        for (index, item) in raw.prefix(limit).enumerated() { reader.read(item, at: index, sourceExists: sourceExists) }
        reader.resolveHosts()
        // The planner's gaps belong to a reconstruction only; the writers see the same list as the manifest.
        let reconstruction = mode == .code
        let planned = reconstruction ? Self.trimmed(object["gaps"]) : []
        styles = reconstruction ? Self.unique(Self.trimmed(object["styles"])) : []
        themes = reconstruction ? Self.unique(Self.trimmed(object["themes"])) : []
        defaultTheme = reconstruction ? (object["defaultTheme"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        var plan = object
        plan["screens"] = reader.entries
        plan["gaps"] = planned
        plan["styles"] = styles
        plan["themes"] = themes
        plan["defaultTheme"] = defaultTheme
        let data = try JSONSerialization.data(withJSONObject: plan, options: [.prettyPrinted, .sortedKeys])
        json = String(decoding: data, as: UTF8.self)
        title = object["title"] as? String ?? "Prototype"
        summary = object["summary"] as? String ?? ""
        assumptions = object["assumptions"] as? [String] ?? []
        var gaps = planned + reader.missing.map { "Component \($0) named by the plan was not found in the sources" }
        if let note = Self.droppedScreens(raw, limit: limit) { gaps.append(note) }
        self.gaps = gaps
        self.screens = reader.screens
    }

    /// The strings of a list in the answer, trimmed, without the empty ones.
    private static func trimmed(_ value: Any?) -> [String] {
        (value as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// `values` without repeats, in the order of first appearance.
    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    /// A plan past the cap is cut without asking; the reviewer must know what is missing. Nil when nothing was cut.
    private static func droppedScreens(_ raw: [[String: Any]], limit: Int) -> String? {
        guard raw.count > limit else { return nil }
        let dropped = raw.dropFirst(limit).enumerated().map { pair -> String in
            pair.element["name"] as? String ?? "screen \(limit + pair.offset + 1)"
        }
        return "The plan listed \(raw.count) screens and only the first \(limit) are built; not built: " +
            dropped.joined(separator: ", ") + "."
    }

    /// Reads the planner's screen entries one by one: each gets a unique id and only the components whose file exists.
    private struct ScreenReader {
        let mode: PrototypeFiles.Mode
        private var seen = Set<String>()
        private(set) var screens: [PrototypeAI.PlannedScreen] = []
        /// The entries as they are written back into the plan's JSON.
        private(set) var entries: [[String: Any]] = []
        /// Components the plan names that have no source file.
        private(set) var missing: [String] = []

        init(mode: PrototypeFiles.Mode) { self.mode = mode }

        mutating func read(_ item: [String: Any], at index: Int, sourceExists: (String) -> Bool) {
            let name = item["name"] as? String ?? "Screen \(index + 1)"
            let unique = uniqueID(item["id"] as? String ?? name, at: index)
            let evidence = (item["evidence"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let components = componentPaths(of: item, sourceExists: sourceExists)
            // Widgets and hosts exist in code mode only; a host's list is cut to the entries that exist, in `resolveHosts`.
            let embedded = mode == .code && item["embedded"] as? Bool == true
            var entry = item
            entry["id"] = unique
            entry["components"] = components
            entry["embedded"] = embedded
            entries.append(entry)
            screens.append(PrototypeAI.PlannedScreen(id: unique, name: name, route: item["route"] as? String ?? "/" + unique,
                                                     purpose: item["purpose"] as? String ?? "", evidence: evidence, components: components,
                                                     embedded: embedded, hosts: mode == .code ? (item["hosts"] as? [String] ?? []) : []))
        }

        private mutating func uniqueID(_ raw: String, at index: Int) -> String {
            var id = PrototypePlan.slug(raw)
            if id.isEmpty { id = "screen-\(index + 1)" }
            var unique = id, n = 2
            while seen.contains(unique) { unique = "\(id)-\(n)"; n += 1 }
            seen.insert(unique)
            return unique
        }

        /// Component paths are normalised here, so the screen writer marks exactly what the manifest records.
        private mutating func componentPaths(of item: [String: Any], sourceExists: (String) -> Bool) -> [String] {
            guard mode == .code else { return [] }
            var components: [String] = []
            for raw in item["components"] as? [String] ?? [] {
                guard let path = PrototypeFiles.componentPath(raw), !components.contains(path) else { continue }
                if sourceExists(path) {
                    components.append(path)
                } else if !missing.contains(path) {
                    missing.append(path)
                }
            }
            return components
        }

        mutating func resolveHosts() {
            let known = Set(screens.map(\.id))
            for index in screens.indices {
                var hosted: [String] = []
                for raw in screens[index].hosts {
                    let id = PrototypePlan.slug(raw)
                    if known.contains(id), id != screens[index].id, !hosted.contains(id) { hosted.append(id) }
                }
                screens[index].hosts = hosted
                entries[index]["hosts"] = hosted
            }
        }
    }

    /// Lowercase words joined by dashes: safe as the name of `screens/<id>.js`.
    static func slug(_ text: String) -> String {
        text.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
            .split(separator: "-").prefix(5).joined(separator: "-")
    }
}
