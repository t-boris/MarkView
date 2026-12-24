import Foundation

extension AITerminalsController {
    // MARK: - Terminals shown as editor tabs

    /// A terminal in `folder` for an editor tab; `startupCommand` is typed once the shell is up. The window builds the tab.
    func makeTabTerminal(in folder: URL, startupCommand: String?, title: String?) -> TerminalSession {
        let session = TerminalSession(directory: folder.standardizedFileURL, title: title,
                                      launch: TerminalLaunch(startupCommand: startupCommand), opening: TerminalOpening(links: host))
        session.browserWindowID = host?.browserControlID
        host?.registerBrowserControl()
        tabTerminals[session.id] = session
        host?.terminalStarted()
        return session
    }

    /// The terminal of the editor tab `id`.
    func tabTerminal(_ id: UUID) -> TerminalSession? { tabTerminals[id] }

    /// A terminal tab was closed: end its shell.
    func closeTabTerminal(_ id: UUID) {
        tabTerminals.removeValue(forKey: id)?.terminate()
        previewTerminals = previewTerminals.filter { $0.value != id }
    }

    /// The dev server terminal Preview Web App started for the app in `folderPath`, while it is still open.
    func previewTerminal(forApp folderPath: String) -> TerminalSession? {
        previewTerminals[folderPath].flatMap { tabTerminals[$0] }
    }

    func rememberPreviewTerminal(_ session: TerminalSession, forApp folderPath: String) {
        previewTerminals[folderPath] = session.id
    }
}
