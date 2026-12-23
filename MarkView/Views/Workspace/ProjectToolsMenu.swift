import SwiftUI

/// Menu entries shown under the workspace toolbar's "More project tools" ellipsis menu:
/// Diagrams (Graph Creator), Prototype, Analysis, Project Cycle Time, and DDE Settings.
@MainActor
enum ProjectToolsMenuContent {
    struct ActionItem: Identifiable {
        let id: String
        let title: String
        let disabled: Bool
        let perform: () -> Void
    }

    struct Submenu: Identifiable {
        enum Entry: Identifiable {
            case action(ActionItem)
            case submenu(Submenu)
            case message(id: String, text: String)

            var id: String {
                switch self {
                case .action(let item): return item.id
                case .submenu(let menu): return menu.id
                case .message(let id, _): return id
                }
            }
        }

        let id: String
        let title: String
        let disabled: Bool
        let entries: [Entry]
    }

    struct Sections {
        let submenus: [Submenu]
        let utilities: [ActionItem]
    }

    static func build(
        workspaceManager: WorkspaceManager,
        fileTree: WorkspaceFileTreeStore,
        onShowCycleTime: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) -> Sections {
        let hasFolder = fileTree.rootNode != nil
        let submenus: [Submenu] = [
            diagramsSubmenu(workspaceManager),
            prototypeSubmenu(workspaceManager, hasFolder: hasFolder),
            analysisSubmenu(workspaceManager, hasFolder: hasFolder, fileTree: fileTree)
        ]

        let utilities: [ActionItem] = [
            ActionItem(id: "project.cycleTime", title: "Project Cycle Time…", disabled: !hasFolder, perform: onShowCycleTime),
            ActionItem(id: "project.settings", title: "DDE Settings…", disabled: false, perform: onOpenSettings)
        ]

        return Sections(submenus: submenus, utilities: utilities)
    }

    private static func diagramsSubmenu(_ workspaceManager: WorkspaceManager) -> Submenu {
        let diagrams: [(tool: String, title: String)] = [
            ("architecture", "System Architecture"),
            ("dataflow", "Data Flow"),
            ("pipeline", "Pipeline"),
            ("deployment", "Deployment"),
            ("sequence", "Sequence"),
            ("er", "Entity-Relationship")
        ]
        return Submenu(id: "diagrams", title: "Diagrams", disabled: false, entries: diagrams.map { diagram in
            .action(ActionItem(id: "diagrams.\(diagram.tool)", title: diagram.title, disabled: false) {
                workspaceManager.runAITool(named: diagram.tool)
            })
        })
    }

    private static func prototypeSubmenu(_ workspaceManager: WorkspaceManager, hasFolder: Bool) -> Submenu {
        let savedPrototypes = workspaceManager.toolTabs.prototypes.saved()
        let openPrototypeEntries: [Submenu.Entry] = savedPrototypes.isEmpty
            ? [.message(id: "prototype.empty", text: "No prototypes in this project yet")]
            : savedPrototypes.map { prototype in
                .action(ActionItem(id: "prototype.open.\(prototype.slug)", title: prototype.label, disabled: false) {
                    workspaceManager.toolTabs.prototypes.openSaved(prototype.slug)
                })
            }

        return Submenu(id: "prototype", title: "Prototype", disabled: false, entries: [
            .action(ActionItem(id: "prototype.new", title: "New Prototype…", disabled: !hasFolder) {
                workspaceManager.toolTabs.prototypes.openCreator(mode: .requirements)
            }),
            // Existing code opens as the real application in UI Studio, not as a reconstruction (DEC-002, DEC-005).
            .action(ActionItem(id: "prototype.uiStudio", title: "UI Studio (Existing Code)", disabled: !hasFolder) {
                workspaceManager.openTool(.uiStudio)
            }),
            .submenu(Submenu(
                id: "prototype.open",
                title: "Open Prototype (\(savedPrototypes.count))",
                disabled: !hasFolder || savedPrototypes.isEmpty,
                entries: openPrototypeEntries
            ))
        ])
    }

    private static func analysisSubmenu(_ workspaceManager: WorkspaceManager, hasFolder: Bool,
                                        fileTree: WorkspaceFileTreeStore) -> Submenu {
        Submenu(id: "analysis", title: "Analysis", disabled: false, entries: [
            .action(ActionItem(id: "analysis.critic", title: "Constructive Critic", disabled: false) {
                workspaceManager.runAITool(named: "critic")
            }),
            // Superseded by New Research, which saves a report (DEC-010).
            .action(ActionItem(id: "analysis.research", title: "Deep Research…", disabled: false) {
                workspaceManager.flow.newResearch()
            }),
            .action(ActionItem(id: "analysis.audit", title: "Codebase Audit", disabled: false) {
                workspaceManager.runAITool(named: "audit")
            }),
            .action(ActionItem(id: "analysis.codemap", title: "Code Structure Map", disabled: false) {
                workspaceManager.runAITool(named: "codemap")
            }),
            .action(ActionItem(id: "analysis.insight", title: "Recursive Insight", disabled: !hasFolder || !fileTree.hasMarkdownFiles) {
                workspaceManager.insight.start()
            })
        ])
    }
}

/// Toolbar ellipsis menu ("More project tools") hosting Diagrams, Prototype, Analysis, Project Cycle Time, and DDE Settings.
struct ProjectToolsMenu<Label: View>: View {
    @ObservedObject var workspaceManager: WorkspaceManager
    @ObservedObject var fileTree: WorkspaceFileTreeStore
    let tint: Color
    let onShowCycleTime: () -> Void
    let onOpenSettings: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        let sections = ProjectToolsMenuContent.build(
            workspaceManager: workspaceManager,
            fileTree: fileTree,
            onShowCycleTime: onShowCycleTime,
            onOpenSettings: onOpenSettings
        )
        Menu {
            ForEach(sections.submenus) { submenu in
                renderSubmenu(submenu)
            }
            Divider()
            ForEach(sections.utilities) { item in
                Button(item.title, action: item.perform)
                    .disabled(item.disabled)
            }
        } label: {
            label()
        }
        .menuStyle(.borderlessButton)
        .tint(tint)
        .menuIndicator(.hidden)
        .help("More project tools")
        .accessibilityLabel("More project tools")
    }

    private func renderSubmenu(_ submenu: ProjectToolsMenuContent.Submenu) -> some View {
        Menu(submenu.title) {
            ForEach(submenu.entries) { entry in
                entryView(entry)
            }
        }
        .disabled(submenu.disabled)
    }

    @ViewBuilder
    private func entryView(_ entry: ProjectToolsMenuContent.Submenu.Entry) -> some View {
        switch entry {
        case .action(let item):
            actionButton(item)
        case .submenu(let nested):
            nestedMenu(nested)
        case .message(_, let text):
            Text(text)
        }
    }

    private func nestedMenu(_ nested: ProjectToolsMenuContent.Submenu) -> some View {
        Menu(nested.title) {
            ForEach(nested.entries) { nestedEntry in
                leafView(nestedEntry)
            }
        }
        .disabled(nested.disabled)
    }

    /// The menu is two levels deep: a submenu inside a nested one is not shown.
    @ViewBuilder
    private func leafView(_ entry: ProjectToolsMenuContent.Submenu.Entry) -> some View {
        switch entry {
        case .action(let item):
            actionButton(item)
        case .submenu:
            EmptyView()
        case .message(_, let text):
            Text(text)
        }
    }

    private func actionButton(_ item: ProjectToolsMenuContent.ActionItem) -> some View {
        Button(item.title, action: item.perform)
            .disabled(item.disabled)
    }
}
