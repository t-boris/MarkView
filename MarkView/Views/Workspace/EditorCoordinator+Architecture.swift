import SwiftUI
import WebKit
import Combine
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The X-Ray tabs: which store the page follows, and what it sends on.
extension EditorView.Coordinator {
    /// Show an X-Ray tab (the project's or a folder's) and keep it in sync with its store.
    func routeArchitecture(scope: String, webView: WKWebView) {
        currentCodeURL = nil
        lastLoadedContent = ""   // a file opened afterwards must reload into the editor
        let store = parent.codeXRay.xrayStore(for: scope)
        let operations = scope.isEmpty ? parent.window?.projectOperations : nil
        guard needsArchitectureSubscription(scope: scope, store: store, operations: operations) else { return }
        architectureCancellable?.cancel()
        architectureStore = store
        if let script = JS.call("window.leaveDataView", ifDefined: true) { webView.evaluateJavaScript(script) }
        lastLoadedTabID = nil
        bridge.clearDocument(in: webView)
        architectureScope = scope
        architectureOperationsRoot = operations?.root.path
        architectureCancellable = followArchitecture(scope: scope, store: store, operations: operations, webView: webView)
    }

    private func needsArchitectureSubscription(scope: String, store: ArchitectureStore, operations: ProjectOperationsStore?) -> Bool {
        architectureCancellable == nil || architectureScope != scope || architectureOperationsRoot != operations?.root.path || architectureStore !== store
    }

    private func followArchitecture(scope: String, store: ArchitectureStore, operations: ProjectOperationsStore?,
                                    webView: WKWebView) -> AnyCancellable {
        var subscriptions: [AnyCancellable] = [
            followArchitectureContent(scope: scope, store: store, webView: webView),
            followArchitectureProgress(store: store, webView: webView),
            followProcessState(store: store, webView: webView),
            followOrganismState(store: store, webView: webView),
            followOrganismContentSearch(store: store, webView: webView),
            followLivingMap(store: store, webView: webView),
            followLivingFound(store: store, webView: webView),
            followDevelopment(scope: scope, store: store, webView: webView)
        ]
        if let operations {
            subscriptions.append(followProjectOperations(operations, webView: webView))
        }
        return AnyCancellable {
            subscriptions.forEach { $0.cancel() }
        }
    }

    /// The picture itself; cancelling also stops the payload being prepared for it.
    private func followArchitectureContent(scope: String, store: ArchitectureStore, webView: WKWebView) -> AnyCancellable {
        var rendering: Task<Void, Never>?
        let content = store.$revision
            .debounce(for: .milliseconds(30), scheduler: DispatchQueue.main)
            .sink { [weak self, weak webView, weak store] _ in
                guard let self, let webView, let store else { return }
                rendering?.cancel()
                rendering = Task {
                    let json = await store.payloadJSON(mode: XRayScope.mode(scope: scope))
                    guard !Task.isCancelled else { return }
                    self.bridge.showArchitecture(json, in: webView)
                    self.bridge.setProcessState(store.processes.state, root: store.rootPath, in: webView)
                    self.bridge.setOrganismState(store.organism.editorState, root: store.rootPath, in: webView)
                }
            }
        return AnyCancellable {
            content.cancel()
            rendering?.cancel()
        }
    }

    /// The Development view of the tab: sent when the session changes, when the X-Ray itself is drawn again, since its
    /// marks belong to the elements of that picture, and when the tab's Organism is analysed.
    private func followDevelopment(scope: String, store: ArchitectureStore, webView: WKWebView) -> AnyCancellable {
        let session = parent.codeXRay.development
        let project = parent.codeXRay.architecture
        var sending: Task<Void, Never>?
        // The Organism's diff of the session is made once the Organism has been analysed: its store says when.
        let changes = session.$revision.combineLatest(store.$revision, store.organism.$revision)
            .debounce(for: .milliseconds(60), scheduler: DispatchQueue.main)
            .sink { [weak self, weak webView, weak store, weak session, weak project] _ in
                guard let self, let webView, let store, let session, let project else { return }
                sending?.cancel()
                sending = Task {
                    let json = await session.stateJSON(scope: scope, store: store, project: project)
                    guard !Task.isCancelled else { return }
                    self.bridge.setDevelopmentState(json, root: store.rootPath, in: webView)
                }
            }
        return AnyCancellable {
            changes.cancel()
            sending?.cancel()
        }
    }

    /// Analysis progress changes with every file the assistant reads: send it
    /// on its own, at most a few times a second.
    private func followArchitectureProgress(store: ArchitectureStore, webView: WKWebView) -> AnyCancellable {
        store.$progress
            .throttle(for: .milliseconds(250), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self, weak webView, weak store] _ in
                guard let self, let webView, let store else { return }
                self.bridge.setArchitectureProgress(store.progressJSON(), in: webView)
            }
    }

    private func followProcessState(store: ArchitectureStore, webView: WKWebView) -> AnyCancellable {
        store.processes.$revision
            .dropFirst()
            .debounce(for: .milliseconds(8), scheduler: DispatchQueue.main)
            .sink { [weak self, weak store, weak webView] _ in
                guard let self, let store, let webView else { return }
                self.bridge.setProcessState(store.processes.state, root: store.rootPath, in: webView)
            }
    }

    private func followLivingMap(store: ArchitectureStore, webView: WKWebView) -> AnyCancellable {
        store.living.$payload
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak store, weak webView] payload in
                guard let self, let store, let webView, let payload else { return }
                self.bridge.setLivingMap(payload, root: store.rootPath, in: webView)
            }
    }

    private func followLivingFound(store: ArchitectureStore, webView: WKWebView) -> AnyCancellable {
        store.living.$found
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak store, weak webView] found in
                guard let self, let store, let webView, let found else { return }
                self.bridge.setLivingFound(found, root: store.rootPath, in: webView)
            }
    }

    private func followOrganismState(store: ArchitectureStore, webView: WKWebView) -> AnyCancellable {
        store.organism.$revision
            .dropFirst()
            .debounce(for: .milliseconds(16), scheduler: DispatchQueue.main)
            .sink { [weak self, weak store, weak webView] _ in
                guard let self, let store, let webView else { return }
                self.bridge.setOrganismState(store.organism.editorState, root: store.rootPath, in: webView)
            }
    }

    private func followOrganismContentSearch(store: ArchitectureStore, webView: WKWebView) -> AnyCancellable {
        store.organism.$contentSearchRevision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak store, weak webView] _ in
                guard let self, let store, let webView else { return }
                self.bridge.setOrganismContentSearch(store.organism.contentSearch, root: store.rootPath, in: webView)
            }
    }

    private func followProjectOperations(_ operations: ProjectOperationsStore, webView: WKWebView) -> AnyCancellable {
        operations.$revision
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak webView, weak operations] _ in
                guard let self, let webView, let operations else { return }
                self.bridge.setProjectOperations(operations.payloadJSON(), in: webView)
            }
    }
}
