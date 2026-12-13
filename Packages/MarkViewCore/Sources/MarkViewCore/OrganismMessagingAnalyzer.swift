import Foundation

// MARK: - Message Bus Models

/// What a source line does with a named message subject (topic, channel, queue).
public enum OrganismMessageRole: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case publish
    case request
    case subscribe
}

/// One source line that publishes to, requests on, or subscribes to a message subject.
public struct OrganismMessageEndpoint: Codable, Equatable, Hashable, Sendable {
    public var role: OrganismMessageRole
    public var moduleId: String
    public var fileId: String
    public var filePath: String
    public var line: Int
    public var functionId: String?
    public var snippet: String
    public var code: OrganismMessageCode?

    public init(
        role: OrganismMessageRole,
        moduleId: String,
        fileId: String,
        filePath: String,
        line: Int,
        functionId: String? = nil,
        snippet: String
    ) {
        self.role = role
        self.moduleId = moduleId
        self.fileId = fileId
        self.filePath = filePath
        self.line = line
        self.functionId = functionId
        self.snippet = snippet
    }
}

/// A named subject on a message bus with every source line that sends to it or listens on it.
/// `subject` keeps the bus wildcard syntax: `*` stands for one token and `>` for the rest.
public struct OrganismMessageSubject: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var subject: String
    /// Name of the constant or helper function that defines the subject, when there is one.
    public var symbol: String?
    /// Unresolved expressions are searchable but can never join two endpoints.
    public var unresolved: Bool?
    public var publishers: [OrganismMessageEndpoint]
    public var subscribers: [OrganismMessageEndpoint]

    public init(
        id: String,
        subject: String,
        symbol: String? = nil,
        publishers: [OrganismMessageEndpoint],
        subscribers: [OrganismMessageEndpoint]
    ) {
        self.id = id
        self.subject = subject
        self.symbol = symbol
        self.publishers = publishers
        self.subscribers = subscribers
    }
}

/// One possible file-to-file delivery over the bus: a line that sends on a subject and a line that listens on a
/// subject matching it.
public struct OrganismMessageDelivery: Codable, Equatable, Hashable, Sendable {
    public var subjectId: String
    public var subscriptionId: String?
    public var subject: String
    public var role: OrganismMessageRole
    public var sourceModuleId: String
    public var targetModuleId: String
    public var sourceFileId: String
    public var targetFileId: String
    public var sourceFunctionId: String?
    public var targetFunctionId: String?
    public var sourceLine: Int
    public var targetLine: Int

    public init(
        subjectId: String,
        subscriptionId: String? = nil,
        subject: String,
        role: OrganismMessageRole,
        sourceModuleId: String,
        targetModuleId: String,
        sourceFileId: String,
        targetFileId: String,
        sourceFunctionId: String? = nil,
        targetFunctionId: String? = nil,
        sourceLine: Int,
        targetLine: Int
    ) {
        self.subjectId = subjectId
        self.subscriptionId = subscriptionId
        self.subject = subject
        self.role = role
        self.sourceModuleId = sourceModuleId
        self.targetModuleId = targetModuleId
        self.sourceFileId = sourceFileId
        self.targetFileId = targetFileId
        self.sourceFunctionId = sourceFunctionId
        self.targetFunctionId = targetFunctionId
        self.sourceLine = sourceLine
        self.targetLine = targetLine
    }
}

/// A message bus (NATS, Kafka, RabbitMQ, ...) found in the code: its subjects, who sends, who listens,
/// and the deliveries between them.
public struct OrganismMessageBus: Codable, Equatable, Sendable {
    public var id: String
    /// `"nats" | "kafka" | "rabbitmq" | "mqtt" | "pubsub" | "redis"`
    public var technology: String
    public var displayName: String
    public var subjects: [OrganismMessageSubject]
    public var deliveries: [OrganismMessageDelivery]
    public var moduleIds: [String]
    public var position: OrganismVec3

    public init(
        id: String,
        technology: String,
        displayName: String,
        subjects: [OrganismMessageSubject],
        deliveries: [OrganismMessageDelivery],
        moduleIds: [String],
        position: OrganismVec3 = .zero
    ) {
        self.id = id
        self.technology = technology
        self.displayName = displayName
        self.subjects = subjects
        self.deliveries = deliveries
        self.moduleIds = moduleIds
        self.position = position
    }
}

// MARK: - Message Bus Analyzer

/// Finds publish/subscribe communication in source text: the subjects a codebase names, the lines that send
/// to them and the lines that listen on them. Static imports cannot show this traffic, because a publisher and
/// its subscribers share only the subject string.
public enum OrganismMessagingAnalyzer {

    struct Technology {
        let id: String
        let displayName: String
        let tokens: [String]
    }

    static let technologies: [Technology] = [
        Technology(id: "nats", displayName: "NATS", tokens: [
            "nats-io/nats", "nats://", "nats.Connect(", "from 'nats'", "from \"nats\"", "require('nats')", "require(\"nats\")",
            "import nats", "async_nats", "nats::", "jetstream.JetStream", "*nats.Conn", "nats.Msg",
        ]),
        Technology(id: "kafka", displayName: "Kafka", tokens: [
            "IBM/sarama", "Shopify/sarama", "segmentio/kafka-go", "confluent_kafka", "confluent-kafka", "kafkajs",
            "KafkaProducer", "KafkaConsumer", "@KafkaListener", "rdkafka", "KafkaTemplate",
        ]),
        Technology(id: "rabbitmq", displayName: "RabbitMQ", tokens: [
            "rabbitmq/amqp091-go", "streadway/amqp", "amqplib", "import pika", "RabbitTemplate", "@RabbitListener", "lapin::",
        ]),
        Technology(id: "mqtt", displayName: "MQTT", tokens: [
            "paho.mqtt", "eclipse/paho", "from 'mqtt'", "from \"mqtt\"", "require('mqtt')", "rumqttc",
        ]),
        Technology(id: "pubsub", displayName: "Cloud Pub/Sub", tokens: [
            "cloud.google.com/go/pubsub", "google.cloud import pubsub", "@google-cloud/pubsub",
        ]),
        Technology(id: "redis", displayName: "Redis Pub/Sub", tokens: [
            ".PSubscribe(", ".psubscribe(", "redis.pubsub(", "RedisMessageListenerContainer",
        ]),
    ]

    /// A constant or helper function whose value is a subject.
    struct SubjectSymbol {
        let name: String
        let pattern: String
        let moduleId: String
        let filePath: String
        let line: Int
        let helper: Bool
    }

    private struct Occurrence {
        let pattern: String
        let symbol: SubjectSymbol?
        let file: OrganismFile
        let line: Int
        let role: OrganismMessageRole
        let snippet: String
    }

    /// Analyzes `files` and returns one bus per messaging technology that has at least one subject with a
    /// sender or a listener. Returns an empty list when the code uses no message bus.
    public static func analyze(model: OrganismProgramModel, files: [String: String]) -> [OrganismMessageBus] {
        analyzeWithDefinitions(model: model, files: files).buses
    }

    /// `analyze`, plus the modules made to define the subjects: the bus plumbing of the codebase.
    static func analyzeWithDefinitions(
        model: OrganismProgramModel,
        files: [String: String],
        code: OrganismMessageCodeIndex? = nil
    ) -> (buses: [OrganismMessageBus], subjectModuleIds: Set<String>) {
        let sortedFiles = model.files.sorted { $0.filePath < $1.filePath }

        // 1. Which technology each file talks to.
        var fileTechnology: [String: String] = [:]
        var technologyFileCount: [String: Int] = [:]
        for file in sortedFiles {
            guard let text = files[file.filePath], !text.isEmpty else { continue }
            for tech in technologies where OrganismTextScan.containsAny(text, tech.tokens) {
                fileTechnology[file.filePath] = tech.id
                technologyFileCount[tech.id, default: 0] += 1
                break
            }
        }
        guard let dominant = technologyFileCount.max(by: { lhs, rhs in
            lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key
        })?.key else { return ([], []) }

        var moduleTechnology: [String: String] = [:]
        for file in sortedFiles {
            if let tech = fileTechnology[file.filePath], moduleTechnology[file.moduleId] == nil {
                moduleTechnology[file.moduleId] = tech
            }
        }

        // 2. Subject constants and helper functions.
        var linesByFile: [String: [String]] = [:]
        linesByFile.reserveCapacity(sortedFiles.count)
        for file in sortedFiles {
            guard let text = files[file.filePath], !text.isEmpty else { continue }
            linesByFile[file.filePath] = RevisionFileContent.normalizedLines(text)
        }
        let symbols = collectSubjectSymbols(files: sortedFiles, linesByFile: linesByFile, texts: files)
        let routeIndex = code ?? OrganismMessageCodeIndex(model: model, files: files)

        // 3. Every line that uses a subject, with what it does.
        var functionsByFile: [String: [OrganismFunction]] = [:]
        for fn in model.functions { functionsByFile[fn.filePath, default: []].append(fn) }

        var symbolHashes = Set<UInt64>()
        symbolHashes.reserveCapacity(symbols.count)
        for name in symbols.keys { symbolHashes.insert(fnv1a(Array(name.utf8)[...])) }

        var occurrences: [Occurrence] = []
        for file in sortedFiles {
            guard let lines = linesByFile[file.filePath], let text = files[file.filePath] else { continue }
            let inMessagingFile = fileTechnology[file.filePath] != nil
            var symbolHits = symbols.isEmpty ? [:] : scanSymbolHits(in: text, hashes: symbolHashes, symbols: symbols)
            let technology = fileTechnology[file.filePath] ?? moduleTechnology[file.moduleId] ?? (symbolHits.isEmpty ? nil : dominant)
            let nats = file.language == "go" && technology == "nats"
            if symbolHits.isEmpty && !inMessagingFile && !nats { continue }

            var candidateLines = Set(symbolHits.keys)
            if inMessagingFile {
                for (idx, rawLine) in lines.enumerated() where rawLine.utf8.contains(where: { $0 == 0x22 || $0 == 0x27 || $0 == 0x60 }) {
                    candidateLines.insert(idx)
                }
            }
            let codeLines = nats ? StaticDependencyTracer.stripCommentsAndStrings(text, language: .go) : []
            if nats {
                for (idx, line) in codeLines.enumerated() where OrganismTextScan.containsAny(line, [".Publish(", ".Subscribe(", ".QueueSubscribe(", ".Request("]) {
                    candidateLines.insert(idx)
                }
            }
            for idx in candidateLines.sorted() where idx < lines.count {
                let rawLine = lines[idx]
                guard rawLine.utf8.count < 600 else { continue }
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || isCommentLine(trimmed) { continue }

                // For a direct NATS operation only the first argument is a subject.
                // A dotted group name or a payload literal must never become a topic.
                if nats, let call = trimmed.firstMatch(of: #/\.(Publish|Subscribe|QueueSubscribe|Request)\(\s*([^,]+),/#) {
                    guard codeLines.indices.contains(idx), codeLines[idx].contains("." + call.1 + "(") else { continue }
                    let expression = call.2.trimmingCharacters(in: .whitespaces)
                    let role: OrganismMessageRole = call.1 == "Publish" ? .publish : call.1 == "Request" ? .request : .subscribe
                    let literal = expression.wholeMatch(of: #/["`]([\w.*>/-]+)["`]/#).map { String($0.1) }
                    let symbol = routeIndex.subject(expression, file: file, line: idx + 1, symbols: symbols)
                    occurrences.append(Occurrence(
                        pattern: literal ?? symbol?.pattern ?? "Dynamic · " + String(expression.prefix(80)),
                        symbol: symbol, file: file, line: idx + 1, role: role, snippet: String(trimmed.prefix(256))
                    ))
                    continue
                }
                // The operation above already accounts for NATS assignments. Do not
                // promote a local variable's initializer to a second publication.
                if nats, trimmed.contains("="), !trimmed.contains("FilterSubject") { continue }
                var found: [(pattern: String, symbol: SubjectSymbol?, token: String)] = []
                for ident in symbolHits.removeValue(forKey: idx) ?? [] {
                    let sym: SubjectSymbol
                    if nats {
                        guard codeLines.indices.contains(idx) else { continue }
                        let refs = codeLines[idx].matches(of: #/\b(?:\w+\.)?(\w+)\b/#).filter { $0.1 == ident }
                        guard refs.count == 1, let ref = refs.first,
                              let resolved = routeIndex.subject(String(ref.0), file: file, line: idx + 1, symbols: symbols) else { continue }
                        sym = resolved
                    } else {
                        guard let options = symbols[ident], options.count == 1, let unique = options.first else { continue }
                        sym = unique
                    }
                    if sym.filePath == file.filePath && sym.line == idx + 1 { continue }
                    found.append((sym.pattern, sym, ident))
                }
                if found.isEmpty, inMessagingFile {
                    for literal in stringLiterals(in: trimmed) {
                        let pattern = normalizeSubjectPattern(literal)
                        if looksLikeSubject(pattern, requireDots: 1) { found.append((pattern, nil, literal)) }
                    }
                }
                for hit in found {
                    guard let role = resolveRole(lines: lines, index: idx, token: hit.token, isLiteral: hit.symbol == nil) else { continue }
                    let snippet = trimmed.count > 140 ? String(trimmed.prefix(137)) + "..." : trimmed
                    occurrences.append(Occurrence(
                        pattern: hit.pattern, symbol: hit.symbol, file: file, line: idx + 1, role: role, snippet: snippet
                    ))
                }
            }
        }
        guard !occurrences.isEmpty else { return ([], []) }

        // 4. Group into subjects per technology.
        struct SubjectDraft {
            var symbol: String?
            var publishers: [OrganismMessageEndpoint] = []
            var subscribers: [OrganismMessageEndpoint] = []
            var seen = Set<String>()
        }
        var drafts: [String: [String: SubjectDraft]] = [:]
        for occ in occurrences {
            let tech = fileTechnology[occ.file.filePath] ?? moduleTechnology[occ.file.moduleId] ?? dominant
            var draft = drafts[tech]?[occ.pattern] ?? SubjectDraft()
            let key = "\(occ.role.rawValue)|\(occ.file.filePath)|\(occ.line)"
            guard draft.seen.insert(key).inserted else { continue }
            if draft.symbol == nil { draft.symbol = occ.symbol?.name }
            var endpoint = OrganismMessageEndpoint(
                role: occ.role, moduleId: occ.file.moduleId, fileId: occ.file.id, filePath: occ.file.filePath,
                line: occ.line,
                functionId: enclosingFunctionId(in: functionsByFile[occ.file.filePath] ?? [], line: occ.line),
                snippet: occ.snippet
            )
            endpoint.code = routeIndex.evidence(for: endpoint, symbol: occ.symbol)
            if occ.role == .subscribe { draft.subscribers.append(endpoint) } else { draft.publishers.append(endpoint) }
            drafts[tech, default: [:]][occ.pattern] = draft
        }

        var buses: [OrganismMessageBus] = []
        for tech in technologies {
            guard let techDrafts = drafts[tech.id], !techDrafts.isEmpty else { continue }
            let subjects = techDrafts.keys.sorted().map { pattern -> OrganismMessageSubject in
                let draft = techDrafts[pattern]!
                var topic = OrganismMessageSubject(
                    id: "subject:\(tech.id):\(pattern)", subject: pattern, symbol: draft.symbol,
                    publishers: draft.publishers, subscribers: draft.subscribers
                )
                if pattern.hasPrefix("Dynamic · ") { topic.unresolved = true }
                return topic
            }
            let deliveries = buildDeliveries(subjects: subjects, technology: tech.id)
            var moduleIds = Set<String>()
            for subject in subjects {
                for ep in subject.publishers { moduleIds.insert(ep.moduleId) }
                for ep in subject.subscribers { moduleIds.insert(ep.moduleId) }
            }
            buses.append(OrganismMessageBus(
                id: "bus:\(tech.id)", technology: tech.id, displayName: tech.displayName,
                subjects: subjects, deliveries: deliveries, moduleIds: moduleIds.sorted()
            ))
        }
        // A module is bus plumbing when defining subjects is much of what it holds: three or more subjects, in at
        // least a third of its files. A service that keeps a few subject constants beside its logic is not.
        var definitionsPerModule: [String: Int] = [:]
        var definingFilesPerModule: [String: Set<String>] = [:]
        for symbol in symbols.values.joined() {
            definitionsPerModule[symbol.moduleId, default: 0] += 1
            definingFilesPerModule[symbol.moduleId, default: []].insert(symbol.filePath)
        }
        var filesPerModule: [String: Int] = [:]
        for file in model.files { filesPerModule[file.moduleId, default: 0] += 1 }
        let subjectModuleIds = Set(definitionsPerModule.filter { entry in
            guard entry.value >= 3 else { return false }
            let defining = definingFilesPerModule[entry.key]?.count ?? 0
            return Double(defining) >= Double(max(1, filesPerModule[entry.key] ?? 1)) * 0.34
        }.keys)
        return (buses, buses.isEmpty ? [] : subjectModuleIds)
    }

    // MARK: - Subject Matching

    /// True when a message sent on `sent` reaches a listener on `listened`. Both may hold wildcards: `*` is one
    /// token (in a sent subject it stands for a value known only at run time) and `>` is one or more trailing tokens.
    public static func subjectMatches(sent: String, listened: String) -> Bool {
        if sent == listened { return true }
        if listened.split(separator: ".").dropLast().contains(">") { return false }
        let s = sent.split(separator: ".", omittingEmptySubsequences: false)
        let l = listened.split(separator: ".", omittingEmptySubsequences: false)
        var i = 0
        while i < s.count && i < l.count {
            let a = s[i], b = l[i]
            if b == ">" { return true }
            if a == ">" { return true }
            if a != b && a != "*" && b != "*" { return false }
            i += 1
        }
        return s.count == l.count
    }

    private static func buildDeliveries(subjects: [OrganismMessageSubject], technology: String) -> [OrganismMessageDelivery] {
        var deliveries: [OrganismMessageDelivery] = []
        var seen = Set<String>()
        let listening = subjects.filter { !$0.subscribers.isEmpty && $0.unresolved != true }
        for sentSubject in subjects where !sentSubject.publishers.isEmpty && sentSubject.unresolved != true {
            for listenedSubject in listening {
                guard sentSubject.subject == listenedSubject.subject ||
                    (technology == "nats" && subjectMatches(sent: sentSubject.subject, listened: listenedSubject.subject)) else { continue }
                for pub in sentSubject.publishers {
                    for sub in listenedSubject.subscribers {
                        if pub.filePath == sub.filePath && pub.line == sub.line { continue }
                        if let source = pub.code?.broker, let target = sub.code?.broker, source != target { continue }
                        let key = "\(sentSubject.id)|\(pub.fileId):\(pub.line)|\(listenedSubject.id)|\(sub.fileId):\(sub.line)"
                        guard seen.insert(key).inserted else { continue }
                        deliveries.append(OrganismMessageDelivery(
                            subjectId: sentSubject.id, subscriptionId: listenedSubject.id,
                            subject: sentSubject.subject, role: pub.role,
                            sourceModuleId: pub.moduleId, targetModuleId: sub.moduleId,
                            sourceFileId: pub.fileId, targetFileId: sub.fileId,
                            sourceFunctionId: pub.functionId, targetFunctionId: sub.functionId,
                            sourceLine: pub.line, targetLine: sub.line
                        ))
                    }
                }
            }
        }
        return deliveries
    }

    // MARK: - Subject Symbols

    private static let constantRegex = try? NSRegularExpression(
        pattern: #"\b([A-Za-z_][A-Za-z0-9_]*)\s*(?::\s*[A-Za-z_][\w.\[\]<>?]*)?\s*=\s*(?:f|String\.format\(|fmt\.Sprintf\()?(["'`])([^"'`\s]{3,160})\2"#
    )
    private static let functionRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:export\s+)?(?:public\s+|private\s+|internal\s+|static\s+)*(?:func|function|def|fn|fun)\s+(?:\([^)]*\)\s*)?([A-Za-z_][A-Za-z0-9_]*)\s*[(<]"#
    )
    private static let returnLiteralRegex = try? NSRegularExpression(
        pattern: #"\breturn\b[^"'`]*(["'`])([^"'`\s]{3,160})\1(.*)$"#
    )
    private static let subjectNameHints = ["subject", "topic", "routingkey", "queuename", "channelname"]
    private static let subjectPathHints = ["subjects", "topics"]
    private static let subjectNameHintBytes: [[UInt8]] = subjectNameHints.map { Array($0.utf8) }

    /// True when the text names a subject hint in any letter case. It runs over every line of the repository, so it
    /// compares bytes instead of making a lower-case copy or asking Foundation for a case-insensitive search.
    static func namesSubjectHint(_ text: String) -> Bool {
        var copy = text
        return copy.withUTF8 { bytes in
            let count = bytes.count
            for needle in subjectNameHintBytes {
                let length = needle.count
                guard count >= length else { continue }
                let first = needle[0]
                var start = 0
                while start <= count - length {
                    if bytes[start] | 0x20 == first {
                        var offset = 1
                        while offset < length && bytes[start + offset] | 0x20 == needle[offset] { offset += 1 }
                        if offset == length { return true }
                    }
                    start += 1
                }
            }
            return false
        }
    }

    static func collectSubjectSymbols(files: [OrganismFile], linesByFile: [String: [String]], texts: [String: String]) -> [String: [SubjectSymbol]] {
        var symbols: [String: [SubjectSymbol]] = [:]
        guard let constantRegex, let functionRegex, let returnLiteralRegex else { return symbols }

        func record(_ name: String, _ rawValue: String, file: OrganismFile, line: Int, pathHinted: Bool, helper: Bool = false) {
            guard name.count >= 6 else { return }
            let pattern = normalizeSubjectPattern(rawValue)
            let lowerName = name.lowercased()
            let nameHinted = subjectNameHints.contains { lowerName.contains($0) }
            // A plain dotted string is a subject only when its name says so, or when it is an exported constant of a
            // subjects file: `version = "1.2.3"`, `eventType = "risk.approved"` and `file = "a.b.json"` are not subjects.
            let exported = name.first?.isUppercase == true
            guard nameHinted || (pathHinted && exported) else { return }
            guard looksLikeSubject(pattern, requireDots: lowerName.contains("topic") || lowerName.contains("queue") ? 0 : 1) else { return }
            symbols[name, default: []].append(SubjectSymbol(name: name, pattern: pattern, moduleId: file.moduleId,
                                                          filePath: file.filePath, line: line, helper: helper))
        }

        for file in files {
            guard let lines = linesByFile[file.filePath] else { continue }
            let lowerPath = file.filePath.lowercased()
            let pathHinted = subjectPathHints.contains { lowerPath.contains($0) }
            if !pathHinted {
                guard let text = texts[file.filePath], namesSubjectHint(text) else { continue }
            }
            // Only package constants have a stable Go subject value. Track depth
            // on masked source so strings and comments cannot introduce scopes.
            let go = file.language == "go"
            let code = go ? StaticDependencyTracer.stripCommentsAndStrings(texts[file.filePath] ?? "", language: .go) : []
            var depth = 0, constants = false
            for (idx, line) in lines.enumerated() {
                if go {
                    guard code.indices.contains(idx) else { continue }
                    let syntax = code[idx]
                    let top = depth == 0
                    for character in syntax where character == "{" || character == "}" { depth += character == "{" ? 1 : -1 }
                    guard top, line.utf8.count < 400 else { continue }
                    if syntax.contains(#/^\s*const\s*\(/#) { constants = true; continue }
                    if syntax.contains(#/^\s*\)/#) { constants = false; continue }
                    guard constants || syntax.contains(#/^\s*(?:const|func)\s+\w/#) else { continue }
                    if !syntax.contains(#/^\s*func\s+\w/#) {
                        guard let value = line.wholeMatch(of: #/\s*(?:const\s+)?(\w+)(?:\s+string)?\s*=\s*["`]([\w.*>-]+)["`]\s*(?://.*)?/#),
                              syntax.contains(value.1) else { continue }
                        record(String(value.1), String(value.2), file: file, line: idx + 1, pathHinted: pathHinted)
                        continue
                    }
                }
                guard line.utf8.count < 400 else { continue }
                // Cheap gate before any regular expression: this loop sees every line of the repository.
                guard pathHinted || namesSubjectHint(line) else { continue }
                let hasQuote = line.contains("\"") || line.contains("'") || line.contains("`")
                if !go, hasQuote, line.contains("=") {
                    let range = NSRange(line.startIndex..., in: line)
                    if let match = constantRegex.firstMatch(in: line, range: range),
                       let nameRange = Range(match.range(at: 1), in: line),
                       let valueRange = Range(match.range(at: 3), in: line) {
                        record(String(line[nameRange]), String(line[valueRange]), file: file, line: idx + 1, pathHinted: pathHinted)
                    }
                }
                // A helper that builds a subject: `func SubjectOrderCancel(id string) string { return fmt.Sprintf("cmd.order.cancel.%s", id) }`.
                guard line.contains("func") || line.contains("def ") || line.contains("fn ") || line.contains("fun ") else { continue }
                let range = NSRange(line.startIndex..., in: line)
                if let match = functionRegex.firstMatch(in: line, range: range),
                   let nameRange = Range(match.range(at: 1), in: line) {
                    let name = String(line[nameRange])
                    for bodyIdx in idx...min(lines.count - 1, idx + 3) {
                        let body = lines[bodyIdx]
                        if go {
                            // Only a direct, unconditional return belongs to a
                            // helper. Stop before another function or branch.
                            guard code.indices.contains(bodyIdx) else { break }
                            let statement = bodyIdx == idx ? code[bodyIdx].drop(while: { $0 != "{" }).dropFirst() : code[bodyIdx][...]
                            if statement.allSatisfy(\.isWhitespace) { continue }
                            guard statement.contains(#/^\s*return\b/#) else { break }
                        }
                        guard body.contains("return") else { continue }
                        let bodyRange = NSRange(body.startIndex..., in: body)
                        if let ret = returnLiteralRegex.firstMatch(in: body, range: bodyRange),
                           let valueRange = Range(ret.range(at: 2), in: body) {
                            var value = String(body[valueRange])
                            // `"exec." + id` or `"exec." + id + ".send"`: what is appended is a run-time token.
                            if let restRange = Range(ret.range(at: 3), in: body) {
                                let rest = body[restRange]
                                if rest.contains("+") {
                                    value += value.hasSuffix(".") ? "*" : ""
                                    for tail in stringLiterals(in: String(rest)) where tail.hasPrefix(".") {
                                        value += tail.hasSuffix(".") ? tail + "*" : tail
                                    }
                                }
                            }
                            record(name, value, file: file, line: idx + 1, pathHinted: pathHinted, helper: true)
                        }
                        break
                    }
                }
            }
        }
        return symbols
    }

    private static let placeholderRegex = try? NSRegularExpression(
        pattern: #"%[-+0-9.]*[sdvqxXfgt]|\$\{[^}]*\}|\{[^}]*\}|<[A-Za-z_]+>|:[A-Za-z_]+\b"#
    )

    /// Replaces format placeholders (`%s`, `${id}`, `{id}`) with the `*` wildcard.
    static func normalizeSubjectPattern(_ raw: String) -> String {
        guard let placeholderRegex else { return raw }
        let range = NSRange(raw.startIndex..., in: raw)
        return placeholderRegex.stringByReplacingMatches(in: raw, range: range, withTemplate: "*")
    }

    private static let nonSubjectSuffixes: Set<String> = [
        "go", "ts", "tsx", "js", "jsx", "json", "yaml", "yml", "md", "txt", "swift", "py", "rs", "java", "kt", "html",
        "css", "png", "jpg", "svg", "log", "db", "sql", "proto", "sh", "toml", "lock", "com", "org", "io", "net", "dev",
        "app", "csv", "xml", "pdf", "zip", "gz", "env", "conf", "ini", "sock", "pid", "tmp", "bak", "exe", "mjs", "cjs",
    ]

    /// A subject is dot-separated tokens of word characters, with `*` and `>` wildcards.
    static func looksLikeSubject(_ value: String, requireDots: Int) -> Bool {
        guard value.utf8.count >= 3, value.utf8.count <= 160 else { return false }
        if value.contains("/") || value.contains("\\") || value.contains("@") || value.contains("=")
            || value.contains("(") || value.contains(",") || value.contains(";") || value.contains("%") { return false }
        let tokens = value.split(separator: ".", omittingEmptySubsequences: false)
        guard tokens.count - 1 >= requireDots else { return false }
        var hasWord = false
        for token in tokens {
            if token.isEmpty { return false }
            if token == "*" || token == ">" { continue }
            for scalar in token.unicodeScalars {
                let v = scalar.value
                let ok = (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
                    || v == 0x5F || v == 0x2D || v == 0x2A || v == 0x3A
                if !ok { return false }
            }
            if token.unicodeScalars.contains(where: { ($0.value >= 0x41 && $0.value <= 0x5A) || ($0.value >= 0x61 && $0.value <= 0x7A) }) {
                hasWord = true
            }
        }
        guard hasWord else { return false }
        if tokens.count >= 2, let last = tokens.last, nonSubjectSuffixes.contains(last.lowercased()) { return false }
        if tokens.count == 2, let first = tokens.first, first.first?.isUppercase == true { return false }
        return true
    }

    // MARK: - Role Resolution

    private static let subscribeVerbs = [
        "subscribe", "filtersubject", "consume", "listen", "addhandler", "handlefunc", "onmessage", "@kafkalistener",
        "@rabbitlistener", "bindqueue", "queuebind",
    ]
    private static let requestVerbs = ["request("]
    private static let publishVerbs = ["publish", "emit(", "produce", "sendmessage", "send(", "writemessages", "basicpublish"]
    private static let assignmentRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:const\s+|let\s+|var\s+|final\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*(?::\s*[\w.\[\]<>?]+\s*)?(?::=|=)\s*"#
    )

    /// Decides what the line at `index` does with the subject named by `token`: the verb on the line itself,
    /// else the verb used with the variable the subject is assigned to, else the verb opening the enclosing list.
    private static func resolveRole(lines: [String], index: Int, token: String, isLiteral: Bool) -> OrganismMessageRole? {
        let line = lines[index]
        if let role = verbRole(in: line, before: token) { return role }

        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("case ") && trimmed.hasSuffix(":") { return .subscribe }

        if let assignmentRegex,
           let match = assignmentRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let nameRange = Range(match.range(at: 1), in: line) {
            let variable = String(line[nameRange])
            if variable.count >= 2, variable != token {
                // A literal assigned to a variable is a subject only when the variable says so:
                // `event := NewEnvelope("svc", "order.submitted")` carries an event type, not a subject.
                if isLiteral {
                    let lowerVariable = variable.lowercased()
                    guard lowerVariable.contains("subj") || lowerVariable.contains("topic") else { return nil }
                }
                let end = min(lines.count - 1, index + 60)
                if index + 1 <= end {
                    for next in (index + 1)...end {
                        let candidate = lines[next]
                        if candidate.hasPrefix("func ") || candidate.hasPrefix("}") { break }
                        guard identifiers(in: candidate).contains(variable) else { continue }
                        if let role = verbRole(in: candidate, before: variable) { return role }
                    }
                }
                return nil
            }
        }

        // A bare entry of a multi-line list: `FilterSubjects: []string{` a few lines above.
        var back = index - 1
        var steps = 0
        while back >= 0 && steps < 14 {
            let candidate = lines[back].trimmingCharacters(in: .whitespaces)
            if candidate.isEmpty || candidate.hasPrefix("func ") || candidate == "}" || candidate == "}," { break }
            if candidate.hasSuffix("{") || candidate.hasSuffix("(") || candidate.hasSuffix("[") {
                return verbRole(in: candidate, before: nil)
            }
            back -= 1
            steps += 1
        }
        return nil
    }

    /// The messaging verb on `line`, ignoring `token` itself (a subject may be called `SubjectMarketdataSubscribe`).
    private static func verbRole(in line: String, before token: String?) -> OrganismMessageRole? {
        var lower = line.lowercased()
        if let token, !token.isEmpty {
            lower = lower.replacingOccurrences(of: token.lowercased(), with: " ")
        }
        func lastIndex(of verbs: [String]) -> String.Index? {
            var best: String.Index?
            for verb in verbs {
                if let range = lower.range(of: verb, options: .backwards), best == nil || range.lowerBound > best! {
                    best = range.lowerBound
                }
            }
            return best
        }
        let sub = lastIndex(of: subscribeVerbs)
        let req = lastIndex(of: requestVerbs)
        let pub = lastIndex(of: publishVerbs)
        let candidates: [(OrganismMessageRole, String.Index)] = [
            sub.map { (.subscribe, $0) }, req.map { (.request, $0) }, pub.map { (.publish, $0) },
        ].compactMap { $0 }
        return candidates.max { $0.1 < $1.1 }?.0
    }

    // MARK: - Text Helpers

    private static func isCommentLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*")
    }

    /// Identifiers on a line, without regular expressions (this runs on every line of the repository).
    static func identifiers(in line: String) -> [String] {
        var result: [String] = []
        var current: [UInt8] = []
        var inString: UInt8 = 0
        func flush() {
            if current.count >= 4, !(current[0] >= 0x30 && current[0] <= 0x39) {
                result.append(String(decoding: current, as: UTF8.self))
            }
            current.removeAll(keepingCapacity: true)
        }
        for byte in line.utf8 {
            if inString != 0 {
                if byte == inString { inString = 0 }
                continue
            }
            if byte == 0x22 || byte == 0x27 || byte == 0x60 {
                flush()
                inString = byte
                continue
            }
            let isIdent = (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
            if isIdent { current.append(byte) } else { flush() }
        }
        flush()
        return result
    }

    static func fnv1a(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    /// Finds uses of the known subject symbols in a whole file: zero-based line index to symbol names. It hashes
    /// identifiers in place and builds a string only on a hash match, because it runs over every file.
    static func scanSymbolHits(in text: String, hashes: Set<UInt64>, symbols: [String: [SubjectSymbol]]) -> [Int: [String]] {
        var hits: [Int: [String]] = [:]
        let bytes = Array(text.utf8)
        var line = 0
        var start = -1
        var quote: UInt8 = 0
        var index = 0
        let count = bytes.count
        while index <= count {
            let byte: UInt8 = index < count ? bytes[index] : 0x0A
            let isIdent = (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
            if quote != 0 {
                if byte == quote || byte == 0x0A { quote = 0 }
            } else if isIdent {
                if start < 0 { start = index }
            } else {
                if start >= 0 {
                    if index - start >= 6, hashes.contains(fnv1a(bytes[start..<index])) {
                        let name = String(decoding: bytes[start..<index], as: UTF8.self)
                        if symbols[name] != nil { hits[line, default: []].append(name) }
                    }
                    start = -1
                }
                if byte == 0x22 || byte == 0x27 || byte == 0x60 { quote = byte }
            }
            if byte == 0x0A { line += 1 }
            index += 1
        }
        return hits
    }

    /// Contents of the quoted literals on a line.
    static func stringLiterals(in line: String) -> [String] {
        var result: [String] = []
        var current: [UInt8] = []
        var quote: UInt8 = 0
        for byte in line.utf8 {
            if quote != 0 {
                if byte == quote {
                    result.append(String(decoding: current, as: UTF8.self))
                    current.removeAll(keepingCapacity: true)
                    quote = 0
                } else {
                    current.append(byte)
                }
            } else if byte == 0x22 || byte == 0x27 || byte == 0x60 {
                quote = byte
            }
        }
        return result
    }

    private static func enclosingFunctionId(in functions: [OrganismFunction], line: Int) -> String? {
        var best: OrganismFunction?
        for fn in functions {
            let start = fn.sourceLocation.line
            let end = fn.sourceLocation.endLine ?? start
            guard line >= start && line <= end else { continue }
            if best == nil || start > best!.sourceLocation.line { best = fn }
        }
        return best?.id
    }
}
