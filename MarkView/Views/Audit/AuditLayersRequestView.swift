import AppKit
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// "Define layers from the code" on a project without layers: who would read the code, the run in progress, or why the
/// last run gave no layers and what can be done instead.
struct AuditLayersRequestView: View {
    static let action = "Define layers from the code"
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    /// A rough draft from folder names stands below.
    let hasDraft: Bool
    let define: (AuditHost.LayersMode?) -> Void
    let edit: () -> Void

    var body: some View {
        content.padding(.vertical, 4)
    }

    @ViewBuilder
    private var content: some View {
        switch host.layersRequest {
        case .reading(let run): AuditLayersBox(tint: palette.accent) { reading(run) }
        case .ended(let run, let ending): AuditLayersBox(tint: palette.orange) { ended(run, ending) }
        case .idle, .review: AuditLayersReaderObserver { offer(host.layersReader) }
        }
    }

    private func offer(_ reader: AuditHost.LayersReader) -> some View {
        AuditLayersBox(tint: reader.isInstalled ? palette.accent : nil) {
            HStack(spacing: 12) {
                Button { define(nil) } label: {
                    Text(Self.action).uiFont(size: 13, weight: .semibold).padding(.horizontal, 4)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!reader.isInstalled)
                if reader.isInstalled {
                    (Text(reader.name).fontWeight(.semibold) + Text(" · \(reader.model)")).uiFont(size: 12).foregroundColor(palette.textBright)
                } else {
                    Text("No assistant is configured for this project").uiFont(size: 12, weight: .semibold).foregroundColor(palette.orange)
                }
            }
            note(reader.isInstalled
                 ? "The assistant reads the project folder and proposes the layers: names, order, which are pure, their folders, and the "
                    + "reason for each. It changes no file and starts only when you press the button. You review the proposal before "
                    + "anything is saved."
                 : "\(reader.name) was not found on this Mac. The layers cannot be defined from the code without an assistant. "
                    + (hasDraft ? "The rough draft below and the manual editor still work." : "The manual editor still works."))
        }
    }

    @ViewBuilder
    private func reading(_ run: AuditHost.LayersRun) -> some View {
        HStack(spacing: 12) {
            AuditLayersProgress(run: run)
            Spacer(minLength: 8)
            Button("Cancel") { host.cancelLayers() }.controlSize(.small)
        }
        note("It explores the folder on its own with read-only tools and changes no file. When it finishes, its proposal opens in "
             + "the layer editor. Cancelling changes nothing.")
    }

    @ViewBuilder
    private func ended(_ run: AuditHost.LayersRun, _ ending: AuditHost.LayersEnding) -> some View {
        Text(ending.title).uiFont(size: 12, weight: .semibold).foregroundColor(palette.orange)
        note(ending.explanation(of: run) + (ending.isUnusable ? " A malformed answer is never opened in the editor, not even in part." : "")
             + " Nothing was changed.")
        HStack(spacing: 8) {
            Button("Retry") { define(run.mode) }.buttonStyle(.borderedProminent)
            Button("Edit layers…", action: edit).disabled(!host.canChangeLayers)
            if hasDraft { Text("or use the rough draft below").uiFont(size: 11).foregroundColor(palette.textDim) }
        }
        .controlSize(.small)
    }

    private func note(_ text: String) -> some View {
        Text(text).uiFont(size: 11.5).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
    }
}

/// The same action beside the numbers of a project that has layers: edit them, or have the assistant propose them anew.
/// While it reads, and after a run without a proposal, the saved layers and the results stay as they are.
struct AuditLayersAgainView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let define: (AuditHost.LayersMode?) -> Void
    let edit: () -> Void

    var body: some View {
        switch host.layersRequest {
        case .reading(let run): AuditLayersBox(tint: palette.accent) { reading(run) }
        case .ended(let run, let ending): AuditLayersBox(tint: palette.orange) { ended(run, ending) }
        case .idle, .review: AuditLayersReaderObserver { offer(host.layersReader) }
        }
    }

    @ViewBuilder
    private func offer(_ reader: AuditHost.LayersReader) -> some View {
        HStack(spacing: 8) {
            Button("Edit layers…", action: edit).disabled(!host.canChangeLayers)
            Button(AuditLayersRequestView.action + "…") { define(nil) }.disabled(!reader.isInstalled)
        }
        .controlSize(.small)
        if reader.isInstalled {
            note("\(reader.title) reads the code and proposes layers for you to review. Nothing changes until you save.").foregroundColor(palette.textDim)
        } else {
            note("No assistant is configured for this project: \(reader.name) was not found on this Mac.").foregroundColor(palette.orange)
        }
    }

    @ViewBuilder
    private func reading(_ run: AuditHost.LayersRun) -> some View {
        AuditLayersProgress(run: run)
        note((run.mode.map { "Mode: \($0.rawValue). " } ?? "") + "The saved layers and these results stay until you save a new proposal.")
        Button("Cancel") { host.cancelLayers() }.controlSize(.small)
    }

    @ViewBuilder
    private func ended(_ run: AuditHost.LayersRun, _ ending: AuditHost.LayersEnding) -> some View {
        Text(ending.title).uiFont(size: 11.5, weight: .semibold).foregroundColor(palette.orange)
        note(ending.explanation(of: run) + " The saved layers and the results of the last check are unchanged.")
        HStack(spacing: 8) {
            Button("Retry") { define(run.mode) }.buttonStyle(.borderedProminent)
            Button("Edit layers…", action: edit).disabled(!host.canChangeLayers)
        }
        .controlSize(.small)
    }

    private func note(_ text: String) -> some View {
        Text(text).uiFont(size: 11.5).fixedSize(horizontal: false, vertical: true)
    }
}

/// The choice on a project that already has layers. The assistant starts only with one of the two.
struct AuditLayersChooser: View {
    @Environment(\.palette) private var palette
    let reader: AuditHost.LayersReader
    let choose: (AuditHost.LayersMode) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(AuditLayersRequestView.action).uiFont(size: 16, weight: .semibold).foregroundColor(palette.textBright)
                (Text("This project already has layers. Choose what ") + Text(reader.name).fontWeight(.semibold)
                    + Text(" · \(reader.model) should do. The assistant starts only after you choose; the saved layers stay until you save a proposal."))
                    .uiFont(size: 12).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            Divider().background(palette.border)
            VStack(spacing: 10) {
                option(.again, "A fresh proposal from the code, made without looking at the saved layers. The editor marks how it differs from them.")
                option(.refine, "The assistant starts from the saved layers and proposes corrections to them. The editor marks what it changed.")
            }
            .padding(16)
            Divider().background(palette.border)
            HStack {
                Text("It reads the project folder and changes no file.").uiFont(size: 11).foregroundColor(palette.textDim)
                Spacer()
                Button("Cancel", action: close).controlSize(.small).keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 520).background(palette.bg)
    }

    private func option(_ mode: AuditHost.LayersMode, _ text: String) -> some View {
        Button { choose(mode) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(mode.rawValue).uiFont(size: 13, weight: .semibold).foregroundColor(palette.textBright)
                Text(text).uiFont(size: 11.5).foregroundColor(palette.text).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.bgSidebar)
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(palette.border, lineWidth: 1))
            .cornerRadius(7).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Pieces

/// A tinted box for what the assistant does or did; without a tint, a plain one.
struct AuditLayersBox<Content: View>: View {
    @Environment(\.palette) private var palette
    let tint: Color?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(tint?.opacity(0.12) ?? palette.bgInput)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint?.opacity(0.5) ?? palette.border, lineWidth: 1))
            .cornerRadius(6)
    }
}

/// What the assistant assumed because nobody answered its question, as part of the result it gave; nothing when it assumed nothing.
struct AuditAssumptionsBox: View {
    @Environment(\.palette) private var palette
    let assumptions: [String]

    var body: some View {
        if !assumptions.isEmpty {
            AuditLayersBox(tint: palette.orange) {
                Text(assumptions.count == 1 ? "Assumption taken without an answer" : "Assumptions taken without an answer")
                    .uiFont(size: 11.5, weight: .semibold).foregroundColor(palette.orange)
                ForEach(Array(assumptions.enumerated()), id: \.offset) { _, text in
                    Text(verbatim: text).uiFont(size: 11.5).foregroundColor(palette.textBright).fixedSize(horizontal: false, vertical: true)
                }
                Text("Written by the assistant itself: nobody answered its question, so it went on with its own recommendation.")
                    .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Who is reading and for how long.
private struct AuditLayersProgress: View {
    @Environment(\.palette) private var palette
    let run: AuditHost.LayersRun

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ProgressView().controlSize(.small)
            TimelineView(.periodic(from: run.started, by: 1)) { context in
                (Text(run.reader.name).fontWeight(.semibold) + Text(" · \(run.reader.model) is reading the project folder… ")
                    + Text(Self.elapsed(context.date.timeIntervalSince(run.started))).foregroundColor(palette.textDim))
                    .uiFont(size: 12).foregroundColor(palette.textBright).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "48 s", "1 min 12 s".
    static func elapsed(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min \(seconds % 60) s"
    }
}

/// Draws its content again when the project's assistant or model may be another one, or was installed meanwhile, so that
/// the action names the one a run would use.
private struct AuditLayersReaderObserver<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var revision = 0
    private static var keys: [AnySettingsKey] {
        AIAssistantPreferences.observedKeys + CLITool.allCases.map { Setting.cliPath($0.rawValue).erased } + [Setting.extraPATH.erased]
    }

    var body: some View {
        let _ = revision
        content()
            .onReceive(SettingsObserver.changes(of: Self.keys)) { _ in revision += 1 }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in revision += 1 }
    }
}

private extension AuditHost.LayersEnding {
    var title: String {
        self == .cancelled ? "Cancelled" : "The assistant did not produce usable layers"
    }

    var isUnusable: Bool {
        if case .unusable = self { return true }
        return false
    }

    /// Why there is no proposal, with the assistant and the mode it ran in.
    func explanation(of run: AuditHost.LayersRun) -> String {
        let who = run.reader.title + (run.mode.map { " (\($0.rawValue))" } ?? "")
        switch self {
        case .cancelled: return "You cancelled the run of \(who)."
        case .failed(let reason): return "\(who): \(reason)"
        case .unusable(let reason): return "\(who): \(reason)"
        }
    }
}
