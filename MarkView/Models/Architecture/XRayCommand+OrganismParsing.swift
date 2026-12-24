import Foundation
import MarkViewCore

extension XRayCommand {
    /// The Code Organism: snapshots, boundaries, recordings and mappings.
    static let organismParsers: [String: Parser] = [
        "organismBuild": { p in parseBuild(p) },
        "organismSelectSnapshot": { p in p.identifier("snapshotId").map { .organismSelectSnapshot(snapshotId: $0) } },
        "organismBoundaryPreview": { p in parseBoundaryPreview(p) },
        "organismBoundaryApply": { p in
            boundaryRequest(p).map { .organismBoundaryApply(snapshotId: $0.snapshot, token: $0.token) }
        },
        "organismCaptureLocal": { _ in .organismCaptureLocal },
        "organismCamera": { p in parseCamera(p) },
        "organismImportTrace": { p in parseImportTrace(p) },
        "organismSelectRecording": { p in parseSelectRecording(p) },
        "organismCompare": { p in
            guard let idA = p.identifier("recordingIdA"), let idB = p.identifier("recordingIdB") else { return nil }
            return .organismCompare(recordingIdA: idA, recordingIdB: idB)
        },
        "organismCompareRevisions": { p in parseCompareRevisions(p) },
        "organismDeleteRecording": { p in p.identifier("recordingId").map { .organismDeleteRecording(recordingId: $0) } },
        "organismSearchContent": { p in
            // An empty query clears the result; a longer one than any name or phrase is not a search.
            guard let raw = p.string("query"), raw.count <= 200 else { return nil }
            return .organismSearchContent(query: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        },
        "organismOpenSource": { p in parseOpenSource(p) },
        "organismSaveMapping": { p in parseSaveMapping(p) },
        "organismDeleteMapping": { p in
            guard let kind = OrganismMappingKind(rawValue: p.text("kind")), let id = p.identifier("id") else { return nil }
            return .organismDeleteMapping(kind: kind, id: id)
        }
    ]

    private static func parseBuild(_ p: XRayPayload) -> XRayCommand? {
        let mode = p.optionalTrimmed("mode")
        if let mode, mode != "live", mode != "commit" { return nil }
        let revision = p.optionalTrimmed("gitRevision")
        if let revision, revision.count > 128 || revision.hasPrefix("-") { return nil }
        return .organismBuild(mode: mode, gitRevision: revision, includeTestsAndDocs: p.flag("includeTestsAndDocs"))
    }

    private static func parseCompareRevisions(_ p: XRayPayload) -> XRayCommand? {
        let base = p.optionalTrimmed("baseRevision")
        let target = p.optionalTrimmed("targetRevision")
        if let base, base.count > 128 || base.hasPrefix("-") { return nil }
        if let target, target.count > 128 || target.hasPrefix("-") { return nil }
        return .organismCompareRevisions(baseRevision: base, targetRevision: target,
                                         includeTestsAndDocs: p.flag("includeTestsAndDocs"))
    }

    /// The snapshot and the one-time token a boundary change is made with.
    private static func boundaryRequest(_ p: XRayPayload) -> (snapshot: String, token: String)? {
        let snapshot = p.text("snapshotId"), token = p.text("token")
        guard !snapshot.isEmpty, snapshot.utf8.count <= 256, UUID(uuidString: token) != nil else { return nil }
        return (snapshot, token)
    }

    private static func parseBoundaryPreview(_ p: XRayPayload) -> XRayCommand? {
        guard let request = boundaryRequest(p), let edit = boundaryEdit(p) else { return nil }
        return .organismBoundaryPreview(snapshotId: request.snapshot, token: request.token, edit: edit)
    }

    private static func boundaryEdit(_ p: XRayPayload) -> OrganismBoundaryRules.Edit? {
        guard let kind = OrganismBoundaryRules.Edit.Kind(rawValue: p.text("kind")),
              let ids = (p["members"] ?? [String]()) as? [String], ids.count <= 50_000,
              ids.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 }),
              ["source", "target", "name", "ruleId"].allSatisfy({ p[$0] == nil || (p[$0] is String && p.text($0).utf8.count <= 4096) })
        else { return nil }
        let edit = kind == .remove || kind == .repair
            ? OrganismBoundaryRules.Edit(kind: kind, source: p.text("source"), target: p.text("target"),
                                         ruleId: p.text("ruleId"))
            : OrganismBoundaryRules.Edit(kind: kind, source: p.text("source"), target: p.text("target"),
                                         name: p.text("name"), members: ids)
        return isComplete(edit, memberIDs: ids) ? edit : nil
    }

    /// Whether the edit names everything its kind acts on.
    private static func isComplete(_ edit: OrganismBoundaryRules.Edit, memberIDs: [String]) -> Bool {
        let kind = edit.kind
        let lacksSource = kind != .remove && edit.source.isEmpty
        let lacksName = [.rename, .split, .share].contains(kind) && edit.name.isEmpty
        let lacksMembers = [.split, .share, .move].contains(kind) && memberIDs.isEmpty
        let lacksTarget = [.move, .merge, .repair].contains(kind) && edit.target.isEmpty
        let lacksRule = [.remove, .repair].contains(kind) && UUID(uuidString: edit.ruleId) == nil
        return ![lacksSource, lacksName, lacksMembers, lacksTarget, lacksRule].contains(true)
    }

    private static func parseCamera(_ p: XRayPayload) -> XRayCommand? {
        guard let snapshot = p.identifier("snapshotId"),
              let position = parseVec3(p["position"]),
              let target = parseVec3(p["target"]) else { return nil }
        let fov = parseDouble(p["fov"]) ?? 45.0
        guard fov.isFinite, fov >= 10, fov <= 120 else { return nil }
        return .organismCamera(snapshotId: snapshot, camera: OrganismCameraState(position: position, target: target, fov: fov))
    }

    private static func parseImportTrace(_ p: XRayPayload) -> XRayCommand? {
        let path = p.optionalTrimmed("path")
        if let path, path.count > 2048 { return nil }
        return .organismImportTrace(path: path)
    }

    private static func parseSelectRecording(_ p: XRayPayload) -> XRayCommand? {
        let recording = p.optionalTrimmed("recordingId")
        if let recording, recording.count > 256 { return nil }
        return .organismSelectRecording(recordingId: recording)
    }

    private static func parseOpenSource(_ p: XRayPayload) -> XRayCommand? {
        guard let path = p.identifier("path", limit: 2048),
              !path.hasPrefix("/"),
              !path.split(separator: "/").contains("..") else { return nil }
        let snapshot = p.trimmed("snapshotId")
        guard snapshot.count <= 256 else { return nil }
        return .organismOpenSource(OrganismOpenSource(snapshotId: snapshot, path: path,
                                                      line: p.lineNumber("line"), endLine: p.lineNumber("endLine")))
    }

    private static func parseSaveMapping(_ p: XRayPayload) -> XRayCommand? {
        guard let kind = OrganismMappingKind(rawValue: p.text("kind")),
              let service = p.identifier("service") else { return nil }
        let mapping = kind == .serviceOperation
            ? operationMapping(p, service: service)
            : serviceMapping(p, kind: kind, service: service)
        return mapping.map { .organismSaveMapping($0) }
    }

    /// An optional text field of a mapping, kept to a bounded length.
    private static func field(_ p: XRayPayload, _ key: String) -> String? {
        p.optionalTrimmed(key).map { String($0.prefix(1024)) }
    }

    private static func operationMapping(_ p: XRayPayload, service: String) -> OrganismMappingSave? {
        guard let operation = field(p, "operation") else { return nil }
        let targetKind = field(p, "targetKind")
        if let targetKind, !["module", "file", "function"].contains(targetKind) { return nil }
        return OrganismMappingSave(
            kind: .serviceOperation,
            id: field(p, "id"),
            service: service,
            operation: operation,
            targetKind: targetKind ?? "module",
            modulePath: field(p, "modulePath"),
            filePath: field(p, "filePath"),
            enclosingType: field(p, "enclosingType"),
            functionName: field(p, "functionName"),
            line: p.lineNumber("line")
        )
    }

    private static func serviceMapping(_ p: XRayPayload, kind: OrganismMappingKind, service: String) -> OrganismMappingSave? {
        guard let modulePath = field(p, "modulePath") else { return nil }
        return OrganismMappingSave(
            kind: kind,
            id: field(p, "id"),
            service: service,
            operation: nil,
            targetKind: "module",
            modulePath: modulePath,
            filePath: nil,
            enclosingType: nil,
            functionName: nil,
            line: nil
        )
    }

    private static func parseDouble(_ value: Any?) -> Double? {
        if let d = value as? Double, d.isFinite { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
    }

    private static func parseVec3(_ value: Any?) -> OrganismVec3? {
        guard let dict = value as? [String: Any],
              let x = parseDouble(dict["x"]),
              let y = parseDouble(dict["y"]),
              let z = parseDouble(dict["z"]) else { return nil }
        return OrganismVec3(x: x, y: y, z: z)
    }
}
