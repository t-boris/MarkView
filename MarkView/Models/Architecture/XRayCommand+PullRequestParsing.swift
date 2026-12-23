import Foundation

extension XRayCommand {
    /// The PR X-Ray and the history it compares with.
    static let pullRequestParsers: [String: Parser] = [
        "openPRXRay": { p in .openPRXRay(source: p.string("source")) },
        "openPRNumber": { p in parsePRNumber(p) },
        "analyzePR": { p in .analyzePR(again: p.flag("again")) },
        "historyCommits": { p in .historyCommits(day: p.text("day")) },
        "compareWithCommit": { p in .compareWithCommit(sha: p.text("sha")) },
        "prFileDiff": { p in .prFileDiff(path: p.text("path")) },
        "explainPRFile": { p in .explainPRFile(path: p.text("path")) },
        "askPR": { p in
            let path = p.string("path")
            return .askPR(question: p.text("question"), path: path?.isEmpty == true ? nil : path)
        },
        "showPR": { p in .showPR(source: p.text("source")) },
        "reviewPR": { p in .reviewPR(again: p.flag("again")) },
        "prTasksToTerminal": { _ in .prTasksToTerminal },
        "copyPRTasks": { _ in .copyPRTasks },
        "refreshPRSources": { _ in .refreshPRSources },
        "prAction": { p in parsePRAction(p) },
        "prFindingFix": { p in .prFindingFix(finding(p)) },
        "prFixAll": { _ in .prFixAll },
        "prFindingExplain": { p in .prFindingExplain(finding(p)) },
        "prFindingComment": { p in .prFindingComment(finding(p)) },
        "prFindingIssue": { p in .prFindingIssue(finding(p)) },
        "prFindingDismiss": { p in .prFindingDismiss(finding(p)) }
    ]

    private static func finding(_ p: XRayPayload) -> Finding {
        Finding(path: p.text("path"), index: p.int("index") ?? -1)
    }

    /// "123", "#123" or a GitHub link ".../pull/123".
    private static func parsePRNumber(_ p: XRayPayload) -> XRayCommand? {
        let typed = p.text("text").trimmingCharacters(in: .whitespaces)
        let number = typed.range(of: #"(\d+)\s*$|pull/(\d+)"#, options: .regularExpression)
            .map { String(typed[$0]).filter(\.isNumber) } ?? ""
        return number.isEmpty ? nil : .openPRXRay(source: "gh:" + number)
    }

    /// op: approve | requestChanges | comment | merge | close; method: merge | squash | rebase.
    private static func parsePRAction(_ p: XRayPayload) -> XRayCommand? {
        let op = p.text("op")
        guard prOperations.contains(op) else { return nil }
        return .prAction(op: op, body: p.text("body"), method: p.string("method") ?? "squash")
    }
}
