import Foundation

// MARK: - Project rules

extension AuditScan {
    /// The problems that need the whole project: the dependency rule, hotspots and repeated blocks.
    public static func project(run: AuditRun, texts: [String: String], settings: AuditRuleSettings = AuditRuleSettings()) -> [AuditProblem] {
        var found: [AuditProblem] = []
        if let layers = run.layers { found += dependencyProblems(layers, settings: settings) }
        found += hotspotProblems(run, settings: settings)
        found += repeatedProblems(run, texts: texts, settings: settings)
        return numbered(found)
    }

    private static func dependencyProblems(_ layers: AuditLayerCheck, settings: AuditRuleSettings) -> [AuditProblem] {
        var found: [AuditProblem] = layers.violations.compactMap { violation in
            let rule: AuditRule = violation.rule == .pure ? .pureLayer : .dependsOutward
            guard settings.isOn(rule) else { return nil }
            let detail = violation.rule == .pure ? "\(violation.from) \(violation.what)"
                : "\(violation.layers): \((violation.path as NSString).lastPathComponent) \(violation.what)"
            let site = AuditProblemSite(path: violation.path, line: violation.line, symbol: "\(violation.layers)|\(violation.what)")
            return AuditProblem(rule: rule, at: site, found: AuditReading(level: .high, detail: detail))
        }
        if settings.isOn(.layerCycle) {
            found += layers.cycles.map { cycle in
                let names = cycle.joined(separator: " → ")
                return AuditProblem(rule: .layerCycle, at: AuditProblemSite(path: "", symbol: names),
                                    found: AuditReading(level: .high, detail: "The layers depend on each other: \(names)"))
            }
        }
        return found
    }

    private static func hotspotProblems(_ run: AuditRun, settings: AuditRuleSettings) -> [AuditProblem] {
        guard settings.isOn(.hotspot), let limit = settings.limit(.hotspot) else { return [] }
        return run.files.filter { !$0.isTest && $0.complexity >= AuditRule.hotspotComplexity }.compactMap { file in
            let commits = run.churn[file.path]?.commits[AuditPeriod.twelveMonths.rawValue] ?? 0
            let level = limit.level(of: commits)
            guard level > .ok else { return nil }
            let detail = "\(commits) changes in 12 months, complexity \(file.complexity)"
            return AuditProblem(rule: .hotspot, at: AuditProblemSite(path: file.path),
                                found: AuditReading(level: level, value: commits, detail: detail))
        }
    }

    private static func repeatedProblems(_ run: AuditRun, texts: [String: String], settings: AuditRuleSettings) -> [AuditProblem] {
        guard settings.isOn(.repeatedBlock), let limit = settings.limit(.repeatedBlock) else { return [] }
        let production = Set(run.files.filter { !$0.isTest && $0.hasFunctionReader }.map(\.path))
        return repeatedBlocks(texts.filter { production.contains($0.key) }, minimum: limit.warning + 1).map { block in
            let site = AuditProblemSite(path: block.path, line: block.line, symbol: block.otherPath)
            let detail = "\(block.lines) lines also in \(block.otherPath):\(block.otherLine)"
            return AuditProblem(rule: .repeatedBlock, at: site,
                                found: AuditReading(level: limit.level(of: block.lines), value: block.lines, detail: detail))
        }
    }
}
