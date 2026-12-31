// The list of actions the welcome screen offers.
import AppKit
import XCTest

@testable import MarkView

/// Sections, order, tiles of tools and shortcuts.
enum WelcomeCatalogueChecks: WelcomeCheckGroup {
    private typealias Sections = [(section: WelcomeSection, actions: [WelcomeAction])]

    static func run() {
        let withGit = WelcomeCatalogue.project(isGitRepo: true), withoutGit = WelcomeCatalogue.project(isGitRepo: false)
        membership(withGit: withGit, withoutGit: withoutGit)
        order(withGit)
        toolTiles(withGit)
        let all = withGit.flatMap(\.actions) + WelcomeCatalogue.emptyWindow
        everyAction(all, start: withGit[0])
        shortcuts(all)
    }

    private static func membership(withGit: Sections, withoutGit: Sections) {
        let idsWith = withGit.flatMap { $0.actions.map(\.id) }, idsWithout = withoutGit.flatMap { $0.actions.map(\.id) }
        check(withGit.map(\.section) == WelcomeSection.allCases, "catalogue: Start, Explore and Build & Run, in that order")
        check(Set(idsWith).count == idsWith.count, "catalogue: no action twice")
        check(idsWith.contains(.tool(.git)) && !idsWithout.contains(.tool(.git)), "catalogue: Git only for a Git repository")
        check(Set(idsWith).subtracting(idsWithout) == [.tool(.git)], "catalogue: Git is the only difference")
        check(withGit.allSatisfy { !$0.actions.isEmpty }, "catalogue: no empty section")
        let expected: Set<WelcomeActionID> = [.terminal, .newFeature, .quickFeature, .newBug, .tool(.discussions), .tasks, .xray, .understand, .research, .search, .files, .openFile,
                                              .tool(.git), .tool(.deployments), .tool(.workflow), .tool(.qa), .tool(.uiStudio), .tool(.cockpit), .browser, .tool(.audit),
                                              .tool(.presentations), .tool(.aiUsage)]
        check(Set(idsWith) == expected, "catalogue: the tiles REQ-001 names, the Cockpit, the Audit, the Presentations and AI Usage", "\(Set(idsWith).symmetricDifference(expected))")
    }

    private static func order(_ withGit: Sections) {
        // The order the screen has always had, with the Cockpit after UI Studio.
        check(withGit[0].actions.map(\.id) == [.terminal, .newFeature, .quickFeature, .newBug, .tool(.discussions), .tasks], "catalogue: Start keeps its order")
        check(withGit[1].actions.map(\.id) == [.xray, .understand, .research, .search, .files, .openFile, .tool(.audit), .tool(.presentations), .tool(.aiUsage)],
              "catalogue: Explore keeps its order, with the Audit, the Presentations and AI Usage last")
        check(withGit[2].actions.map(\.id) == [.tool(.git), .tool(.deployments), .tool(.workflow), .tool(.qa), .tool(.uiStudio), .tool(.cockpit), .browser],
              "catalogue: Build & Run keeps its order, with the Cockpit after UI Studio")
        check(WelcomeCatalogue.emptyWindow.map(\.id) == [.openFolder, .openFile, .newProject], "catalogue: the window without a folder offers Open Folder, Open File, New Project")
    }

    private static func toolTiles(_ withGit: Sections) {
        // A tool's tile is its descriptor: the same title, the same icon as its toolbar button and tab, the same shortcut as its menu item.
        for tool in ToolRegistry.shared.welcomeTools {
            let tile = withGit.flatMap(\.actions).first { $0.id == .tool(tool.id) }
            check(tile?.title == tool.title && tile?.symbol == tool.icon && tile?.shortcut == tool.shortcut?.hint && tile?.hint == tool.welcome?.hint,
                  "catalogue: the tile of \(tool.title) is generated from its descriptor")
        }
    }

    private static func everyAction(_ all: [WelcomeAction], start: Sections.Element) {
        check(all.allSatisfy { !$0.title.isEmpty && !$0.hint.isEmpty && !$0.symbol.isEmpty }, "catalogue: every action has a title, a hint and an icon")
        check(all.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil }, "catalogue: every icon is a symbol this macOS has",
              all.filter { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) == nil }.map(\.symbol).joined(separator: ","))
        check(start.actions.first?.isProminent == true && Set(all.filter(\.isProminent).map(\.id)) == [.terminal, .openFolder], "catalogue: Open Terminal (and Open Folder, in its own window) stand out")
    }

    private static func shortcuts(_ all: [WelcomeAction]) {
        // A shortcut a tile shows must be one the app's menus really have: a tool's comes from the registry that generates its menu item.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let menus = (try? String(contentsOf: root.appendingPathComponent("MarkView/App/MarkViewApp.swift"), encoding: .utf8)) ?? ""
        let toolShortcuts = Set(ToolRegistry.shared.tools.compactMap { $0.shortcut?.hint })
        for action in all {
            guard let shortcut = action.shortcut, let key = shortcut.last else { continue }
            check(toolShortcuts.contains(shortcut) || menus.contains("keyboardShortcut(\"\(key.lowercased())\""), "catalogue: \(action.title) shows \(shortcut), which the menus have")
        }
    }
}
