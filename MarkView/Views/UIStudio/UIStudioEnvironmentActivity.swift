import SwiftUI

/// What the running application did, in the Environment panel: its dependencies, the requests and the page's events,
/// and the server's output.
struct UIStudioEnvironmentActivity: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    @ObservedObject var queue: StudioPreparationQueue
    /// Page events opened to their whole text, by group.
    @State private var expandedEvents: Set<String> = []

    var body: some View {
        dependencyList
        unknownRequests
        requestList
        pageEvents
        serverOutput
    }

    @ViewBuilder private var dependencyList: some View {
        StudioSectionTitle("Dependencies")
        if session.dependencies.isEmpty {
            Text("None seen yet.").uiFont(size: 10).foregroundColor(palette.textDim)
        }
        ForEach(session.dependencies) { dependency in dependencyRow(dependency) }
    }

    private func dependencyRow(_ dependency: StudioDependency) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(dependency.mode.rawValue).uiFont(size: 9, weight: .semibold).foregroundColor(color(dependency.mode))
                    .frame(width: 70, alignment: .leading)
                Text(dependency.id).uiFont(size: 10, design: .monospaced).foregroundColor(palette.text).lineLimit(2)
            }
            if !dependency.note.isEmpty {
                Text(dependency.note).uiFont(size: 9).foregroundColor(palette.textDim).padding(.leading, 74)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(dependency.evidence, id: \.self) { evidence in
                Text("\(evidence.kind.rawValue): \(evidence.detail)").uiFont(size: 9).foregroundColor(palette.textDim)
                    .padding(.leading, 74).lineLimit(2)
            }
        }
    }

    @ViewBuilder private var unknownRequests: some View {
        StudioSectionTitle("Unknown requests")
        if queue.ordered.isEmpty {
            Text("Every request so far had a rule.").uiFont(size: 10).foregroundColor(palette.textDim)
        }
        ForEach(queue.ordered) { record in preparationRow(record) }
    }

    private func preparationRow(_ record: StudioPreparationQueue.Record) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            preparationTitle(record)
            if !record.message.isEmpty {
                Text(record.message).uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(3)
            }
        }
    }

    private func preparationTitle(_ record: StudioPreparationQueue.Record) -> some View {
        HStack {
            Text(record.contract).uiFont(size: 10, design: .monospaced).foregroundColor(palette.text).lineLimit(1)
            Spacer()
            Text(record.status.rawValue).uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            if [.failed, .timedOut, .cancelled, .limit, .stale].contains(record.status) {
                Button("Retry") { session.retryPreparation(record.contract) }.controlSize(.small)
                    .disabled(session.busy != nil)
            }
        }
    }

    @ViewBuilder private var requestList: some View {
        StudioSectionTitle("Requests")
        ForEach(session.requests.suffix(80).reversed()) { request in requestRow(request) }
    }

    private func requestRow(_ request: StudioSession.RequestRecord) -> some View {
        HStack(spacing: 4) {
            Text(request.status.map(String.init) ?? "…").uiFont(size: 9, design: .monospaced).frame(width: 28, alignment: .leading)
            Text(request.outcome).uiFont(size: 9).foregroundColor(palette.textDim).frame(width: 62, alignment: .leading)
            Text(request.transport).uiFont(size: 9).foregroundColor(request.transport == "server" ? palette.orange : palette.textDim)
                .frame(width: 38, alignment: .leading)
                .help(request.transport == "server" ? "Made by the development server through a simulated connection" : "Made by the page")
            Text("\(request.method) \(request.url)").uiFont(size: 9, design: .monospaced).foregroundColor(palette.text)
                .lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder private var pageEvents: some View {
        StudioSectionTitle("Page events")
        if session.rejectedMessages > 0 {
            Text("\(session.rejectedMessages) message(s) from the page were rejected (wrong frame, origin, session or generation).")
                .uiFont(size: 10).foregroundColor(palette.orange)
        }
        ForEach(StudioEventGrouping.group(session.events.map { (kind: $0.kind, detail: $0.detail) }).prefix(60)) { group in
            eventRow(group)
        }

    }

    @ViewBuilder private var serverOutput: some View {
        if !session.serverLog.isEmpty {
            StudioSectionTitle("Server output")
                Text(session.serverLog).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim).textSelection(.enabled)
                    .lineLimit(60)
        }
    }

    /// One page event with its repeats counted; a long one (a React hydration diff) opens to its whole text.
    private func eventRow(_ group: StudioEventGrouping.Group) -> some View {
        let expanded = expandedEvents.contains(group.id)
        let color = eventColor(group)
        return HStack(alignment: .top, spacing: 4) {
            disclosure(group, expanded: expanded)
            Text("\(group.kind.rawValue): \(group.detail)").uiFont(size: 9, design: .monospaced).foregroundColor(color)
                .lineLimit(expanded ? nil : 4).fixedSize(horizontal: false, vertical: expanded).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if group.count > 1 { repeatBadge(group.count, color: color) }
        }
    }

    private func eventColor(_ group: StudioEventGrouping.Group) -> Color {
        group.kind == .runtimeError || group.kind == .logged || group.kind == .buildError ? palette.red : palette.textDim
    }

    /// The chevron of a long event; a short one keeps its place empty, so that the texts stay aligned.
    @ViewBuilder private func disclosure(_ group: StudioEventGrouping.Group, expanded: Bool) -> some View {
        if group.detail.count > 200 || group.detail.contains("\n") {
                Button {
                    if expanded { expandedEvents.remove(group.id) } else { expandedEvents.insert(group.id) }
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").uiFont(size: 8).frame(width: 10, height: 12)
                }
                .buttonStyle(.plain).foregroundColor(palette.textDim)
                .help(expanded ? "Show less" : "Show the whole text")
        } else {
            Color.clear.frame(width: 10, height: 1)
        }
    }

    private func repeatBadge(_ count: Int, color: Color) -> some View {
        Text("×\(count)").uiFont(size: 9, weight: .semibold).foregroundColor(color)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.5)))
            .help("The page reported this \(count) times")
    }

    private func color(_ mode: StudioDependency.Mode) -> Color {
        switch mode {
        case .simulated: return palette.green
        case .allowed: return palette.blue
        case .unsupported: return palette.orange
        case .unresolved: return palette.red
        }
    }
}
