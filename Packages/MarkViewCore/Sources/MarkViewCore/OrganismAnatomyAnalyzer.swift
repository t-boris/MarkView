import Foundation

/// Analyzes production source files to build the Living Biological Anatomy of a codebase
/// (DEC-013, DEC-014): noise filtering, live working-tree reading, physiological system
/// classification, transport protocol detection, external boundary exchanges, vital flows,
/// and executive body profile synthesis.
public enum OrganismAnatomyAnalyzer {

    // MARK: - Production Noise Filtering

    private static let testDirectoryNames: Set<String> = [
        "tests", "test", "__tests__", "spec", "specs", "fixtures", "fixture", "testdata", "test_data",
        "__mocks__", "mocks", "stubs", "fakes", "snapshots", "__snapshots__", "testsupport",
        "testhelpers", "testing", "e2e", "integration-tests", "integration_tests", "unit-tests",
        "unit_tests", "uitests", "unittests", "hostedtests", "benchmarks", "bench", "cypress", "playwright",
    ]

    private static let docDirectoryNames: Set<String> = [
        "docs", "doc", "documentation", "handoffs", "examples", "example", "samples", "sample",
        "demo", "demos", "presentations", "presentation", "tasks", "notes", "rfcs", "adr", "adrs",
        "stories", "storybook", ".storybook",
    ]

    private static let toolingDirectoryNames: Set<String> = [
        ".github", ".gitlab", ".circleci", ".buildkite", ".husky", ".vscode", ".idea",
        "vendor", "third_party", "third-party", "node_modules", "pods", "deriveddata", ".build",
        "dist", "coverage", "__pycache__", ".git", ProjectPaths.localFolderName, ProjectPaths.insightFolderName,
    ]

    private static let noiseSubpathPrefixes: [String] = [
        "tools/tests/", "tools/lint/", "tools/ci/", "tools/web-vendor/",
        "scripts/ci/", "scripts/lint/", "scripts/tests/",
    ]

    private static let docExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "txt", "rst", "adoc", "asciidoc", "org", "rtf", "pdf", "tex",
    ]

    private static let configAndAssetExtensions: Set<String> = [
        "pbxproj", "xcconfig", "plist", "entitlements", "xcworkspacedata", "xcscheme",
        "lock", "sum", "resolved", "json", "jsonc", "jsonl", "yaml", "yml", "toml", "xml",
        "ini", "cfg", "conf", "properties", "env", "csv", "tsv",
        "svg", "png", "jpg", "jpeg", "gif", "webp", "ico", "icns", "bmp", "tiff", "tif", "heic",
        "woff", "woff2", "ttf", "otf", "eot", "mp3", "mp4", "wav", "mov", "avi", "webm", "ogg",
        "zip", "tar", "gz", "tgz", "bz2", "xz", "dmg", "pkg", "jar", "war", "whl",
        "pyc", "pyo", "o", "a", "dylib", "so", "dll", "exe", "bin", "diff", "patch", "log", "bak", "tmp", "swp", "map",
    ]

    private enum NoiseCategory { case test, doc, config }

    /// Returns true if `relativePath` is test, documentation, fixture, vendor bundle, or build/config noise
    /// that should be excluded from the production organism by default (DEC-013).
    public static func isNoisePath(_ relativePath: String) -> Bool {
        noiseCategory(for: relativePath) != nil
    }

    /// True for a test, spec, mock or fixture file, by the same path rules that keep tests out of the organism.
    public static func isTestPath(_ relativePath: String) -> Bool {
        noiseCategory(for: relativePath) == .test
    }

    private static func noiseCategory(for rawPath: String) -> NoiseCategory? {
        let norm = OrganismModelBuilder.normalizeRelativePath(rawPath)
        guard !norm.isEmpty else { return .config }

        let lowerPath = norm.lowercased()
        for prefix in noiseSubpathPrefixes where lowerPath.hasPrefix(prefix) {
            return prefix.contains("tests") ? .test : .config
        }

        let segments = norm.split(separator: "/").map(String.init)
        guard let fileName = segments.last else { return .config }
        for dir in segments.dropLast() {
            let dirLower = dir.lowercased()
            if testDirectoryNames.contains(dirLower)
                || dir.hasSuffix("Tests") || dir.hasSuffix("UITests")
                || dir.hasSuffix("UnitTests") || dir.hasSuffix("HostedTests")
                || dirLower.hasSuffix("_tests") || dirLower.hasSuffix("-tests")
                || dirLower.hasSuffix("_test") || dirLower.hasSuffix("-test") {
                return .test
            }
            if docDirectoryNames.contains(dirLower) { return .doc }
            if toolingDirectoryNames.contains(dirLower)
                || dirLower.hasSuffix(".xcodeproj") || dirLower.hasSuffix(".xcworkspace")
                || dirLower.hasSuffix(".xcassets") || dirLower.hasSuffix(".lproj") || dirLower.hasSuffix(".bundle") {
                return .config
            }
        }

        let fileLower = fileName.lowercased()
        if fileLower.hasSuffix(".min.js") || fileLower.hasSuffix(".min.css")
            || fileLower.hasSuffix(".bundle.js") || fileLower.hasSuffix(".bundled.js")
            || fileLower.hasSuffix(".chunk.js") || fileLower.hasPrefix(".") {
            return .config
        }

        let ext = (fileName as NSString).pathExtension.lowercased()
        let stem = ext.isEmpty ? fileName : (fileName as NSString).deletingPathExtension
        let stemLower = stem.lowercased()

        if fileLower.contains(".test.") || fileLower.contains(".spec.")
            || fileLower.contains(".stories.") || fileLower.contains(".mock.")
            || stemLower.hasSuffix("_test") || stemLower.hasSuffix("_tests") || stemLower.hasSuffix("_spec")
            || stemLower.hasSuffix("-test") || stemLower.hasSuffix("-tests") || stemLower.hasSuffix("-spec")
            || stemLower.hasPrefix("test_") || stemLower.hasPrefix("spec_")
            || stem.hasSuffix("Test") || stem.hasSuffix("Tests") || stem.hasSuffix("Spec") || stem.hasSuffix("Specs")
            || stem.hasPrefix("Mock") || stemLower.contains("fixture")
            || stemLower == "test" || stemLower == "tests" || stemLower == "conftest" {
            return .test
        }

        if docExtensions.contains(ext)
            || fileLower.hasPrefix("readme") || fileLower.hasPrefix("license") || fileLower.hasPrefix("licence")
            || fileLower.hasPrefix("changelog") || fileLower.hasPrefix("contributing")
            || fileLower.hasPrefix("authors") || fileLower.hasPrefix("notice")
            || fileLower == "codeowners" || fileLower == "claude.md" || fileLower == "agents.md" {
            return .doc
        }

        if OrganismOrganGrouping.manifestNames.contains(fileName) { return nil }
        return configAndAssetExtensions.contains(ext) ? .config : nil
    }

    /// Filters non-production noise paths unless `includeTestsAndDocs` is true.
    /// Gracefully falls back to keeping all files if filtering would leave the organism empty.
    public static func filterProductionFiles(
        _ files: [String: String],
        includeTestsAndDocs: Bool
    ) -> (kept: [String: String], excludedCount: Int, excludedSummary: String) {
        if includeTestsAndDocs { return (files, 0, "") }

        var kept: [String: String] = [:]
        kept.reserveCapacity(files.count)
        var testCount = 0, docCount = 0, configCount = 0
        for (path, text) in files {
            if let cat = noiseCategory(for: path) {
                switch cat {
                case .test: testCount += 1
                case .doc: docCount += 1
                case .config: configCount += 1
                }
            } else {
                kept[path] = text
            }
        }

        if kept.isEmpty && !files.isEmpty {
            return (files, 0, "Showing all \(files.count) files (no non-doc source files found)")
        }
        return (kept, testCount + docCount + configCount, formatExcludedSummary(tests: testCount, docs: docCount, configs: configCount))
    }

    private static func formatExcludedSummary(tests: Int, docs: Int, configs: Int) -> String {
        let total = tests + docs + configs
        guard total > 0 else { return "" }
        var labels: [String] = []
        if tests > 0 { labels.append("test") }
        if docs > 0 { labels.append("doc") }
        if configs > 0 { labels.append("config") }
        let joined: String
        switch labels.count {
        case 1: joined = labels[0]
        case 2: joined = "\(labels[0]) & \(labels[1])"
        default: joined = "\(labels[0]), \(labels[1]) & \(labels[2])"
        }
        return "Excluded \(total) \(joined) \(total == 1 ? "file" : "files")"
    }

    // MARK: - Live Working-Tree Reading (DEC-014)

    /// Reads current working-tree text files directly from disk without creating any snapshots.
    /// Uses `git ls-files` when inside a Git repository and falls back to directory enumeration otherwise.
    public static func readLiveWorkingTreeFiles(repoRoot: URL) throws -> [String: String] {
        let canonicalRoot = ProjectPaths.canonical(repoRoot)
        let candidatePaths = try listWorkingTreeCandidatePaths(canonicalRoot: canonicalRoot)
        return readTextFiles(relativePaths: candidatePaths, under: canonicalRoot)
    }

    /// Builds a complete live-workspace program model with Living Biological Anatomy and anatomical 3D layout
    /// directly from disk files without creating any snapshot files (DEC-013, DEC-014).
    public static func buildLiveWorkspace(
        repoRoot: URL,
        includeTestsAndDocs: Bool = false,
        processEntryHints: [OrganismExternalEntryHint] = []
    ) throws -> (model: OrganismProgramModel, layout: OrganismLayoutSnapshot) {
        let built = try buildLiveWorkspaceWithFiles(
            repoRoot: repoRoot,
            includeTestsAndDocs: includeTestsAndDocs,
            processEntryHints: processEntryHints
        )
        return (model: built.model, layout: built.layout)
    }

    /// Builds a complete live-workspace model, layout, and the kept source file texts (used for exact revision diffing, DEC-020).
    public static func buildLiveWorkspaceWithFiles(
        repoRoot: URL,
        includeTestsAndDocs: Bool = false,
        processEntryHints: [OrganismExternalEntryHint] = []
    ) throws -> (model: OrganismProgramModel, layout: OrganismLayoutSnapshot, files: [String: String]) {
        let canonicalRoot = ProjectPaths.canonical(repoRoot)
        let candidatePaths = try listWorkingTreeCandidatePaths(canonicalRoot: canonicalRoot)

        let keptFiles: [String: String]
        let excludedCount: Int
        let excludedSummary: String

        if includeTestsAndDocs {
            keptFiles = readTextFiles(relativePaths: candidatePaths, under: canonicalRoot)
            excludedCount = 0
            excludedSummary = ""
        } else {
            var prodPaths: [String] = []
            var testCount = 0, docCount = 0, configCount = 0
            for path in candidatePaths {
                if let cat = noiseCategory(for: path) {
                    switch cat {
                    case .test: testCount += 1
                    case .doc: docCount += 1
                    case .config: configCount += 1
                    }
                } else {
                    prodPaths.append(path)
                }
            }
            let prodFiles = readTextFiles(relativePaths: prodPaths, under: canonicalRoot)
            if prodFiles.isEmpty && !candidatePaths.isEmpty {
                keptFiles = readTextFiles(relativePaths: candidatePaths, under: canonicalRoot)
                excludedCount = 0
                excludedSummary = keptFiles.isEmpty ? "" : "Showing all \(keptFiles.count) files (no non-doc source files found)"
            } else {
                keptFiles = prodFiles
                excludedCount = testCount + docCount + configCount
                excludedSummary = formatExcludedSummary(tests: testCount, docs: docCount, configs: configCount)
            }
        }

        let headCommit = resolveHeadCommitIfGitRepo(repoRoot: canonicalRoot)
        let snapshotId = OrganismSnapshotIdentity.liveWorkspaceId(includeTestsAndDocs: includeTestsAndDocs)

        let baseModel = OrganismModelBuilder.buildFromFiles(
            snapshotId: snapshotId, sourceKind: .liveWorkspace, gitRevision: headCommit,
            files: keptFiles, processEntryHints: processEntryHints
        )

        var enriched = enrich(
            model: baseModel,
            files: keptFiles,
            excludedCount: excludedCount,
            excludedSummary: excludedSummary,
            includesTestsAndDocs: includeTestsAndDocs
        )
        let layout: OrganismLayoutSnapshot
        if let anatomy = enriched.anatomy {
            let arranged = OrganismAnatomyLayout.layoutAnatomy(model: enriched, anatomy: anatomy)
            enriched.anatomy = arranged.anatomy
            layout = arranged.layout
        } else {
            layout = OrganismLayoutEngine.computeInitialLayout(model: enriched)
        }
        return (model: enriched, layout: layout, files: keptFiles)
    }

    /// Builds a complete committed Git revision model with identical production noise filtering,
    /// protocol/channel/I/O/security enrichment over real commit blobs, and anatomical 3D layout (DEC-020).
    public static func buildGitRevision(
        repoRoot: URL,
        gitRevision: String,
        includeTestsAndDocs: Bool = false,
        processEntryHints: [OrganismExternalEntryHint] = []
    ) throws -> (model: OrganismProgramModel, layout: OrganismLayoutSnapshot, resolvedCommit: String) {
        let built = try buildGitRevisionWithFiles(
            repoRoot: repoRoot,
            gitRevision: gitRevision,
            includeTestsAndDocs: includeTestsAndDocs,
            processEntryHints: processEntryHints
        )
        return (model: built.model, layout: built.layout, resolvedCommit: built.resolvedCommit)
    }

    /// Builds a committed Git revision model, layout, resolved commit SHA, and filtered source texts (DEC-020).
    public static func buildGitRevisionWithFiles(
        repoRoot: URL,
        gitRevision: String,
        includeTestsAndDocs: Bool = false,
        processEntryHints: [OrganismExternalEntryHint] = []
    ) throws -> (model: OrganismProgramModel, layout: OrganismLayoutSnapshot, files: [String: String], resolvedCommit: String) {
        let loaded = try OrganismModelBuilder.readGitRevisionTextFiles(repoRoot: repoRoot, gitRevision: gitRevision)
        let filtered = filterProductionFiles(loaded.files, includeTestsAndDocs: includeTestsAndDocs)
        let snapshotId = OrganismSnapshotIdentity.committedId(gitRevision: loaded.commitSha)
        let baseModel = OrganismModelBuilder.buildFromFiles(
            snapshotId: snapshotId,
            sourceKind: .committed,
            gitRevision: loaded.commitSha,
            files: filtered.kept,
            processEntryHints: processEntryHints
        )
        var enriched = enrich(
            model: baseModel,
            files: filtered.kept,
            excludedCount: filtered.excludedCount,
            excludedSummary: filtered.excludedSummary,
            includesTestsAndDocs: includeTestsAndDocs
        )
        let layout: OrganismLayoutSnapshot
        if let anatomy = enriched.anatomy {
            let arranged = OrganismAnatomyLayout.layoutAnatomy(model: enriched, anatomy: anatomy)
            enriched.anatomy = arranged.anatomy
            layout = arranged.layout
        } else {
            layout = OrganismLayoutEngine.computeInitialLayout(model: enriched)
        }
        return (model: enriched, layout: layout, files: filtered.kept, resolvedCommit: loaded.commitSha)
    }

    // MARK: - Living Biological Anatomy Enrichment

    /// Enriches `model` with physiological organ classifications, protocol-classified channels,
    /// cross-boundary bridge/RPC vessels, external boundary exchanges, static vital flows,
    /// and an executive body profile (DEC-013, DEC-014).
    public static func enrich(
        model: OrganismProgramModel,
        files: [String: String],
        excludedCount: Int = 0,
        excludedSummary: String = "",
        includesTestsAndDocs: Bool? = nil
    ) -> OrganismProgramModel {
        var normalizedFiles: [String: String] = [:]
        normalizedFiles.reserveCapacity(files.count)
        for (rawPath, text) in files {
            let norm = OrganismModelBuilder.normalizeRelativePath(rawPath)
            if !norm.isEmpty { normalizedFiles[norm] = text }
        }

        let filesByModule = Dictionary(grouping: model.files, by: \.moduleId)
        let functionsByFile = Dictionary(grouping: model.functions, by: \.fileId)
        let functionsByModule = Dictionary(grouping: model.functions, by: \.moduleId)

        var fileProtocols: [String: [OrganismTransportProtocol: Int]] = [:]
        var moduleProtocols: [String: [OrganismTransportProtocol: Int]] = [:]
        var moduleCodeHints: [String: ModuleCodeHints] = [:]

        for file in model.files {
            let text = normalizedFiles[file.filePath] ?? ""
            let protoHits = scanProtocolSignals(in: text, filePath: file.filePath)
            fileProtocols[file.filePath] = protoHits
            var modProto = moduleProtocols[file.moduleId] ?? [:]
            for (proto, count) in protoHits { modProto[proto, default: 0] += count }
            moduleProtocols[file.moduleId] = modProto

            var hints = moduleCodeHints[file.moduleId] ?? ModuleCodeHints()
            accumulateCodeHints(text: text, filePath: file.filePath, language: file.language, into: &hints)
            moduleCodeHints[file.moduleId] = hints
        }

        // Publish/subscribe traffic: publishers and subscribers share only a subject string, so no import shows it.
        let code = OrganismMessageCodeIndex(model: model, files: normalizedFiles)
        let messaging = OrganismMessagingAnalyzer.analyzeWithDefinitions(model: model, files: normalizedFiles, code: code)
        let busSubjectModuleIds = messaging.subjectModuleIds

        // Synthesize cross-boundary bridge & proto vessels where static imports cannot cross language boundaries.
        var allVessels = model.moduleVessels
        let syntheticVessels = detectCrossBoundaryVessels(
            modules: model.modules, filesByModule: filesByModule, files: normalizedFiles,
            existingVessels: allVessels, moduleCodeHints: moduleCodeHints
        )
        allVessels.append(contentsOf: syntheticVessels.map(\.vessel))
        let syntheticOverrideById = Dictionary(
            uniqueKeysWithValues: syntheticVessels.map { ($0.vessel.id, ($0.transport, $0.isBidirectional, $0.payloadLabel)) }
        )

        var inDegree: [String: Int] = [:], outDegree: [String: Int] = [:], reversePairs = Set<String>()
        for vessel in allVessels where vessel.sourceModuleId != vessel.targetModuleId {
            outDegree[vessel.sourceModuleId, default: 0] += 1
            inDegree[vessel.targetModuleId, default: 0] += 1
            reversePairs.insert("\(vessel.sourceModuleId)->\(vessel.targetModuleId)")
        }

        let maxLoc = max(1, model.modules.map(\.loc).max() ?? 1)
        let maxFns = max(1, model.modules.map { functionsByModule[$0.id]?.count ?? 0 }.max() ?? 1)
        let maxDeg = max(1, model.modules.map { (inDegree[$0.id] ?? 0) + (outDegree[$0.id] ?? 0) }.max() ?? 1)

        var organs: [String: OrganismOrganAnatomy] = [:]
        organs.reserveCapacity(model.modules.count)
        for mod in model.modules.sorted(by: { $0.id < $1.id }) {
            let hints = moduleCodeHints[mod.id] ?? ModuleCodeHints()
            let modFiles = filesByModule[mod.id] ?? []
            let modIn = inDegree[mod.id] ?? 0, modOut = outDegree[mod.id] ?? 0
            let system = classifyPhysiologicalSystem(
                module: mod, files: modFiles, hints: hints,
                protocols: moduleProtocols[mod.id] ?? [:], inDegree: modIn, outDegree: modOut,
                definesBusSubjects: busSubjectModuleIds.contains(mod.id)
            )
            let weight = computeComplexityWeight(
                loc: mod.loc, maxLoc: maxLoc, fnCount: functionsByModule[mod.id]?.count ?? 0,
                maxFns: maxFns, degree: modIn + modOut, maxDegree: maxDeg
            )
            organs[mod.id] = OrganismOrganAnatomy(
                moduleId: mod.id, system: system,
                organRole: inferOrganRole(module: mod, system: system, hints: hints, files: modFiles),
                anatomicalZone: inferAnatomicalZone(module: mod, system: system, hints: hints),
                dominantProtocols: rankDominantProtocols(from: moduleProtocols[mod.id] ?? [:], system: system),
                cellMembraneStyle: system.defaultMembraneStyle,
                complexityWeight: weight, pulseRateHz: restingPulseRateHz(system: system, weight: weight)
            )
        }

        let moduleById = Dictionary(uniqueKeysWithValues: model.modules.map { ($0.id, $0) })
        var enrichedModel = model
        code.attachBehavior(to: &enrichedModel.functions)
        let scanCache = OrganismChannelScanCache(files: normalizedFiles, functions: enrichedModel.functions)
        let channels = allVessels.sorted { $0.id < $1.id }.map { vessel in
            classifyVesselChannel(
                vessel: vessel, sourceOrgan: organs[vessel.sourceModuleId], targetOrgan: organs[vessel.targetModuleId],
                sourceModule: moduleById[vessel.sourceModuleId], targetModule: moduleById[vessel.targetModuleId],
                fileProtocols: fileProtocols, moduleProtocols: moduleProtocols,
                scan: scanCache, targetFunctions: functionsByModule[vessel.targetModuleId] ?? [],
                reversePairs: reversePairs, syntheticOverride: syntheticOverrideById[vessel.id]
            )
        }

        var incidentProtos: [String: [OrganismTransportProtocol: Int]] = [:]
        for ch in channels {
            incidentProtos[ch.sourceModuleId, default: [:]][ch.primaryProtocol, default: 0] += max(1, ch.signalCount)
            incidentProtos[ch.targetModuleId, default: [:]][ch.primaryProtocol, default: 0] += max(1, ch.signalCount)
        }
        for modId in organs.keys {
            guard var organ = organs[modId] else { continue }
            var merged = moduleProtocols[modId] ?? [:]
            for (proto, count) in incidentProtos[modId] ?? [:] where proto != .inProcess {
                merged[proto, default: 0] += count * 2
            }
            organ.dominantProtocols = rankDominantProtocols(from: merged, system: organ.system)
            organs[modId] = organ
        }

        var externalExchanges = detectExternalExchanges(
            model: model, organs: organs, files: normalizedFiles, moduleCodeHints: moduleCodeHints
        )
        if let bus = messaging.buses.first, let idx = externalExchanges.firstIndex(where: { $0.id == "ext:message-queue" }) {
            externalExchanges[idx].peerName = "\(bus.displayName) Server"
            externalExchanges[idx].transport = .messageBus
            externalExchanges[idx].dataFormat = "\(bus.subjects.count) subjects"
        }
        let organGroups = OrganismOrganGrouping.group(modules: model.modules, files: model.files)
        for group in organGroups {
            for moduleId in group.moduleIds { organs[moduleId]?.groupId = group.id }
        }
        let vitalFlows = discoverVitalFlows(
            modules: model.modules, organs: organs, vessels: allVessels, channels: channels,
            filesByModule: filesByModule, functionsByFile: functionsByFile, externalExchanges: externalExchanges
        )
        let profile = synthesizeBodyProfile(
            modules: model.modules, files: model.files, organs: organs, channels: channels,
            moduleCodeHints: moduleCodeHints, excludedCount: excludedCount, excludedSummary: excludedSummary,
            includesTestsAndDocs: includesTestsAndDocs, messageBuses: messaging.buses
        )
        let security = OrganismSecurityAnalyzer.analyze(
            model: model, files: normalizedFiles, externalExchanges: externalExchanges
        )

        enrichedModel.moduleVessels = allVessels
        enrichedModel.anatomy = OrganismAnatomy(
            profile: profile, organs: organs, channels: channels, vitalFlows: vitalFlows,
            spineAxis: [], bodyBounds: OrganismBodyEnvelope(center: .zero, radii: OrganismVec3(x: 12, y: 16, z: 10)),
            externalExchanges: externalExchanges,
            security: security,
            organGroups: organGroups,
            messageBuses: messaging.buses.isEmpty ? nil : messaging.buses
        )
        let sites = OrganismSystemSites.scan(model: enrichedModel, files: normalizedFiles, calls: code)
        enrichedModel.anatomy?.sites = sites
        return enrichedModel
    }

    // MARK: - Code Hint & Protocol Scanning

    private struct ModuleCodeHints {
        var swiftUIOrAppKit = 0, webFrontend = 0, httpServer = 0, httpClient = 0
        var grpcServer = 0, grpcClient = 0, webBridgeNative = 0, webBridgeJS = 0
        var sqlDatabase = 0, fileStorage = 0, subprocessOrPTY = 0, queueOrBus = 0
        var cliArgs = 0, mcpOrJsonRpc = 0, browserAutomation = 0, exportOrPDF = 0
        var githubApi = 0, aiAssistant = 0, isMainEntry = false
        /// Files seen, and files of each kind: a share of the module's files tells what the module is for,
        /// where a raw count only tells that it uses something.
        var fileCount = 0, busFiles = 0, grpcFiles = 0, bridgeFiles = 0, httpClientFiles = 0
        var securityFiles = 0, generatedFiles = 0, typeOnlyFiles = 0, externalFiles = 0, httpServerFiles = 0

        func share(_ files: Int) -> Double { Double(files) / Double(max(1, fileCount)) }
    }

    private static let generatedSuffixes = [
        ".pb.go", "_grpc.pb.go", "_pb2.py", "_pb2_grpc.py", "_pb.ts", "_pb.js", "_pb.d.ts", ".pb.swift", ".grpc.swift",
        ".pb.cc", ".pb.h", ".g.dart", ".gen.go", ".gen.ts", ".generated.ts", ".generated.swift", ".proto",
    ]

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        OrganismTextScan.containsAny(text, needles)
    }

    private static func accumulateCodeHints(text: String, filePath: String, language: String, into hints: inout ModuleCodeHints) {
        let lowerPath = filePath.lowercased()
        hints.fileCount += 1
        if generatedSuffixes.contains(where: { lowerPath.hasSuffix($0) })
            || containsAny(text, ["Code generated by", "DO NOT EDIT", "@generated", "Generated by the protocol buffer compiler"]) {
            hints.generatedFiles += 1
        }
        if lowerPath.hasSuffix(".d.ts") || lowerPath.hasSuffix("types.ts") || lowerPath.hasSuffix("types.go")
            || lowerPath.hasSuffix("types.swift") || lowerPath.hasSuffix("types.py") {
            hints.typeOnlyFiles += 1
        }
        // Hashing alone is not security: only keys, tokens, passwords and certificates count. A dependency list that
        // names a security library is not security code.
        if language != "unknown", containsAny(text, [
            "jwt", "JWT", "bcrypt", "argon2", "crypto/tls", "crypto/x509", "crypto/rsa", "crypto/ecdsa", "crypto/ed25519",
            "crypto/hmac", "crypto/aes", "golang.org/x/crypto", "CryptoKit", "SecKey", "SecItem", "Keychain", "oauth", "OAuth",
            "tls.Config", "hmac.New", "createHmac", "passlib",
        ]) {
            hints.securityFiles += 1
        }
        if language == "html" || language == "css" || language == "scss" { hints.webFrontend += 3 }
        if lowerPath.hasSuffix(".proto") { hints.grpcServer += 2; hints.grpcClient += 2 }
        if lowerPath.hasSuffix(".sql") { hints.sqlDatabase += 3 }

        if containsAny(text, ["import SwiftUI", "import AppKit", "var body: some View", "WindowGroup", "NSApplication", "NSWindow", "NSView"]) {
            hints.swiftUIOrAppKit += 3
        }
        if containsAny(text, ["ReactDOM", "createRoot(", "createApp(", "document.getElementById", "document.querySelector", "addEventListener(", "<!DOCTYPE html"]) {
            hints.webFrontend += 2
        }
        if containsAny(text, ["http.HandleFunc", "http.Handle(", "http.ListenAndServe", "http.ResponseWriter", "gin.Context", "gin.Default", "echo.Context", "chi.NewRouter", "mux.NewRouter", "FastAPI(", "@app.route", "@router.", "express()", "app.listen(", "axum::Router", "NWListener"]) {
            hints.httpServer += 3
            hints.httpServerFiles += 1
        }
        if containsAny(text, [
            "URLSession", "URLRequest", "http.Client", "http.Post(", "http.Get(", "http.NewRequest", "fetch(", "axios.",
            "requests.get", "requests.post", "httpx.", "reqwest::", "net.Dial", "tls.Dial", "websocket.Dial",
            "websocket.DefaultDialer", "new WebSocket(",
        ]) {
            hints.httpClient += 2
            hints.httpClientFiles += 1
        }
        if containsAny(text, ["grpc.NewServer", "tonic::transport::Server", "add_servicer_to_server"]) {
            hints.grpcServer += 3
        }
        if containsAny(text, ["google.golang.org/grpc", "grpc.Dial", "grpc.NewClient", "grpc.insecure_channel", "tonic::transport::Channel", "ManagedChannel", "ClientConn"]) {
            hints.grpcClient += 3
            hints.grpcFiles += 1
        }
        if language != "javascript" && language != "typescript" && language != "html" {
            if containsAny(text, ["WKWebView", "WKScriptMessageHandler", "TypedWebBridge", "WebViewBridge", "evaluateJavaScript", "callAsyncJavaScript", "JS.call", "ipcMain", "contextBridge"]) {
                hints.webBridgeNative += 3
                hints.bridgeFiles += 1
            }
        } else if containsAny(text, ["mvBridge", "webkit.messageHandlers", "window.webkit", "ipcRenderer", "postMessage("]) {
            hints.webBridgeJS += 3
        }
        if containsAny(text, ["sqlite3_", "SQLite", "SemanticDatabase", "database/sql", "pgx", "lib/pq", "gorm", "sqlx", "psycopg", "sqlalchemy", "prisma", "GRDB", "CoreData", "CREATE TABLE", "INSERT INTO"]) {
            hints.sqlDatabase += 3
        }
        if containsAny(text, ["AtomicFile", "SchemaVersionedStore", "StoredJSON", "FSEventStream", "FileManager.default", "os.ReadFile", "os.WriteFile", "fs.readFile", "fs.writeFile"]) {
            hints.fileStorage += 2
        }
        if containsAny(text, ["Subprocess.", "SubprocessSpec", "forkpty", "posix_spawn", "exec.Command", "subprocess.run", "subprocess.Popen", "child_process", "Command::new"]) {
            hints.subprocessOrPTY += 3
        }
        if containsAny(text, ["kafka", "sarama", "nats.", "amqp", "rabbitmq", "go-redis", "redis.NewClient", "bullmq", "celery", "PrivateSocket", "AF_UNIX", "URLSessionWebSocketTask"]) {
            hints.queueOrBus += 2
            hints.busFiles += 1
        }
        if containsAny(text, ["CommandLine.arguments", "ArgumentParser", "os.Args", "flag.Parse", "cobra.Command", "argparse", "click.command", "clap::Parser", "process.argv"]) {
            hints.cliArgs += 2
        }
        if containsAny(text, ["jsonrpc", "JSON-RPC", "McpServer", "ModelContextProtocol", "markview_"]) {
            hints.mcpOrJsonRpc += 2
        }
        if containsAny(text, ["browser_navigate", "playwright", "puppeteer", "WKNavigationDelegate"]) {
            hints.browserAutomation += 2
        }
        if containsAny(text, ["PDFDocument", "createPDF", "WKPDFConfiguration", "NSPrintOperation", "CGPDFContext"]) {
            hints.exportOrPDF += 2
        }
        if containsAny(text, ["api.github.com", "GitHubPublisher", "Octokit", "\"gh\""]) {
            hints.githubApi += 2
            hints.externalFiles += 1
        }
        if containsAny(text, ["AIOperation", "AssistantProvider", "anthropic.com", "api.openai.com", "generativelanguage.googleapis.com", "CLICompletion"]) {
            hints.aiAssistant += 2
            hints.externalFiles += 1
        }
        if containsAny(text, ["@main", "func main()", "def main(", "fn main()", "if __name__ == \"__main__\""]) {
            hints.isMainEntry = true
        }
    }

    private static func scanProtocolSignals(in text: String, filePath: String) -> [OrganismTransportProtocol: Int] {
        var counts: [OrganismTransportProtocol: Int] = [:]
        let lowerPath = filePath.lowercased()
        if lowerPath.hasSuffix(".proto") { counts[.grpc, default: 0] += 4 }
        if lowerPath.hasSuffix(".sql") { counts[.storage, default: 0] += 4 }

        func bump(_ proto: OrganismTransportProtocol, _ tokens: [String], _ weight: Int) {
            let found = OrganismTextScan.count(in: text, of: tokens)
            if found > 0 { counts[proto, default: 0] += weight * found }
        }
        bump(.grpc, ["google.golang.org/grpc", "grpc.Dial", "grpc.NewServer", "grpc.NewClient", "grpc.ClientConn", "tonic::", "grpcio", "proto3", "protobuf", "ManagedChannel"], 3)
        bump(.bridge, ["WKWebView", "WKScriptMessageHandler", "TypedWebBridge", "WebViewBridge", "mvBridge", "window.webkit", "webkit.messageHandlers", "evaluateJavaScript", "callAsyncJavaScript", "JS.call", "postMessage(", "ipcRenderer", "ipcMain", "contextBridge", "WebHost"], 3)
        bump(.httpRpc, ["net/http", "http.HandleFunc", "http.Handle(", "http.ListenAndServe", "http.Client", "http.Post(", "http.Get(", "http.NewRequest", "http.ResponseWriter", "URLSession", "URLRequest", "HTTPURLResponse", "fetch(", "axios.", "FastAPI", "Flask", "express()", "gin.Context", "echo.Context", "chi.NewRouter", "requests.get", "requests.post", "httpx.", "reqwest::", "https://", "GraphQL"], 2)
        bump(.ipcQueue, ["Subprocess.", "SubprocessSpec", "forkpty", "posix_spawn", "exec.Command", "subprocess.run", "subprocess.Popen", "child_process", "Command::new", "PrivateSocket", "AF_UNIX", "NSXPCConnection", "URLSessionWebSocketTask", "WebSocket", "jsonrpc", "JSON-RPC", "McpServer"], 2)
        bump(.messageBus, ["kafka", "sarama", "nats.", "jetstream", "amqp", "rabbitmq", "celery", "bullmq", "pubsub"], 2)
        bump(.storage, ["sqlite3_", "SQLite", "SemanticDatabase", "GRDB", "CoreData", "SwiftData", "database/sql", "pgx", "lib/pq", "gorm", "sqlx", "psycopg", "sqlalchemy", "prisma", "typeorm", "sequelize", "mongoose", "redis.", "go-redis", "SchemaVersionedStore", "StoredJSON", "AtomicFile", "JSONLinesFile", "CREATE TABLE", "INSERT INTO", "SELECT ", "DELETE FROM"], 2)
        return counts
    }

    // MARK: - Cross-Boundary Runtime / Bridge Vessel Detection

    private struct SyntheticVesselResult {
        let vessel: OrganismModuleVessel
        let transport: OrganismTransportProtocol
        let isBidirectional: Bool
        let payloadLabel: String
    }

    private static func detectCrossBoundaryVessels(
        modules: [OrganismModule],
        filesByModule: [String: [OrganismFile]],
        files: [String: String],
        existingVessels: [OrganismModuleVessel],
        moduleCodeHints: [String: ModuleCodeHints]
    ) -> [SyntheticVesselResult] {
        let existingPairs = Set(existingVessels.map { "\($0.sourceModuleId)->\($0.targetModuleId)" })
        var addedPairs = Set<String>()
        var results: [SyntheticVesselResult] = []

        // 1. Swift / Native WebView Bridge <-> Web JS Bridge modules.
        let nativeBridgeCandidates = modules
            .filter { (moduleCodeHints[$0.id]?.webBridgeNative ?? 0) > 0 }
            .sorted { lhs, rhs in
                let lDed = isDedicatedBridgePath(lhs.modulePath) ? 1 : 0
                let rDed = isDedicatedBridgePath(rhs.modulePath) ? 1 : 0
                if lDed != rDed { return lDed > rDed }
                let lScore = moduleCodeHints[lhs.id]?.webBridgeNative ?? 0
                let rScore = moduleCodeHints[rhs.id]?.webBridgeNative ?? 0
                return lScore != rScore ? lScore > rScore : lhs.id < rhs.id
            }
        let webBridgeModules = modules.filter { (moduleCodeHints[$0.id]?.webBridgeJS ?? 0) > 0 }.sorted { $0.id < $1.id }

        if !nativeBridgeCandidates.isEmpty && !webBridgeModules.isEmpty {
            let dedicatedHosts = nativeBridgeCandidates.filter { isDedicatedBridgePath($0.modulePath) }
            let selectedHosts = dedicatedHosts.isEmpty ? Array(nativeBridgeCandidates.prefix(2)) : dedicatedHosts
            let bridgePatterns = ["WKWebView", "WKScriptMessageHandler", "TypedWebBridge", "WebViewBridge", "evaluateJavaScript", "callAsyncJavaScript", "JS.call", "mvBridge", "ipcMain", "contextBridge"]
            let webPatterns = ["mvBridge", "webkit.messageHandlers", "window.webkit", "postMessage(", "ipcRenderer"]

            for host in selectedHosts {
                let hostEvidence = findEvidenceLines(in: filesByModule[host.id] ?? [], files: files, patterns: bridgePatterns, limit: 6)
                guard !hostEvidence.isEmpty else { continue }
                for webMod in webBridgeModules where host.id != webMod.id {
                    let pairKey = "\(host.id)->\(webMod.id)"
                    let revKey = "\(webMod.id)->\(host.id)"
                    guard !existingPairs.contains(pairKey), !existingPairs.contains(revKey), addedPairs.insert(pairKey).inserted else { continue }
                    let targetFile = findBestTargetFile(in: filesByModule[webMod.id] ?? [], files: files, patterns: webPatterns)
                        ?? (filesByModule[webMod.id]?.first?.filePath ?? webMod.modulePath)
                    let evidence = hostEvidence.map {
                        OrganismDependencyEvidence(sourceFilePath: $0.filePath, targetFilePath: targetFile, line: $0.line, snippet: $0.snippet, confidence: .inferred)
                    }
                    let distinct = Set(evidence.map { "\($0.sourceFilePath):\($0.line)" }).count
                    let vessel = OrganismModuleVessel(
                        id: "vessel:\(host.id)->\(webMod.id)", sourceModuleId: host.id, targetModuleId: webMod.id,
                        confidence: .inferred, distinctLineCount: max(1, distinct), evidence: evidence
                    )
                    results.append(SyntheticVesselResult(vessel: vessel, transport: .bridge, isBidirectional: true, payloadLabel: "WebView JS Bridge"))
                }
            }
        }

        // 2. Protobuf / gRPC modules referenced by gRPC clients/servers without static import edges.
        let protoModules = modules.filter { mod in (filesByModule[mod.id] ?? []).contains { $0.filePath.lowercased().hasSuffix(".proto") } }
        for protoMod in protoModules.sorted(by: { $0.id < $1.id }) {
            let protoToken = protoMod.name.lowercased()
            guard let targetFile = (filesByModule[protoMod.id] ?? []).first?.filePath else { continue }
            for mod in modules.sorted(by: { $0.id < $1.id }) where mod.id != protoMod.id {
                let hints = moduleCodeHints[mod.id] ?? ModuleCodeHints()
                guard hints.grpcClient > 0 || hints.grpcServer > 0 else { continue }
                let pairKey = "\(mod.id)->\(protoMod.id)", revKey = "\(protoMod.id)->\(mod.id)"
                guard !existingPairs.contains(pairKey), !existingPairs.contains(revKey), addedPairs.insert(pairKey).inserted else { continue }
                let hits = findEvidenceLines(in: filesByModule[mod.id] ?? [], files: files, patterns: ["grpc", protoToken, "proto"], limit: 4)
                guard !hits.isEmpty else { continue }
                let evidence = hits.map {
                    OrganismDependencyEvidence(sourceFilePath: $0.filePath, targetFilePath: targetFile, line: $0.line, snippet: $0.snippet, confidence: .inferred)
                }
                let vessel = OrganismModuleVessel(
                    id: "vessel:\(mod.id)->\(protoMod.id)", sourceModuleId: mod.id, targetModuleId: protoMod.id,
                    confidence: .inferred, distinctLineCount: max(1, evidence.count), evidence: evidence
                )
                results.append(SyntheticVesselResult(vessel: vessel, transport: .grpc, isBidirectional: false, payloadLabel: "gRPC / Protobuf Contract"))
            }
        }
        return results
    }

    private static func isDedicatedBridgePath(_ modulePath: String) -> Bool {
        let tokens = pathTokens(modulePath)
        return tokens.contains("bridge") || tokens.contains("bridges") || tokens.contains("webview")
    }

    // MARK: - Physiological System Classification

    private static let sensoryTokens: Set<String> = [
        "views", "view", "ui", "components", "component", "pages", "page", "screens", "screen",
        "frontend", "web", "editor", "templates", "widgets", "dialogs", "panels", "hud",
        "appearance", "themes", "theme", "css", "styles", "httpapi", "api", "rest", "routes",
        "router", "handlers", "handler", "controllers", "controller", "endpoints", "endpoint",
        "graphql", "cli", "cmd", "entrypoints", "public", "resources",
    ]
    private static let nervousTokens: Set<String> = [
        "models", "model", "domain", "engine", "engines", "service", "services", "coordinator",
        "coordinators", "workspace", "workflow", "workflows", "planner", "analyzer", "analyzers",
        "scheduler", "brain", "logic", "rules", "policy", "billing", "payment", "payments",
        "orders", "order", "session", "state", "cockpit", "lifecycle", "research",
        "insight", "book", "discussion", "prototype", "qa", "uistudio", "architecture", "app",
        "strategy", "risk", "usecases", "usecase", "features", "feature",
    ]
    /// Modules whose purpose is to carry messages: bridges, buses, RPC plumbing. A module that only calls
    /// through one of them is not transport.
    private static let circulatoryTokens: Set<String> = [
        "bridge", "bridges", "rpc", "grpc", "grpcclient", "transport", "transports",
        "network", "net", "http", "gateway", "proxy", "relay", "remote",
        "socket", "sockets", "ws", "websocket", "bus", "events", "eventbus", "eventing", "queue",
        "queues", "pubsub", "stream", "streaming", "ipc", "mcp", "sync", "messenger", "messaging",
        "nats", "natsutil", "kafka", "amqp", "mq", "subjects", "topics", "dispatcher", "agenttools",
    ]
    private static let digestiveTokens: Set<String> = [
        "db", "database", "databases", "sql", "sqlite", "postgres", "pg", "mysql", "mongo",
        "redis", "storage", "store", "stores", "repo", "repository", "repositories", "persistence",
        "persist", "dao", "dal", "cache", "caches", "migrations", "migration",
        "index", "indexer", "data", "catalog", "ledger", "archive",
    ]
    private static let skeletalTokens: Set<String> = [
        "core", "shared", "common", "base", "foundation", "errors", "utils", "util", "helpers", "helper",
        "lib", "sdk", "kit", "config", "support", "kernel", "infra", "infrastructure", "markviewcore",
        "logging", "log", "platform", "testutil",
    ]
    private static let muscularTokens: Set<String> = [
        "worker", "workers", "job", "jobs", "runner", "runners", "exec", "executor", "subprocess",
        "pty", "terminal", "terminals", "git", "deploy", "deployment", "deployments", "export",
        "exporter", "exporters", "render", "renderer", "audio", "dictation", "browser", "automation",
        "filetransfer", "ops", "projectops", "actions", "runtime", "daemon", "watchdog",
        "commands", "tasks", "build", "compiler", "generator",
    ]
    /// Security: who may do what, and how secrets are kept.
    private static let immuneTokens: Set<String> = [
        "auth", "authn", "authz", "security", "secure", "crypto", "cryptography", "secrets", "secret",
        "guard", "guards", "acl", "rbac", "permissions", "permission", "oauth", "jwt", "sso", "identity",
        "keychain", "signing", "tls", "x509", "firewall", "sanitizer", "vault", "passwords",
        "credentials", "login", "runtimeguard",
    ]
    /// Types and contracts: what other modules agree on, with little behaviour of its own.
    private static let connectiveTokens: Set<String> = [
        "types", "type", "typings", "proto", "protos", "protobuf", "pb", "gen", "generated", "schema", "schemas",
        "contracts", "contract", "protocols", "interfaces", "dto", "dtos", "idl", "primitives", "constants",
        "enums", "definitions", "messages",
    ]
    /// Adapters and external I/O: clients of systems that live outside the repository.
    private static let respiratoryTokens: Set<String> = [
        "adapter", "adapters", "connector", "connectors", "integration", "integrations", "external",
        "vendor", "vendors", "client", "clients", "provider", "providers", "webhook", "webhooks",
        "stripe", "mailer", "email", "smtp", "notify", "notifier", "notifications", "llm", "openai",
        "anthropic", "github", "slack", "s3", "aws", "gcp", "twilio", "thirdparty",
    ]

    private static func classifyPhysiologicalSystem(
        module: OrganismModule,
        files: [OrganismFile],
        hints: ModuleCodeHints,
        protocols: [OrganismTransportProtocol: Int],
        inDegree: Int,
        outDegree: Int,
        definesBusSubjects: Bool
    ) -> OrganismPhysiologicalSystem {
        var scores: [OrganismPhysiologicalSystem: Double] = Dictionary(uniqueKeysWithValues: OrganismPhysiologicalSystem.allCases.map { ($0, 0.0) })
        let segments = module.modulePath.split(separator: "/").map(String.init)
        let leafSegment = segments.last ?? module.name
        let lowerPath = module.modulePath.lowercased()

        if lowerPath.contains("/views/") || lowerPath.hasPrefix("views/") || lowerPath.hasSuffix("/views") || lowerPath == "views" {
            scores[.sensory, default: 0] += 8.0
        }
        if lowerPath.contains("/bridge") || lowerPath == "bridge" { scores[.circulatory, default: 0] += 8.5 }
        if lowerPath.contains("resources/editor") { scores[.sensory, default: 0] += 7.5 }
        if lowerPath.contains("packages/") && lowerPath.contains("core") { scores[.skeletal, default: 0] += 6.5 }

        func scoreTokens(_ tokens: [String], weight: Double) {
            for token in tokens {
                if sensoryTokens.contains(token) || token.hasSuffix("api") || token.hasSuffix("handler") || token.hasSuffix("handlers") || token.hasSuffix("views") {
                    scores[.sensory, default: 0] += 4.5 * weight
                }
                if nervousTokens.contains(token) || token.hasSuffix("service") || token.hasSuffix("engine") || token.hasSuffix("coordinator") {
                    scores[.nervous, default: 0] += 4.2 * weight
                }
                if circulatoryTokens.contains(token) || token.hasSuffix("grpc") || token.hasSuffix("bridge") || token.hasSuffix("gateway") || token.hasSuffix("proxy") || token.hasSuffix("relay") || token.hasSuffix("bus") {
                    scores[.circulatory, default: 0] += 5.0 * weight
                }
                if digestiveTokens.contains(token) || token.hasSuffix("store") || token.hasSuffix("storage") || token.hasSuffix("repo") || token.hasSuffix("cache") || token.hasSuffix("db") {
                    scores[.digestive, default: 0] += 5.2 * weight
                }
                if skeletalTokens.contains(token) || token.hasSuffix("core") || token.hasSuffix("util") || token.hasSuffix("utils") {
                    scores[.skeletal, default: 0] += 4.8 * weight
                }
                if muscularTokens.contains(token) || token.hasSuffix("runner") || token.hasSuffix("worker") || token.hasSuffix("executor") {
                    scores[.muscular, default: 0] += 5.2 * weight
                }
                if immuneTokens.contains(token) || token.hasSuffix("auth") || token.hasSuffix("guard") {
                    scores[.immune, default: 0] += 5.6 * weight
                }
                if connectiveTokens.contains(token) || token.hasSuffix("types") || token.hasSuffix("schemas") || token.hasSuffix("pb") {
                    scores[.connective, default: 0] += 5.4 * weight
                }
                if respiratoryTokens.contains(token) || token.hasSuffix("adapter") || token.hasSuffix("adapters") || token.hasSuffix("client") || token.hasPrefix("stripe") {
                    scores[.respiratory, default: 0] += 5.2 * weight
                }
            }
        }

        scoreTokens(pathTokens(leafSegment), weight: 1.6)
        for seg in segments.dropLast() where !["pkg", "src", "internal", "sources", "packages", "go", "app", "apps", "main"].contains(seg.lowercased()) {
            scoreTokens(pathTokens(seg), weight: 0.7)
        }

        if hints.swiftUIOrAppKit > 0 { scores[.sensory, default: 0] += min(6.0, Double(hints.swiftUIOrAppKit) * 1.4) }
        if hints.webFrontend > 0 { scores[.sensory, default: 0] += min(5.5, Double(hints.webFrontend) * 1.2) }
        // A module is an entry layer when serving requests is much of what it does, not when one file of many does it.
        let serverShare = hints.share(hints.httpServerFiles)
        let serverWeight = min(1.0, serverShare / 0.34)
        if hints.httpServer > 0 { scores[.sensory, default: 0] += min(6.5, Double(hints.httpServer) * 1.6) * serverWeight }
        if hints.sqlDatabase > 0 { scores[.digestive, default: 0] += min(7.0, Double(hints.sqlDatabase) * 1.8) }
        if hints.fileStorage > 0 && hints.sqlDatabase == 0 { scores[.digestive, default: 0] += min(3.5, Double(hints.fileStorage) * 0.9) }
        if hints.subprocessOrPTY > 0 { scores[.muscular, default: 0] += min(6.5, Double(hints.subprocessOrPTY) * 1.6) }
        if hints.exportOrPDF > 0 { scores[.muscular, default: 0] += min(3.5, Double(hints.exportOrPDF) * 1.1) }

        // Using a transport does not make a module transport, however much of its code talks through it: a service
        // that lives on a bus is still a service. Transport is a module made to carry messages, which its name or the
        // subjects it defines say; the share of its files that speak the protocol only strengthens that.
        if definesBusSubjects { scores[.circulatory, default: 0] += 7.0 }
        if (scores[.circulatory] ?? 0) > 0 {
            let bridgeShare = hints.share(hints.bridgeFiles)
            if bridgeShare >= 0.34 { scores[.circulatory, default: 0] += 6.5 * bridgeShare }
            let grpcShare = hints.share(hints.grpcFiles)
            if grpcShare >= 0.5 { scores[.circulatory, default: 0] += 4.5 * grpcShare }
            let busShare = hints.share(hints.busFiles)
            if busShare >= 0.5 { scores[.circulatory, default: 0] += 4.5 * busShare }
            if hints.mcpOrJsonRpc > 0 {
                let mcpShare = Double(hints.mcpOrJsonRpc) / 2.0 / Double(max(1, hints.fileCount))
                scores[.circulatory, default: 0] += min(4.0, Double(hints.mcpOrJsonRpc) * 1.1) * max(0.2, min(1.0, mcpShare))
            }
        }

        let generatedShare = hints.share(hints.generatedFiles)
        if generatedShare >= 0.5 { scores[.connective, default: 0] += 9.0 * generatedShare }
        let typeShare = hints.share(hints.typeOnlyFiles)
        if typeShare >= 0.5 { scores[.connective, default: 0] += 5.0 * typeShare }

        // Security code named as such needs a third of its files to confirm it; unnamed, at least half.
        let securityShare = hints.share(hints.securityFiles)
        if securityShare >= ((scores[.immune] ?? 0) > 0 ? 0.34 : 0.5) { scores[.immune, default: 0] += min(5.0, 6.0 * securityShare) }

        let clientShare = hints.share(hints.httpClientFiles)
        if clientShare >= 0.25 && hints.httpServer == 0 { scores[.respiratory, default: 0] += min(6.0, 8.0 * clientShare) }
        let externalShare = hints.share(hints.externalFiles)
        if externalShare >= 0.34 { scores[.respiratory, default: 0] += min(4.0, 5.0 * externalShare) }

        let isStrong: (OrganismPhysiologicalSystem) -> Bool = { (scores[$0] ?? 0) >= 5.5 }
        let hasOwnPurpose = isStrong(.digestive) || isStrong(.immune) || isStrong(.respiratory) || isStrong(.circulatory)
        // Something many modules depend on and that depends on little is shared ground: types when it reads as types,
        // foundation otherwise.
        // A shared module that reaches outside the repository is an adapter the others go through.
        let reachesOutside = hints.httpServer == 0 && (clientShare >= 0.1 || externalShare >= 0.1)
        let sharedGround: OrganismPhysiologicalSystem = (scores[.connective] ?? 0) >= 4.0
            ? .connective
            : (reachesOutside ? .respiratory : .skeletal)
        if inDegree >= 3 && Double(inDegree) >= Double(max(1, outDegree)) * 2.0 && !hasOwnPurpose {
            scores[sharedGround, default: 0] += outDegree == 0 ? 8.5 : 6.5
        } else if inDegree >= 2 && outDegree == 0 && !hasOwnPurpose && (scores[.muscular] ?? 0) < 5.0 {
            scores[sharedGround, default: 0] += 5.0
        }

        if module.entryPoints.contains(where: { $0.kind == "handler" }) {
            if hints.httpServer > 0 {
                scores[.sensory, default: 0] += max(1.0, 3.5 * serverWeight)
            } else if hints.swiftUIOrAppKit > 0 || hints.webFrontend > 0 || hints.cliArgs > 0 {
                scores[.sensory, default: 0] += 3.5
            } else {
                // Handlers of messages and callbacks, with nothing a person or another program enters through, are
                // the logic of a service.
                scores[.nervous, default: 0] += 3.5
            }
        } else if module.entryPoints.contains(where: { $0.kind == "programEntry" }) && inDegree == 0 && outDegree > 0 {
            scores[hints.httpServer > 0 || hints.swiftUIOrAppKit > 0 || hints.cliArgs > 0 ? .sensory : .nervous, default: 0] += 3.0
        }
        if files.allSatisfy({ $0.language == "unknown" }) {
            scores[.skeletal, default: 0] += 6.0
        }

        let tieOrder: [OrganismPhysiologicalSystem] = [
            .nervous, .skeletal, .sensory, .circulatory, .digestive, .muscular, .immune, .connective, .respiratory,
        ]
        var bestSystem: OrganismPhysiologicalSystem = .nervous
        var bestScore = -1.0
        for sys in tieOrder {
            let s = scores[sys] ?? 0.0
            if s > bestScore { bestScore = s; bestSystem = sys }
        }
        if bestScore <= 0.0 {
            if outDegree == 0 && inDegree >= 2 { return .skeletal }
            if inDegree == 0 && outDegree > 0 && (protocols[.httpRpc] ?? 0) > 0 { return .sensory }
            return .nervous
        }
        return bestSystem
    }

    private static func inferOrganRole(module: OrganismModule, system: OrganismPhysiologicalSystem, hints: ModuleCodeHints, files: [OrganismFile]) -> String {
        let lowerPath = module.modulePath.lowercased()
        let hasWebCode = files.contains { ["html", "css", "javascript", "typescript"].contains($0.language) }
        switch system {
        case .sensory:
            if hints.httpServer > 0 || lowerPath.contains("api") || lowerPath.contains("route") || lowerPath.contains("handler") { return "API Entry Layer" }
            if hasWebCode && (lowerPath.contains("editor") || lowerPath.contains("resources")) { return "Web Editor UI" }
            if hints.swiftUIOrAppKit > 0 || lowerPath.contains("view") || lowerPath.contains("ui") { return "Native UI Layer" }
            if hints.cliArgs > 0 || lowerPath.contains("cmd") || lowerPath.contains("cli") { return "CLI Interface" }
            return "Interface Layer"
        case .nervous:
            if lowerPath.contains("workspace") || lowerPath.contains("coordinator") || lowerPath.contains("app") { return "App Coordinator" }
            if lowerPath.contains("analyzer") || lowerPath.contains("engine") || lowerPath.contains("planner") { return "Analysis & Logic Engine" }
            return "Domain Core"
        case .circulatory:
            if hints.webBridgeNative > 0 || lowerPath.contains("bridge") { return "Web / Native Bridge" }
            if hints.grpcClient > 0 || hints.grpcServer > 0 || lowerPath.contains("grpc") || lowerPath.contains("proto") { return "gRPC Service Hub" }
            if hints.mcpOrJsonRpc > 0 || lowerPath.contains("mcp") || lowerPath.contains("agenttools") { return "MCP & Agent Channel" }
            if hints.busFiles > 0 || lowerPath.contains("queue") || lowerPath.contains("bus") || lowerPath.contains("subject") || lowerPath.contains("event") { return "Message Bus Plumbing" }
            if lowerPath.contains("socket") || lowerPath.contains("ipc") { return "IPC Channel" }
            return "Network & RPC Hub"
        case .digestive:
            if hints.sqlDatabase > 0 || lowerPath.contains("sql") || lowerPath.contains("db") || lowerPath.contains("database") { return "SQL & Database Layer" }
            if lowerPath.contains("cache") || lowerPath.contains("redis") { return "Cache & Index Store" }
            return "Persistence & Storage"
        case .skeletal:
            if lowerPath.contains("type") || lowerPath.contains("contract") || lowerPath.contains("protocol") { return "Shared Contracts & Types" }
            if lowerPath.contains("util") || lowerPath.contains("helper") { return "Shared Utilities" }
            return "Core Foundation"
        case .muscular:
            if hints.subprocessOrPTY > 0 || lowerPath.contains("terminal") || lowerPath.contains("git") || lowerPath.contains("runner") { return "Process & Git Runner" }
            if lowerPath.contains("adapter") || lowerPath.contains("stripe") || lowerPath.contains("external") || lowerPath.contains("connector") { return "External Integration" }
            if lowerPath.contains("deploy") || lowerPath.contains("worker") || lowerPath.contains("job") { return "Background Worker" }
            return "Runtime Executor"
        case .immune:
            if lowerPath.contains("auth") || lowerPath.contains("login") || lowerPath.contains("identity") { return "Authentication & Access" }
            if lowerPath.contains("crypto") || lowerPath.contains("secret") || lowerPath.contains("vault") || lowerPath.contains("keychain") { return "Secrets & Crypto" }
            return "Security Guard"
        case .connective:
            if hints.share(hints.generatedFiles) >= 0.5 { return "Generated Protocol Types" }
            if lowerPath.contains("schema") { return "Schemas" }
            return "Shared Types & Contracts"
        case .respiratory:
            if hints.share(hints.httpClientFiles) >= 0.25 { return "External API Client" }
            return "External Integration"
        }
    }

    private static func inferAnatomicalZone(module: OrganismModule, system: OrganismPhysiologicalSystem, hints: ModuleCodeHints) -> String {
        switch system {
        case .sensory:
            let tokens = Set(pathTokens(module.modulePath))
            if tokens.contains("css") || tokens.contains("appearance") || tokens.contains("themes")
                || (hints.webFrontend > 0 && tokens.contains("editor")) { return "dermal" }
            return "cranial"
        case .nervous, .circulatory: return "thoracic"
        case .skeletal: return "axialSpine"
        case .digestive: return "visceral"
        case .muscular, .respiratory: return "lateralEffector"
        case .immune: return "dermal"
        case .connective: return "axialSpine"
        }
    }

    private static func computeComplexityWeight(loc: Int, maxLoc: Int, fnCount: Int, maxFns: Int, degree: Int, maxDegree: Int) -> Double {
        let locNorm = log2(1.0 + Double(max(1, loc))) / log2(1.0 + Double(max(1, maxLoc)))
        let fnNorm = log2(1.0 + Double(max(0, fnCount))) / log2(1.0 + Double(max(1, maxFns)))
        let degNorm = Double(degree) / Double(max(1, maxDegree))
        return min(1.0, max(0.10, ((0.45 * locNorm + 0.30 * fnNorm + 0.25 * degNorm) * 100.0).rounded() / 100.0))
    }

    private static func restingPulseRateHz(system: OrganismPhysiologicalSystem, weight: Double) -> Double {
        let range: (Double, Double)
        switch system {
        case .circulatory: range = (1.15, 1.65)
        case .sensory: range = (0.85, 1.30)
        case .nervous: range = (0.75, 1.15)
        case .muscular: range = (0.65, 1.05)
        case .digestive: range = (0.45, 0.75)
        case .skeletal, .connective: range = (0.30, 0.50)
        case .immune: range = (0.55, 0.85)
        case .respiratory: range = (0.70, 1.10)
        }
        return ((range.0 + (range.1 - range.0) * weight) * 100.0).rounded() / 100.0
    }

    private static func rankDominantProtocols(from counts: [OrganismTransportProtocol: Int], system: OrganismPhysiologicalSystem) -> [OrganismTransportProtocol] {
        let nonInProcess = counts.filter { $0.key != .inProcess && $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
            .map(\.key)
        if !nonInProcess.isEmpty { return Array(nonInProcess.prefix(3)) }
        return system == .digestive ? [.storage, .inProcess] : [.inProcess]
    }

    // MARK: - Protocol Channel Classification

    private static func classifyVesselChannel(
        vessel: OrganismModuleVessel,
        sourceOrgan: OrganismOrganAnatomy?,
        targetOrgan: OrganismOrganAnatomy?,
        sourceModule: OrganismModule?,
        targetModule: OrganismModule?,
        fileProtocols: [String: [OrganismTransportProtocol: Int]],
        moduleProtocols: [String: [OrganismTransportProtocol: Int]],
        scan: OrganismChannelScanCache,
        targetFunctions: [OrganismFunction],
        reversePairs: Set<String>,
        syntheticOverride: (OrganismTransportProtocol, Bool, String)?
    ) -> OrganismProtocolChannel {
        let hasReverse = reversePairs.contains("\(vessel.targetModuleId)->\(vessel.sourceModuleId)")
        if let override = syntheticOverride {
            let elements = extractChannelFlowElements(
                vessel: vessel, primary: override.0, targetModule: targetModule,
                scan: scan, targetFunctions: targetFunctions
            )
            return OrganismProtocolChannel(
                vesselId: vessel.id, sourceModuleId: vessel.sourceModuleId, targetModuleId: vessel.targetModuleId,
                primaryProtocol: override.0, detectedProtocols: [override.0],
                physiologicalSystem: channelSystem(for: override.0, source: sourceOrgan?.system, target: targetOrgan?.system),
                payloadLabel: override.2, signalCount: max(1, vessel.distinctLineCount),
                isBidirectional: hasReverse || override.1,
                channelKind: .runtimeProtocol,
                flowingElements: elements
            )
        }

        var scores: [OrganismTransportProtocol: Int] = [:]
        for ev in vessel.evidence {
            for (proto, val) in scanProtocolSignals(in: ev.snippet, filePath: ev.sourceFilePath) where proto != .inProcess {
                scores[proto, default: 0] += val * 4
            }
            for (proto, val) in fileProtocols[ev.targetFilePath] ?? [:] where proto != .inProcess {
                scores[proto, default: 0] += min(6, val * 2)
            }
        }

        let targetProtos = moduleProtocols[vessel.targetModuleId] ?? [:]
        let sourceProtos = moduleProtocols[vessel.sourceModuleId] ?? [:]
        if targetOrgan?.system == .digestive { scores[.storage, default: 0] += 8 }
        if let targetPath = targetModule?.modulePath.lowercased() {
            if targetPath.contains("grpc") || targetPath.contains("proto") { scores[.grpc, default: 0] += 9 }
            if targetPath.contains("bridge") || targetPath.contains("webview") { scores[.bridge, default: 0] += 9 }
            if targetPath.contains("http") || targetPath.contains("rest") || targetPath.contains("stripe") || targetPath.contains("api") { scores[.httpRpc, default: 0] += 7 }
            if targetPath.contains("runner") || targetPath.contains("subprocess") || targetPath.contains("terminal") || targetPath.contains("queue") || targetPath.contains("socket") || targetPath.contains("ipc") { scores[.ipcQueue, default: 0] += 7 }
            if targetPath.contains("nats") || targetPath.contains("kafka") || targetPath.contains("eventing") || targetPath.contains("eventbus") || targetPath.contains("pubsub") { scores[.messageBus, default: 0] += 8 }
            if targetPath.contains("db") || targetPath.contains("database") || targetPath.contains("store") || targetPath.contains("storage") || targetPath.contains("sql") || targetPath.contains("repo") { scores[.storage, default: 0] += 8 }
        }
        if targetOrgan?.system == .circulatory {
            if (targetProtos[.bridge] ?? 0) > 0 { scores[.bridge, default: 0] += 6 }
            if (targetProtos[.grpc] ?? 0) > 0 { scores[.grpc, default: 0] += 6 }
            if (targetProtos[.httpRpc] ?? 0) > 0 { scores[.httpRpc, default: 0] += 5 }
            if (targetProtos[.ipcQueue] ?? 0) > 0 { scores[.ipcQueue, default: 0] += 5 }
            if (targetProtos[.messageBus] ?? 0) > 0 { scores[.messageBus, default: 0] += 5 }
        }
        if targetOrgan?.system == .muscular {
            if (targetProtos[.ipcQueue] ?? 0) > 0 { scores[.ipcQueue, default: 0] += 6 }
            if (targetProtos[.httpRpc] ?? 0) > 0 { scores[.httpRpc, default: 0] += 5 }
        }
        if sourceOrgan?.system == .circulatory && (sourceProtos[.bridge] ?? 0) > 0 && targetOrgan?.system == .sensory {
            scores[.bridge, default: 0] += 6
        }
        if targetOrgan?.system == .skeletal && (targetProtos[.grpc] ?? 0) == 0 && (targetProtos[.bridge] ?? 0) == 0 {
            scores.removeAll()
        }
        // A reference to shared types is a reference, whatever protocol those types describe.
        if targetOrgan?.system == .connective { scores.removeAll() }

        let priority: [OrganismTransportProtocol] = [.grpc, .bridge, .httpRpc, .messageBus, .ipcQueue, .storage, .inProcess]
        let ranked = scores.filter { $0.value >= 4 }.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return (priority.firstIndex(of: lhs.key) ?? 99) < (priority.firstIndex(of: rhs.key) ?? 99)
        }.map(\.key)

        var primary = ranked.first ?? .inProcess
        var detected = ranked.isEmpty ? [.inProcess] : ranked
        var signalCount = max(1, vessel.distinctLineCount)
        var elements = extractChannelFlowElements(
            vessel: vessel, primary: primary, targetModule: targetModule,
            scan: scan, targetFunctions: targetFunctions
        )
        let runtimeKinds: Set<String> = ["call", "http", "grpc", "bridge", "ipc", "sql", "event"]
        let channelKind: OrganismChannelKind
        if elements.contains(where: { runtimeKinds.contains($0.kind) }) {
            channelKind = primary == .inProcess ? .runtimeCall : .runtimeProtocol
        } else if let calls = scan.calls[vessel.sourceModuleId]?[vessel.targetModuleId] {
            elements = calls
            primary = .inProcess
            detected = [.inProcess]
            signalCount = calls.count
            channelKind = .runtimeCall
        } else {
            channelKind = .staticImport
        }

        return OrganismProtocolChannel(
            vesselId: vessel.id, sourceModuleId: vessel.sourceModuleId, targetModuleId: vessel.targetModuleId,
            primaryProtocol: primary, detectedProtocols: detected,
            physiologicalSystem: channelSystem(for: primary, source: sourceOrgan?.system, target: targetOrgan?.system),
            payloadLabel: makePayloadLabel(
                primary: primary, channelKind: channelKind, signalCount: signalCount,
                targetName: targetModule?.name, elements: elements
            ),
            signalCount: signalCount,
            isBidirectional: hasReverse || primary == .bridge,
            channelKind: channelKind,
            flowingElements: elements
        )
    }

    private static func channelSystem(for proto: OrganismTransportProtocol, source: OrganismPhysiologicalSystem?, target: OrganismPhysiologicalSystem?) -> OrganismPhysiologicalSystem {
        switch proto {
        case .bridge, .httpRpc, .grpc, .messageBus: return .circulatory
        case .storage: return .digestive
        case .ipcQueue: return target == .muscular ? .muscular : .circulatory
        case .inProcess:
            if target == .skeletal { return .skeletal }
            return source == .sensory ? .sensory : .nervous
        }
    }

    private static func makePayloadLabel(
        primary: OrganismTransportProtocol,
        channelKind: OrganismChannelKind,
        signalCount: Int,
        targetName: String?,
        elements: [OrganismChannelFlowElement]
    ) -> String {
        if channelKind == .staticImport {
            return "Static Import (\(signalCount) \(signalCount == 1 ? "ref" : "refs"))"
        }
        let runtimeFirst = elements.first { $0.kind != "import" && $0.kind != "typeRef" }
        switch primary {
        case .bridge:
            return runtimeFirst.map { "Bridge · \($0.name)" } ?? "WebView JS Bridge"
        case .grpc:
            return runtimeFirst.map { "gRPC · \($0.name)" } ?? "gRPC / Protobuf RPC"
        case .httpRpc:
            return runtimeFirst.map { "HTTP · \($0.name)" } ?? "HTTP / REST RPC"
        case .ipcQueue:
            return runtimeFirst.map { "IPC · \($0.name)" } ?? "Subprocess / IPC Pipe"
        case .storage:
            return runtimeFirst.map { "SQL / Storage · \($0.name)" } ?? "SQL / Storage I/O"
        case .messageBus:
            return runtimeFirst.map { "Events · \($0.name)" } ?? "Message Bus"
        case .inProcess:
            if let call = runtimeFirst {
                let extra = max(0, elements.filter { $0.kind == "call" }.count - 1)
                return extra > 0 ? "Calls \(call.name) (+\(extra))" : "Calls \(call.name)"
            }
            return (targetName?.isEmpty == false) ? "Direct Calls → \(targetName!) (\(signalCount))" : "Direct Calls (\(signalCount))"
        }
    }

    // MARK: - Channel Flow Element & Import vs Call Classification (DEC-018)

    private static let importLinePrefixes: [String] = [
        "import ", "import(", "@testable import ", "@_exported import ", "from ",
        "#include", "#import", "use ", "pub use ", "mod ", "pub mod ",
        "require(", "require ", "require_relative ", "export ",
    ]

    static func isPureImportSnippet(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return false }
        for prefix in importLinePrefixes where s.hasPrefix(prefix) {
            if prefix == "export " { return s.contains(" from ") }
            if prefix == "from " { return s.contains(" import ") }
            return true
        }
        // Go block import line: `"example.com/pkg/foo"` or `alias "example.com/pkg/foo"`
        if s.hasSuffix("\"") && !s.contains("(") && !s.contains("=") && !s.contains("{") {
            let parts = s.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count == 1, s.hasPrefix("\"") { return true }
            if parts.count == 2, parts[1].hasPrefix("\"") { return true }
        }
        return false
    }

    private static let bridgeElementRegex = try? NSRegularExpression(
        pattern: #"(?:JS\.call|mvBridge\.\w+|A\.post|postMessage|evaluateJavaScript|callAsyncJavaScript)\s*\(\s*['"]?([A-Za-z0-9_.:/-]{2,48})"#,
        options: []
    )
    private static let httpElementRegex = try? NSRegularExpression(
        pattern: #"(?:http\.(?:HandleFunc|Handle|Get|Post|NewRequest)|fetch|axios\.\w+|requests\.\w+|@(?:app|router)\.(?:get|post|put|delete|patch|route))\s*\(\s*['"]([^'"]{1,72})['"]"#,
        options: [.caseInsensitive]
    )
    private static let grpcElementRegex = try? NSRegularExpression(
        pattern: #"(?:grpc\.(?:Dial|NewClient|NewServer)|New[A-Za-z0-9_]+Client)\s*\(\s*['"]?([^'",)]{2,60})"#,
        options: []
    )
    private static let ipcElementRegex = try? NSRegularExpression(
        pattern: #"(?:executable:\s*"([^"]{1,40})"|exec\.Command\(\s*"([^"]{1,40})"|subprocess\.(?:run|Popen)\(\s*\[?\s*['"]([^'"]{1,40})['"]|(markview_[a-z0-9_]+))"#,
        options: []
    )
    private static let sqlElementRegex = try? NSRegularExpression(
        pattern: #"\b(SELECT\s+.{1,36}?\s+FROM\s+[A-Za-z0-9_."]+|INSERT\s+INTO\s+[A-Za-z0-9_."]+|UPDATE\s+[A-Za-z0-9_."]+|DELETE\s+FROM\s+[A-Za-z0-9_."]+|CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?[A-Za-z0-9_."]+)"#,
        options: [.caseInsensitive]
    )
    private static let callExprRegex = try? NSRegularExpression(
        pattern: #"\b([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*){0,2})\s*\("#,
        options: []
    )
    private static let typeRefRegex = try? NSRegularExpression(
        pattern: #"\b([A-Z][A-Za-z0-9_]{2,}(?:\.[A-Z][A-Za-z0-9_]+)?)\b"#,
        options: []
    )

    private static let ignoredCallNames: Set<String> = [
        "if", "for", "while", "switch", "guard", "catch", "return", "sizeof", "typeof",
        "func", "def", "fn", "function", "class", "struct", "enum", "init", "super", "self",
        "print", "println", "fmt.Println", "console.log", "String", "Int", "Double", "Bool", "Array", "Set",
    ]

    private static func firstRegexGroup(_ regex: NSRegularExpression?, in text: String) -> String? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        for g in 1..<match.numberOfRanges {
            let mr = match.range(at: g)
            if mr.location != NSNotFound, let r = Range(mr, in: text) {
                let value = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    static func extractProtocolSpecificElement(from snippet: String, primary: OrganismTransportProtocol) -> (name: String, kind: String)? {
        if let m = firstRegexGroup(bridgeElementRegex, in: snippet) {
            return ("bridge: \(m)", "bridge")
        }
        if let m = firstRegexGroup(httpElementRegex, in: snippet) {
            let verb = snippet.lowercased().contains("post") ? "POST" : (snippet.lowercased().contains("delete") ? "DELETE" : (snippet.lowercased().contains("put") ? "PUT" : "HTTP"))
            return ("\(verb) \(m)", "http")
        }
        if let m = firstRegexGroup(grpcElementRegex, in: snippet) {
            return ("gRPC \(m)", "grpc")
        }
        if let m = firstRegexGroup(ipcElementRegex, in: snippet) {
            return ("IPC \(m)", "ipc")
        }
        if let m = firstRegexGroup(sqlElementRegex, in: snippet) {
            return (String(m.prefix(48)), "sql")
        }
        if primary == .storage, snippet.contains("sqlite3_") || snippet.contains("AtomicFile.") || snippet.contains("StoredJSON") {
            if let call = extractCallName(from: snippet) { return (call, "sql") }
        }
        return nil
    }

    static func extractCallName(from snippet: String) -> String? {
        let s = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s.hasPrefix("//") || s.hasPrefix("#") || s.hasPrefix("/*") || s.hasPrefix("*") { return nil }
        if s.hasPrefix("func ") || s.hasPrefix("public func ") || s.hasPrefix("private func ")
            || s.hasPrefix("internal func ") || s.hasPrefix("static func ")
            || s.hasPrefix("def ") || s.hasPrefix("fn ") || s.hasPrefix("function ") { return nil }
        guard let regex = callExprRegex else { return nil }
        let matches = regex.matches(in: s, range: NSRange(s.startIndex..., in: s))
        for match in matches {
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: s) else { continue }
            let candidate = String(s[r])
            if ignoredCallNames.contains(candidate) { continue }
            if let lastPart = candidate.split(separator: ".").last, ignoredCallNames.contains(String(lastPart)) { continue }
            return candidate
        }
        return nil
    }

    private static func compactImportName(from snippet: String, targetFilePath: String) -> String {
        let s = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count <= 44 { return s }
        let base = (targetFilePath as NSString).lastPathComponent
        return "import \(base)"
    }

    private static func extractChannelFlowElements(
        vessel: OrganismModuleVessel,
        primary: OrganismTransportProtocol,
        targetModule: OrganismModule?,
        scan: OrganismChannelScanCache,
        targetFunctions: [OrganismFunction]
    ) -> [OrganismChannelFlowElement] {
        var elements: [OrganismChannelFlowElement] = []
        var seen = Set<String>()
        var importedSourceFiles: [(sourceFile: String, targetFile: String)] = []
        var seenImportSources = Set<String>()

        func appendElement(_ name: String, kind: String, src: String, dst: String, line: Int, snippet: String) {
            let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty, elements.count < 16 else { return }
            let key = "\(kind)|\(cleanName)|\(src)"
            guard seen.insert(key).inserted else { return }
            let clipped = snippet.count > 120 ? String(snippet.prefix(117)) + "..." : snippet
            elements.append(OrganismChannelFlowElement(
                name: cleanName, kind: kind, sourceFilePath: src, targetFilePath: dst, line: max(1, line), snippet: clipped
            ))
        }

        // 1. Inspect direct vessel evidence lines first.
        for ev in vessel.evidence {
            let snip = ev.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
            if isPureImportSnippet(snip) {
                if seenImportSources.insert(ev.sourceFilePath).inserted {
                    importedSourceFiles.append((ev.sourceFilePath, ev.targetFilePath))
                }
                continue
            }
            if let protoEl = extractProtocolSpecificElement(from: snip, primary: primary) {
                appendElement(protoEl.name, kind: protoEl.kind, src: ev.sourceFilePath, dst: ev.targetFilePath, line: ev.line, snippet: snip)
                continue
            }
            if let callName = extractCallName(from: snip) {
                let kind: String
                switch primary {
                case .bridge: kind = "bridge"
                case .httpRpc: kind = "http"
                case .grpc: kind = "grpc"
                case .ipcQueue: kind = "ipc"
                case .storage: kind = "sql"
                case .messageBus: kind = "event"
                case .inProcess: kind = "call"
                }
                appendElement(callName + "()", kind: kind, src: ev.sourceFilePath, dst: ev.targetFilePath, line: ev.line, snippet: snip)
                continue
            }
            if let typeName = firstRegexGroup(typeRefRegex, in: snip) {
                appendElement(typeName, kind: "typeRef", src: ev.sourceFilePath, dst: ev.targetFilePath, line: ev.line, snippet: snip)
            }
        }

        // 2. For importing source files (Go/Python/JS/Swift imports), scan for concrete call sites into targetModule!
        if !importedSourceFiles.isEmpty, elements.count < 12 {
            let pkgToken = (targetModule?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let pkgPrefix = (!pkgToken.isEmpty && pkgToken != ".") ? "\(pkgToken)." : ""
            var targetFnNames = Set<String>()
            var targetTypeNames = Set<String>()
            var targetFileBySymbol: [String: String] = [:]
            for fn in targetFunctions {
                if fn.name.count >= 3 && !ignoredCallNames.contains(fn.name) {
                    targetFnNames.insert(fn.name)
                    targetFileBySymbol[fn.name] = fn.filePath
                }
                if let enc = fn.enclosingType, enc.count >= 3 {
                    targetTypeNames.insert(enc)
                    targetFileBySymbol[enc] = fn.filePath
                }
            }

            let qualifiedKind: String
            switch primary {
            case .inProcess: qualifiedKind = "call"
            case .storage: qualifiedKind = "sql"
            case .httpRpc: qualifiedKind = "http"
            case .grpc: qualifiedKind = "grpc"
            case .bridge: qualifiedKind = "bridge"
            case .messageBus: qualifiedKind = "event"
            case .ipcQueue: qualifiedKind = "ipc"
            }
            for pair in importedSourceFiles.prefix(8) {
                for line in scan.codeLines(of: pair.sourceFile) {
                    if elements.count >= 14 { break }
                    guard let callName = line.callName else { continue }
                    // Qualified module/package call like `billing.Charge(req)` or `store.SaveLedger(amount)`
                    if !pkgPrefix.isEmpty, callName.hasPrefix(pkgPrefix) {
                        let methodPart = String(callName.dropFirst(pkgPrefix.count))
                        let dst = targetFileBySymbol[methodPart] ?? pair.targetFile
                        appendElement(callName + "()", kind: qualifiedKind, src: pair.sourceFile, dst: dst, line: line.number, snippet: line.text)
                        continue
                    }
                    // Direct call to a known target function or target type method (`TargetType.foo(...)`)
                    let parts = callName.split(separator: ".").map(String.init)
                    let matchedType = parts.first.map { targetTypeNames.contains($0) } ?? false
                    let matchedFn = parts.count == 1 && targetFnNames.contains(callName)
                    if matchedType || matchedFn {
                        let dst = targetFileBySymbol[parts.first ?? callName] ?? targetFileBySymbol[callName] ?? pair.targetFile
                        appendElement(callName + "()", kind: "call", src: pair.sourceFile, dst: dst, line: line.number, snippet: line.text)
                    }
                }
            }
        }

        // 3. For runtime-protocol channels (e.g. HTTP/gRPC/SQL/IPC), also extract key endpoint/query operations in target files!
        if primary != .inProcess && elements.count < 8 && elements.contains(where: { $0.kind != "typeRef" }) {
            var seenTargetFiles = Set<String>()
            for ev in vessel.evidence.prefix(6) where seenTargetFiles.insert(ev.targetFilePath).inserted {
                for found in scan.protocolElements(of: ev.targetFilePath, primary: primary) {
                    if elements.count >= 12 { break }
                    appendElement(found.name, kind: found.kind, src: ev.targetFilePath, dst: ev.targetFilePath, line: found.line, snippet: found.text)
                }
            }
        }

        // 4. If no runtime calls/protocols were found, include concrete static imports / type refs so user sees exactly what is imported!
        if elements.isEmpty {
            for ev in vessel.evidence.prefix(12) {
                let snip = ev.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
                if isPureImportSnippet(snip) {
                    appendElement(compactImportName(from: snip, targetFilePath: ev.targetFilePath), kind: "import", src: ev.sourceFilePath, dst: ev.targetFilePath, line: ev.line, snippet: snip)
                } else {
                    let sym = firstRegexGroup(typeRefRegex, in: snip) ?? (ev.targetFilePath as NSString).lastPathComponent
                    appendElement(sym, kind: "typeRef", src: ev.sourceFilePath, dst: ev.targetFilePath, line: ev.line, snippet: snip)
                }
            }
        }
        return elements
    }

    // MARK: - External Boundary Exchange Detection

    private struct ExternalRule {
        let id: String
        let direction: OrganismExchangeDirection
        let peerName: String
        let peerKind: OrganismExternalPeerKind
        let transport: OrganismTransportProtocol
        let dataFormat: String
        let summary: String
        let patterns: [String]
        let exclude: [String]
    }

    private static func detectExternalExchanges(
        model: OrganismProgramModel,
        organs: [String: OrganismOrganAnatomy],
        files: [String: String],
        moduleCodeHints: [String: ModuleCodeHints]
    ) -> [OrganismExternalExchange] {
        let hasDesktop = moduleCodeHints.values.contains { $0.swiftUIOrAppKit > 0 }
        let hasBridge = moduleCodeHints.values.contains { $0.webBridgeNative > 0 || $0.webBridgeJS > 0 }
        let hasPostgres = files.values.contains { containsAny($0, ["pgx", "lib/pq", "psycopg", "postgres"]) }

        var rules: [ExternalRule] = [
            ExternalRule(id: "ext:user-ui", direction: .bidirectional, peerName: "User & Desktop UI", peerKind: .user, transport: hasBridge ? .bridge : .inProcess, dataFormat: hasBridge ? "SwiftUI Events / WKWebView JSON" : "Native UI Events & Rendered Views", summary: "User gestures enter native views and rendered workspace state flows back to the screen.", patterns: ["WindowGroup", "NSApplication", "NSWindow", "var body: some View", "BrowserWindow", "QApplication", "UIWindow"], exclude: []),
            ExternalRule(id: "ext:http-clients", direction: .bidirectional, peerName: "HTTP / REST Clients", peerKind: .networkClient, transport: .httpRpc, dataFormat: "JSON over HTTP / REST", summary: "External clients send inbound HTTP/REST requests and receive JSON responses.", patterns: ["http.HandleFunc", "http.Handle(", "http.ListenAndServe", "http.ResponseWriter", "gin.Default", "gin.New", "gin.Context", "echo.New", "chi.NewRouter", "mux.NewRouter", "FastAPI(", "@app.route", "@router.get", "@router.post", "express()", "app.listen(", "http.createServer", "axum::Router", "NWListener"], exclude: []),
            ExternalRule(id: "ext:grpc-clients", direction: .bidirectional, peerName: "gRPC Clients", peerKind: .networkClient, transport: .grpc, dataFormat: "Protobuf over gRPC", summary: "Inbound gRPC clients invoke strongly typed Protobuf RPC endpoints.", patterns: ["grpc.NewServer", "tonic::transport::Server", "add_servicer_to_server"], exclude: []),
            ExternalRule(id: "ext:grpc-services", direction: .outbound, peerName: "External gRPC Services", peerKind: .externalApi, transport: .grpc, dataFormat: "Protobuf over gRPC", summary: "Sends binary Protobuf RPC requests to downstream gRPC services.", patterns: ["grpc.Dial", "grpc.NewClient", "google.golang.org/grpc", "grpc.insecure_channel", "grpc.secure_channel", "tonic::transport::Channel", "ManagedChannel", "ClientConn"], exclude: ["grpc.NewServer"]),
            ExternalRule(id: "ext:cli-stdin", direction: .inbound, peerName: "CLI / Stdin", peerKind: .user, transport: .ipcQueue, dataFormat: "CLI Args & Stdin / Stdout", summary: "Accepts command-line arguments and standard input streams from operators or scripts.", patterns: ["CommandLine.arguments", "ArgumentParser", "os.Args", "flag.Parse", "cobra.Command", "argparse", "click.command", "clap::Parser", "process.argv"], exclude: []),
            ExternalRule(id: "ext:mcp-clients", direction: .bidirectional, peerName: "MCP Clients / Agents", peerKind: .mcp, transport: .ipcQueue, dataFormat: "JSON-RPC over Socket / stdio", summary: "Exchanges structured JSON-RPC tool calls and responses with external AI agents.", patterns: ["McpServer", "ModelContextProtocol", "PrivateSocket", "jsonrpc", "JSON-RPC", "markview_"], exclude: []),
            ExternalRule(id: "ext:github-api", direction: .outbound, peerName: "GitHub API", peerKind: .externalApi, transport: .httpRpc, dataFormat: "JSON over HTTPS", summary: "Publishes pull requests, issues, and repository queries to GitHub over HTTPS.", patterns: ["api.github.com", "GitHubPublisher", "Octokit"], exclude: []),
            ExternalRule(id: "ext:ai-assistants", direction: .bidirectional, peerName: "AI Assistants (CLI / ACP)", peerKind: .externalApi, transport: .ipcQueue, dataFormat: "Streaming JSON / ACP Prompts", summary: "Sends code and document prompts to AI assistants and streams completions back.", patterns: ["AIOperation", "AssistantProvider", "anthropic.com", "api.openai.com", "generativelanguage.googleapis.com", "CLICompletion"], exclude: []),
            ExternalRule(id: "ext:http-apis", direction: .outbound, peerName: "External HTTP / Cloud APIs", peerKind: .externalApi, transport: .httpRpc, dataFormat: "JSON over HTTPS", summary: "Sends outbound HTTPS JSON requests to external third-party and cloud APIs.", patterns: ["URLSession", "http.Client", "http.Post(", "http.Get(", "http.NewRequest", "fetch(", "axios.", "requests.get", "requests.post", "httpx.", "reqwest::"], exclude: ["127.0.0.1", "localhost", "api.github.com"]),
            ExternalRule(id: "ext:os-subprocess", direction: .outbound, peerName: "OS Subprocess & Terminal", peerKind: .subprocess, transport: .ipcQueue, dataFormat: "POSIX Subprocess / PTY Stream", summary: "Spawns OS child processes, Git/build tools, and interactive PTY shell streams.", patterns: ["Subprocess.run", "Subprocess.start", "SubprocessSpec", "forkpty", "posix_spawn", "exec.Command", "subprocess.run", "subprocess.Popen", "child_process", "Command::new"], exclude: []),
            ExternalRule(id: "ext:database", direction: .bidirectional, peerName: hasPostgres ? "PostgreSQL / SQL Database" : "SQLite / Database", peerKind: .database, transport: .storage, dataFormat: "SQL Rows & Transactions", summary: "Reads and writes persistent relational records via SQL queries and transactions.", patterns: ["sqlite3_", "SQLiteSchema", "SemanticDatabase", "database/sql", "pgx", "lib/pq", "gorm", "sqlx", "psycopg", "sqlalchemy", "prisma", "GRDB", "CREATE TABLE", "INSERT INTO"], exclude: []),
            ExternalRule(id: "ext:filesystem", direction: .bidirectional, peerName: "Local Filesystem & Git", peerKind: .filesystem, transport: .storage, dataFormat: "UTF-8 Files & FSEvents", summary: "Watches local workspace files and reads/writes atomic UTF-8 documents and state.", patterns: ["FSEventStream", "AtomicFile", "SchemaVersionedStore", "os.ReadFile", "os.WriteFile", "fs.readFile", "fs.writeFile"], exclude: []),
            ExternalRule(id: "ext:message-queue", direction: .bidirectional, peerName: "Message Queue / Broker", peerKind: .queue, transport: .ipcQueue, dataFormat: "Async Event Messages", summary: "Publishes and consumes asynchronous event payloads via a message broker or queue.", patterns: ["kafka", "sarama", "nats.", "amqp", "rabbitmq", "go-redis", "redis.NewClient", "bullmq", "celery"], exclude: []),
            ExternalRule(id: "ext:exports", direction: .outbound, peerName: "Rendered UI & Exports", peerKind: .filesystem, transport: .storage, dataFormat: "HTML / Canvas / PDF Output", summary: "Exports rendered documents, canvases, and PDF artifacts outward.", patterns: ["PDFDocument", "createPDF", "WKPDFConfiguration", "NSPrintOperation", "CGPDFContext"], exclude: []),
        ]
        if hasDesktop {
            rules.append(ExternalRule(id: "ext:browser-automation", direction: .bidirectional, peerName: "Embedded / Live Browser", peerKind: .browser, transport: .bridge, dataFormat: "DOM Snapshots & Browser Actions", summary: "Controls live embedded browser tabs and receives DOM snapshots and console output.", patterns: ["browser_navigate", "browser_snapshot", "WKNavigationDelegate", "playwright", "puppeteer"], exclude: []))
        } else {
            rules.append(ExternalRule(id: "ext:browser-user", direction: .bidirectional, peerName: "Browser Users", peerKind: .browser, transport: .httpRpc, dataFormat: "DOM Events & HTML / CSS Render", summary: "Browser users trigger interactive DOM events and receive rendered HTML/CSS views.", patterns: ["ReactDOM", "createRoot(", "createApp(", "document.getElementById", "window.addEventListener"], exclude: []))
        }

        let sortedFiles = model.files.sorted { $0.filePath < $1.filePath }
        var exchanges: [OrganismExternalExchange] = []
        for rule in rules {
            var evidence: [OrganismExchangeEvidence] = []
            var connectedModules: [String] = []
            var seenModules = Set<String>(), seenLines = Set<String>()

            for file in sortedFiles {
                guard let text = files[file.filePath], !text.isEmpty, containsAny(text, rule.patterns) else { continue }
                let lines = RevisionFileContent.normalizedLines(text)
                var fileMatched = false
                for (idx, rawLine) in lines.enumerated() {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") { continue }
                    if containsAny(trimmed, rule.exclude) || !containsAny(trimmed, rule.patterns) { continue }
                    fileMatched = true
                    let key = "\(file.filePath):\(idx + 1)"
                    if evidence.count < 6 && seenLines.insert(key).inserted {
                        let snippet = trimmed.count > 140 ? String(trimmed.prefix(137)) + "..." : trimmed
                        evidence.append(OrganismExchangeEvidence(filePath: file.filePath, line: idx + 1, snippet: snippet))
                    }
                    if evidence.count >= 6 { break }
                }
                if fileMatched && seenModules.insert(file.moduleId).inserted { connectedModules.append(file.moduleId) }
            }

            guard !evidence.isEmpty && !connectedModules.isEmpty else { continue }
            exchanges.append(OrganismExternalExchange(
                id: rule.id, direction: rule.direction, peerName: rule.peerName, peerKind: rule.peerKind,
                transport: rule.transport, dataFormat: rule.dataFormat, summary: rule.summary,
                connectedModuleIds: prioritizeExchangeModules(connectedModules, peerKind: rule.peerKind, organs: organs),
                evidence: evidence, position: .zero
            ))
        }
        return exchanges
    }

    private static func prioritizeExchangeModules(_ moduleIds: [String], peerKind: OrganismExternalPeerKind, organs: [String: OrganismOrganAnatomy]) -> [String] {
        let preferred: OrganismPhysiologicalSystem
        switch peerKind {
        case .user, .networkClient, .browser: preferred = .sensory
        case .externalApi: preferred = .respiratory
        case .subprocess: preferred = .muscular
        case .database, .filesystem: preferred = .digestive
        case .queue, .mcp: preferred = .circulatory
        }
        return moduleIds.sorted { lhs, rhs in
            let lMatch = (organs[lhs]?.system == preferred) ? 1 : 0
            let rMatch = (organs[rhs]?.system == preferred) ? 1 : 0
            return lMatch != rMatch ? lMatch > rMatch : lhs < rhs
        }
    }

    // MARK: - Static Vital Flow Discovery

    private struct OutEdge {
        let targetId: String
        let channel: OrganismProtocolChannel
        let vessel: OrganismModuleVessel?
    }

    private struct EntrySeed {
        let moduleId: String
        let entryPointName: String
        let filePath: String
        let line: Int
        let priority: Int
    }

    private static func discoverVitalFlows(
        modules: [OrganismModule],
        organs: [String: OrganismOrganAnatomy],
        vessels: [OrganismModuleVessel],
        channels: [OrganismProtocolChannel],
        filesByModule: [String: [OrganismFile]],
        functionsByFile: [String: [OrganismFunction]],
        externalExchanges: [OrganismExternalExchange]
    ) -> [OrganismVitalFlow] {
        guard !channels.isEmpty else { return [] }
        let moduleById = Dictionary(uniqueKeysWithValues: modules.map { ($0.id, $0) })
        let vesselById = Dictionary(uniqueKeysWithValues: vessels.map { ($0.id, $0) })

        var adjacency: [String: [OutEdge]] = [:], inCounts: [String: Int] = [:]
        for ch in channels where ch.sourceModuleId != ch.targetModuleId && ch.channelKind != .staticImport {
            adjacency[ch.sourceModuleId, default: []].append(OutEdge(targetId: ch.targetModuleId, channel: ch, vessel: vesselById[ch.vesselId]))
            inCounts[ch.targetModuleId, default: 0] += 1
        }
        for key in adjacency.keys { adjacency[key]?.sort { $0.targetId < $1.targetId } }

        var seeds: [EntrySeed] = [], seenSeedKeys = Set<String>()
        for mod in modules.sorted(by: { $0.id < $1.id }) where !(adjacency[mod.id] ?? []).isEmpty {
            for ep in mod.entryPoints {
                let prio = ep.kind == "processWorkflow" ? 100 : (ep.kind == "handler" ? 90 : (ep.kind == "programEntry" ? 80 : 65))
                if seenSeedKeys.insert("\(mod.id)|\(ep.name)").inserted {
                    seeds.append(EntrySeed(moduleId: mod.id, entryPointName: ep.name, filePath: ep.filePath, line: ep.line, priority: prio))
                }
            }
            if organs[mod.id]?.system == .sensory, seenSeedKeys.insert("\(mod.id)|\(mod.name)").inserted {
                let firstFile = (filesByModule[mod.id] ?? []).sorted { $0.loc > $1.loc }.first
                seeds.append(EntrySeed(moduleId: mod.id, entryPointName: mod.name, filePath: firstFile?.filePath ?? mod.modulePath, line: 1, priority: (inCounts[mod.id] ?? 0) == 0 ? 75 : 60))
            }
        }
        if seeds.isEmpty {
            let roots = modules.filter { !(adjacency[$0.id] ?? []).isEmpty }.sorted {
                let li = inCounts[$0.id] ?? 0, ri = inCounts[$1.id] ?? 0
                return li != ri ? li < ri : $0.id < $1.id
            }
            for mod in roots.prefix(6) {
                seeds.append(EntrySeed(moduleId: mod.id, entryPointName: mod.name, filePath: (filesByModule[mod.id] ?? []).first?.filePath ?? mod.modulePath, line: 1, priority: 40))
            }
        }
        seeds.sort { $0.priority != $1.priority ? $0.priority > $1.priority : ($0.moduleId != $1.moduleId ? $0.moduleId < $1.moduleId : $0.entryPointName < $1.entryPointName) }

        struct CandidatePath { let seed: EntrySeed; let edges: [OutEdge]; let score: Double }
        var candidates: [CandidatePath] = [], usedEdges = Set<String>()

        for seed in seeds.prefix(20) {
            var bestPaths: [([OutEdge], Double)] = []
            func dfs(current: String, visited: Set<String>, path: [OutEdge], score: Double) {
                if path.count >= 2 { bestPaths.append((path, score)) }
                if path.count >= 6 { return }
                let rankedOuts = (adjacency[current] ?? []).sorted { lhs, rhs in
                    let ls = edgeFlowScore(lhs, organs: organs, usedEdges: usedEdges)
                    let rs = edgeFlowScore(rhs, organs: organs, usedEdges: usedEdges)
                    return ls != rs ? ls > rs : lhs.targetId < rhs.targetId
                }.prefix(3)
                var extended = false
                for edge in rankedOuts where !visited.contains(edge.targetId) {
                    extended = true
                    var nextVisited = visited
                    nextVisited.insert(edge.targetId)
                    dfs(current: edge.targetId, visited: nextVisited, path: path + [edge], score: score + edgeFlowScore(edge, organs: organs, usedEdges: usedEdges))
                }
                if !extended && path.count == 1 { bestPaths.append((path, score)) }
            }
            dfs(current: seed.moduleId, visited: [seed.moduleId], path: [], score: Double(seed.priority) * 0.1)

            let multiHop = bestPaths.filter { $0.0.count >= 2 }
            let ranked = (multiHop.isEmpty ? bestPaths : multiHop).sorted { lhs, rhs in
                if abs(lhs.1 - rhs.1) > 1e-6 { return lhs.1 > rhs.1 }
                return lhs.0.map(\.targetId).joined(separator: ",") < rhs.0.map(\.targetId).joined(separator: ",")
            }
            if let best = ranked.first {
                candidates.append(CandidatePath(seed: seed, edges: best.0, score: best.1))
                for edge in best.0 { usedEdges.insert(edge.channel.vesselId) }
            }
            if let second = ranked.dropFirst().first(where: { $0.0.last?.targetId != ranked.first?.0.last?.targetId }) {
                candidates.append(CandidatePath(seed: seed, edges: second.0, score: second.1 * 0.92))
                for edge in second.0 { usedEdges.insert(edge.channel.vesselId) }
            }
        }

        var seenSeqs = Set<String>(), chosen: [CandidatePath] = []
        let sortedCands = candidates.sorted { lhs, rhs in
            let lM = lhs.edges.count >= 2 ? 1 : 0, rM = rhs.edges.count >= 2 ? 1 : 0
            if lM != rM { return lM > rM }
            return abs(lhs.score - rhs.score) > 1e-6 ? lhs.score > rhs.score : lhs.seed.moduleId < rhs.seed.moduleId
        }
        for cand in sortedCands {
            let seq = ([cand.seed.moduleId] + cand.edges.map(\.targetId)).joined(separator: "->")
            if seenSeqs.insert(seq).inserted {
                chosen.append(cand)
                if chosen.count >= 8 { break }
            }
        }

        return chosen.enumerated().map { idx, cand in
            buildVitalFlow(
                index: idx + 1, seed: cand.seed, edges: cand.edges, moduleById: moduleById,
                filesByModule: filesByModule, functionsByFile: functionsByFile, externalExchanges: externalExchanges
            )
        }
    }

    private static func edgeFlowScore(_ edge: OutEdge, organs: [String: OrganismOrganAnatomy], usedEdges: Set<String>) -> Double {
        let srcSys = organs[edge.channel.sourceModuleId]?.system
        let dstSys = organs[edge.channel.targetModuleId]?.system
        var score = 2.0
        switch (srcSys, dstSys) {
        case (.sensory, .circulatory), (.sensory, .nervous): score += 5.5
        case (.circulatory, .nervous), (.circulatory, .digestive), (.circulatory, .muscular), (.circulatory, .sensory): score += 4.5
        case (.nervous, .digestive), (.nervous, .muscular), (.nervous, .circulatory): score += 5.0
        case (.nervous, .skeletal): score += 2.0
        default: score += 1.5
        }
        if edge.channel.primaryProtocol != .inProcess { score += 3.5 }
        else if edge.channel.channelKind == .runtimeCall { score += 1.5 }
        if !usedEdges.contains(edge.channel.vesselId) { score += 2.5 }
        return score
    }

    private static func buildVitalFlow(
        index: Int,
        seed: EntrySeed,
        edges: [OutEdge],
        moduleById: [String: OrganismModule],
        filesByModule: [String: [OrganismFile]],
        functionsByFile: [String: [OrganismFunction]],
        externalExchanges: [OrganismExternalExchange]
    ) -> OrganismVitalFlow {
        let stepCount = max(1, edges.count)
        var steps: [OrganismVitalFlowStep] = [], involved = [seed.moduleId]
        var protoOrder: [OrganismTransportProtocol] = [], seenProtos = Set<OrganismTransportProtocol>()

        for (stepIdx, edge) in edges.enumerated() {
            let ev = edge.vessel?.evidence.first
            let sourcePath = ev?.sourceFilePath ?? (filesByModule[edge.channel.sourceModuleId]?.first?.filePath ?? seed.filePath)
            let targetPath = ev?.targetFilePath ?? (filesByModule[edge.targetId]?.first?.filePath ?? "")
            let line = max(1, ev?.line ?? 1)
            let fromFileId = sourcePath.isEmpty ? nil : OrganismModelBuilder.fileId(for: sourcePath)
            let toFileId = targetPath.isEmpty ? nil : OrganismModelBuilder.fileId(for: targetPath)
            let fromFnId = fromFileId.flatMap { matchingFunctionId(in: functionsByFile[$0] ?? [], atLine: line) }
            let toFnId = toFileId.flatMap { (functionsByFile[$0] ?? []).first?.id }
            let action = makeActionLabel(
                transport: edge.channel.primaryProtocol,
                fromName: moduleById[edge.channel.sourceModuleId]?.name ?? edge.channel.sourceModuleId,
                toName: moduleById[edge.targetId]?.name ?? edge.targetId
            )
            steps.append(OrganismVitalFlowStep(
                index: stepIdx, fromModuleId: edge.channel.sourceModuleId, toModuleId: edge.targetId,
                fromFileId: fromFileId, toFileId: toFileId, fromFunctionId: fromFnId, toFunctionId: toFnId,
                vesselId: edge.channel.vesselId, transport: edge.channel.primaryProtocol, actionLabel: action,
                sourcePath: sourcePath, line: line,
                startPhase: ((Double(stepIdx) / Double(stepCount)) * 1000.0).rounded() / 1000.0,
                endPhase: ((Double(stepIdx + 1) / Double(stepCount)) * 1000.0).rounded() / 1000.0
            ))
            if !involved.contains(edge.targetId) { involved.append(edge.targetId) }
            if seenProtos.insert(edge.channel.primaryProtocol).inserted { protoOrder.append(edge.channel.primaryProtocol) }
        }

        let startName = moduleById[seed.moduleId]?.name ?? seed.moduleId
        let endId = edges.last?.targetId ?? seed.moduleId
        let endName = moduleById[endId]?.name ?? endId
        let title = (seed.entryPointName == startName || seed.entryPointName.isEmpty) ? "\(startName) → \(endName)" : "\(seed.entryPointName): \(startName) → \(endName)"
        let cycleSec = ((min(9.0, max(3.2, 1.8 + Double(steps.count) * 1.15))) * 10.0).rounded() / 10.0

        let involvedSet = Set(involved)
        let inboundTrigger = externalExchanges
            .filter { ($0.direction == .inbound || $0.direction == .bidirectional) && $0.connectedModuleIds.contains(seed.moduleId) }
            .sorted { inboundTriggerRank($0.peerKind) > inboundTriggerRank($1.peerKind) }
            .first?.id
        let outboundIds = externalExchanges.compactMap { ex -> String? in
            guard ex.direction == .outbound || ex.direction == .bidirectional else { return nil }
            guard ex.id != inboundTrigger || ex.peerKind == .database || ex.peerKind == .externalApi else { return nil }
            return !Set(ex.connectedModuleIds).isDisjoint(with: involvedSet) ? ex.id : nil
        }

        return OrganismVitalFlow(
            id: "flow:\(index):\(seed.moduleId)->\(endId)", title: title, entryPointName: seed.entryPointName,
            entryModuleId: seed.moduleId, entryFilePath: seed.filePath, entryLine: max(1, seed.line),
            protocols: protoOrder, involvedModuleIds: involved, steps: steps, cycleDurationSec: cycleSec,
            inboundExchangeId: inboundTrigger, outboundExchangeIds: outboundIds
        )
    }

    private static func inboundTriggerRank(_ kind: OrganismExternalPeerKind) -> Int {
        switch kind {
        case .user: return 6
        case .networkClient: return 5
        case .browser: return 4
        case .mcp: return 3
        case .queue: return 2
        default: return 1
        }
    }

    private static func matchingFunctionId(in functions: [OrganismFunction], atLine line: Int) -> String? {
        if let enclosing = functions.first(where: { $0.sourceLocation.line <= line && line <= ($0.sourceLocation.endLine ?? $0.sourceLocation.line) }) {
            return enclosing.id
        }
        return functions.first(where: \.isEntryPoint)?.id ?? functions.first?.id
    }

    private static func makeActionLabel(transport: OrganismTransportProtocol, fromName: String, toName: String) -> String {
        switch transport {
        case .bridge: return "Bridge \(fromName) ↔ \(toName)"
        case .grpc: return "gRPC call → \(toName)"
        case .httpRpc: return "HTTP request → \(toName)"
        case .storage: return "Persist / query \(toName)"
        case .ipcQueue: return "IPC dispatch → \(toName)"
        case .messageBus: return "Publish → \(toName)"
        case .inProcess: return "Invoke \(toName)"
        }
    }

    // MARK: - Executive Body Profile Synthesis

    private static func synthesizeBodyProfile(
        modules: [OrganismModule],
        files: [OrganismFile],
        organs: [String: OrganismOrganAnatomy],
        channels: [OrganismProtocolChannel],
        moduleCodeHints: [String: ModuleCodeHints],
        excludedCount: Int,
        excludedSummary: String,
        includesTestsAndDocs: Bool? = nil,
        messageBuses: [OrganismMessageBus] = []
    ) -> OrganismBodyProfile {
        let archetype = inferArchetype(modules: modules, files: files, organs: organs, moduleCodeHints: moduleCodeHints)
        let label = archetypeDisplayLabel(archetype)

        var organCounts: [OrganismPhysiologicalSystem: Int] = [:]
        var fileCounts: [OrganismPhysiologicalSystem: Int] = [:]
        var locCounts: [OrganismPhysiologicalSystem: Int] = [:]
        let totalLoc = max(1, modules.reduce(0) { $0 + $1.loc })
        for mod in modules {
            let sys = organs[mod.id]?.system ?? .nervous
            organCounts[sys, default: 0] += 1
            fileCounts[sys, default: 0] += mod.fileCount
            locCounts[sys, default: 0] += mod.loc
        }

        let systemBreakdown = OrganismPhysiologicalSystem.allCases.compactMap { sys -> OrganismSystemShare? in
            let count = organCounts[sys] ?? 0
            guard count > 0 else { return nil }
            let loc = locCounts[sys] ?? 0
            return OrganismSystemShare(system: sys, organCount: count, fileCount: fileCounts[sys] ?? 0, loc: loc, percent: Int(((Double(loc) / Double(totalLoc)) * 100.0).rounded()))
        }.sorted { $0.loc != $1.loc ? $0.loc > $1.loc : $0.system.rawValue < $1.system.rawValue }

        var vesselsByProto: [OrganismTransportProtocol: Int] = [:], signalsByProto: [OrganismTransportProtocol: Int] = [:]
        for ch in channels {
            vesselsByProto[ch.primaryProtocol, default: 0] += 1
            signalsByProto[ch.primaryProtocol, default: 0] += ch.signalCount
        }
        // Bus traffic is counted by module pair and by delivery: it has no import edge of its own.
        for bus in messageBuses {
            var pairs = Set<String>()
            for delivery in bus.deliveries where delivery.sourceModuleId != delivery.targetModuleId {
                pairs.insert("\(delivery.sourceModuleId)->\(delivery.targetModuleId)")
            }
            vesselsByProto[.messageBus, default: 0] += pairs.count
            signalsByProto[.messageBus, default: 0] += bus.deliveries.count
        }
        let protocolBreakdown = OrganismTransportProtocol.allCases.compactMap { proto -> OrganismProtocolShare? in
            let count = vesselsByProto[proto] ?? 0
            guard count > 0 else { return nil }
            return OrganismProtocolShare(transport: proto, vesselCount: count, signalCount: signalsByProto[proto] ?? 0)
        }.sorted { lhs, rhs in
            lhs.vesselCount != rhs.vesselCount ? lhs.vesselCount > rhs.vesselCount
                : (lhs.signalCount != rhs.signalCount ? lhs.signalCount > rhs.signalCount : lhs.transport.rawValue < rhs.transport.rawValue)
        }

        let complexityScore: Int
        if modules.isEmpty {
            complexityScore = 0
        } else {
            let nonInProc = protocolBreakdown.filter { $0.transport != .inProcess }.count
            let langs = Set(files.map(\.language).filter { $0 != "unknown" }).count
            let raw = min(35.0, log2(1.0 + Double(totalLoc) / 200.0) * 4.5)
                + min(25.0, log2(1.0 + Double(modules.count)) * 5.2)
                + min(20.0, log2(1.0 + Double(channels.count)) * 3.8)
                + min(12.0, Double(nonInProc) * 3.0)
                + min(8.0, Double(max(0, langs - 1)) * 2.5)
            complexityScore = min(100, max(1, Int(raw.rounded())))
        }

        let complexityBand = complexityScore < 25 ? "Compact" : (complexityScore < 50 ? "Moderate" : (complexityScore < 75 ? "Complex" : "Large System"))
        let protoNames = protocolBreakdown.prefix(4).map(\.transport.displayName)
        let busPhrase = messageBuses.isEmpty ? "" : " " + messageBuses.map { "\($0.displayName) carries \($0.subjects.count) subjects between \($0.moduleIds.count) modules." }.joined(separator: " ")
        let protoPhrase = protoNames.isEmpty ? "isolated modules" : "\(channels.count) channels over \(protoNames.joined(separator: ", "))"
        let scope = includesTestsAndDocs == false && !excludedSummary.hasPrefix("Showing all") ? "production files" : "files"
        let summary = "\(label) organized into \(modules.count) modules (\(files.count) \(scope)) across \(systemBreakdown.count) systems, linked by \(protoPhrase).\(busPhrase)"

        return OrganismBodyProfile(
            archetype: archetype, archetypeLabel: label, summary: summary,
            complexityScore: complexityScore, complexityBand: complexityBand,
            systemBreakdown: systemBreakdown, protocolBreakdown: protocolBreakdown,
            excludedFilesCount: excludedCount, excludedSummary: excludedSummary,
            includesTestsAndDocs: includesTestsAndDocs
        )
    }

    private static func inferArchetype(modules: [OrganismModule], files: [OrganismFile], organs: [String: OrganismOrganAnatomy], moduleCodeHints: [String: ModuleCodeHints]) -> OrganismApplicationArchetype {
        let nativeUI = moduleCodeHints.values.reduce(0) { $0 + $1.swiftUIOrAppKit }
        let webUI = moduleCodeHints.values.reduce(0) { $0 + $1.webFrontend }
        let httpSrv = moduleCodeHints.values.reduce(0) { $0 + $1.httpServer }
        let grpcTotal = moduleCodeHints.values.reduce(0) { $0 + $1.grpcServer + $1.grpcClient }
        let sqlTotal = moduleCodeHints.values.reduce(0) { $0 + $1.sqlDatabase }
        let cliTotal = moduleCodeHints.values.reduce(0) { $0 + $1.cliArgs }
        let bridgeTotal = moduleCodeHints.values.reduce(0) { $0 + $1.webBridgeNative }
        let hasMain = moduleCodeHints.values.contains(where: \.isMainEntry) || modules.contains { !$0.entryPoints.isEmpty }

        if nativeUI > 0 || bridgeTotal > 0 { return (httpSrv >= 4 && grpcTotal >= 4) ? .hybridSystem : .desktopApp }
        let hasBackend = httpSrv > 0 || grpcTotal > 0
        let webShare = Double(files.filter { ["html", "css", "scss", "javascript", "typescript"].contains($0.language) }.count) / Double(max(1, files.count))
        if hasBackend && webUI >= 4 && webShare >= 0.25 && webShare <= 0.80 { return .hybridSystem }
        if hasBackend { return .backendService }
        if webUI > 0 && webShare >= 0.45 { return .webApp }
        if cliTotal > 0 || (hasMain && sqlTotal == 0 && organs.values.contains(where: { $0.system == .muscular })) { return .cliOrTool }
        if !hasMain { return .library }
        return sqlTotal > 0 ? .backendService : .cliOrTool
    }

    private static func archetypeDisplayLabel(_ archetype: OrganismApplicationArchetype) -> String {
        switch archetype {
        case .desktopApp: return "Native Desktop Application"
        case .webApp: return "Web Application"
        case .backendService: return "Backend Service"
        case .cliOrTool: return "CLI & Automation Tool"
        case .library: return "Core Library / SDK"
        case .hybridSystem: return "Hybrid Full-Stack System"
        }
    }

    // MARK: - Internal Disk & Token Helpers

    private static func listWorkingTreeCandidatePaths(canonicalRoot: URL) throws -> [String] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonicalRoot.path, isDirectory: &isDir), isDir.boolValue else {
            throw OrganismError.sourceDirectoryNotFound(canonicalRoot.path)
        }
        let gitRes = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", canonicalRoot.path, "ls-files", "-co", "--exclude-standard", "-z"],
            timeout: 25, maxOutputBytes: SubprocessSpec.unboundedOutput
        ))
        if gitRes.succeeded {
            return gitRes.stdout.split(separator: "\0")
                .map { OrganismModelBuilder.normalizeRelativePath(String($0)) }
                .filter { !$0.isEmpty && !isInSkippedDirectory($0) }
                .sorted()
        }
        guard let enumerator = FileManager.default.enumerator(
            at: canonicalRoot, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        ) else { return [] }
        var paths: [String] = []
        while let url = enumerator.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]) else { continue }
            if values.isSymbolicLink == true {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            if values.isDirectory == true {
                if OrganismModelBuilder.skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, ProjectPaths.containsStrictly(url, root: canonicalRoot),
                  let relPath = ProjectPaths.relativePath(of: url, under: canonicalRoot) else { continue }
            let norm = OrganismModelBuilder.normalizeRelativePath(relPath)
            if !norm.isEmpty && !isInSkippedDirectory(norm) { paths.append(norm) }
        }
        return paths.sorted()
    }

    private static func resolveHeadCommitIfGitRepo(repoRoot: URL) -> String {
        let res = Subprocess.runBlocking(SubprocessSpec(
            executable: "git", arguments: ["-C", repoRoot.path, "rev-parse", "--verify", "HEAD^{commit}"], timeout: 10
        ))
        if res.succeeded {
            let hash = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if OrganismSnapshotIdentity.isValidCommitHash(hash) { return hash }
        }
        return String(repeating: "0", count: 40)
    }

    private static func readTextFiles(relativePaths: [String], under canonicalRoot: URL) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(relativePaths.count)
        for relPath in relativePaths {
            guard OrganismModelBuilder.isSafeRelativePath(relPath) else { continue }
            let fileURL = canonicalRoot.appendingPathComponent(relPath)
            guard ProjectPaths.containsStrictly(fileURL, root: canonicalRoot),
                  let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            if let size = values.fileSize, size > OrganismModelBuilder.maxFileBytes { continue }
            if let text = readUTF8Text(from: fileURL) { result[relPath] = text }
        }
        return result
    }

    private static func readUTF8Text(from url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), data.count <= OrganismModelBuilder.maxFileBytes, !data.contains(0) else { return nil }
        let trimmed = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        return String(data: trimmed, encoding: .utf8)
    }

    private static func isInSkippedDirectory(_ relPath: String) -> Bool {
        let components = relPath.split(separator: "/")
        return components.count > 1 && components.dropLast().contains { OrganismModelBuilder.skippedDirectories.contains(String($0)) }
    }

    private static func findEvidenceLines(in moduleFiles: [OrganismFile], files: [String: String], patterns: [String], limit: Int) -> [(filePath: String, line: Int, snippet: String)] {
        var hits: [(filePath: String, line: Int, snippet: String)] = []
        for file in moduleFiles.sorted(by: { $0.filePath < $1.filePath }) {
            guard let text = files[file.filePath] else { continue }
            for (idx, rawLine) in RevisionFileContent.normalizedLines(text).enumerated() {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("#") { continue }
                if patterns.contains(where: { trimmed.localizedCaseInsensitiveContains($0) }) {
                    hits.append((file.filePath, idx + 1, trimmed.count > 140 ? String(trimmed.prefix(137)) + "..." : trimmed))
                    if hits.count >= limit { return hits }
                }
            }
        }
        return hits
    }

    private static func findBestTargetFile(in moduleFiles: [OrganismFile], files: [String: String], patterns: [String]) -> String? {
        for file in moduleFiles.sorted(by: { $0.filePath < $1.filePath }) {
            if let text = files[file.filePath], containsAny(text, patterns) { return file.filePath }
        }
        return nil
    }

    private static func pathTokens(_ path: String) -> [String] {
        var tokens: [String] = [], current = "", prevWasLower = false
        for ch in path {
            if ch == "/" || ch == "_" || ch == "-" || ch == "." || ch == " " {
                if !current.isEmpty { tokens.append(current.lowercased()); current = "" }
                prevWasLower = false
            } else if ch.isUppercase && prevWasLower {
                if !current.isEmpty { tokens.append(current.lowercased()) }
                current = String(ch); prevWasLower = false
            } else {
                current.append(ch); prevWasLower = ch.isLowercase
            }
        }
        if !current.isEmpty { tokens.append(current.lowercased()) }
        return tokens
    }
}
