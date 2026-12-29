import SwiftUI

/// The mark on the toolbar's "+" while the assistant makes a feature or a bug behind the window: a blue dot, or a red one when
/// something was not made and waits in the menu. A dot and not a spinner: a spinner of this size cannot be seen on the toolbar.
struct IntakeMakingsMark: View {
    @Environment(\.palette) private var palette
    @ObservedObject var flow: FeatureFlowCoordinator

    var body: some View {
        if flow.makings.contains(where: { $0.failure != nil }) {
            dot(palette.red).accessibilityLabel("A new item was not made")
        } else if !flow.makings.isEmpty {
            dot(palette.blue).accessibilityLabel("\(flow.makings.count) being made")
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 7, height: 7)
    }
}

/// The part of the "+" menu that lists what is being made (each with its Stop) and what was not made (the reason, Open Again,
/// Dismiss).
struct IntakeMakingsMenu: View {
    @ObservedObject var flow: FeatureFlowCoordinator

    var body: some View {
        if !flow.makings.isEmpty {
            Section("Made in the background") {
                ForEach(flow.makings) { making in
                    if let failure = making.failure {
                        unmade(making, because: failure)
                    } else {
                        Menu("\(making.kind.title): \(making.summary) · \(Self.elapsed(since: making.started))") {
                            Button("Stop") { flow.stop(making) }
                        }
                    }
                }
            }
        }
    }

    private func unmade(_ making: IntakeMaking, because failure: String) -> some View {
        Menu("Not made · \(making.kind.title): \(making.summary)") {
            Text(String(failure.prefix(160)))
            Button("Open Again…") { flow.reopen(making) }
            Button("Dismiss") { flow.dismiss(making) }
        }
    }

    /// "under a minute", "3 min": how long the assistant has worked, as of the moment the menu opens.
    static func elapsed(since start: Date, now: Date = Date()) -> String {
        let minutes = Int(now.timeIntervalSince(start) / 60)
        return minutes < 1 ? "under a minute" : "\(minutes) min"
    }
}
