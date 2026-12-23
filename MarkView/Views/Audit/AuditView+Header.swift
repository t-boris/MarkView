import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The bar above the sections: what is shown, whether the project is watched, and what can be started or stopped.
extension AuditView {
    // MARK: Header

    var header: some View {
        HStack(spacing: 10) {
            headerTitle
            Spacer(minLength: 8)
            if let problem = host.mode == .change ? host.changeProblem : host.problem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(palette.orange).help(problem)
            }
            headerActions
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    @ViewBuilder
    private var headerTitle: some View {
        if host.mode == .change {
            Text("Changes").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
            AuditChangePicker(host: host)
        } else {
            Text(shownFile == nil ? section.rawValue : "File").uiFont(size: 14, weight: .semibold).foregroundColor(palette.textBright)
            watchStatus
        }
    }

    /// Redrawn on a timer so that "checked … ago" stays true.
    private var watchStatus: some View {
        TimelineView(.periodic(from: .now, by: 20)) { _ in
            HStack(spacing: 5) {
                Circle().fill(host.watching ? palette.green : palette.textDim).frame(width: 7, height: 7)
                Text(statusLine).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var headerActions: some View {
        if let stage = host.stage {
            if host.mode == .change ? host.change != nil : host.run != nil {
                ProgressView().controlSize(.small)
                Text(stageTitle(stage)).uiFont(size: 11).foregroundColor(palette.textDim)
            }
            Button("Cancel") { host.cancel() }.controlSize(.small)
        } else if host.mode == .change {
            if host.change != nil {
                Button("Audit change") { host.startChange() }.controlSize(.small).keyboardShortcut(.defaultAction).disabled(host.isBusy)
            }
        } else if host.run != nil {
            runActions
        }
    }

    @ViewBuilder
    private var runActions: some View {
        if let notice = host.reportNotice {
            Text(notice).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1).truncationMode(.middle)
        }
        Toggle("Watch continuously", isOn: Binding(get: { host.watching }, set: { host.setWatching($0) }))
            .toggleStyle(.switch).controlSize(.small).uiFont(size: 12)
            .help("Check every saved file a moment after it changes. No assistant is called.")
        Button("Export report…") { host.exportReport() }.controlSize(.small).disabled(host.isBusy)
        Button("Check everything now") { host.start() }.controlSize(.small).disabled(host.isBusy)
    }

    private var statusLine: String {
        var parts = [host.watching ? "Watching" : "Not watching"]
        if let checked = host.lastCheck ?? host.run?.date {
            let seconds = Int(Date().timeIntervalSince(checked))
            parts.append(seconds < 60 ? "checked just now" : "checked " + checked.formatted(.relative(presentation: .named)))
        }
        if let run = host.run {
            parts.append("\(run.files.count.formatted()) files")
            if let commit = run.commit { parts.append("commit \(commit)") }
        }
        return parts.joined(separator: " · ")
    }

    func stageTitle(_ stage: AuditHost.Stage) -> String {
        switch stage {
        case .change: return "Reading the change"
        case .listing: return "Listing files"
        case .measuring(let files): return "Measuring \(files.formatted()) files"
        case .history: return "Reading change history"
        case .components: return "Working out the components"
        case .layers: return "Checking the layers and the rules"
        case .tool(let name): return "Running \(name)"
        }
    }
}
