import Dispatch
import Foundation
import os

/// One way into the program, read from the code: what starts it, and what it reaches through resolved calls.
/// Nothing here is chosen by an assistant, and no folder or file location takes part in finding one.
public struct EntryScenario: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case program, route, cli, ui, event, job
    }

    public struct Step: Codable, Equatable, Sendable {
        public let from: String
        public let to: String
        public let call: String
        public let path: String
        public let line: Int
    }

    /// A store, guard or outer system the path reaches, with the word of the code that says so.
    public struct Touch: Codable, Equatable, Sendable {
        public let resource: String
        public let sign: String
        public let path: String
        public let line: Int
    }

    public let kind: Kind
    public let title: String
    /// Where the entry point is declared or registered.
    public let path: String
    public let line: Int
    public var steps: [Step] = []
    /// Calls found past the step limit.
    public var omitted = 0
    public var touches: [Touch] = []

    var rank: Int { steps.count + omitted + 3 * touches.count }
}

/// Finds every entry point of an index generation and follows each one through the calls it makes.
public enum EntryScenarios {
    static let maxSteps = 24
    static let maxDepth = 6

    /// All entry points outside test files, grouped by kind in the order of `Kind.allCases`, the widest reaching first.
    /// `contactPoints` are the project's own ways to a model, a database or a cache.
    public static func find(_ index: SourceIndexSnapshot, contactPoints: ContactPoints = .init(), text: @Sendable (String) -> String) -> [EntryScenario] {
        let paths = index.files.keys.filter { index.files[$0]?.isTest == false }.sorted()
        let sources = OSAllocatedUnfairLock(initialState: [String: Source]())
        DispatchQueue.concurrentPerform(iterations: paths.count) { number in
            let path = paths[number]
            let source = Source(path: path, text: text(path))
            sources.withLock { $0[path] = source }
        }
        var tracer = Tracer(index: index, sources: sources.withLock { $0 }, contactPoints: contactPoints)
        var found: [EntryScenario] = []
        for path in paths {
            for entry in tracer.entries(in: path) { found.append(tracer.scenario(entry)) }
        }
        let order = Dictionary(uniqueKeysWithValues: EntryScenario.Kind.allCases.enumerated().map { ($1, $0) })
        return found.sorted {
            (order[$0.kind] ?? 0, -$0.rank, $0.title, $0.path, $0.line) < (order[$1.kind] ?? 0, -$1.rank, $1.title, $1.path, $1.line)
        }
    }
}

/// A file as the finder reads it: `code` has no comments, `bare` has neither comments nor string contents.
/// Stripping keeps every byte position, so an offset in one is the same place in the other.
private struct Source: Sendable {
    let language: StaticCodeLanguage
    let code: [String]
    let bare: [String]

    init(path: String, text: String) {
        language = StaticCodeLanguage.detect(path: path)
        code = StaticDependencyTracer.stripCommentsOnly(text, language: language)
        bare = StaticDependencyTracer.stripCommentsAndStrings(text, language: language)
    }
}

// MARK: - Triggers

private struct Trigger {
    let kind: EntryScenario.Kind
    /// The title, given the label the match captured (or an empty one) and the name of the handler.
    let title: @Sendable (_ label: String, _ handler: String) -> String
    let expression: NSRegularExpression
    /// The handler is the declaration that follows (a decorator or attribute).
    var decorator = false

    init?(_ kind: EntryScenario.Kind, _ pattern: String, decorator: Bool = false,
          title: @escaping @Sendable (String, String) -> String) {
        guard let expression = OrganismRegex.compile(pattern) else { return nil }
        self.kind = kind
        self.expression = expression
        self.decorator = decorator
        self.title = title
    }

    private static let interface: Set<String> = [
        "click", "dblclick", "tap", "submit", "change", "input", "keydown", "keyup", "keypress", "contextmenu",
        "mousedown", "mouseup", "drop", "drag", "dragstart", "dragover", "dragenter", "dragleave", "dragend", "pointerdown", "pointerup",
        "pointermove", "pointercancel", "touchstart", "paste", "wheel", "blur", "focus", "mousemove", "mouseover", "mouseout",
        "mouseenter", "mouseleave", "scroll", "resize", "select", "selectstart", "zoom", "pan", "cxttap"
    ]

    static func isInterfaceEvent(_ name: String) -> Bool { interface.contains(name) }

    /// Each rule captures a label in its first group when the code states one. The first rule that matches a line wins.
    static let all: [Trigger] = [
        Trigger(.ui, #"(?<![\w.])Button\s*\(\s*(?:"([^"]{1,60})")?"#) { label, handler in
            label.isEmpty ? "Button → \(handler)" : "Button “\(label)”"
        },
        Trigger(.ui, #"(?<![\w.])Button\s*\{"#) { _, handler in "Button → \(handler)" },
        Trigger(.ui, #"\.on(?:TapGesture|Submit|Drop|LongPressGesture)\s*(?:\([^)]*\)\s*)?[({]"#) { _, handler in "Gesture → \(handler)" },
        Trigger(.ui, #"NSMenuItem\s*\(\s*title:\s*(?:"([^"]{1,60})")?[^)]*#selector"#) { label, handler in
            label.isEmpty ? "Menu item → \(handler)" : "Menu item “\(label)”"
        },
        Trigger(.ui, #"#selector\s*\("#) { _, handler in "Action → \(handler)" },
        Trigger(.ui, #"(?<![\w])on(?:Click|Submit|Change|KeyDown|DoubleClick|Drop|Press)\s*=\s*\{"#) { _, handler in "Control → \(handler)" },
        Trigger(.ui, #"\.on(?:click|submit|change|input|keydown|keyup|dblclick|contextmenu|drop)\s*=(?!=)"#) { _, handler in "Control → \(handler)" },
        Trigger(.route, #"(?<![\w])@(?:app|router|bp|blueprint|api)\.(?:route|get|post|put|delete|patch)\s*\(\s*["']([^"']{1,80})["']"#, decorator: true) { label, handler in
            "Request \(label) → \(handler)"
        },
        Trigger(.route, #"@(?:Get|Post|Put|Delete|Patch|Request)Mapping\b(?:\s*\(\s*(?:value\s*=\s*)?"([^"]{1,80})")?"#, decorator: true) { label, handler in
            "Request \(label.isEmpty ? "" : label + " ")→ \(handler)"
        },
        Trigger(.route, #"#\[(?:get|post|put|delete|patch)\s*\(\s*"([^"]{1,80})""#, decorator: true) { label, handler in "Request \(label) → \(handler)" },
        Trigger(.route, #"(?<![\w])(?:app|router|server|mux|api|r|http)\s*\.\s*(?:get|post|put|patch|delete|route|HandleFunc|Handle|GET|POST|PUT|DELETE)\s*\(\s*["'`](/[^"'`]{0,80})["'`]\s*,"#) { label, _ in
            "Request \(label)"
        },
        Trigger(.cli, #"@(?:click|cli|app|main)\.(?:command|group)\s*\(\s*(?:name\s*=\s*)?(?:["']([^"']{1,60})["'])?"#, decorator: true) { label, handler in
            "Command “\(label.isEmpty ? handler : label)”"
        },
        Trigger(.cli, #"\.command\s*\(\s*["'`]([A-Za-z][^"'`]{0,60})["'`]"#) { label, _ in "Command “\(label)”" },
        Trigger(.cli, #"cobra\.Command\s*\{"#) { _, handler in "Command → \(handler)" },
        Trigger(.cli, #"\.add_parser\s*\(\s*["']([^"']{1,60})["']"#) { label, _ in "Command “\(label)”" },
        Trigger(.job, #"@(?:Scheduled|periodic_task|scheduler\.scheduled_job)\b"#, decorator: true) { _, handler in "Scheduled → \(handler)" },
        Trigger(.job, #"\bscheduledTimer\s*\([^)]*repeats:\s*true"#) { _, handler in "Timer → \(handler)" },
        Trigger(.job, #"(?<![\w.])(?:window\.)?setInterval\s*\("#) { _, handler in "Timer → \(handler)" },
        Trigger(.job, #"\bcron\.(?:schedule|New|AddFunc)\s*\(\s*(?:["'`]([^"'`]{1,40})["'`])?"#) { label, handler in
            "Cron \(label.isEmpty ? "" : label + " ")→ \(handler)"
        },
        Trigger(.job, #"\bschedule\.every\([^)]*\)[\w.]*\.do\s*\("#) { _, handler in "Scheduled → \(handler)" },
        Trigger(.event, #"\baddObserver\s*\(\s*forName:\s*(?:[\w.]*\.)?(\w{3,60})?"#) { label, handler in
            "On notification \(label.isEmpty ? "" : "“" + label + "” ")→ \(handler)"
        },
        Trigger(.event, #"\.publisher\s*\(\s*for:\s*(?:[\w.]*\.)?(\w{3,60})"#) { label, handler in "On notification “\(label)” → \(handler)" },
        Trigger(.event, #"\.onReceive\s*\("#) { _, handler in "On publisher → \(handler)" },
        Trigger(.event, #"\b(?:addEventListener|on|once|subscribe|listen|consume)\s*\(\s*["'`]([\w.:/-]{2,60})["'`]\s*[,){]"#) { label, _ in
            Trigger.isInterfaceEvent(label) ? "On “\(label)”" : "On message “\(label)”"
        },
        Trigger(.event, #"@(?:EventListener|KafkaListener|RabbitListener|OnEvent|on_event|Subscribe)\b(?:[^"']{0,40}["']([^"']{1,80})["'])?"#, decorator: true) { label, handler in
            "On \(label.isEmpty ? "event" : "“" + label + "”") → \(handler)"
        }
    ].compactMap { $0 }
}

// MARK: - Tracing

private struct Entry {
    let kind: EntryScenario.Kind
    let path: String
    let line: Int
    let title: String
    let actor: String
    /// Lines written at the registration itself (an inline closure).
    var inline: (from: Int, column: Int, to: Int)?
    /// The named function the registration hands the work to.
    var handler: StaticSymbol?
}

private struct Call {
    let name: String
    let target: StaticSymbol
    let line: Int
}

private struct Tracer {
    let index: SourceIndexSnapshot
    let sources: [String: Source]
    private var byID: [String: StaticSymbol] = [:]
    private var members: [String: [StaticSymbol]] = [:]
    private var free: [String: [StaticSymbol]] = [:]
    private var propertyTypes: [String: [String: String]] = [:]
    private var types = Set<String>()
    /// Calls the index bound through imports, by file and line.
    private var bound: [String: [IndexedSourceRelation]] = [:]
    private var callsBySymbol: [String: [Call]] = [:]
    private var touchesBySymbol: [String: [EntryScenario.Touch]] = [:]
    /// The names of each file that stand for a database, a cache or a model.
    private let names: [String: LivingResources.Names]

    init(index: SourceIndexSnapshot, sources: [String: Source], contactPoints: ContactPoints) {
        self.index = index
        self.sources = sources
        let code = sources.mapValues(\.code)
        names = LivingResources.names(of: index, declared: contactPoints) { code[$0] ?? [] }
        for (path, file) in index.files.sorted(by: { $0.key < $1.key }) where sources[path] != nil {
            for symbol in file.symbols {
                byID[symbol.id] = symbol
                if symbol.kind == .type { types.insert(symbol.name); continue }
                if let container = symbol.container { members[container + "." + symbol.name, default: []].append(symbol) }
                else { free[symbol.name, default: []].append(symbol) }
            }
            for (container, properties) in file.propertyTypes {
                propertyTypes[container, default: [:]].merge(properties) { first, _ in first }
            }
        }
        for relation in index.relations where relation.kind == .calls {
            bound[relation.source.filePath + ":\(relation.source.line)", default: []].append(relation)
        }
    }

    private func owner(_ symbol: StaticSymbol) -> String {
        symbol.container ?? (symbol.path as NSString).lastPathComponent
    }

    // MARK: Entry points

    mutating func entries(in path: String) -> [Entry] {
        guard let source = sources[path], let file = index.files[path] else { return [] }
        var entries: [Entry] = []
        var taken = Set<Int>()
        for symbol in file.symbols where symbol.kind != .type && symbol.kind != .property {
            if symbol.name == "main" && (symbol.container == nil || source.language == .cFamily || isAtMain(symbol.container, file, source)) {
                entries.append(Entry(kind: .program, path: path, line: symbol.startLine,
                                     title: "Program start · " + owner(symbol), actor: "System", handler: symbol))
                taken.insert(symbol.startLine)
            } else if isRequestHandler(symbol, source) {
                entries.append(Entry(kind: .route, path: path, line: symbol.startLine,
                                     title: "Request handler " + owner(symbol) + "." + symbol.name, actor: "Client", handler: symbol))
                taken.insert(symbol.startLine)
            }
        }
        // A Swift `@main` type has no written `main`: the program starts at its declaration.
        if source.language == .swift {
            for type in file.symbols where type.kind == .type && isAtMain(type.name, file, source)
                && !file.symbols.contains(where: { $0.container == type.name && $0.name == "main" }) {
                entries.append(Entry(kind: .program, path: path, line: type.startLine, title: "Program start · " + type.name,
                                     actor: "System", inline: (type.startLine, 0, type.endLine)))
            }
        }
        if source.language == .python, let line = source.code.firstIndex(where: {
            $0.hasPrefix("if __name__") && $0.contains("__main__")
        }) {
            entries.append(Entry(kind: .program, path: path, line: line + 1,
                                 title: "Program start · " + (path as NSString).lastPathComponent, actor: "System",
                                 inline: (line + 1, 0, min(source.code.count, line + 40))))
        }
        for (number, text) in source.code.enumerated() where text.utf8.count < 600 && !taken.contains(number + 1) {
            guard let entry = entry(at: number, text: text, path: path, source: source) else { continue }
            entries.append(entry)
            if let handler = entry.handler, handler.path == path {
                taken.insert(handler.startLine)
            }
        }
        return entries
    }

    private func isAtMain(_ type: String?, _ file: IndexedSourceFile, _ source: Source) -> Bool {
        guard let type, source.language == .swift,
              let symbol = file.symbols.first(where: { $0.kind == .type && $0.name == type }) else { return false }
        return (max(0, symbol.startLine - 4)..<min(source.bare.count, symbol.startLine)).contains { line in
            source.bare[line].trimmingCharacters(in: .whitespaces).hasPrefix("@main")
        }
    }

    private func isRequestHandler(_ symbol: StaticSymbol, _ source: Source) -> Bool {
        if symbol.name == "ServeHTTP" || symbol.name == "serveHTTP" { return true }
        guard source.language == .go, symbol.name.lowercased().hasPrefix("handle") else { return false }
        let last = min(source.bare.count, symbol.signatureEndLine)
        guard symbol.startLine >= 1, symbol.startLine <= last else { return false }
        return source.bare[(symbol.startLine - 1)..<last].contains { $0.contains("http.Request") }
    }

    private mutating func entry(at number: Int, text: String, path: String, source: Source) -> Entry? {
        let range = NSRange(text.startIndex..., in: text)
        for trigger in Trigger.all {
            guard let match = trigger.expression.firstMatch(in: text, range: range),
                  let found = Range(match.range, in: text), isWritten(found.lowerBound, in: text, bare: source.bare[number]) else { continue }
            var label = ""
            if match.numberOfRanges > 1, let group = Range(match.range(at: 1), in: text) { label = String(text[group]) }
            let line = number + 1
            let kind: EntryScenario.Kind = trigger.kind == .event && Trigger.isInterfaceEvent(label) ? .ui : trigger.kind
            let actor: String
            switch kind {
            case .ui, .cli: actor = "User"
            case .route: actor = "Client"
            case .job: actor = "Timer"
            case .event: actor = "Event"
            case .program: actor = "System"
            }
            var entry = Entry(kind: kind, path: path, line: line, title: "", actor: actor)
            let handlerName: String
            if trigger.decorator {
                guard let symbol = index.files[path]?.symbols
                    .first(where: { $0.kind != .type && $0.startLine >= line && $0.startLine <= line + 6 }) else { continue }
                entry.handler = symbol
                handlerName = symbol.name
            } else {
                let column = text.utf8.distance(from: text.utf8.startIndex, to: found.lowerBound)
                let extent = extent(from: number, column: column, source: source)
                let written = source.code[number..<extent].joined(separator: "\n")
                let enclosing = symbol(at: line, path: path)
                if let name = handedName(in: written), let target = resolve([name], from: enclosing, path: path, line: line) {
                    entry.handler = target
                    handlerName = name
                } else {
                    entry.inline = (line, column, extent)
                    let calls = calls(path: path, from: line, column: column, to: extent, caller: enclosing)
                    handlerName = calls.first.map { $0.name + "()" }
                        ?? enclosing.map { ($0.container.map { $0 + "." } ?? "") + $0.name } ?? (path as NSString).lastPathComponent
                }
            }
            return Entry(kind: entry.kind, path: path, line: line, title: trigger.title(label, handlerName), actor: actor,
                         inline: entry.inline, handler: entry.handler)
        }
        return nil
    }

    /// The match is code, not text inside a string (a pattern or a sample that only mentions a trigger).
    private func isWritten(_ start: String.Index, in text: String, bare: String) -> Bool {
        let offset = text.utf8.distance(from: text.utf8.startIndex, to: start)
        guard offset < bare.utf8.count else { return false }
        return bare.utf8[bare.utf8.index(bare.utf8.startIndex, offsetBy: offset)] == text.utf8[start]
    }

    /// The lines a registration spans: up to where its brackets and trailing closure close.
    private func extent(from number: Int, column: Int, source: Source) -> Int {
        var depth = 0, opened = false
        for line in number..<min(source.bare.count, number + 120) {
            let bytes = Array(source.bare[line].utf8)
            var position = line == number ? min(column, bytes.count) : 0
            while position < bytes.count {
                switch bytes[position] {
                case UInt8(ascii: "("), UInt8(ascii: "["): depth += 1; opened = true
                case UInt8(ascii: "{"): depth += 1; opened = true
                case UInt8(ascii: ")"), UInt8(ascii: "]"), UInt8(ascii: "}"):
                    depth -= 1
                    if depth <= 0 && opened {
                        let rest = bytes[(position + 1)...].drop { $0 == 0x20 || $0 == 0x09 }
                        if rest.first != UInt8(ascii: "{") { return line + 1 }
                    }
                default: break
                }
                position += 1
            }
            if !opened { return line + 1 }
        }
        return min(source.bare.count, number + 120)
    }

    private static let handed = [
        #"(?:setInterval|scheduledTimer)\s*\(\s*(?:self\.|this\.)?([A-Za-z_]\w*)\s*,"#,
        #"(?:action|perform|handler)\s*:\s*(?:self\.|this\.)?([A-Za-z_]\w*)\s*[,)\n]"#,
        #"#selector\s*\(\s*(?:[\w]+\.)*([A-Za-z_]\w*)"#,
        #",\s*(?:self\.|this\.|[A-Za-z_]\w*\.)?([A-Za-z_]\w{2,})\s*(?:,\s*[\w.]+\s*)?\)"#,
        #"=\s*(?:self\.|this\.)?([A-Za-z_]\w{2,})\s*;?\s*$"#,
        #"(?:\.do|Run:|RunE:)\s*\(?\s*([A-Za-z_]\w*)"#
    ].compactMap { OrganismRegex.compile($0) }

    /// The function a registration names as its handler, when it writes no block of its own.
    private func handedName(in written: String) -> String? {
        let head = written.prefix(400)
        if head.contains("=>") || head.contains("function") { return nil }
        let text = String(head)
        let range = NSRange(text.startIndex..., in: text)
        for pattern in Self.handed {
            guard let match = pattern.firstMatch(in: text, range: range), let name = Range(match.range(at: 1), in: text) else { continue }
            return String(text[name])
        }
        return nil
    }

    private func symbol(at line: Int, path: String) -> StaticSymbol? {
        index.files[path]?.symbols.filter { $0.kind != .type && ($0.startLine...$0.endLine).contains(line) }
            .min { $0.endLine - $0.startLine < $1.endLine - $1.startLine }
            ?? index.files[path]?.symbols.first { $0.kind == .type && ($0.startLine...$0.endLine).contains(line) }
    }

    // MARK: Calls

    private static let callSite = OrganismRegex.compile(#"(?<![\w.])((?:[A-Za-z_]\w*[?!]?\.)*)([A-Za-z_]\w*)[?!]?\s*\("#)

    /// The one declaration a written call can mean, or nil when the code does not settle it.
    private func resolve(_ chain: [String], from caller: StaticSymbol?, path: String, line: Int) -> StaticSymbol? {
        guard let name = chain.last else { return nil }
        let container = caller.flatMap { $0.kind == .type ? $0.name : $0.container }
        func only(_ found: [StaticSymbol]?) -> StaticSymbol? { found?.count == 1 ? found?[0] : nil }
        var receiver = chain.dropLast().filter { $0 != "self" && $0 != "this" }
        if receiver.isEmpty {
            if let container, let target = only(members[container + "." + name]) { return target }
            if chain.count == 1 {
                if let target = only(free[name]?.filter { $0.path == path }) { return target }
                if caller.map({ !StaticCodeLanguage.detect(path: $0.path).isFileImportScoped }) == true,
                   let target = only(free[name]) { return target }
            }
        } else {
            let first = receiver.removeFirst()
            var type = container.flatMap { propertyTypes[$0]?[first] } ?? (types.contains(first) ? first : nil)
            for property in receiver {
                guard let current = type else { break }
                type = propertyTypes[current]?[property] ?? (["shared", "default", "standard", "current"].contains(property) ? current : nil)
            }
            if let type, let target = only(members[type + "." + name]) { return target }
        }
        // What the index bound at this very line, through an import or a package.
        let linked = bound[path + ":\(line)"]?.filter { $0.name == name }.compactMap { $0.targetDeclaration.flatMap { byID[$0] } }
        return only(linked)
    }

    /// The resolved calls written between two places of a file.
    private func calls(path: String, from: Int, column: Int, to: Int, caller: StaticSymbol?) -> [Call] {
        guard let source = sources[path], let pattern = Self.callSite, from >= 1, from <= min(to, source.bare.count) else { return [] }
        var found: [Call] = []
        for number in from...min(to, source.bare.count) {
            var text = source.bare[number - 1]
            if number == from && column > 0 {
                text = String(decoding: Array(text.utf8).dropFirst(column), as: UTF8.self)
            }
            guard text.utf8.count < 600, text.contains("(") else { continue }
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let receiver = Range(match.range(at: 1), in: text), let name = Range(match.range(at: 2), in: text) else { continue }
                let before = text[..<receiver.lowerBound].reversed().drop { $0 == " " }.prefix(8).reversed()
                if ["func", "def", "function"].contains(where: { String(before).hasSuffix($0) }) { continue }
                let chain = text[receiver].split(separator: ".").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "?!")) }
                    + [String(text[name])]
                guard let target = resolve(chain, from: caller, path: path, line: number) else { continue }
                found.append(Call(name: target.name, target: target, line: number))
            }
        }
        return found
    }

    private mutating func calls(of symbol: StaticSymbol) -> [Call] {
        if let known = callsBySymbol[symbol.id] { return known }
        let found = calls(path: symbol.path, from: symbol.signatureEndLine, column: symbol.bodyStartColumn,
                          to: symbol.endLine, caller: symbol).filter { $0.target.id != symbol.id }
        callsBySymbol[symbol.id] = found
        return found
    }

    // MARK: Touches

    private static let resources = ["database", "cache", "security", "AI"]
    private static let files = OrganismRegex.compile(#"FileManager\.|AtomicFile|\.write\(to|Data\(contentsOf|String\(contentsOf|os\.(ReadFile|WriteFile|Open|Create)\b|\bfs\.\w+\(|\bopen\("#)

    private func touches(path: String, from: Int, to: Int) -> [EntryScenario.Touch] {
        guard let source = sources[path], from >= 1, from <= min(to, source.code.count) else { return [] }
        var found: [String: EntryScenario.Touch] = [:]
        let last = min(to, source.code.count)
        // A line that is only the text of a string says nothing about what the code touches.
        let spoken = (from...last).map { source.bare[$0 - 1].trimmingCharacters(in: .whitespaces).isEmpty ? "" : source.code[$0 - 1] }
        // Files are read below, with reading as well as writing.
        for hit in LivingResources.read(spoken, names: names[path] ?? .init()) where hit.resource < Self.resources.count {
            found[Self.resources[hit.resource]] = .init(resource: Self.resources[hit.resource], sign: hit.sign, path: path, line: from + hit.line)
        }
        for number in from...last {
            let line = source.code[number - 1]
            guard line.utf8.count < 600, !source.bare[number - 1].trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let bare = source.bare[number - 1]
            let resource: String?
            if Self.files?.firstMatch(in: bare, range: NSRange(bare.startIndex..., in: bare)) != nil {
                resource = "files"
            } else {
                switch SourceEffects.read(bare) {
                case .outside: resource = "outside"
                case .bridge: resource = "bridge"
                default: resource = nil
                }
            }
            if let resource, found[resource] == nil {
                found[resource] = .init(resource: resource, sign: String(line.trimmingCharacters(in: .whitespaces).prefix(60)),
                                        path: path, line: number)
            }
        }
        return found.values.sorted { $0.resource < $1.resource }
    }

    // MARK: Paths

    mutating func scenario(_ entry: Entry) -> EntryScenario {
        var scenario = EntryScenario(kind: entry.kind, title: entry.title, path: entry.path, line: entry.line)
        var seen = Set<String>()
        var touched: [String: EntryScenario.Touch] = [:]
        func touch(_ found: [EntryScenario.Touch]) {
            for item in found where touched[item.resource] == nil { touched[item.resource] = item }
        }
        var stack: [(call: Call, from: String, path: String, depth: Int)] = []
        if let handler = entry.handler {
            stack.append((Call(name: handler.name, target: handler, line: entry.line), entry.actor, entry.path, 0))
        } else if let inline = entry.inline {
            let enclosing = symbol(at: entry.line, path: entry.path)
            let from = enclosing.map { $0.kind == .type ? $0.name : owner($0) } ?? (entry.path as NSString).lastPathComponent
            touch(touches(path: entry.path, from: inline.from, to: inline.to))
            scenario.steps.append(.init(from: entry.actor, to: from, call: entry.title, path: entry.path, line: entry.line))
            stack = calls(path: entry.path, from: inline.from, column: inline.column, to: inline.to, caller: enclosing)
                .reversed().map { ($0, from, entry.path, 1) }
        }
        while let next = stack.popLast() {
            let target = next.call.target
            guard seen.insert(target.id).inserted else { continue }
            if scenario.steps.count >= EntryScenarios.maxSteps { scenario.omitted += 1; continue }
            scenario.steps.append(.init(from: next.from, to: owner(target), call: target.name, path: next.path, line: next.call.line))
            if let known = touchesBySymbol[target.id] {
                touch(known)
            } else {
                let found = touches(path: target.path, from: target.startLine, to: target.endLine)
                touchesBySymbol[target.id] = found
                touch(found)
            }
            guard next.depth < EntryScenarios.maxDepth else { continue }
            for call in calls(of: target).reversed() { stack.append((call, owner(target), target.path, next.depth + 1)) }
        }
        scenario.touches = touched.values.sorted { $0.resource < $1.resource }
        return scenario
    }
}
