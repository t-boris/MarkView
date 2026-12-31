import MarkViewCore
import SwiftUI

/// One line on a feature or a bug: the tokens, the requests and the working time of the calls and sessions made for it, as
/// the usage ledger has them, with the Cockpit runs made for it. It opens the breakdown in the AI Usage tool.
struct TaskUsageLine: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var requests: WindowRequests
    @ObservedObject private var changes = UsageLedgerChanges.shared
    let task: UsageTask
    /// The project's folder: a task is its project's.
    let root: URL
    /// What the task used so far; nil until the ledger was read.
    @State private var used: UsageSum?

    /// What is read, and the state of the ledger it is read at: the line reads again when either changes.
    private struct Question: Equatable {
        var filter: UsageFilter
        var version: Int
    }

    private var question: Question {
        Question(filter: UsageFilter(matching: [.project: AssistantUsage.project(root), .task: task.key]), version: changes.version)
    }

    var body: some View {
        let counted = (used?.entries ?? 0) > 0 || (used?.requests ?? 0) > 0
        Button(action: { requests.usageTask = task }) {
            HStack(spacing: 4) {
                Image(systemName: "chart.bar.xaxis").uiFont(size: 9).foregroundColor(palette.textDim)
                Text(Self.words(used)).uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1)
                if counted { Image(systemName: "chevron.right").uiFont(size: 8).foregroundColor(palette.textDim) }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!counted)
        .help(counted
              ? "What assistants used for this \(task.kind): the calls and sessions made for it, and the Cockpit runs made for it. "
                + "Opens the breakdown in AI Usage."
              : "Nothing an assistant did was counted for this \(task.kind) yet.")
        .task(id: question) { used = await Self.read(question.filter) }
    }

    /// The line's words: what was used, in the units the AI Usage screen shows.
    static func words(_ used: UsageSum?) -> String {
        guard let used else { return "AI usage" }
        guard used.entries > 0 || used.requests > 0 else { return "AI usage: nothing counted yet" }
        return "AI usage: " + [UsageFormat.tokens(used.tokens) + " tokens",
                               UsageFormat.count(used.requests) + (used.requests == 1 ? " request" : " requests"),
                               UsageFormat.duration(used.seconds)].joined(separator: " · ")
    }

    private static func read(_ filter: UsageFilter, from ledger: UsageLedger = AssistantUsage.ledger) async -> UsageSum {
        await Task.detached { ledger.total(filter) }.value
    }
}
