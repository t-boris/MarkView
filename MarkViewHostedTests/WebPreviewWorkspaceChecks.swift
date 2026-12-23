// Workspaces and rspack (BUG-055).
import Foundation
import XCTest

@testable import MarkView

/// Workspace packages, their lockfiles and rspack dev servers (BUG-055).
@MainActor
struct WebPreviewWorkspaceChecks: WebPreviewChecking, WebPreviewFixtures {
    let report: WebPreviewReport
    let tmp: URL
    private var strike: String { "apps/strikedesk/app" }

    func run() {
        defer { try? fm.removeItem(at: tmp) }
        writePnpmFixtures()
        writeNpmFixtures()
        let workspaceTargets = WebAppPreview.targets(root: tmp)
        let labels = workspaceTargets.map(\.label)
        pnpmWorkspace(workspaceTargets, labels: labels)
        npmWorkspaces(workspaceTargets, labels: labels)
        lockfiles(workspaceTargets, labels: labels)
        devServerCommands()
        configFiles()
        yamlLists()
    }

    func writePnpmFixtures() {
        write("apps/bf-signal-worker/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
        write("apps/strikedesk/main.go", "package main")
        write("\(strike)/package.json", #"{"name":"strikedesk","private":true,"scripts":{"dev":"pnpm --filter @strikedesk/shell dev","build":"turbo build"},"dependencies":{"react":"19"},"devDependencies":{"concurrently":"9","turbo":"2"}}"#)
        write("\(strike)/pnpm-workspace.yaml", "packages:\n  - \"packages/*\"\n\nonlyBuiltDependencies:\n  - \"electron\"\n")
        write("\(strike)/pnpm-lock.yaml", "")
        write("\(strike)/packages/shell/package.json", #"{"name":"@strikedesk/shell","scripts":{"dev":"node dev.mjs","dev:old":"concurrently -k \"pnpm dev:renderer\" \"pnpm dev:electron\"","dev:renderer":"rspack serve -c rspack.renderer.config.ts","dev:electron":"wait-on http://localhost:3010 && electron .","build":"rspack build"},"devDependencies":{"electron":"35","@rspack/cli":"1"}}"#)
        write("\(strike)/packages/shell/rspack.renderer.config.ts", "export default { devServer: { port: 3010, hot: true } }")
        write("\(strike)/packages/shared/package.json", #"{"name":"@strikedesk/shared","scripts":{"build":"tsc","test":"vitest run"}}"#)
        write("\(strike)/packages/trading-core/package.json", #"{"name":"@strikedesk/trading-core","scripts":{"build":"tsc"}}"#)
    }

    func writeNpmFixtures() {
        // npm workspaces: an array with an exclusion, and the object form with a Vite app and an rsbuild app.
        write("tools/console/package.json", #"{"name":"console","private":true,"workspaces":["web/*","!web/legacy"]}"#)
        write("tools/console/web/admin/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
        write("tools/console/web/legacy/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"4"}}"#)
        write("tools/console/yarn.lock", "")
        write("tools/kit/package.json", #"{"private":true,"workspaces":{"packages":["ui/**"]}}"#)
        write("tools/kit/ui/docs/site/package.json", #"{"scripts":{"dev":"rsbuild dev --port 3400"},"devDependencies":{"@rsbuild/core":"1"}}"#)
        // Out of reach: a workspace declared more than workspaceDepth levels down, and packages inside node_modules.
        write("a/b/c/d/e/f/pnpm-workspace.yaml", "packages:\n  - 'pkgs/*'\n")
        write("a/b/c/d/e/f/pkgs/far/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
        write("\(strike)/node_modules/.pnpm/vite-app/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
    }

    func pnpmWorkspace(_ workspaceTargets: [WebAppTarget], labels: [String]) {
        let shell = workspaceTargets.first { $0.label == "\(strike)/packages/shell (web only)" }
        if let shell {
            // This fixture contains a workspace node_modules directory, so it must not be reinstalled.
            check("workspace dependencies are shared", WebAppPreview.missingDependencies(for: shell, root: tmp) == nil)
            let retry = WebAppPreview.missingDependencies(for: shell, root: tmp, retry: true)
            check("workspace install uses its lockfile directory", retry?.folder == tmp.appendingPathComponent(strike) && retry?.command == "pnpm install --frozen-lockfile")
        }
        check("Electron app in a workspace three levels down is found", shell != nil && shell?.isElectron == true, "\(labels)")
        check("its renderer script is used, with the package manager of the workspace root", shell?.command == "pnpm run dev:renderer", "\(String(describing: shell))")
        check("its port comes from the config file the script names", shell?.ports.first == 3010, "\(String(describing: shell?.ports))")
        check("the workspace root and its libraries are not apps", !labels.contains(strike) && !labels.contains { $0.hasSuffix("/shared") || $0.hasSuffix("/trading-core") }, "\(labels)")
        check("an app next to the workspace is still found once", labels.filter { $0 == "apps/bf-signal-worker" }.count == 1, "\(labels)")
    }

    func npmWorkspaces(_ workspaceTargets: [WebAppTarget], labels: [String]) {
        check("npm workspaces: a package is found, with the lockfile of its workspace root",
              workspaceTargets.first { $0.label == "tools/console/web/admin" }?.command == "yarn run dev", "\(labels)")
        check("npm workspaces: an excluded package is not", !labels.contains("tools/console/web/legacy"), "\(labels)")
        let rsbuildApp = workspaceTargets.first { $0.label == "tools/kit/ui/docs/site" }
        check("workspaces object form with ** and an rsbuild app", rsbuildApp?.ports.first == 3400 && rsbuildApp?.isElectron == false, "\(String(describing: rsbuildApp))")
        check("a workspace declared too deep is not searched", !labels.contains { $0.hasSuffix("/far") }, "\(labels)")
    }

    func lockfiles(_ workspaceTargets: [WebAppTarget], labels: [String]) {
        write("nested/pnpm-lock.yaml", "")
        write("nested/node_modules/placeholder", "")
        write("nested/app/package.json", #"{"scripts":{"dev":"next dev"},"dependencies":{"next":"15"}}"#)
        write("nested/app/package-lock.json", "{}")
        if let nested = WebAppPreview.targets(root: tmp).first(where: { $0.label == "nested/app" }) {
            check("a nested npm lockfile wins over a parent pnpm workspace", nested.command == "npm run dev")
            let install = WebAppPreview.missingDependencies(for: nested, root: tmp)
            check("a parent's unrelated node_modules does not hide a fresh locked app", install?.folder.standardizedFileURL.path == nested.folder.standardizedFileURL.path && install?.command == "npm ci --no-audit --no-fund")
        } else { check("a nested locked app is discovered", false) }
        check("node_modules never holds an app", !labels.contains { $0.contains("node_modules") }, "\(labels)")
        check("the closest lockfile wins, and none means npm", workspaceTargets.first { $0.label == "apps/bf-signal-worker" }?.command == "npm run dev")
    }

    func devServerCommands() {
        check("rspack and rsbuild dev servers serve the web only", WebAppPreview.servesWebOnly("rspack serve -c rspack.renderer.config.ts")
              && WebAppPreview.servesWebOnly("rspack dev") && WebAppPreview.servesWebOnly("rsbuild dev --open") && WebAppPreview.servesWebOnly("rspack-dev-server")
              && !WebAppPreview.servesWebOnly("rspack build -c rspack.main.config.ts") && !WebAppPreview.servesWebOnly("rsbuild build")
              && !WebAppPreview.servesWebOnly("rspack serve && electron ."))
    }

    func configFiles() {
        check("config file named by a script", WebAppPreview.configFiles(in: "rspack serve -c rspack.renderer.config.ts") == ["rspack.renderer.config.ts"]
              && WebAppPreview.configFiles(in: "webpack serve --config=web/x.js") == ["web/x.js"] && WebAppPreview.configFiles(in: "vite --port 4000").isEmpty
              && WebAppPreview.configFiles(in: "webpack serve --config ../../x.js").isEmpty, "\(WebAppPreview.configFiles(in: "webpack serve --config ../../x.js"))")
    }

    func yamlLists() {
        check("yaml list: block, inline, comments, other keys", WebAppPreview.yamlList(named: "packages", in: "# monorepo\npackages:\n  - 'apps/*'   # apps\n  - \"libs/**\"\noverrides:\n  - nope\n") == ["apps/*", "libs/**"]
              && WebAppPreview.yamlList(named: "packages", in: "packages: [\"a/*\", 'b']\n") == ["a/*", "b"]
              && WebAppPreview.yamlList(named: "packages", in: "packages:\n- a\n- b\nother: 1\n") == ["a", "b"]
              && WebAppPreview.yamlList(named: "packages", in: "name: x\n").isEmpty)
    }
}
