import AppKit
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The tab of UI Studio (feature "MarkView UI Studio"): the project's real interface on the left, run by its development
/// server with simulated dependencies; the inspector on the right holds the selected element with questions and changes,
/// the history of changes, the scenarios, the environment and its policies, and the captures and feature export.
struct UIStudioView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var session: StudioSession
    @Environment(\.windowCommands) private var window
    @WindowStorage(Setting.uiStudioInspectorWidth) private var inspectorWidth: Double
    @State private var dragStartWidth: Double?
    @State private var panel: Panel = .element
    @State private var draft = ""
    @State private var effectiveScale = 1.0
    @State private var showingLog = false

    enum Panel: String, CaseIterable, Identifiable {
        case element = "Element", history = "History", scenarios = "Scenarios", environment = "Environment", evidence = "Evidence"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .element: return "cursorarrow.rays"
            case .history: return "clock.arrow.circlepath"
            case .scenarios: return "square.stack.3d.up"
            case .environment: return "network"
            case .evidence: return "photo.on.rectangle"
            }
        }
    }

    private static let widthRange: ClosedRange<Double> = 300...720

    var body: some View {
        VStack(spacing: 0) {
            UIStudioHeader(session: session, panel: $panel, showingLog: $showingLog, effectiveScale: effectiveScale)
            Divider().background(palette.border)
            UIStudioBanners(session: session, panel: $panel, showingLog: $showingLog)
            HStack(spacing: 0) {
                previewColumn
                resizeHandle
                inspector.frame(width: inspectorWidth)
            }
        }
        .background(palette.bg)
        .overlay { enlargedComparison }
    }

    private var previewColumn: some View {
        VStack(spacing: 0) {
            UIStudioPreview(session: session, effectiveScale: $effectiveScale)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showingLog {
                Divider().background(palette.border)
                logDrawer
            }
        }
    }

    private var logDrawer: some View {
        UIStudioLogDrawer(log: session.sessionLog, fixable: session.repair.fixableKeys, notData: session.repair.notDataKeys,
                          hasSignInWall: session.repair.signInWall != nil,
                          hasMissingRules: session.dependencies.contains { $0.mode == .unresolved },
                          canFixAll: !session.repair.repairItems(automatic: false).isEmpty, busy: session.busy != nil,
                          act: { kind, key in performLogAction(kind, key: key) },
                          fixAll: { session.repair.fixProblems() }) { showingLog = false }
    }

    /// The action of a log row: corrects the data behind an error, or repairs the waiting problem of that kind.
    private func performLogAction(_ kind: StudioProblem.Kind, key: String) {
        if kind == .dataError {
            session.repair.fixData(key)
        } else if let item = session.repair.repairItems(automatic: false).first(where: { $0.kind == kind }) {
            session.repair.repairProblem(item)
        }
    }

    @ViewBuilder private var enlargedComparison: some View {
        // The comparison of two captures at the size of the whole tab (BUG-094).
        if session.comparisonEnlarged, let comparison = session.comparison {
            StudioComparisonView(url: { session.url(of: $0) }, comparison: comparison) { session.comparisonEnlarged = false }
                .transition(.opacity)
        }
    }

    private var resizeHandle: some View {
        Rectangle().fill(palette.border).frame(width: 1)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = dragStartWidth ?? inspectorWidth
                    dragStartWidth = start
                    inspectorWidth = min(max(start - value.translation.width, Self.widthRange.lowerBound), Self.widthRange.upperBound)
                }
                .onEnded { _ in dragStartWidth = nil })
            .help("Drag to resize the inspector")
    }

    // MARK: Inspector

    private var inspector: some View {
        VStack(spacing: 0) {
            panelPicker
            Text(panel.rawValue.uppercased()).uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            Divider().background(palette.border)
            panelContent
        }
        .background(palette.bgSidebar)
    }

    private var panelPicker: some View {
        HStack(spacing: 2) {
            ForEach(Panel.allCases) { item in
                Button { panel = item } label: {
                    Image(systemName: item.symbol).uiFont(size: 11)
                        .frame(maxWidth: .infinity).padding(.vertical, 5)
                        .background(panel == item ? palette.bgActive : Color.clear)
                        .cornerRadius(4)
                }
                .buttonStyle(.plain).foregroundColor(panel == item ? palette.text : palette.textDim)
                .help(item.rawValue)
            }
        }
        .padding(6)
    }

    @ViewBuilder private var panelContent: some View {
        switch panel {
        case .element: elementPanel
        case .history: UIStudioHistoryPanel(session: session, openFile: { window?.openFile($0) }) { panel = .evidence }
        case .scenarios: UIStudioScenariosPanel(session: session)
        case .environment: UIStudioEnvironmentPanel(session: session, queue: session.preparation)
        case .evidence: UIStudioEvidencePanel(session: session)
        }
    }

    // MARK: Element

    /// The selected element above the conversation about it: the earlier turns oldest first, the turn the assistant is
    /// answering, and the composer. Nothing of the conversation disappears while the assistant works.
    private var elementPanel: some View {
        VStack(spacing: 0) {
            UIStudioSelectionHeader(session: session)
            Divider().background(palette.border)
            UIStudioThread(session: session) { panel = .evidence }
            Divider().background(palette.border)
            UIStudioComposer(session: session, draft: $draft)
        }
    }
}
