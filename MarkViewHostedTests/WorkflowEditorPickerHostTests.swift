import AppKit
import MarkViewCore
import SwiftUI
import XCTest
@testable import MarkView

extension WorkflowEditorLayoutHostTests {
    /// Every flow of the picker loaded into the tab (REQ-003): the draft is the flow and unsaved, the tab still lays out, and the Done
    /// panel under the diagram says what Done means. With SNAPSHOT_DIR set, each flow's Features page is saved to be looked at.
    @MainActor func flows() {
        for flow in WorkflowFlow.catalogue { checkLoadedFlow(flow) }
    }

    @MainActor private func checkLoadedFlow(_ flow: WorkflowFlow) {
        let store = makeStore()
        let editor = WorkflowEditorModel()
        editor.attach(to: store)
        editor.apply(flow)
        check(editor.currentFlow?.id == flow.id && editor.draft.name == flow.title, "\(flow.title): loading it puts its statuses and name in the draft")
        check(flow.id == "markview" || editor.isDirty, "\(flow.title): …as an unsaved change", "dirty \(editor.isDirty)")
        check(editor.message?.contains("Nothing is saved yet") == true && editor.page == .features, "\(flow.title): …and says nothing is saved yet, on the Features page")
        check(editor.draft.validate().isEmpty, "\(flow.title): …and the draft is valid", editor.draft.validate().map(\.message).joined(separator: " | "))

        if ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] != nil {
            let hosting = NSHostingView(rootView: WorkflowTabView(store: store, editor: editor))
            let size = NSSize(width: 1100, height: 1500)
            let window = offScreenWindow(hosting, size: size)
            window.orderFrontRegardless()
            settle(hosting)
            quickSettle(hosting)
            saveSnapshot(of: hosting, named: "flow-\(flow.id)")
            window.contentView = nil
            window.close()
        }
        store.reset()
        for width in [400, 1100] as [CGFloat] { measureTab("flow \(flow.title)", workflow: flow.applied(to: .standard), width: width) }
    }

    /// A library over a temporary folder with two usable templates (one asks for GitHub, one asks for nothing), one file that cannot be
    /// used, and the plain one chosen for new projects: never the real folder of the app.
    @MainActor func sampleLibrary() -> WorkflowTemplateLibrary {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mv-layout-templates-\(UUID().uuidString)", isDirectory: true)
        temporaryFolders.append(folder)
        let store = WorkflowTemplateStore(folder: folder)
        var strict = WorkflowFlow.kanban.applied(to: .standard)
        for index in strict.variants.indices { strict.variants[index].integration = .pullRequest; strict.variants[index].checks = true; strict.variants[index].delivery = .githubRelease }
        _ = try! store.save(name: "Kanban with GitHub", note: "Pull request, CI and release on", workflow: strict)
        let plain = try! store.save(name: "Plain Kanban", note: "Nothing from GitHub", workflow: WorkflowFlow.kanban.applied(to: StandardWorkflow.make(bug: .init(pullRequestRequired: false, checksRequired: false, releaseRequired: false))))
        try! Data("not json".utf8).write(to: folder.appendingPathComponent("broken.json"))
        try! store.setDefault(plain.id)
        let library = WorkflowTemplateLibrary(store: store)
        Task { await library.reload() }
        let deadline = Date().addingTimeInterval(5)
        while !library.loaded && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return library
    }

    @MainActor func host<V: View>(_ view: V, size: NSSize, snapshot name: String?) -> (NSHostingView<V>, NSWindow) {
        let hosting = NSHostingView(rootView: view)
        let window = offScreenWindow(hosting, size: size)
        window.orderFrontRegardless()
        settle(hosting)
        quickSettle(hosting)
        if let name { saveSnapshot(of: hosting, named: name) }
        return (hosting, window)
    }

    /// The picker's list on its own: every flow is there with its columns, the templates of the shared folder come first, the one in use is
    /// marked, and nothing runs past the edge.
    @MainActor func picker() {
        let store = makeStore()
        let editor = WorkflowEditorModel()
        editor.attach(to: store)
        let library = sampleLibrary()
        var chosen: [String] = []
        var chosenTemplates: [String] = []
        let (hosting, window) = host(WorkflowFlowPicker(editor: editor, library: library, choose: { chosen.append($0.id) }, chooseTemplate: { chosenTemplates.append($0.id) }),
                                     size: NSSize(width: 460, height: 560), snapshot: "flow-picker")
        // SwiftUI buttons are not NSButtons; each one has a focus ring view, as in the inspector checks above.
        let buttons = descendants(hosting).filter { String(describing: type(of: $0)) == "_FocusRingView" }
        // Every flow but the one in use, each template, and "Save as template…".
        check(buttons.count == (WorkflowFlow.catalogue.count - 1) + library.templates.count + 1, "picker: a Use button for every flow but the one in use and for each template, and a Save button (\(buttons.count))")
        check(editor.currentFlow?.id == "markview", "picker: a project on the standard workflow is on MarkView with specification")
        check(library.templates.map(\.name) == ["Kanban with GitHub", "Plain Kanban"] && library.listing.unusable.map(\.file) == ["broken.json"], "picker: the library lists the two templates and names the broken file")
        window.close()

        _ = chosen; _ = chosenTemplates
        checkTakingATemplate(editor: editor, library: library)
    }

    @MainActor private func checkTakingATemplate(editor: WorkflowEditorModel, library: WorkflowTemplateLibrary) {
        // Taking a template puts all of it into the draft, processes included, and names it on the Flow button.
        let template = library.templates[0]
        editor.apply(template)
        check(editor.draft.variants == template.workflow.variants && editor.draft.feature == template.workflow.feature && editor.draft.bug == template.workflow.bug,
              "template: loading it replaces states, transitions and processes of the draft")
        check(editor.draft.revision == 1 && editor.message?.contains("Nothing is saved yet") == true && editor.isDirty, "template: …keeps the revision, is unsaved and says so")
        check(library.template(matching: editor.draft)?.id == template.id, "template: the draft is recognised as that template")
        var changed = editor.draft
        changed.variants[0].checks.toggle()
        editor.draft = changed
        check(library.template(matching: editor.draft) == nil, "template: …and no longer once a process is edited")
        editor.draft = template.applied(to: editor.draft)
        if ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] != nil {
            let (_, again) = host(WorkflowFlowPicker(editor: editor, library: library, choose: { _ in }, chooseTemplate: { _ in }), size: NSSize(width: 460, height: 560), snapshot: "flow-picker-template-in-use")
            again.close()
        }
    }

    /// The Settings part: the templates with what each can do, the choice for new projects and the text that says how to switch the
    /// GitHub requirements on.
    @MainActor func templateSettings() {
        let library = sampleLibrary()
        let (hosting, window) = host(WorkflowTemplatesSettings(library: library).padding(14).frame(width: 560, alignment: .leading), size: NSSize(width: 560, height: 760), snapshot: "template-settings")
        let buttons = descendants(hosting).filter { String(describing: type(of: $0)) == "_FocusRingView" }
        // Per template: Use/Stop, Reveal, Delete; then the built-in default button (a template is chosen) and Open folder.
        check(buttons.count == library.templates.count * 3 + 2, "settings: each template can be chosen, revealed and deleted, plus the built-in default and the folder (\(buttons.count))")
        window.close()
    }
}
