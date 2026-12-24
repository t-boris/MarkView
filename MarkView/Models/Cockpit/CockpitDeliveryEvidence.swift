import Foundation

/// What git and GitHub say about the delivery of one branch now.
struct CockpitDeliveryEvidence: Equatable, Sendable {
    struct PullRequest: Equatable, Sendable {
        var number: Int
        var url: String
        /// OPEN, MERGED or CLOSED, as GitHub names them.
        var state: String
        var headSHA: String
        var mergeCommit: String?
    }
    enum Checks: String, Equatable, Sendable { case passed, failed, pending, none }

    var head: String?
    var currentBranch: String?
    var branchExists = false
    /// Whether GitHub answered; without it nothing about pull requests, checks or releases is known.
    var github = false
    var pullRequest: PullRequest?
    /// The checks of the pull request's head commit.
    var checks: Checks = .none
    /// A published release that contains the merge commit.
    var release: String?
    /// The filesystem path of the checkout/worktree that was actually probed (REQ-004).
    var checkoutPath: String? = nil
    /// Qualifying environment verification evidence for the run's target environment and delivery revision (DEC-002).
    var environmentVerification: CockpitEnvironmentVerificationEvidence? = nil
    /// The revisions of the run's evidence whose difference from `head` is only in the project's records (feature and bug files):
    /// a check made at one of them still holds at `head`.
    var sameSourceAsHead: Set<String> = []

    /// The revision delivered by this branch: PR merge commit when merged, else PR head SHA, else checkout HEAD.
    var deliveryRevision: String? {
        for candidate in [pullRequest?.mergeCommit, pullRequest?.headSHA, head] {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    static let unknown = CockpitDeliveryEvidence()
}

/// Whether current evidence supports a step's completion.
enum CockpitStepSupport: Equatable {
    case supported(String)
    case unsupported
    /// The state of an external action cannot be established; it stays pending (REQ-003).
    case uncertain(String)
}
