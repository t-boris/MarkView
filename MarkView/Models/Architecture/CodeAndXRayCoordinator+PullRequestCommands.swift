import AppKit
import Foundation
import MarkViewCore

extension CodeAndXRayCoordinator {
    /// What the pull request X-Ray compares: the pull request, branch or commit on show.
    func performPullRequestComparison(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        let db = target.db
        let scope = target.scope
        switch command {
        case .openPRXRay(let source):
            openPRXRay(source: source)
        case .historyCommits(let day):
            // Comparison by date: the commits of the calendar day chosen in the PR X-Ray ("YYYY-MM-DD").
            architecture.review.listHistory(day: day, root: root)
        case .compareWithCommit(let sha):
            // The comparison with a date opens in the comparison view, like a branch comparison, from the project's X-Ray
            // as well as from the PR X-Ray (BUG-110): it needs no pull request.
            if scope.isEmpty { openXRayTab(scope: XRayScope.pullRequest) }
            architecture.review.compareWithCommit(sha: sha, root: root, db: db)
        case .showPR(let source):
            architecture.review.showPR(source, root: root)
        case .refreshPRSources:
            architecture.review.refreshPRSources(root: root)
        default:
            break
        }
    }

    /// The pull request's analysis, review and verdict.
    func performPullRequestReview(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        let db = target.db
        switch command {
        case .analyzePR(let again):
            architecture.review.analyzePR(root: root, db: db, fresh: again)
        case .reviewPR(let again):
            if again {
                architecture.review.reviewAgain(root: root, db: db)
            } else {
                architecture.review.reviewPR(root: root, db: db)
            }
        case .prAction(let op, let body, let method):
            // op: approve | requestChanges | comment | merge | close; method: merge | squash | rebase.
            guard GitHubClient.mergeMethods.contains(method) else { return }
            architecture.review.prAction(op, body: body, method: method, root: root)
        default:
            break
        }
    }

    /// The pull request's files and task list.
    func performPullRequestFiles(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        let db = target.db
        switch command {
        case .prFileDiff(let path):
            architecture.review.showFileDiff(path: path)
        case .explainPRFile(let path):
            architecture.review.explainPRFile(path: path, root: root, db: db)
        case .askPR(let question, let path):
            architecture.review.askPR(question: question, path: path, root: root, db: db)
        case .prTasksToTerminal:
            // Typed at the assistant's prompt, not sent: check the list and press Enter.
            if let text = architecture.review.prTasksText() { _ = host?.sendToAssistant(text, submit: false, work: .items) }
        case .copyPRTasks:
            if let text = architecture.review.prTasksText() {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        default:
            break
        }
    }

    /// One finding of the review, or all of them.
    func performPullRequestFinding(_ command: XRayCommand, on target: XRayTarget) {
        let architecture = target.store
        let root = target.root
        let db = target.db
        switch command {
        case .prFindingFix(let finding):
            fixInPullRequest(prompt: architecture.review.findingFixPrompt(path: finding.path, index: finding.index), work: .parts, architecture: architecture)
        case .prFixAll:
            fixInPullRequest(prompt: architecture.review.prTasksText(), work: .items, architecture: architecture)
        case .prFindingExplain(let finding):
            architecture.review.explainFinding(path: finding.path, index: finding.index, db: db)
        case .prFindingComment(let finding):
            architecture.review.commentFinding(path: finding.path, index: finding.index, root: root)
        case .prFindingIssue(let finding):
            architecture.review.issueFromFinding(path: finding.path, index: finding.index, root: root)
        case .prFindingDismiss(let finding):
            architecture.review.dismissFinding(path: finding.path, index: finding.index)
        default:
            break
        }
    }
}
