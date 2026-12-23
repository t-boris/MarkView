import AppKit
import Foundation

/// An alternate process endpoint. The terminal renderer and prompt delivery do not depend on
/// whether bytes come from a local PTY or an authenticated remote connection.
@MainActor
protocol TerminalConnectionObserver: AnyObject {
    func connectionDidReceive(_ data: Data)
    func connectionDidExit(_ code: Int32)
    func connectionDidChangeState(_ phase: RemoteConnectionState.Phase, detail: String)
}

@MainActor
protocol TerminalConnection: AnyObject {
    var observer: (any TerminalConnectionObserver)? { get set }
    func start()
    func write(_ text: String)
    func resize(cols: Int, rows: Int)
    func stop()
}

/// Where a terminal sends what the person opens in it: a file goes to the editor of the window, a web address to its browser tab.
/// The window's `AITerminalsHost` is the target of its terminals (`AITerminalsController`).
@MainActor
protocol TerminalLinkTarget: AnyObject {
    func openFile(_ url: URL, line: Int?, endLine: Int?)
    func openInAppBrowser(_ url: URL)
}

/// Receives the one-time notification when a terminal is explicitly stopped or restarted.
@MainActor
protocol TerminalCloseObserver: AnyObject {
    func terminalWillClose()
}

/// What a new terminal runs besides its login shell.
struct TerminalLaunch {
    /// Typed into the shell once it is up (e.g. "claude --model sonnet").
    var startupCommand: String?
    /// Typed instead of `startupCommand` on the first start only (`TerminalSession.resumeCommand`).
    var resumeCommand: String?
    /// The model the assistant is started with.
    var model: String?
    /// Run by the login shell as one argument instead of an interactive shell (a project operation).
    var operationCommand: String?
}

/// Where a new terminal sends what is opened in it.
struct TerminalOpening {
    /// The window of the terminal; nil keeps the default apps.
    var links: (any TerminalLinkTarget)?
    var openExternalURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
}
