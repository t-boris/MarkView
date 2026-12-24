import ApplicationServices
import CoreGraphics
import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-008, DEC-012, DEC-023): the thin layer over the Accessibility API that lets the native player see
// and operate one application by process id. It reads the focused window and the menu bar into `QANativeElement`s (never the value of a secure
// field), keeps the live element behind every reference of the current look, and acts on it: press, type, choose, scroll, press a key. Every
// call runs on a serial queue of its own, never on the caller's thread, and every call to the application has a timeout, so an application that
// hangs costs a look a few seconds and never hangs MarkView. Only the pure model (`QANativeTree.swift`) is checked on its own; this layer is
// checked against a real application by the live part of tools/tests/qa-native-tests.sh.

// unchecked Sendable: every call runs on the private serial `queue`, which owns `inspectionRoot` and `inspectionOffset`.
final class QANativeAccessibility: @unchecked Sendable {
    /// What one look at the application read.
    struct Reading {
        var windowTitle: String
        var windowFrame: CGRect?
        var elements: [QANativeElement]
        var menus: [QANativeMenuEntry]
        /// Elements that were not read: past the depth, the count or the time allowed.
        var omitted: Int
        var diagnostics: Diagnostics = Diagnostics()
        var scoped: Bool = false
    }

    /// Counts describe observation completeness, never application field values.
    struct Diagnostics {
        var read = 0
        var maxDepth = 0
        var byDepth = 0
        var byCount = 0
        var byTime = 0
        var byFailure = 0
        var byPage = 0
        var failedReads = 0
        var elapsed: TimeInterval = 0
        var summary: String {
            "Native observation: read=\(read), depth=\(maxDepth), omitted(depth=\(byDepth), count=\(byCount), time=\(byTime), failure=\(byFailure), page=\(byPage)), failedReads=\(failedReads), elapsedMs=\(Int(elapsed * 1000))"
        }
    }

    /// An application that does not answer within this many seconds (per call) is given up on.
    static let messagingTimeout: Float = 2
    /// A whole look takes at most this long.
    static let readBudget: TimeInterval = 8
    static let maxElementsRead = 1500
    static let maxMenuEntriesRead = 300
    static let maxMenuDepth = 3
    /// More text than this in a text area is not fetched: it is a document, not a value.
    static let longestValueRead = 20_000

    /// Physical layout nesting is bounded separately from the meaningful snapshot depth.
    static let maxPhysicalDepth = 64
    private(set) var inspectionRoot: AXUIElement?
    private var inspectionOffset = 0

    let pid: pid_t
    let application: AXUIElement
    private let queue = DispatchQueue(label: "markview.qa-native.accessibility", qos: .userInitiated)
    /// The live element behind each element or menu entry of the last look, and what each reference of that look stands for.
    private(set) var handles: [Int: AXUIElement] = [:]
    private(set) var targets: [String: QANativeSnapshot.Target] = [:]

    init(pid: pid_t) {
        self.pid = pid
        application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
    }

    // MARK: Running on the queue

    func run<T>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    /// The same for work that cannot fail.
    func runOnQueue<T>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: The application as a whole

    /// Asks applications that keep their tree switched off until an assistive tool shows up (Electron, Chromium) to switch it on. Other
    /// applications answer that they do not know the attribute, which is fine.
    func prepare() async {
        await runOnQueue { _ = AXUIElementSetAttributeValue(self.application, "AXManualAccessibility" as CFString, kCFBooleanTrue) }
    }

    func hasWindow() async -> Bool {
        await runOnQueue { !self.windows().isEmpty }
    }

    /// Brings the application to the front, with its window on top. True when it was not in front already.
    func bringToFront() async -> Bool {
        await runOnQueue {
            if self.bool(self.application, "AXFrontmost") == true { return false }
            AXUIElementSetAttributeValue(self.application, "AXFrontmost" as CFString, kCFBooleanTrue)
            if let window = self.targetWindow() { AXUIElementPerformAction(window, "AXRaise" as CFString) }
            return true
        }
    }

    // MARK: Looking

    /// Reads the window the person would be working in and the menu bar. Replaces the elements the last look's references stood for.
    func read() async throws -> Reading {
        try await run {
            guard let window = self.targetWindow() else {
                throw QANativeError.failed("The application has no window to look at.")
            }
            let started = Date()
            let reader = Reader(deadline: started.addingTimeInterval(Self.readBudget))
            let title = self.string(window, "AXTitle")
            let frame = self.frame(of: window)
            // Menu access must not depend on how many rows precede another panel.
            let menus = self.readMenus(reader)
            let elements = self.readForest(self.inspectionRoot ?? window, offset: self.inspectionOffset, reader)
            if reader.count == 0 && reader.diagnostics.failedReads > 0 {
                throw QANativeError.failed("The application does not answer. It may be busy or have stopped. Return to the window with inspect and an empty ref if an inspected element disappeared.")
            }
            self.handles = reader.handles
            self.targets = [:]
            reader.diagnostics.read = reader.count
            reader.diagnostics.elapsed = Date().timeIntervalSince(started)
            return Reading(windowTitle: title, windowFrame: frame, elements: elements, menus: menus, omitted: reader.omitted, diagnostics: reader.diagnostics, scoped: self.inspectionRoot != nil)
        }
    }

    /// Bounded read-only navigation. The ref belongs to the most recently published snapshot.
    func inspect(_ ref: String, offset: Int = 0) async throws -> String {
        try await run {
            if ref.isEmpty {
                self.inspectionRoot = nil
                self.inspectionOffset = 0
                return "Inspecting the whole window"
            }
            let (element, target) = try self.lookup(ref)
            let role = self.string(element, "AXRole")
            guard !target.secure, !QANativeRoles.leaves.contains(role), !target.isMenuEntry else {
                throw QANativeError.failed("Inspect a container, table or row, not a field or menu item.")
            }
            let count = self.children(of: element).count
            guard offset >= 0, offset <= count else {
                throw QANativeError.failed("The inspection offset exceeds this container's \(count) children.")
            }
            self.inspectionRoot = element
            self.inspectionOffset = offset
            return "Inspecting \(target.summary), direct-child offset \(offset) of \(count)"
        }
    }

    func publish(_ refs: [String: QANativeSnapshot.Target]) async {
        await runOnQueue { self.targets = refs }
    }

    /// The live element and what it was shown as, behind a reference of the last look.
    func lookup(_ ref: String) throws -> (element: AXUIElement, target: QANativeSnapshot.Target) {
        guard let target = targets[ref], let element = handles[target.id] else {
            throw QANativeError.failed("\"\(ref)\" is not an element of the current view. Look again before using a reference.")
        }
        return (element, target)
    }

    // MARK: Windows

    func windows() -> [AXUIElement] {
        copy(application, "AXWindows") as? [AXUIElement] ?? []
    }

    /// The window the person is working in: the focused one, else a modal one (a dialog that holds the others), else the main window, else the first.
    func targetWindow() -> AXUIElement? {
        if let focused = copy(application, "AXFocusedWindow") { return unsafeBitCast(focused, to: AXUIElement.self) }
        let all = windows()
        if let modal = all.first(where: { bool($0, "AXModal") == true }) { return modal }
        if let main = copy(application, "AXMainWindow") { return unsafeBitCast(main, to: AXUIElement.self) }
        return all.first
    }
}
