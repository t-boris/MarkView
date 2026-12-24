import SwiftUI
import MarkViewCore

/// Files: the parts around the list: Git bar, breadcrumbs, search field, and what shows while no folder is open.
extension FileTreeView {
    @ViewBuilder var gitBar: some View {
        if git.isGitRepo {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch").uiFont(size: 9).foregroundColor(palette.blue)
                GitBranchMenu(git: git, flow: flow, codeXRay: codeXRay,
                              openFolder: { window?.openFolder($0) }, fontSize: 10)
                Spacer()
                if let activity = git.activity {
                    ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 12, height: 12)
                    Text(activity).uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(1)
                } else if git.isOperating { ProgressView().scaleEffect(0.3) }
                Button(action: { git.startPull() }) {
                    Image(systemName: "arrow.down").uiFont(size: 9).foregroundColor(palette.textDim)
                }.buttonStyle(.plain).help("Pull")
                Button(action: { git.startPush() }) {
                    Image(systemName: "arrow.up").uiFont(size: 9).foregroundColor(palette.textDim)
                }.buttonStyle(.plain).help("Push")
                Button(action: { git.startRefresh() }) {
                    Image(systemName: "arrow.clockwise").uiFont(size: 9).foregroundColor(palette.textDim)
                }.buttonStyle(.plain).help("Refresh")
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(palette.bgActive)
        }
    }

    /// The view, filter and sort choices under the search field.
    var controls: some View {
        FileBrowserControls(preferences: preferencesBinding, sort: sortBinding, canHideIgnored: git.isGitRepo)
            .padding(.horizontal, 8).padding(.bottom, 6)
            .background(palette.bgSidebar)
    }

    /// Shown while the folder is being opened and there is no tree yet.
    func openingPlaceholder(_ progress: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            ProgressView().scaleEffect(0.8)
            Text(progress)
                .uiFont(size: 11).foregroundColor(palette.blue)
                .lineLimit(2).multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bgSidebar)
    }

    var noFolderPlaceholder: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "folder.badge.plus")
                .uiFont(size: 28).foregroundColor(palette.textDim)
            Text("No Folder Open")
                .uiFont(size: 12, weight: .medium).foregroundColor(palette.textDim)
            Button("Open Folder...", action: chooseFolder)
            .uiFont(size: 11)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bgSidebar)
    }

    /// The strip at the bottom while the window works in the background.
    @ViewBuilder func progressBar(_ progress: String) -> some View {
        Divider().background(palette.border)
        HStack(spacing: 6) {
            ProgressView().scaleEffect(0.4).frame(width: 12, height: 12)
            Text(progress).uiFont(size: 10).foregroundColor(palette.blue).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(palette.bgActive)
    }

    /// Breadcrumb navigation: Workspace › place › folders. In Tree view it names the folder that new items go to.
    var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { index, crumb in
                    crumbItem(crumb, isFirst: index == 0)
                }
            }
            .padding(.horizontal, 8)
            .padding(.trailing, 56)
        }
        .padding(.vertical, 4)
        .overlay(alignment: .trailing) { breadcrumbActions }
        .background(palette.bgActive)
    }

    @ViewBuilder private func crumbItem(_ crumb: FileBrowserCrumb, isFirst: Bool) -> some View {
        if !isFirst {
            Image(systemName: "chevron.right")
                .uiFont(size: 7, weight: .semibold)
                .foregroundColor(palette.textDim)
        }
        let isCurrent = crumb.location == crumbLocation
        Button(action: { open(crumb) }) {
            Text(crumb.title)
                .uiFont(size: 10, weight: isCurrent ? .semibold : .regular)
                .foregroundColor(isCurrent ? palette.text : palette.blue)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .help(mode == .tree ? "New items are created in the last folder you clicked" : "Go to \(crumb.title)")
    }

    /// X-Ray and Close Folder, over the trailing end of the breadcrumbs.
    private var breadcrumbActions: some View {
        HStack(spacing: 0) {
            Button(action: { codeXRay.openArchitecture() }) {
                Image(systemName: "viewfinder")
                    .uiFont(size: 9, weight: .semibold)
                    .foregroundColor(palette.textDim)
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(palette.bgActive)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open X-Ray (⌘4)")
            Button(action: { _ = window?.closeFolder() }) {
                Image(systemName: "xmark")
                    .uiFont(size: 9, weight: .semibold)
                    .foregroundColor(palette.textDim)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(palette.bgActive)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close Folder")
        }
    }

    /// Search field and the create actions.
    var toolbar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .uiFont(size: 11)
                .foregroundColor(palette.textDim)
            TextField(mode == .tree ? "Search the workspace..." : "Filter...", text: $searchText)
                .textFieldStyle(.plain)
                .uiFont(size: 11)
                .foregroundColor(palette.text)
            if !searchText.isEmpty {
                Button(action: { searchText = "" }) {
                    Image(systemName: "xmark.circle.fill").foregroundColor(palette.textDim)
                }.buttonStyle(.plain)
            }
            if let here = destination {
                // Create in the folder being browsed (Tree: the folder last clicked).
                Button { createNewFile(in: here) } label: {
                    Image(systemName: "doc.badge.plus").uiFont(size: 11).foregroundColor(palette.textDim)
                }
                .buttonStyle(.plain)
                .help("New file in \(here.lastPathComponent)")
                Button { createNewFolder(in: here) } label: {
                    Image(systemName: "folder.badge.plus").uiFont(size: 11).foregroundColor(palette.textDim)
                }
                .buttonStyle(.plain)
                .help("New folder in \(here.lastPathComponent)")
                Button { window?.presentGraphCreator(in: here) } label: {
                    Image(systemName: "point.3.connected.trianglepath.dotted").uiFont(size: 11).foregroundColor(palette.textDim)
                }
                .buttonStyle(.plain)
                .help("New graph diagram in \(here.lastPathComponent) (AI)")
            } else if projectRootURL != nil {
                // The Workspace level has no folder to create in: it is where folders are linked (DEC-009).
                Button { projectContext.chooseFoldersToLink() } label: {
                    Image(systemName: "link.badge.plus").uiFont(size: 11).foregroundColor(palette.textDim)
                }
                .buttonStyle(.plain)
                .help("Link a folder to this project")
            }
        }
        .padding(8)
        .background(palette.bgSidebar)
    }

    /// Pick a folder for this window. Local panel rather than the global
    /// `.showFolderPicker` notification, which every open window would answer.
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder to open in MarkView"
        if panel.runModal() == .OK, let url = panel.url {
            window?.openFolder(url)
        }
    }
}
