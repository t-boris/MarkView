import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The source components a prototype from code reproduces, linked by the markers in its files (REQ-007).
extension PrototypeFiles {
    // MARK: - Components (code mode, REQ-007)

    /// The attribute the reconstruction puts on the outermost element that reproduces a source component.
    static let componentMarker = "data-mv-component"
    /// Where the isolated views live, relative to `site/`.
    static let componentPagesFolder = "components"

    /// A planned screen as the component scan needs it: its id (`screens/<id>.js`), its name and the
    /// component files the plan named for it.
    struct ScreenRef: Equatable, Sendable {
        var id: String
        var name: String
        var components: [String] = []
    }

    /// A component path as the manifest records it: trimmed, without a leading `./`; nil for anything
    /// empty, absolute, climbing out of the project or not a plain path (whitespace, template syntax).
    static func componentPath(_ raw: String) -> String? {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/") else { return nil }
        let path = normalizedRelative(raw)
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !path.isEmpty, !parts.isEmpty, !path.contains("\\"), !path.contains("${"),
              path.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !parts.contains(".."), !parts.contains(".") else { return nil }
        return parts.joined(separator: "/")
    }

    /// Whether `path` (project-relative, in the form `componentPath` gives) is a regular file under `root`: the
    /// test every component link passes before the manifest records it, so no link names a file that is not in
    /// the sources (REQ-007).
    static func isSourceFile(root: URL, path: String) -> Bool {
        guard let path = componentPath(path) else { return false }
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let url = base.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard ProjectPaths.containsStrictly(url, root: base) else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// The file name without its extension: the label of a component.
    static func componentLabel(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        return stem.isEmpty ? name : stem
    }

    /// `components/<slug>.html`: the isolated view of a component under `site/`, named after its source
    /// path (`src/components/OrderList.vue` → `components/src-components-orderlist-vue.html`).
    static func componentPage(for path: String) -> String {
        let slug = path.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
            .split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return "\(componentPagesFolder)/\(slug.isEmpty ? "component" : slug).html"
    }

    /// The marker values in `text` (HTML, or a script that builds it), in order of first appearance:
    /// `data-mv-component="path"`, the `'data-mv-component': 'path'` form of an attribute object and
    /// `setAttribute('data-mv-component', 'path')`. Values that are not plain paths are skipped.
    static func componentMarkers(in text: String) -> [String] {
        guard text.contains(componentMarker) else { return [] }
        let pattern = "\(componentMarker)[\"']?\\s*[:=,]\\s*[\"']([^\"'\\n]+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var out: [String] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text), let path = componentPath(String(text[range])) else { continue }
            if !out.contains(path) { out.append(path) }
        }
        return out
    }

    /// The components of a prototype: every component file the plan names for a screen or a marker in the
    /// generated files mentions, with the screens that use it and its isolated page when `site/components/`
    /// holds one. A marker in `screens/<id>.js` counts for that screen; one in the shell (index.html, app.js)
    /// counts for no screen; the isolated pages themselves are not scanned. Nothing the plan or the markup
    /// does not mention is listed, so no link is invented (REQ-007). Pure file reading.
    static func components(in site: URL, screens: [ScreenRef]) -> [Component] {
        var named = ComponentList()
        for screen in screens {
            for path in screen.components { named.add(path, screen: screen.name) }
        }
        let names = Dictionary(screens.map { ("screens/\($0.id).js", $0.name) }, uniquingKeysWith: { first, _ in first })
        for file in read(site: site) where !file.path.hasPrefix(componentPagesFolder + "/") {
            let screen = names[file.path]
            for path in componentMarkers(in: file.content) { named.add(path, screen: screen) }
        }
        let fm = FileManager.default
        return named.components.map { item in
            var component = item
            let page = componentPage(for: component.path)
            if fm.fileExists(atPath: site.appendingPathComponent(page).path) { component.page = page }
            return component
        }
    }

    /// The components in order of first mention, each with the screens that use it.
    private struct ComponentList {
        private var order: [String] = []
        private var found: [String: Component] = [:]

        var components: [Component] { order.compactMap { found[$0] } }

        mutating func add(_ raw: String, screen: String?) {
            guard let path = PrototypeFiles.componentPath(raw) else { return }
            if found[path] == nil {
                found[path] = Component(path: path, label: PrototypeFiles.componentLabel(path))
                order.append(path)
            }
            if let screen, found[path]?.screens.contains(screen) == false { found[path]?.screens.append(screen) }
        }
    }

    /// The components of a prototype whose files changed outside a build (a restored version): the markers and
    /// isolated pages of `site` are scanned again, and each component found keeps the screens the manifest
    /// recorded for it (`known`), in the manifest's order; a component the manifest did not know comes after
    /// them with no screens, since the plan that named them is gone. A known component that the files no
    /// longer mark stays only while its isolated page exists, so no link outlives its element (REQ-007).
    static func rescanComponents(in site: URL, known: [Component]) -> [Component] {
        var found = components(in: site, screens: [])
        for component in known where !found.contains(where: { $0.path == component.path }) {
            let page = componentPage(for: component.path)
            guard FileManager.default.fileExists(atPath: site.appendingPathComponent(page).path) else { continue }
            found.append(Component(path: component.path, label: component.label, page: page))
        }
        let screens = Dictionary(known.map { ($0.path, $0.screens) }, uniquingKeysWith: { first, _ in first })
        let ordered = known.compactMap { item in found.first { $0.path == item.path } }
            + found.filter { item in !known.contains { $0.path == item.path } }
        return ordered.map { component in
            var component = component
            component.screens = screens[component.path] ?? []
            return component
        }
    }
}
