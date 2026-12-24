import SwiftUI

/// What happened in a run, newest first. A run started before the timeline was recorded shows its saved results instead.
struct CockpitRunTimeline: View {
    @ObservedObject var session: CockpitSession
    @Environment(\.palette) private var palette
    let run: CockpitRun
    @Binding var selectedStepID: String?
    @State private var shown = 200

    private var events: [CockpitRunEvent] {
        let all = run.events ?? []
        return selectedStepID.map { id in all.filter { $0.stepID == id } } ?? all
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let id = selectedStepID, let title = run.plan.steps.first(where: { $0.id.uuidString == id })?.title {
                stepFilter(title)
            }
            if run.events == nil { legacy } else if events.isEmpty { Text("Nothing has happened yet.").uiFont(size: 12).foregroundColor(palette.textDim) }
            latestEvents
            if events.count > shown { Button("Show earlier (\(events.count - shown))") { shown += 300 }.buttonStyle(.borderless).uiFont(size: 11) }
        }
    }

    private func stepFilter(_ title: String) -> some View {
        HStack {
            CockpitChip(text: "Only: \(title)", icon: "line.3.horizontal.decrease")
            Button("Show all") { selectedStepID = nil }.buttonStyle(.borderless).uiFont(size: 11)
        }
    }

    private var latestEvents: some View {
        let latest = Array(events.suffix(shown).reversed())
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(latest.enumerated()), id: \.offset) { _, event in row(event) }
        }
    }

    private var legacy: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("This run began before the timeline was recorded. Its saved results:").uiFont(size: 12).foregroundColor(palette.textDim)
            ForEach(Array(run.results.enumerated()), id: \.offset) { _, result in
                VStack(alignment: .leading, spacing: 4) {
                    CockpitChip(
                        text: result.interrupted == true ? "Interrupted" : (result.passed ? "Passed" : "Failed"),
                        icon: result.interrupted == true ? "bolt.circle.fill" : (result.passed ? "checkmark.circle.fill" : "xmark.circle.fill"),
                        tint: result.interrupted == true ? palette.orange : (result.passed ? palette.green : palette.red)
                    )
                    CockpitMarkdownView(text: result.detail, fontSize: 12)
                }
            }
        }
    }

    private func row(_ event: CockpitRunEvent) -> some View {
        let style = Self.style(event.kind, palette)
        return HStack(alignment: .top, spacing: 10) {
            Text(CockpitFormat.moment(event.at)).uiFont(size: 10).foregroundColor(palette.textDim).frame(width: 96, alignment: .leading)
            Image(systemName: style.icon).foregroundColor(style.tint).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.text).uiFont(size: 12).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if let id = event.stepID, let index = run.plan.steps.firstIndex(where: { $0.id.uuidString == id }) {
                    Text("Step \(index + 1) · \(run.plan.steps[index].title)").uiFont(size: 10).foregroundColor(palette.textDim)
                }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 5)
    }

    static func style(_ kind: CockpitRunEvent.Kind, _ palette: AppPalette) -> (icon: String, tint: Color) {
        (icons[kind] ?? "circle", tint(kind, palette))
    }

    private static let icons: [CockpitRunEvent.Kind: String] = [
        .started: "flag",
        .stepStarted: "play.circle",
        .stepPassed: "checkmark.circle.fill",
        .stepFailed: "xmark.circle.fill",
        .report: "text.bubble",
        .question: "questionmark.bubble",
        .bug: "ladybug",
        .fix: "wrench.and.screwdriver",
        .refusal: "hand.raised",
        .limit: "hourglass",
        .paused: "pause.circle",
        .resumed: "play.circle",
        .stopped: "stop.circle",
        .finished: "flag.checkered",
        .recovered: "arrow.counterclockwise.circle",
        .revised: "arrow.triangle.2.circlepath",
        .substituted: "arrow.triangle.swap",
        .switched: "switch.2",
        .note: "antenna.radiowaves.left.and.right",
        .managed: "checklist",
    ]

    /// Exhaustive on purpose: a new kind stops the build here, next to the table of icons.
    private static func tint(_ kind: CockpitRunEvent.Kind, _ palette: AppPalette) -> Color {
        switch kind {
        case .started, .stepStarted, .resumed, .managed: return palette.accent
        case .stepPassed, .fix, .finished: return palette.green
        case .stepFailed, .bug: return palette.red
        case .report, .stopped: return palette.textDim
        case .question, .substituted: return palette.purple
        case .refusal, .limit, .paused, .recovered, .switched: return palette.orange
        case .revised, .note: return palette.blue
        }
    }
}
