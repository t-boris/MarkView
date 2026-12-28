import AppKit
import SwiftUI

/// The pull request the changes of the session are collected in (DEC-018): its number and how many changes it holds; a click opens
/// it on GitHub. Orange while the last change did not get all the way into it, with the reason.
struct UIStudioPullRequestChip: View {
    @Environment(\.palette) private var palette
    @ObservedObject var handoff: StudioHandoff

    var body: some View {
        if let record = handoff.current {
            Button { open(record) } label: {
                Label(Self.title(of: record), systemImage: "arrow.triangle.pull").uiFont(size: 10).lineLimit(1)
            }
            .buttonStyle(.plain).foregroundColor(handoff.problem == nil ? palette.blue : palette.orange)
            .disabled(record.url == nil)
            .help(handoff.problem ?? Self.explanation(of: record))
        }
    }

    private func open(_ record: StudioHandoffRecord) {
        if let url = record.url.flatMap(URL.init(string:)), url.scheme == "https" { NSWorkspace.shared.open(url) }
    }

    /// "Pull request #12 · 3 changes", with what became of it once it is not open; the branch while no pull request was opened.
    static func title(of record: StudioHandoffRecord) -> String {
        let changes = "\(record.changes) change\(record.changes == 1 ? "" : "s")"
        guard let number = record.number else { return "\(record.branch) · \(changes), no pull request yet" }
        let ended = record.state == .open ? "" : " · \(record.state.rawValue)"
        return "Pull request #\(number) · \(changes)\(ended)"
    }

    static func explanation(of record: StudioHandoffRecord) -> String {
        switch record.state {
        case .open:
            return "The changes made here are collected in one pull request: \(record.branch) into \(record.base). Each change is one commit, "
                + "built beside your working tree, which stays on \(record.base)."
        case .merged:
            return "This pull request was merged. The next change brings \(record.base) up to it and starts a new one."
        case .closed:
            return "This pull request was closed without a merge. The next change starts a new one."
        }
    }
}
