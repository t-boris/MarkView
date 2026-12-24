import SwiftUI

// MARK: - Progress

/// What a running assistant is doing: the current step, the time so far and a list of its actions
/// (files read, searches, files being written), so a long run never looks like a hang.
struct PrototypeProgressView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: PrototypeSession
    var maxLogHeight: CGFloat

    @ViewBuilder
    private func screenIcon(_ state: PrototypeAI.ScreenState) -> some View {
        switch state {
        case .queued: Image(systemName: "circle").uiFont(size: 10).foregroundColor(palette.textDim)
        case .writing: ProgressView().controlSize(.mini).scaleEffect(0.7)
        case .done: Image(systemName: "checkmark.circle.fill").uiFont(size: 11).foregroundColor(palette.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").uiFont(size: 11).foregroundColor(palette.red)
        }
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            stageRow
            if let phase = session.phase {
                Text(phase).uiFont(size: 10, weight: .semibold).foregroundColor(palette.blue).fixedSize(horizontal: false, vertical: true)
            }
            if !session.screens.isEmpty {
                screenList
            }
            if !session.activity.isEmpty {
                activityLog
            }
        }
    }

    private var stageRow: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text((session.stage ?? "Working") + "…").uiFont(size: 11, weight: .medium).foregroundColor(palette.text).lineLimit(2)
            Spacer()
            if let started = session.runStarted {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    let seconds = Int(context.date.timeIntervalSince(started))
                    Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                        .uiFont(size: 10, design: .monospaced).foregroundColor(palette.textDim)
                }
            }
            Button("Stop") { session.cancel() }.controlSize(.small)
        }
    }

    private var screenList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(session.screens) { screen in
                screenRow(screen)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput.opacity(0.6)))
    }

    private func screenRow(_ screen: PrototypeSession.ScreenProgress) -> some View {
        HStack(spacing: 6) {
            screenIcon(screen.state).frame(width: 14)
            Text(screen.name).uiFont(size: 11).foregroundColor(screen.state == .queued ? palette.textDim : palette.text)
                .lineLimit(1)
            if case .failed(let problem) = screen.state {
                Text(problem).uiFont(size: 9).foregroundColor(palette.red).lineLimit(1)
            }
            Spacer()
        }
    }

    private var activityLog: some View {
        ScrollViewReader { proxy in
            ScrollView {
                activityLines
            }
            .frame(maxHeight: maxLogHeight)
            .background(RoundedRectangle(cornerRadius: 5).fill(palette.bgInput.opacity(0.6)))
            .onChange(of: session.activity.count) { _ in
                if let last = session.activity.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var activityLines: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(session.activity) { line in
                HStack(alignment: .top, spacing: 6) {
                    Text(Self.clock.string(from: line.time))
                        .uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                    Text(line.text).uiFont(size: 10).foregroundColor(palette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(line.id)
            }
        }
        .padding(6)
    }
}
