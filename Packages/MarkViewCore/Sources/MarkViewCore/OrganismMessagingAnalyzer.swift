import Foundation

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

    /// Which technology each file and module talks to, and the one most files use.
    struct TechnologyUse {
        let byFile: [String: String]
        let byModule: [String: String]
        let dominant: String

        /// The technology of `file`: its own, else its module's, else the dominant one.
        func technology(of file: OrganismFile) -> String {
            byFile[file.filePath] ?? byModule[file.moduleId] ?? dominant
        }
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
        guard let use = technologyUse(of: sortedFiles, texts: files) else { return ([], []) }

        // 2. Subject constants and helper functions.
        let linesByFile = linesByFile(of: sortedFiles, texts: files)
        let symbols = collectSubjectSymbols(files: sortedFiles, linesByFile: linesByFile, texts: files)
        let routeIndex = code ?? OrganismMessageCodeIndex(model: model, files: files)

        // 3. Every line that uses a subject, with what it does.
        let scanner = SubjectUseScanner(symbols: symbols, use: use, routeIndex: routeIndex)
        let occurrences = sortedFiles.flatMap { file -> [Occurrence] in
            guard let lines = linesByFile[file.filePath], let text = files[file.filePath] else { return [] }
            return scanner.occurrences(in: file, lines: lines, text: text)
        }
        guard !occurrences.isEmpty else { return ([], []) }

        // 4. Group into subjects per technology.
        let buses = buses(from: occurrences, model: model, use: use, routeIndex: routeIndex)
        return (buses, buses.isEmpty ? [] : subjectModuleIds(of: symbols, files: model.files))
    }

    private static func technologyUse(of sortedFiles: [OrganismFile], texts: [String: String]) -> TechnologyUse? {
        var byFile: [String: String] = [:]
        var fileCounts: [String: Int] = [:]
        for file in sortedFiles {
            guard let text = texts[file.filePath], !text.isEmpty,
                  let tech = technologies.first(where: { OrganismTextScan.containsAny(text, $0.tokens) }) else { continue }
            byFile[file.filePath] = tech.id
            fileCounts[tech.id, default: 0] += 1
        }
        guard let dominant = fileCounts.max(by: { lhs, rhs in
            lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key
        })?.key else { return nil }

        var byModule: [String: String] = [:]
        for file in sortedFiles {
            if let tech = byFile[file.filePath], byModule[file.moduleId] == nil {
                byModule[file.moduleId] = tech
            }
        }
        return TechnologyUse(byFile: byFile, byModule: byModule, dominant: dominant)
    }

    private static func linesByFile(of files: [OrganismFile], texts: [String: String]) -> [String: [String]] {
        var result: [String: [String]] = [:]
        result.reserveCapacity(files.count)
        for file in files {
            guard let text = texts[file.filePath], !text.isEmpty else { continue }
            result[file.filePath] = RevisionFileContent.normalizedLines(text)
        }
        return result
    }

    /// A module is bus plumbing when defining subjects is much of what it holds: three or more subjects, in at
    /// least a third of its files. A service that keeps a few subject constants beside its logic is not.
    private static func subjectModuleIds(of symbols: [String: [SubjectSymbol]], files: [OrganismFile]) -> Set<String> {
        var definitionsPerModule: [String: Int] = [:]
        var definingFilesPerModule: [String: Set<String>] = [:]
        for symbol in symbols.values.joined() {
            definitionsPerModule[symbol.moduleId, default: 0] += 1
            definingFilesPerModule[symbol.moduleId, default: []].insert(symbol.filePath)
        }
        var filesPerModule: [String: Int] = [:]
        for file in files { filesPerModule[file.moduleId, default: 0] += 1 }
        return Set(definitionsPerModule.filter { entry in
            guard entry.value >= 3 else { return false }
            let defining = definingFilesPerModule[entry.key]?.count ?? 0
            return Double(defining) >= Double(max(1, filesPerModule[entry.key] ?? 1)) * 0.34
        }.keys)
    }
}
