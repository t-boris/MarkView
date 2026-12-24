import Combine
import Foundation
import UserNotifications
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension GitHubStore {
    // MARK: Polling and notifications

    func startPolling() {
        polling.stop(key: pollKey)
        guard selectedRepo != nil else { return }
        if let client { polls.send(client) }
        let key = pollKey, polling = polling
        polling.every(key: key, interval: { [weak self] in
            (self?.anyRunActive ?? false) ? GitHubSettings.activeInterval : GitHubSettings.idleInterval
        }) { [weak self] in
            guard let self else { polling.stop(key: key); return }
            self.refreshRuns()
            self.refreshBranchRuns()
            for model in self.runModels.values where model.isLive { model.refresh() }
            if let client = self.client { self.polls.send(client) }
        }
    }

    /// Something is running: the lists or an open run tab show it.
    private var anyRunActive: Bool {
        runs.contains(where: \.isActive) || branchRuns.contains(where: \.isActive)
            || runModels.values.contains { $0.run?.isActive == true }
    }

    /// Remember active runs; notify about the ones that finished since the last look.
    func noteRuns(_ list: [GHRun]) {
        for run in list {
            if run.isActive {
                activeRunIds.insert(run.databaseId)
            } else if activeRunIds.remove(run.databaseId) != nil {
                notifyFinished(run)
            }
        }
    }

    /// Branches that are "mine": the current one and the heads of my open pull requests.
    private var myBranches: Set<String> {
        var set: Set<String> = branch.isEmpty ? [] : [branch]
        if let login = account?.login {
            for pr in pullRequests where pr.author?.login == login { set.insert(pr.headRefName) }
        }
        return set
    }

    private func notifyFinished(_ run: GHRun) {
        guard GitHubSettings.enabled, GitHubSettings.notify, myBranches.contains(run.headBranch) else { return }
        let result = run.outcome == .success ? "succeeded" : run.outcome == .failure ? "failed" : (run.conclusion ?? "finished")
        let title = "\(run.workflowName) \(result)"
        let body = "\(run.headBranch) · \(run.displayTitle)"
        let failed = run.outcome == .failure
        let id = "run-\(run.databaseId)"
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = failed ? .default : nil
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}
