import AppKit
import SwiftUI

/// The bars between the toolbar and the page.
extension BrowserTabView {
    // MARK: - Pending sign-in popups and password/download bars

    var pendingPopupsBar: some View {
        VStack(spacing: 0) {
            ForEach(session.pendingPopups) { popup in
                pendingPopupRow(popup)
            }
        }
    }

    private func pendingPopupRow(_ popup: BrowserSession.PendingPopupInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: popup.isAvailable ? "lock.shield.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(palette.orange)
            if popup.isAvailable {
                Text(pendingPopupLabel(popup))
                    .uiFont(size: 11).foregroundColor(palette.text).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Open Sign-In Window") { session.openPendingPopup(popup.id) }
                    .buttonStyle(.borderedProminent)
                Button("Dismiss") { session.dismissPendingPopup(popup.id) }
            } else {
                Text("The pending sign-in window is no longer available. Start sign-in again manually on this page.")
                    .uiFont(size: 11).foregroundColor(palette.text).lineLimit(2)
                Spacer()
                Button("Dismiss") { session.dismissPendingPopup(popup.id) }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(palette.orange.opacity(0.14))
    }

    private func pendingPopupLabel(_ popup: BrowserSession.PendingPopupInfo) -> String {
        let target = !popup.title.isEmpty ? popup.title : (popup.url?.host ?? "")
        if target.isEmpty { return "A sign-in window is waiting to be opened for tab \(session.agentName)." }
        return "A sign-in window (\(target)) is waiting to be opened for tab \(session.agentName)."
    }

    func unavailablePopupBar(_ notice: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(palette.orange)
            Text(notice).uiFont(size: 11).foregroundColor(palette.text).lineLimit(2)
            Spacer()
            Button("Dismiss") { session.clearUnavailablePopupNotice() }
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(palette.orange.opacity(0.14))
    }

    func passwordPromptBar(_ prompt: PasswordPrompt) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "key.fill").foregroundColor(palette.blue)
            Text(prompt.isUpdate ? "Update the saved password for \(label(prompt))?" : "Save the password for \(label(prompt))?")
                .uiFont(size: 11).foregroundColor(palette.text).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(prompt.isUpdate ? "Update" : "Save") { session.savePasswordPrompt() }
            Button("Not now") { session.dismissPasswordPrompt() }
            Button("Never for this site") { session.dismissPasswordPrompt(neverForSite: true) }
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(palette.blue.opacity(0.12))
    }

    private func label(_ prompt: PasswordPrompt) -> String {
        prompt.username.isEmpty ? prompt.host : "\(prompt.username) on \(prompt.host)"
    }

    func fillOfferBar(_ offer: PasswordFillOffer) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "key.fill").foregroundColor(palette.blue)
            Text("A saved login for \(offer.host) is available.").uiFont(size: 11).foregroundColor(palette.text)
            Spacer()
            if offer.usernames.count > 1 {
                fillMenu(offer)
            } else {
                Button("Fill") { session.startFillPassword(username: offer.usernames.first) }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(palette.blue.opacity(0.12))
    }

    private func fillMenu(_ offer: PasswordFillOffer) -> some View {
        Menu("Fill…") {
            ForEach(offer.usernames, id: \.self) { name in
                Button(name.isEmpty ? "Saved login" : name) { session.startFillPassword(username: name) }
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    func noticeBar(_ text: String, symbol: String, color: Color, dismiss: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundColor(color)
            Text(text).uiFont(size: 11).foregroundColor(palette.text).lineLimit(2)
            Spacer()
            if dismiss { Button { session.pickNotice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain) }
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(palette.bgActive)
    }

    func downloadBanner(_ download: BrowserDownload) -> some View {
        HStack(spacing: 8) {
            switch download {
            case .running(let name):
                ProgressView().controlSize(.small)
                Text("Downloading \(name)…").uiFont(size: 11).foregroundColor(palette.text).lineLimit(1).truncationMode(.middle)
                Spacer()
            case .finished(let url):
                Image(systemName: "arrow.down.circle.fill").foregroundColor(palette.green)
                Text("Downloaded \(url.lastPathComponent)").uiFont(size: 11).foregroundColor(palette.text)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Open") { NSWorkspace.shared.open(url); session.download = nil }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(palette.orange)
                Text(message).uiFont(size: 11).foregroundColor(palette.text).lineLimit(2)
                Spacer()
            }
            if case .running = download {} else {
                Button { session.download = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(palette.bgActive)
    }

    // MARK: - Saved banner

    func didSave(_ url: URL) {
        fileTree.refresh()
        saved = url
        savedHideTask?.cancel()
        savedHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { saved = nil }
        }
    }

    func savedBanner(_ url: URL) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundColor(palette.green)
            Text("Saved \(relativePath(url))").uiFont(size: 11).foregroundColor(palette.text)
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Open") {
                if url.pathExtension.lowercased() == "pdf" { NSWorkspace.shared.open(url) } else { window?.openFile(url) }
                saved = nil
            }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button { saved = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(palette.bgActive)
    }

    private func relativePath(_ url: URL) -> String {
        guard let root = fileTree.rootNode?.url, WebClip.isInside(url, root: root) else { return url.path }
        return String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
    }
}
