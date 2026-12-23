import SwiftUI

/// What belongs to the open project: workflow templates, the definition of done and its stored data.
extension DDESettingsView {
    var workflowTemplatesSection: some View {
        GroupBox("Workflow templates") {
            VStack(alignment: .leading, spacing: 6) {
                WorkflowTemplatesSettings(library: .shared)
                Divider().padding(.vertical, 4)
                Text("The workflow of a project (its statuses, transitions and processes) is configured inside the project, in its Workflow tab, and kept in .dde/workflow/workflow.json. These are the general templates a process starts from; the project keeps its own copy.")
                    .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                workflowTemplateDescriptions
                Button("Open the project's Workflow tab") { window?.openTool(.workflow) }
                    .disabled(project.projectFolder == nil)
                    .help(project.projectFolder == nil ? "Open a project folder first" : "Configure this project's statuses, transitions and processes")
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    @ViewBuilder
    private var workflowTemplateDescriptions: some View {
        ForEach(ProcessTemplate.allCases) { template in
            VStack(alignment: .leading, spacing: 1) {
                Text(template.title).uiFont(size: 11, weight: .medium)
                Text(template.summary).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
        VStack(alignment: .leading, spacing: 1) {
            Text("Delivery rules").uiFont(size: 11, weight: .medium)
            Text(VariantTemplate.allCases.map(\.title).joined(separator: "; ") + ". They keep the transitions of the type.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    var implementWithAISection: some View {
        GroupBox("Implement with AI") {
            VStack(alignment: .leading, spacing: 6) {
                Text("What “done” means for an implementation goal: a fresh branch from origin/main, up-to-date records and GitHub issues, everything committed, a pull request with green CI, tests, deploy… Each item can be required, asked about or skipped; you can also change it just before a run. It guides the assistant; what a status change needs is set in the project workflow above.")
                    .uiFont(.caption).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                Button("Definition of Done…") { showDone = true }
                    .disabled(project.projectFolder == nil)
                    .help(project.projectFolder == nil ? "Open a project folder first" : "Choose what the assistant must finish")
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
        .sheet(isPresented: $showDone) { DefinitionOfDoneSheet(root: project.projectFolder) }
    }

    var maintenanceSection: some View {
        GroupBox("Maintenance") {
            VStack(alignment: .leading, spacing: 8) {
                if let folder = project.rootNode?.url {
                    storedDataControls(folder)
                } else {
                    Text("Open a folder to manage its MarkView data. The same commands are in the File menu.")
                        .uiFont(.caption)
                        .foregroundColor(palette.textDim)
                }
            }
            .padding(8)
        }
    }

    @ViewBuilder
    private func storedDataControls(_ folder: URL) -> some View {
        Text("MarkView data stored in “\(folder.lastPathComponent)”: the search index, architecture, AI descriptions and filters, file contents and Insight pages. Documents and code are never touched.")
            .uiFont(.caption)
            .foregroundColor(palette.textDim)
            .fixedSize(horizontal: false, vertical: true)
        HStack {
            Button {
                window?.removeMetadata(recreate: true)
            } label: {
                Label("Recreate Metadata…", systemImage: "arrow.clockwise")
            }
            Button(role: .destructive) {
                window?.removeMetadata(recreate: false)
            } label: {
                Label("Remove Metadata…", systemImage: "trash")
            }
        }
    }
}
