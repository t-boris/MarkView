import AppKit
import SwiftUI

/// The header above the preview: what the prototype is, what is wrong with it, and what can be done with it.
extension PrototypeStudioView {
    // MARK: Preview

    var previewHeader: some View {
        HStack(spacing: 8) {
            identityItems
            warningItems
            Spacer()
            previewTools
            codeActions
            versionsMenu
            documentActions
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(palette.bgSidebar)
    }

    @ViewBuilder
    private var identityItems: some View {
        Image(systemName: "rectangle.on.rectangle.angled").uiFont(size: 10).foregroundColor(palette.blue)
        Text(session.manifest.title).uiFont(size: 11, weight: .semibold).foregroundColor(palette.text).lineLimit(1)
        if session.manifest.version > 0 {
            Text("v\(session.manifest.version)\(session.manifest.approved ? " · approved" : "")")
                .uiFont(size: 10).foregroundColor(session.manifest.approved ? palette.green : palette.textDim)
        }
        if session.manifest.mode == .code {
            historicalBadge
        }
        disclosureButton
    }

    /// A reconstruction saved before UI Studio: history, never the live application (REQ-001, DEC-005).
    private var historicalBadge: some View {
        Text("Historical reconstruction").uiFont(size: 9, weight: .semibold).foregroundColor(palette.purple)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(palette.purple.opacity(0.6)))
            .help("A reconstruction of the code as it was ("
                  + (session.manifest.sources.isEmpty ? "the whole project" : session.manifest.sources.joined(separator: ", "))
                  + "), saved before UI Studio. It is not the current application: Open in UI Studio shows the real interface.")
    }

    @ViewBuilder
    private var disclosureButton: some View {
        let disclosed = session.manifest.assumptions.count + session.manifest.gaps.count
        if disclosed > 0 {
            Button { showingDisclosure.toggle() } label: {
                Label("Assumptions & gaps (\(disclosed))", systemImage: "info.circle").uiFont(size: 10)
            }
            .buttonStyle(.plain).foregroundColor(palette.textDim)
            .popover(isPresented: $showingDisclosure, arrowEdge: .bottom) { disclosure }
            .help("What the assistant assumed, and what the original does that this prototype only simulates or lacks")
        }
    }

    @ViewBuilder
    private var warningItems: some View {
        // The fix round could not repair everything (BUG-062): the prototype is not ready, whatever the version says.
        if !session.unresolvedProblems.isEmpty {
            unresolvedButton
        }
        if !session.runtimeErrors.isEmpty {
            Label("\(session.runtimeErrors.count)", systemImage: "exclamationmark.triangle.fill")
                .uiFont(size: 10).foregroundColor(palette.orange)
                .help(session.runtimeErrors.joined(separator: "\n"))
        }
        if let page = session.shownPage {
            Button { session.show(page: nil) } label: {
                Label("Back to the screens", systemImage: "chevron.left")
            }
            .controlSize(.small).fixedSize()
            .help("The preview shows \(page) on its own; go back to the prototype's screens")
        }
    }

    private var unresolvedButton: some View {
        Button { showingProblems.toggle() } label: {
            Label("\(session.unresolvedProblems.count) not working", systemImage: "exclamationmark.triangle.fill")
                .uiFont(size: 10, weight: .semibold)
        }
        .buttonStyle(.plain).foregroundColor(palette.red)
        .popover(isPresented: $showingProblems, arrowEdge: .bottom) { unresolvedList }
        .help("The check of the preview still finds problems that the fix round did not repair; click for the list")
    }

    @ViewBuilder
    private var previewTools: some View {
        if session.manifest.mode == .code { syncStatusButton }
        if let themes = session.manifest.themes, !themes.ids.isEmpty { themePicker(themes) }
        if !session.manifest.components.isEmpty {
            componentsButton
        }
        Toggle(isOn: $session.pickMode) {
            Label("Point", systemImage: "cursorarrow.click.2")
        }
        .toggleStyle(.button).controlSize(.small).disabled(!session.hasSite || session.isBusy)
        .help("Click an element in the preview to say what should change about it")
    }

    private var componentsButton: some View {
        Button { showingComponents.toggle() } label: {
            Label("Components (\(session.manifest.components.count))", systemImage: "square.on.square.dashed")
        }
        .controlSize(.small).fixedSize()
        .popover(isPresented: $showingComponents, arrowEdge: .bottom) { componentsList }
        .help("The source components this prototype reproduces: select one to outline its instances, open its source file or view it alone")
    }

    @ViewBuilder
    private var codeActions: some View {
        if session.manifest.mode == .code {
            // Existing code is no longer reconstructed again: the current interface opens in UI Studio (DEC-005).
            Button { window?.openTool(.uiStudio) } label: {
                Label("Sync from code", systemImage: "macwindow.and.cursorarrow")
            }
            .controlSize(.small).fixedSize()
            .help("Open the project's real interface in UI Studio. The reconstruction is not rebuilt; Hand off to code still carries its edits into the code.")
        }
        if session.manifest.mode == .code {
            handoffButton
        }
    }

    private var handoffButton: some View {
        Button { session.prepareHandoff() } label: {
            Label(session.preparingHandoff ? "Comparing…" : "Hand off to code", systemImage: "arrow.uturn.right.circle")
        }
        .controlSize(.small).fixedSize().disabled(!session.canSyncFromCode || session.isBusy || session.preparingHandoff)
        .help("Turn what changed in the prototype since the last sync into a feature with before and after screenshots, or a brief for an agent; you read and edit the draft first and nothing is written until you create the feature")
        .sheet(isPresented: Binding(get: { session.handoff != nil }, set: { if !$0 { session.handoff = nil } })) { handoffSheet }
    }

    @ViewBuilder
    private var versionsMenu: some View {
        if session.manifest.version > 1 {
            Menu {
                ForEach(session.manifest.history.reversed(), id: \.version) { entry in
                    versionButton(entry.version, instruction: entry.instruction)
                }
            } label: { Label("Versions", systemImage: "clock.arrow.circlepath") }
            .controlSize(.small).menuIndicator(.hidden).fixedSize().disabled(session.isBusy)
            .help("Go back to an earlier version")
        }
    }

    private func versionButton(_ version: Int, instruction: String) -> some View {
        Button("v\(version): \(instruction.isEmpty ? "Initial build" : String(instruction.prefix(50)))") {
            session.revert(to: version)
        }
        .disabled(version == session.manifest.version)
    }

    @ViewBuilder
    private var documentActions: some View {
        clearButton
        Button { copyReference() } label: {
            Label(referenceCopied ? "Copied" : "Copy reference", systemImage: referenceCopied ? "checkmark" : "link")
        }
        .controlSize(.small).fixedSize()
        .help("Copy \(PrototypeReference.string(slug: session.slug)) — for an AI agent with access to this project; always resolves to the latest saved version")
        Button { browser.openHTML(session.siteIndex) } label: {
            Image(systemName: "globe")
        }
        .buttonStyle(.plain).foregroundColor(palette.textDim).disabled(!session.hasSite)
        .help("Open the prototype in a browser tab")
        Button { NSWorkspace.shared.activateFileViewerSelecting([session.siteFolder]) } label: {
            Image(systemName: "folder")
        }
        .buttonStyle(.plain).foregroundColor(palette.textDim)
        .help("Show the prototype files in Finder")
    }

    private var clearButton: some View {
        Button { confirmingClear = true } label: {
            Label("Clear conversation", systemImage: "eraser")
        }
        .controlSize(.small).fixedSize().disabled(session.isBusy || session.messages.count <= 1)
        .help("Remove the conversation and its images; the prototype and every version stay")
        .confirmationDialog("Clear the conversation?", isPresented: $confirmingClear) {
            Button("Clear conversation", role: .destructive) { session.clearConversation() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The messages and the images sent with them are removed. The prototype, its versions and their history stay.")
        }
    }

    /// Puts the prototype's reference (REQ-003, DEC-002: the prototype, never a version) on the pasteboard.
    private func copyReference() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(PrototypeReference.string(slug: session.slug), forType: .string)
        referenceCopied = true
    }

    /// The problems the fix round left, and the way to run it again.
    private var unresolvedList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Still not working").uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            Text("The preview check found these after the fix round. The prototype is not ready until they are gone.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                unresolvedRows
            }
            .frame(maxHeight: 260)
            Button {
                showingProblems = false
                session.fixProblems()
            } label: {
                Label("Fix again", systemImage: "wrench.and.screwdriver")
            }
            .controlSize(.small).disabled(session.isBusy)
            .help("Runs the fix round again: one run for each file the problems point to when there are more than three")
        }
        .padding(12)
        .frame(width: 460)
    }

    private var unresolvedRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(session.unresolvedProblems.enumerated()), id: \.offset) { _, item in
                Text("• \(item)").uiFont(size: 11).foregroundColor(palette.text)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The assumptions the assistant made and the known gaps of a reconstruction, as recorded at generation.
    private var disclosure: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !session.manifest.assumptions.isEmpty {
                    assumptionsSection
                }
                if !session.manifest.gaps.isEmpty {
                    gapsSection
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(width: 380)
        .frame(maxHeight: 320)
    }

    private var assumptionsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Assumptions").uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            bulletRows(session.manifest.assumptions)
        }
    }

    private var gapsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Known gaps").uiFont(size: 11, weight: .semibold).foregroundColor(palette.text)
            Text("What the original does that this prototype only simulates or lacks; recorded when it was generated.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            bulletRows(session.manifest.gaps)
        }
    }

    private func bulletRows(_ items: [String]) -> some View {
        ForEach(items, id: \.self) { item in
            Text("• \(item)").uiFont(size: 11).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
