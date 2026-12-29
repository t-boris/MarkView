import Foundation

/// What a project says about its own code: the declarations through which it reaches a model, a database or a cache.
///
/// X-Ray reads these resources from facts of the code (a known library a file brings in, an address, a statement). A
/// wrapper of the project's own carries none of them where it is used, so the project names the wrapper. An entry
/// names one type or function by the name its declaration gives it; it is never a pattern or a part of a name.
public struct ContactPoints: Codable, Equatable, Sendable {
    /// In the project's root, committed with the code.
    public static let fileName = "xray-contact-points.json"

    public enum Resource: String, Codable, CaseIterable, Sendable {
        case ai, database, cache

        var number: Int {
            switch self {
            case .ai: return LivingResources.ai
            case .database: return LivingResources.database
            case .cache: return LivingResources.cache
            }
        }
    }

    public struct Entry: Codable, Equatable, Sendable {
        /// The type or the function, as its declaration names it.
        public var name: String
        /// The file that declares it, from the project's root; may be empty while one declaration has the name.
        public var file: String
        public var reaches: Resource
        public var note: String

        public init(name: String, file: String = "", reaches: Resource, note: String = "") {
            self.name = name
            self.file = file
            self.reaches = reaches
            self.note = note
        }

        private enum CodingKeys: String, CodingKey { case name, file, reaches, note }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            name = try values.decode(String.self, forKey: .name)
            file = try values.decodeIfPresent(String.self, forKey: .file) ?? ""
            reaches = try values.decode(Resource.self, forKey: .reaches)
            note = try values.decodeIfPresent(String.self, forKey: .note) ?? ""
        }
    }

    public var entries: [Entry]

    public init(entries: [Entry] = []) { self.entries = entries }

    /// An entry beside the declaration of the code it names.
    public struct Reading: Codable, Equatable, Sendable {
        public let entry: Entry
        /// The file and the line of the one declaration the entry names; empty and 0 while it names none.
        public let file: String
        public let line: Int
        /// Why the entry marks nothing: no declaration has the name, or more than one has.
        public let problem: String
        /// The blocks of the map it marks.
        public var blocks = 0
    }

    static let suffix = " · declared by the project"

    /// What a block shows as the reason: the declaration, and the name of the file that stands for it when that is another.
    static func sign(_ declaration: String, as name: String) -> String {
        let text = name == declaration ? name : "\(name) (\(declaration))"
        return String(text.prefix(60 - suffix.count)) + suffix
    }

    /// The declaration a block's reason names, when the project declared it.
    static func declaration(in sign: String) -> String? {
        guard sign.hasSuffix(suffix) else { return nil }
        let text = sign.dropLast(suffix.count)
        guard text.hasSuffix(")"), let open = text.lastIndex(of: "(") else { return String(text) }
        return String(text[text.index(after: open)..<text.index(before: text.endIndex)])
    }

    /// Every entry with its declaration. An entry names a type or a function that stands at the top of a file: the
    /// declarations other files can name. Two entries for one declaration: the first one counts.
    public func read(in index: SourceIndexSnapshot) -> [Reading] {
        var declared: [String: [String: Int]] = [:]
        for (path, file) in index.files {
            for symbol in file.symbols where symbol.container == nil && (symbol.kind == .type || symbol.kind == .function) {
                let line = declared[symbol.name]?[path]
                declared[symbol.name, default: [:]][path] = min(line ?? symbol.startLine, symbol.startLine)
            }
        }
        var taken = Set<String>()
        return entries.map { entry in
            let places = (declared[entry.name] ?? [:]).filter { entry.file.isEmpty || $0.key == entry.file }
            guard let place = places.first, places.count == 1 else {
                let problem = places.isEmpty
                    ? "No type or function named \(entry.name) is declared " + (entry.file.isEmpty ? "in the project." : "in \(entry.file).")
                    : "\(places.count) files declare \(entry.name): name the file."
                return Reading(entry: entry, file: "", line: 0, problem: problem)
            }
            guard taken.insert(entry.name + "\n" + place.key).inserted else {
                return Reading(entry: entry, file: "", line: 0, problem: "\(entry.name) is declared above already.")
            }
            return Reading(entry: entry, file: place.key, line: place.value, problem: "")
        }
    }

    /// The names the entries give to files: in the file that declares each, and in every file in which the index
    /// tied a type the code names to that declaration. Files that import the name are reached from the declaring
    /// file, as the names of a library are.
    func names(in index: SourceIndexSnapshot) -> [String: [String: LivingResources.Names.Use]] {
        let readings = read(in: index).filter { $0.problem.isEmpty }
        guard !readings.isEmpty else { return [:] }
        var found: [String: [String: LivingResources.Names.Use]] = [:]
        var byFile: [String: [Reading]] = [:]
        for reading in readings {
            found[reading.file, default: [:]][reading.entry.name] = use(reading)
            byFile[reading.file, default: []].append(reading)
        }
        for (path, references) in index.links.references {
            for reference in references {
                for reading in byFile[reference.file] ?? [] where found[path]?[reading.entry.name] == nil {
                    let name = reading.entry.name
                    // `Codec.Decoder` names `Codec` as well.
                    if reference.name == name || reference.name.hasPrefix(name + ".") { found[path, default: [:]][name] = use(reading) }
                }
            }
        }
        return found
    }

    private func use(_ reading: Reading) -> LivingResources.Names.Use {
        .init(resource: reading.entry.reaches.number, library: reading.entry.name, isDeclared: true)
    }
}
