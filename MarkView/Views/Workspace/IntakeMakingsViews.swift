import SwiftUI

/// The lines under the top bar for what the assistant makes behind the window: one for each feature or bug, with the step it is
/// at, what the assistant does now, a clock that runs and Stop. One that was not made stays as a line with the reason, Open Again
/// and Dismiss. The lines are seen from every tab and cover nothing; with nothing being made there is no strip.
struct IntakeMakingsStrip: View {
    @Environment(\.palette) private var palette
    @ObservedObject var flow: FeatureFlowCoordinator
    /// The assistant's calls carry what it is doing now.
    @ObservedObject private var assistant: FeatureAssistant

    init(flow: FeatureFlowCoordinator) {
        self.flow = flow
        assistant = flow.features.assistant
    }

    var body: some View {
        if !flow.makings.isEmpty {
            VStack(spacing: 0) {
                ForEach(flow.makings) { making in
                    if let progress = flow.progress(of: making) {
                        IntakeProgressLine(progress: progress) { flow.stop(making) }
                    } else {
                        unmade(making)
                    }
                    Divider()
                }
            }
            .background(palette.bgSidebar)
        }
    }

    private func unmade(_ making: IntakeMaking) -> some View {
        let reason = making.failure ?? ""
        return HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").uiFont(size: 11).foregroundColor(palette.red)
            Text("Not made · \(making.kind.title)\(making.summary.isEmpty ? "" : " · " + making.summary)")
                .uiFont(size: 11, weight: .semibold).foregroundColor(palette.text).lineLimit(1)
                .frame(maxWidth: 360, alignment: .leading).fixedSize(horizontal: true, vertical: false).layoutPriority(1)
            Text(reason).uiFont(size: 11).foregroundColor(palette.red).lineLimit(1).truncationMode(.tail)
                .help(reason)
            Spacer(minLength: 8)
            Button("Open Again…") { flow.reopen(making) }.buttonStyle(.bordered).controlSize(.small).fixedSize()
                .help("Open the sheet again with your text and files")
            Button("Dismiss") { flow.dismiss(making) }.buttonStyle(.bordered).controlSize(.small).fixedSize()
                .help("Give up this text and its files")
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
    }
}

/// One feature or bug that is being made: its name, the step and the assistant's activity, the clock and the usual time, Stop;
/// under them a line that fills with the steps done and the usual time of the running one.
private struct IntakeProgressLine: View {
    @Environment(\.palette) private var palette
    let progress: IntakeProgress
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(progress.title).uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
                .lineLimit(1).truncationMode(.tail).frame(maxWidth: 260, alignment: .leading).layoutPriority(1)
                .help(progress.title)
            // The widest wording that fits: in a narrow window the assistant's name goes first, then the step's name.
            ViewThatFits(in: .horizontal) {
                doing(wording(step: progress.step, assistant: true))
                doing(wording(step: progress.step, assistant: false))
                doing(wording(step: progress.stepNumber, assistant: false)).truncationMode(.tail)
            }
            .help(wording(step: progress.step, assistant: true))
            Spacer(minLength: 4)
            TimelineView(.periodic(from: progress.started, by: 1)) { context in
                Text(progress.time(at: context.date)).uiFont(size: 11).monospacedDigit().foregroundColor(palette.text).lineLimit(1)
            }
            .fixedSize().layoutPriority(2)
            if progress.stops {
                Button("Stop", action: stop).buttonStyle(.bordered).controlSize(.small).fixedSize().layoutPriority(2)
                    .help("Stop making it. Your text and files are kept, to open again.")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .overlay(alignment: .bottomLeading) { filled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(progress.title), \(wording(step: progress.step, assistant: true))")
    }

    private func doing(_ text: String) -> some View {
        Text(text).uiFont(size: 11).foregroundColor(palette.textDim).lineLimit(1)
    }

    /// "Step 1 of 3 · Writing the specification — Reading project files (Claude Code · sonnet)": the step as given, what the
    /// assistant does now and, when asked for, which assistant it is. Outside the assistant's call the step is all there is.
    private func wording(step: String?, assistant: Bool) -> String {
        guard let activity = progress.activity else { return progress.step }
        let who = assistant ? progress.assistant.map { " (\($0))" } ?? "" : ""
        return (step.map { $0 + " — " } ?? "") + activity + who
    }

    /// Steps once a second: a line this thin needs no animation between them.
    private var filled: some View {
        TimelineView(.periodic(from: progress.started, by: 1)) { context in
            GeometryReader { geometry in
                Rectangle().fill(palette.blue)
                    .frame(width: geometry.size.width * progress.fraction(at: context.date), height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .allowsHitTesting(false)
    }
}
