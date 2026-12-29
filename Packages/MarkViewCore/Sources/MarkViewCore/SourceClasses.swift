import Foundation

/// One object of the program: its state, its behaviour and the types it is built from.
public struct SourceClass: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// The files that hold a part of it; the declaring file is first.
    public var paths: [String]
    public var state: [StaticSymbol]
    public var methods: [StaticSymbol]
    /// Ids of the classes it inherits from or implements, and of those its stored properties hold.
    public var inherits: [String] = []
    public var holds: [String] = []
    /// Supertypes declared outside the project (`View`, `Codable`, `Exception`).
    public var external: [String] = []
}

extension SourceIndexSnapshot {
    /// The classes of this generation, parts written in several files joined. Free functions belong to none.
    public func classes() -> [SourceClass] {
        var declared: [String: [String]] = [:]
        for path in files.keys.sorted() {
            for symbol in files[path]?.symbols ?? [] where symbol.kind == .type {
                if declared[symbol.qualifiedName]?.last != path { declared[symbol.qualifiedName, default: []].append(path) }
            }
        }
        // A part belongs to the one declaration of that name; with none or several, it stays with its own file.
        // In Go the receiver of a method is a type of the method's own package, and a package is one folder: the
        // declarations of other folders are other types, however many services call theirs `Service`.
        func key(_ name: String, in path: String) -> String {
            var homes = declared[name] ?? []
            if homes.contains(path) { return path + "#" + name }
            if (path as NSString).pathExtension == "go" {
                let package = (path as NSString).deletingLastPathComponent
                homes = homes.filter { ($0 as NSString).deletingLastPathComponent == package }
            }
            return (homes.count == 1 ? homes[0] : path) + "#" + name
        }
        var result: [String: SourceClass] = [:]
        var supertypes: [String: Set<String>] = [:]
        var held: [String: Set<String>] = [:]
        func touch(_ name: String, in path: String) -> String {
            let id = key(name, in: path)
            if result[id] == nil {
                let home = String(id.prefix { $0 != "#" })
                result[id] = SourceClass(id: id, name: name, paths: [home], state: [], methods: [])
            }
            if result[id]?.paths.contains(path) == false { result[id]?.paths.append(path) }
            return id
        }
        for path in files.keys.sorted() {
            guard let file = files[path] else { continue }
            for symbol in file.symbols {
                if symbol.kind == .type { _ = touch(symbol.qualifiedName, in: path) }
                guard let container = symbol.container, symbol.kind == .method || symbol.kind == .property else { continue }
                let id = touch(container, in: path)
                if symbol.kind == .method { result[id]?.methods.append(symbol) } else { result[id]?.state.append(symbol) }
            }
            for (name, bases) in file.supertypes { supertypes[touch(name, in: path), default: []].formUnion(bases) }
            for (name, properties) in file.propertyTypes {
                held[touch(name, in: path), default: []].formUnion(properties.values)
            }
        }
        var named: [String: [String]] = [:]
        for value in result.values { named[value.name.split(separator: ".").last.map(String.init) ?? value.name, default: []].append(value.id) }
        func found(_ name: String) -> String? { named[name]?.count == 1 ? named[name]?.first : nil }
        for (id, names) in supertypes {
            result[id]?.inherits = names.compactMap(found).filter { $0 != id }.sorted()
            result[id]?.external = names.filter { named[$0] == nil }.sorted()
        }
        for (id, names) in held { result[id]?.holds = names.compactMap(found).filter { $0 != id }.sorted() }
        return result.values.sorted { $0.id < $1.id }
    }
}
