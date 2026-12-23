import AppKit
import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The tab of Prototype Studio: the live prototype on the left, the review conversation on the right.
/// "Point" lets the reviewer click an element in the preview and say what to do with it.
struct PrototypeStudioView: View {
    @Environment(\.palette) var palette
    @ObservedObject var session: PrototypeSession
    @Environment(\.windowCommands) var window
    /// The window's terminals (the hand-off sheet sends its brief to one) and browser ("Open in browser"); the window does not publish
    /// them, so the tab that shows this view hands them over.
    let terminals: AITerminalsController
    let browser: BrowserHost
    @State var draft = ""
    @WindowStorage(Setting.prototypeChatWidth) private var chatWidth: Double
    /// What Point sends about the element: its HTML, or its HTML and a screenshot of it.
    @WindowStorage(Setting.prototypePickScreenshot) var pickScreenshot: Bool
    @State private var dragStartWidth: Double?
    @FocusState var draftFocused: Bool
    /// The "Assumptions & gaps" popover of the header (REQ-001: the reconstruction's limits are disclosed).
    @State var showingDisclosure = false
    @State var showingProblems = false
    /// "Copied" shown for a moment after the reference went to the pasteboard.
    @State var referenceCopied = false
    /// The Components list of a code-mode prototype (REQ-007).
    @State var showingComponents = false
    /// The sync status panel: which units match the code (REQ-014).
    @State var showingSyncStatus = false
    @State var confirmingClear = false

    private static let widthRange: ClosedRange<Double> = 260...760

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                previewHeader
                Divider().background(palette.border)
                if session.hasSite {
                    PrototypePreview(session: session)
                } else {
                    placeholder
                }
            }
            resizeHandle
            conversation.frame(width: chatWidth)
        }
        .background(palette.bg)
        .onAppear { if !session.hasSite && !session.isBusy && session.manifest.version == 0 { session.generate() } }
        // "Copied" goes after a moment; the wait follows the flag and ends with the view.
        .task(id: referenceCopied) {
            guard referenceCopied else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            referenceCopied = false
        }
        // A prototype saved before themes were recorded gets its record from the copied stylesheets when it is opened; one saved before
        // MarkView owned the page structure gets the structure (BUG-060).
        .task {
            await session.ensurePageStructure()
            await session.refreshThemes()
            await session.refreshSyncStatus()
        }
    }

    /// The divider between preview and conversation; dragging it left widens the conversation.
    private var resizeHandle: some View {
        Rectangle().fill(palette.border).frame(width: 1)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = dragStartWidth ?? chatWidth
                    dragStartWidth = start
                    chatWidth = min(max(start - value.translation.width, Self.widthRange.lowerBound), Self.widthRange.upperBound)
                }
                .onEnded { _ in dragStartWidth = nil })
            .help("Drag to resize the conversation")
    }

    private var placeholder: some View {
        VStack(spacing: 10) {
            Spacer()
            if session.isBusy {
                Text("The assistant plans the screens, builds the shell, then writes the screens side by side. Everything it does is listed here.")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
                PrototypeProgressView(session: session, maxLogHeight: 260).frame(maxWidth: 480)
            } else {
                Image(systemName: "rectangle.on.rectangle.angled").uiFont(size: 28).foregroundColor(palette.textDim)
                Text("No prototype files yet.").uiFont(size: 12).foregroundColor(palette.textDim)
            }
            if !session.isBusy && session.manifest.version == 0 {
                Button("Build the prototype") { session.generate() }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
