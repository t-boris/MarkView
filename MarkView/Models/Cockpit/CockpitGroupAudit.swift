import Foundation

/// The project as it was before a group of steps that run at the same time and as it is after the last of them ended (REQ-005). A
/// member that writes cannot be told from the others while they overlap, so every member is compared over the whole group. Each member
/// reaches `after()` once or gives up with `abandon()` (it ended without a result to audit, or it was cancelled), so no member waits for
/// one that will not come.
@MainActor
final class CockpitGroupAudit {
    private struct Pass {
        var before: Task<CockpitStepAudit.Snapshot, Never>?
        var remaining: Set<String>
        var waiting: [String: CheckedContinuation<CockpitStepAudit.Snapshot?, Never>] = [:]
    }

    private let root: URL
    private var passes: [String: Pass] = [:]

    init(root: URL) { self.root = root.standardizedFileURL }

    /// One member's view of its group's pass: the members the workflow started together under one plan.
    @MainActor
    struct Member {
        fileprivate let audit: CockpitGroupAudit
        fileprivate let key: String
        fileprivate let id: String
        func before() async -> CockpitStepAudit.Snapshot { await audit.before(key) }
        func after() async -> CockpitStepAudit.Snapshot? { await audit.after(key, member: id) }
        func abandon() { audit.abandon(key, member: id) }
    }

    /// The member `task` is in its group's pass, or nil when the step runs on its own.
    func member(for task: CockpitHostTask) -> Member? {
        guard let members = task.groupMembers, members.contains(task.step.id) else { return nil }
        let key = task.planFingerprint + "/" + members.joined(separator: ",")
        if passes[key] == nil { passes[key] = Pass(remaining: Set(members)) }
        return Member(audit: self, key: key, id: task.step.id)
    }

    private func before(_ key: String) async -> CockpitStepAudit.Snapshot {
        let root = root
        if passes[key]?.before == nil {
            passes[key]?.before = Task { await CockpitAgentAttempt.snapshot(of: root) }
        }
        if let picture = passes[key]?.before { return await picture.value }
        return await CockpitAgentAttempt.snapshot(of: root)
    }

    private func after(_ key: String, member: String) async -> CockpitStepAudit.Snapshot? {
        guard passes[key]?.remaining.contains(member) == true else { return nil }
        return await withCheckedContinuation { continuation in
            passes[key]?.waiting[member] = continuation
            passes[key]?.remaining.remove(member)
            closeIfDone(key)
        }
    }

    private func abandon(_ key: String, member: String) {
        guard var pass = passes[key] else { return }
        pass.remaining.remove(member)
        let waiter = pass.waiting.removeValue(forKey: member)
        passes[key] = pass
        waiter?.resume(returning: nil)
        closeIfDone(key)
    }

    /// When no member is still working, the "after" picture is taken once and handed to every member that waits for it.
    private func closeIfDone(_ key: String) {
        guard let pass = passes[key], pass.remaining.isEmpty else { return }
        passes[key] = nil
        guard !pass.waiting.isEmpty else { return }
        let root = root
        // task: takes the one "after" picture and resumes the waiting members; it ends when they are resumed
        Task { @MainActor in
            let picture = await CockpitAgentAttempt.snapshot(of: root)
            for waiter in pass.waiting.values { waiter.resume(returning: picture) }
        }
    }
}
