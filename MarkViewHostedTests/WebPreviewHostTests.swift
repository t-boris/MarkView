import AppKit
import Foundation
import WebKit
import XCTest
import MarkViewCore
@testable import MarkView

final class WebPreviewHostTests: XCTestCase {
    @MainActor func testWebPreview() throws {
        var failures = 0
        var checks = 0
        let oldCapture = BrowserSession.captureScriptURL
        let oldLauncher = WebAppPreview.webOnlyLauncher
        defer { BrowserSession.captureScriptURL = oldCapture; WebAppPreview.webOnlyLauncher = oldLauncher }
        func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
            checks += 1
            if !condition { failures += 1; print("FAIL \(name): \(detail())") }
        }
// MARK: Dev server output

let vite = "\u{1B}[32m\u{1B}[1mVITE\u{1B}[22m v5.0.0\u{1B}[39m  ready in 312 ms\n\n  \u{1B}[32m➜\u{1B}[39m  \u{1B}[1mLocal\u{1B}[22m:   \u{1B}[36mhttp://localhost:\u{1B}[1m5173\u{1B}[22m/\u{1B}[39m\n"
check("vite address through colour codes", WebAppPreview.firstLocalURL(in: vite)?.absoluteString == "http://localhost:5173/")
check("next address", WebAppPreview.firstLocalURL(in: "- ready started server on 0.0.0.0:3000, url: http://localhost:3000")?.absoluteString == "http://localhost:3000")
check("0.0.0.0 becomes localhost", WebAppPreview.firstLocalURL(in: "Listening on http://0.0.0.0:8000/.")?.absoluteString == "http://localhost:8000/")
check("127.0.0.1 kept", WebAppPreview.firstLocalURL(in: "Starting development server at http://127.0.0.1:8000/")?.absoluteString == "http://127.0.0.1:8000/")
check("remote address ignored", WebAppPreview.firstLocalURL(in: "see https://vitejs.dev/config") == nil)
check("angular", WebAppPreview.firstLocalURL(in: "** Angular Live Development Server is listening on localhost:4200, open your browser on http://localhost:4200/ **")?.absoluteString == "http://localhost:4200/")

// MARK: Ports

check("--port", WebAppPreview.explicitPorts(in: "vite --port 4000") == [4000])
check("-p and PORT=", WebAppPreview.explicitPorts(in: "PORT=3005 next dev -p 3006") == [3005, 3006])
check("--port=", WebAppPreview.explicitPorts(in: "astro dev --port=4555") == [4555])
check("config port", WebAppPreview.configPorts(in: "export default defineConfig({ server: { port: 5199 } })") == [5199])

// MARK: Discovery

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("markview-web-preview-\(UUID().uuidString)")
func write(_ path: String, _ text: String) {
    let url = tmp.appendingPathComponent(path)
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! text.write(to: url, atomically: true, encoding: .utf8)
}
write("package.json", #"{"name":"lib","scripts":{"build":"tsc","start":"node cli.js"},"dependencies":{"chalk":"5"}}"#)
write("apps/site/package.json", #"{"scripts":{"dev":"vite --port 4100"},"devDependencies":{"vite":"5"}}"#)
write("apps/site/pnpm-lock.yaml", "")
write("web/package.json", #"{"scripts":{"dev":"next dev"},"dependencies":{"next":"14","react":"18"}}"#)
write("web/vite.config.ts", "")
write("server/manage.py", "")
write("docs/notes/a.md", "# A")
write("notes-free/x.txt", "x")
let targets = WebAppPreview.targets(root: tmp)
check("library package skipped", !targets.contains { $0.folder.standardizedFileURL == tmp.standardizedFileURL }, "\(targets.map(\.label))")
let site = targets.first { $0.label == "apps/site" }
check("nested vite app", site?.command == "pnpm run dev" && site?.ports.first == 4100, "\(String(describing: site))")
let web = targets.first { $0.label == "web" }
check("next app", web?.command == "npm run dev" && web?.ports.contains(3000) == true, "\(String(describing: web))")
if let web {
    let fresh = WebAppPreview.missingDependencies(for: web, root: tmp)
    check("fresh app without lockfile installs without writing a lockfile", fresh?.folder == web.folder && fresh?.command.contains("--package-lock=false") == true)
    write("web/package-lock.json", "{}")
    check("npm lockfile selects npm ci", WebAppPreview.missingDependencies(for: web, root: tmp)?.command == "npm ci --no-audit --no-fund")
    try! fm.createDirectory(at: web.folder.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
    check("existing dependencies are left alone", WebAppPreview.missingDependencies(for: web, root: tmp) == nil)
    check("failed install can be retried", WebAppPreview.missingDependencies(for: web, root: tmp, retry: true)?.command == "npm ci --no-audit --no-fund")
}
check("django app", targets.contains { $0.label == "server" && $0.command.contains("manage.py runserver") })

// Other servers and explicit commands
write("python-fast/main.py", "from fastapi import FastAPI\napp = FastAPI()\n")
write("python-flask/app.py", "from flask import Flask\napp = Flask(__name__)\n")
write("python-library/main.py", "from fastapi import FastAPI\ndef make_app():\n    app = FastAPI()\n    return app\n")
write("python-starlette/app.py", "from starlette.applications import Starlette\napp: Starlette = Starlette()\n")
write("custom-dynamic/.markview/preview.json", #"{"command":"my-server","ports":[],"reuseRunningServer":false}"#)
write("laravel/artisan", "#!/usr/bin/env php\n")
write("dotnet/My App.csproj", #"<Project Sdk="Microsoft.NET.Sdk.Web"></Project>"#)
write("dotnet-ambiguous/a.csproj", #"<Project Sdk="Microsoft.NET.Sdk.Web"></Project>"#)
write("dotnet-ambiguous/b.csproj", #"<Project Sdk="Microsoft.NET.Sdk.Web"></Project>"#)
write("custom/.markview/preview.json", #"{"command":"go run ./cmd/web --port 4322","ports":[4322]}"#)
write("custom/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
write("invalid/.markview/preview.json", #"{"command":"echo test","ports":[0,70000]}"#)
write("custom-port/.markview/preview.json", #"{"command":"PORT=4324 node server/dev.js","port":4324}"#)
write("custom-both/.markview/preview.json", #"{"command":"node server.js","port":4325,"ports":[4326,4325]}"#)
write("titanium/pyproject.toml", "[project]\nname = \"titanium-color-engraving-platform\"\n")
write("titanium/.venv/bin/titanium-platform", "#!/bin/sh\n")
try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.appendingPathComponent("titanium/.venv/bin/titanium-platform").path)
let other = WebAppPreview.targets(root: tmp)
check("FastAPI is started with uvicorn", other.first { $0.label == "python-fast" }?.command == "python3 -m uvicorn main:app --host 127.0.0.1 --port 8000")
check("Starlette is started with uvicorn", other.first { $0.label == "python-starlette" }?.command.contains("-m uvicorn app:app") == true)
check("a custom dynamic server is started without reusing a port", other.first { $0.label == "custom-dynamic" }?.reuseRunningServer == false && other.first { $0.label == "custom-dynamic" }?.ports == [])
check("Flask is started with its CLI", other.first { $0.label == "python-flask" }?.command == "python3 -m flask --app app run --host 127.0.0.1 --port 5000")
check("a factory is not guessed", !other.contains { $0.label == "python-library" })
check("ASP.NET Web SDK starts its single project on loopback", other.first { $0.label == "dotnet" }?.command == "dotnet run --project 'My App.csproj' --no-launch-profile --urls http://127.0.0.1:5000")
check("multiple ASP.NET web projects need configuration", !other.contains { $0.label == "dotnet-ambiguous" })
check("Laravel is started on loopback", other.first { $0.label == "laravel" }?.command == "php artisan serve --host=127.0.0.1 --port=8000")
check("explicit command takes precedence", other.first { $0.label == "custom" }?.command == "go run ./cmd/web --port 4322" && other.first { $0.label == "custom" }?.ports == [4322])
check("invalid explicit ports are rejected", !other.contains { $0.label == "invalid" })
check("BUG-155 a single \"port\" is read", other.first { $0.label == "custom-port" }?.ports == [4324] && other.first { $0.label == "custom-port" }?.command == "PORT=4324 node server/dev.js")
check("BUG-155 \"port\" and \"ports\" together are both used", other.first { $0.label == "custom-both" }?.ports == [4325, 4326])
func problem(_ name: String, _ config: String?) -> String? {
    if let config { write(name + "/.markview/preview.json", config) } else { try? fm.createDirectory(at: tmp.appendingPathComponent(name), withIntermediateDirectories: true) }
    return WebAppPreview.configurationProblem(root: tmp.appendingPathComponent(name))?.reason
}
check("BUG-155 no preview.json is no problem", problem("problem-none", nil) == nil)
check("BUG-155 a usable preview.json is no problem", problem("problem-fine", #"{"command":"node a.js","port":3000}"#) == nil)
check("BUG-155 a preview.json that is not JSON", problem("problem-json", "command: node a.js") == "it is not a JSON object")
check("BUG-155 a preview.json without a command", problem("problem-command", #"{"port":3000}"#) == "it has no \"command\"")
check("BUG-155 a preview.json without a port", problem("problem-port", #"{"command":"node a.js"}"#) == "it has no \"port\"")
check("BUG-155 a port written as text", problem("problem-text", #"{"command":"node a.js","port":"3000"}"#) == "its \"port\" is not a number")
check("BUG-155 ports outside the range", problem("problem-range", #"{"command":"echo test","ports":[0,70000]}"#) == "a port is outside 1-65535")
let titanium = other.first { $0.label == "titanium" }
check("Titanium uses a separate data directory and an ephemeral port", titanium?.command == "./.venv/bin/titanium-platform --data-dir .dde/studio/titanium-data --port 0" && titanium?.ports == [] && titanium?.reuseRunningServer == false && titanium?.usesIsolatedBackend == true)
check("JSON ready line identifies ephemeral port", WebAppPreview.firstLocalURL(in: "starting\n{\"ready\":true,\"port\":43210,\"pid\":123}\n")?.absoluteString == "http://127.0.0.1:43210/")
check("incomplete and false ready lines ignored", WebAppPreview.firstLocalURL(in: "{\"ready\":false,\"port\":43210}\n{\"ready\":true,\"port\":0}") == nil)

// MARK: Electron apps run as web only

WebAppPreview.webOnlyLauncher = URL(fileURLWithPath: "/Applications/Mark View.app/Contents/Resources/Editor/js/markview-web-only.mjs")
write("desk-ev/package.json", #"{"scripts":{"dev":"electron-vite dev","start":"electron-vite preview","typecheck:web":"tsc --noEmit"},"devDependencies":{"electron":"31","electron-vite":"2","vite":"5"}}"#)
write("desk-ev/electron.vite.config.ts", "export default { renderer: { server: { port: 5300 } } }")
write("desk-script/package.json", #"{"scripts":{"dev":"concurrently \"vite\" \"wait-on tcp:5173 && electron .\"","dev:renderer":"vite --port 4300"},"devDependencies":{"electron":"31","vite":"5"}}"#)
write("desk-vpe/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"electron":"31","vite":"5","vite-plugin-electron":"0.28"}}"#)
write("desk-vpe/vite.config.ts", "export default {}")
write("desk-forge/package.json", #"{"scripts":{"start":"electron-forge start"},"devDependencies":{"electron":"31","@electron-forge/cli":"7"}}"#)
write("desk-forge/vite.renderer.config.mts", "export default {}")
write("desk-none/package.json", #"{"scripts":{"start":"electron ."},"devDependencies":{"electron":"31"}}"#)
let electronTargets = WebAppPreview.targets(root: tmp)
let ev = electronTargets.first { $0.label.hasPrefix("desk-ev") }
check("electron-vite: renderer through the launcher, quoted", ev?.command == "node '/Applications/Mark View.app/Contents/Resources/Editor/js/markview-web-only.mjs' electron-vite" && ev?.isElectron == true && ev?.label == "desk-ev (web only)" && ev?.ports.first == 5300, "\(String(describing: ev))")
let scripted = electronTargets.first { $0.label.hasPrefix("desk-script") }
check("a web-only script is used as is", scripted?.command == "npm run dev:renderer" && scripted?.ports.first == 4300 && scripted?.isElectron == true, "\(String(describing: scripted))")
let vpe = electronTargets.first { $0.label.hasPrefix("desk-vpe") }
check("vite-plugin-electron: its Vite config without Electron", vpe?.command.hasSuffix("markview-web-only.mjs' vite vite.config.ts") == true, "\(String(describing: vpe))")
let forge = electronTargets.first { $0.label.hasPrefix("desk-forge") }
check("Forge: the renderer config", forge?.command.hasSuffix(" vite vite.renderer.config.mts") == true, "\(String(describing: forge))")
check("Electron without a web part is not offered", !electronTargets.contains { $0.label.hasPrefix("desk-none") })
check("Electron commands never run Electron", electronTargets.filter(\.isElectron).allSatisfy { !$0.command.contains("electron-vite dev") && !$0.command.contains("electron .") })
check("web-only scripts", WebAppPreview.servesWebOnly("vite") && WebAppPreview.servesWebOnly("vite --port 3000") && WebAppPreview.servesWebOnly("cross-env NODE_ENV=development webpack serve --config x.js")
      && !WebAppPreview.servesWebOnly("vite build") && !WebAppPreview.servesWebOnly("electron-vite dev") && !WebAppPreview.servesWebOnly("wait-on tcp:3000 && electron .")
      && !WebAppPreview.servesWebOnly("tsc --noEmit -p tsconfig.web.json"))
check("shell quoting", WebAppPreview.shellQuoted("dev:web") == "dev:web" && WebAppPreview.shellQuoted("it's") == "'it'\\''s'")

// MARK: Workspaces and rspack (BUG-055)

// The layout of StrikeDesk in broker-fabric: a Go service next to a pnpm workspace three levels down, whose shell package is an
// Electron app with an rspack renderer; the lockfile sits in the workspace root.
let tmpWorkspace = fm.temporaryDirectory.appendingPathComponent("markview-web-workspace-\(UUID().uuidString)")
func writeWorkspace(_ path: String, _ text: String) {
    let url = tmpWorkspace.appendingPathComponent(path)
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! text.write(to: url, atomically: true, encoding: .utf8)
}
let strike = "apps/strikedesk/app"
writeWorkspace("apps/bf-signal-worker/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
writeWorkspace("apps/strikedesk/main.go", "package main")
writeWorkspace("\(strike)/package.json", #"{"name":"strikedesk","private":true,"scripts":{"dev":"pnpm --filter @strikedesk/shell dev","build":"turbo build"},"dependencies":{"react":"19"},"devDependencies":{"concurrently":"9","turbo":"2"}}"#)
writeWorkspace("\(strike)/pnpm-workspace.yaml", "packages:\n  - \"packages/*\"\n\nonlyBuiltDependencies:\n  - \"electron\"\n")
writeWorkspace("\(strike)/pnpm-lock.yaml", "")
writeWorkspace("\(strike)/packages/shell/package.json", #"{"name":"@strikedesk/shell","scripts":{"dev":"node dev.mjs","dev:old":"concurrently -k \"pnpm dev:renderer\" \"pnpm dev:electron\"","dev:renderer":"rspack serve -c rspack.renderer.config.ts","dev:electron":"wait-on http://localhost:3010 && electron .","build":"rspack build"},"devDependencies":{"electron":"35","@rspack/cli":"1"}}"#)
writeWorkspace("\(strike)/packages/shell/rspack.renderer.config.ts", "export default { devServer: { port: 3010, hot: true } }")
writeWorkspace("\(strike)/packages/shared/package.json", #"{"name":"@strikedesk/shared","scripts":{"build":"tsc","test":"vitest run"}}"#)
writeWorkspace("\(strike)/packages/trading-core/package.json", #"{"name":"@strikedesk/trading-core","scripts":{"build":"tsc"}}"#)
// npm workspaces: an array with an exclusion, and the object form with a Vite app and an rsbuild app.
writeWorkspace("tools/console/package.json", #"{"name":"console","private":true,"workspaces":["web/*","!web/legacy"]}"#)
writeWorkspace("tools/console/web/admin/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
writeWorkspace("tools/console/web/legacy/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"4"}}"#)
writeWorkspace("tools/console/yarn.lock", "")
writeWorkspace("tools/kit/package.json", #"{"private":true,"workspaces":{"packages":["ui/**"]}}"#)
writeWorkspace("tools/kit/ui/docs/site/package.json", #"{"scripts":{"dev":"rsbuild dev --port 3400"},"devDependencies":{"@rsbuild/core":"1"}}"#)
// Out of reach: a workspace declared more than workspaceDepth levels down, and packages inside node_modules.
writeWorkspace("a/b/c/d/e/f/pnpm-workspace.yaml", "packages:\n  - 'pkgs/*'\n")
writeWorkspace("a/b/c/d/e/f/pkgs/far/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
writeWorkspace("\(strike)/node_modules/.pnpm/vite-app/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
let workspaceTargets = WebAppPreview.targets(root: tmpWorkspace)
let labels = workspaceTargets.map(\.label)
let shell = workspaceTargets.first { $0.label == "\(strike)/packages/shell (web only)" }
if let shell {
    // This fixture contains a workspace node_modules directory, so it must not be reinstalled.
    check("workspace dependencies are shared", WebAppPreview.missingDependencies(for: shell, root: tmpWorkspace) == nil)
    let retry = WebAppPreview.missingDependencies(for: shell, root: tmpWorkspace, retry: true)
    check("workspace install uses its lockfile directory", retry?.folder == tmpWorkspace.appendingPathComponent(strike) && retry?.command == "pnpm install --frozen-lockfile")
}
check("Electron app in a workspace three levels down is found", shell != nil && shell?.isElectron == true, "\(labels)")
check("its renderer script is used, with the package manager of the workspace root", shell?.command == "pnpm run dev:renderer", "\(String(describing: shell))")
check("its port comes from the config file the script names", shell?.ports.first == 3010, "\(String(describing: shell?.ports))")
check("the workspace root and its libraries are not apps", !labels.contains(strike) && !labels.contains { $0.hasSuffix("/shared") || $0.hasSuffix("/trading-core") }, "\(labels)")
check("an app next to the workspace is still found once", labels.filter { $0 == "apps/bf-signal-worker" }.count == 1, "\(labels)")
check("npm workspaces: a package is found, with the lockfile of its workspace root",
      workspaceTargets.first { $0.label == "tools/console/web/admin" }?.command == "yarn run dev", "\(labels)")
check("npm workspaces: an excluded package is not", !labels.contains("tools/console/web/legacy"), "\(labels)")
let rsbuildApp = workspaceTargets.first { $0.label == "tools/kit/ui/docs/site" }
check("workspaces object form with ** and an rsbuild app", rsbuildApp?.ports.first == 3400 && rsbuildApp?.isElectron == false, "\(String(describing: rsbuildApp))")
check("a workspace declared too deep is not searched", !labels.contains { $0.hasSuffix("/far") }, "\(labels)")
writeWorkspace("nested/pnpm-lock.yaml", "")
writeWorkspace("nested/node_modules/placeholder", "")
writeWorkspace("nested/app/package.json", #"{"scripts":{"dev":"next dev"},"dependencies":{"next":"15"}}"#)
writeWorkspace("nested/app/package-lock.json", "{}")
if let nested = WebAppPreview.targets(root: tmpWorkspace).first(where: { $0.label == "nested/app" }) {
    check("a nested npm lockfile wins over a parent pnpm workspace", nested.command == "npm run dev")
    let install = WebAppPreview.missingDependencies(for: nested, root: tmpWorkspace)
    check("a parent's unrelated node_modules does not hide a fresh locked app", install?.folder.standardizedFileURL.path == nested.folder.standardizedFileURL.path && install?.command == "npm ci --no-audit --no-fund")
} else { check("a nested locked app is discovered", false) }
check("node_modules never holds an app", !labels.contains { $0.contains("node_modules") }, "\(labels)")
check("the closest lockfile wins, and none means npm", workspaceTargets.first { $0.label == "apps/bf-signal-worker" }?.command == "npm run dev")
check("rspack and rsbuild dev servers serve the web only", WebAppPreview.servesWebOnly("rspack serve -c rspack.renderer.config.ts")
      && WebAppPreview.servesWebOnly("rspack dev") && WebAppPreview.servesWebOnly("rsbuild dev --open") && WebAppPreview.servesWebOnly("rspack-dev-server")
      && !WebAppPreview.servesWebOnly("rspack build -c rspack.main.config.ts") && !WebAppPreview.servesWebOnly("rsbuild build")
      && !WebAppPreview.servesWebOnly("rspack serve && electron ."))
check("config file named by a script", WebAppPreview.configFiles(in: "rspack serve -c rspack.renderer.config.ts") == ["rspack.renderer.config.ts"]
      && WebAppPreview.configFiles(in: "webpack serve --config=web/x.js") == ["web/x.js"] && WebAppPreview.configFiles(in: "vite --port 4000").isEmpty
      && WebAppPreview.configFiles(in: "webpack serve --config ../../x.js").isEmpty, "\(WebAppPreview.configFiles(in: "webpack serve --config ../../x.js"))")
check("yaml list: block, inline, comments, other keys", WebAppPreview.yamlList(named: "packages", in: "# monorepo\npackages:\n  - 'apps/*'   # apps\n  - \"libs/**\"\noverrides:\n  - nope\n") == ["apps/*", "libs/**"]
      && WebAppPreview.yamlList(named: "packages", in: "packages: [\"a/*\", 'b']\n") == ["a/*", "b"]
      && WebAppPreview.yamlList(named: "packages", in: "packages:\n- a\n- b\nother: 1\n") == ["a", "b"]
      && WebAppPreview.yamlList(named: "packages", in: "name: x\n").isEmpty)
try? fm.removeItem(at: tmpWorkspace)

// MARK: Web clip

let folders = WebClip.suggestedFolders(root: tmp)
check("research first", folders.first == "docs/research", "\(folders)")
check("existing docs/notes offered", folders.contains("docs/notes"), "\(folders)")
check("folder without Markdown not offered", !folders.contains("notes-free"), "\(folders)")
check("file name", WebClip.fileName(title: "Vite: Getting Started!", url: nil, date: "2026-10-01") == "2026-10-01-vite-getting-started.md")
check("file name from host", WebClip.fileName(title: "", url: URL(string: "http://localhost:5173/"), date: "2026-10-01") == "2026-10-01-localhost.md")
check("sanitized name", WebClip.sanitizedName("../a/b") == "-a-b.md" && WebClip.sanitizedName("  ") == nil && WebClip.sanitizedName("x.md") == "x.md")
check("sanitized pdf name", WebClip.sanitizedName("x", ext: "pdf") == "x.pdf" && WebClip.sanitizedName("x.PDF", ext: "pdf") == "x.PDF"
      && WebClip.sanitizedName("x.md", ext: "pdf") == "x.md.pdf" && WebClip.sanitizedName("x.pdf") == "x.pdf.md")
check("pdf file name", WebClip.fileName(title: "My Page", url: nil, date: "2026-10-11", ext: "pdf") == "2026-10-11-my-page.pdf")
let taken: Set<String> = ["a.md", "a-2.md"]
check("free name", WebClip.freeURL(in: tmp, name: "a.md") { taken.contains($0.lastPathComponent) }.lastPathComponent == "a-3.md")
check("inside project", WebClip.isInside(tmp.appendingPathComponent("docs"), root: tmp) && !WebClip.isInside(tmp.deletingLastPathComponent(), root: tmp))
let capture = PageCapture(title: "Guide", url: URL(string: "https://example.com/guide"), markdown: "Some **text**.", hasSelection: true)
let doc = WebClip.document(capture, mode: .selection, title: "Guide", date: "2026-10-01")
check("clip front matter", doc.hasPrefix("---\n") && doc.contains("source: https://example.com/guide") && doc.contains("type: web-clip"), doc)
check("excerpt gets a title and source", doc.contains("# Guide\n\n> Excerpt — [example.com](https://example.com/guide)\n\nSome **text**."), doc)

// MARK: Address field

check("localhost over http", BrowserAddress.url(from: "localhost:5173")?.absoluteString == "http://localhost:5173")
check("host over https", BrowserAddress.url(from: "example.com/docs")?.absoluteString == "https://example.com/docs")
check("full url kept", BrowserAddress.url(from: "http://192.168.1.4:8080/x")?.absoluteString == "http://192.168.1.4:8080/x")
check("words search", BrowserAddress.url(from: "swift concurrency")?.host == "duckduckgo.com")
check("private address is local", BrowserAddress.isLocal("10.0.0.5") && BrowserAddress.isLocal("172.20.1.1") && !BrowserAddress.isLocal("8.8.8.8"))

// MARK: Camera and microphone (BUG-158)

check("a page on screen is asked about camera and microphone", BrowserSession.mediaCaptureDecision(automating: false, onScreen: true) == .prompt)
check("a page an agent drives is refused the camera", BrowserSession.mediaCaptureDecision(automating: true, onScreen: true) == .deny)
check("a page that is not on screen is refused the camera", BrowserSession.mediaCaptureDecision(automating: false, onScreen: false) == .deny)

try? fm.removeItem(at: tmp)
// MARK: Terminal browser bridge

check("request parsed", TerminalBrowserBridge.parse("7C9A1E2B-0000-4000-8000-000000000001\nhttp://localhost:5173/\n")?.url.absoluteString == "http://localhost:5173/")
check("other schemes refused", TerminalBrowserBridge.parse("x\njavascript:alert(1)") == nil
      && TerminalBrowserBridge.parse("x\nnotes.md") == nil && TerminalBrowserBridge.parse("x\n") == nil)
check("file URL parsed as a file", TerminalBrowserBridge.parse("x\nfile:///tmp/a%20b/../r.md\n")?.url.path == "/tmp/r.md")
check("absolute path parsed as a file", TerminalBrowserBridge.parse("x\n/tmp/report.html\n")?.url.isFileURL == true)

let routes = fm.temporaryDirectory.appendingPathComponent("markview-routes-\(UUID().uuidString)")
try! fm.createDirectory(at: routes, withIntermediateDirectories: true)
for name in ["page.html", "notes.md", "data.json", "photo.png", "book.pdf", "tool.bin"] {
    try! "x".write(to: routes.appendingPathComponent(name), atomically: true, encoding: .utf8)
}
check("HTML opens in the browser tab", TerminalBrowserBridge.destination(of: routes.appendingPathComponent("page.html")) == .browserTab)
check("documents open in the editor", ["notes.md", "data.json", "photo.png"].allSatisfy {
    TerminalBrowserBridge.destination(of: routes.appendingPathComponent($0)) == .editor })
check("PDF and unknown regular files open in the editor", ["book.pdf", "tool.bin"].allSatisfy {
    TerminalBrowserBridge.destination(of: routes.appendingPathComponent($0)) == .editor })
check("folders and missing paths go to macOS", ["missing.md", ""].allSatisfy {
    TerminalBrowserBridge.destination(of: routes.appendingPathComponent($0)) == .system })
try? fm.removeItem(at: routes)

func run(_ arguments: [String], environment: [String: String]) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: arguments[0])
    process.arguments = Array(arguments.dropFirst())
    process.environment = environment
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

let bridge = fm.temporaryDirectory.appendingPathComponent("markview-bridge-\(UUID().uuidString)")
let bin = bridge.appendingPathComponent("bin"), zdot = bridge.appendingPathComponent("zsh")
let spool = bridge.appendingPathComponent("spool"), home = bridge.appendingPathComponent("home")
for folder in [bin, zdot, spool, home] { try! fm.createDirectory(at: folder, withIntermediateDirectories: true) }
MainActor.assumeIsolated {
    try! TerminalBrowserBridge.Scripts.browser.write(to: bin.appendingPathComponent("markview-browser"), atomically: true, encoding: .utf8)
    try! TerminalBrowserBridge.Scripts.open.write(to: bin.appendingPathComponent("open"), atomically: true, encoding: .utf8)
    for (name, text) in TerminalBrowserBridge.Scripts.zshFiles {
        try! text.write(to: zdot.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}
for name in ["markview-browser", "open"] {
    try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bin.appendingPathComponent(name).path)
}
// The user's startup files put the system folders first, as path_helper does.
try! "export PATH=/usr/bin:/bin:$PATH\nexport MV_USER_RC=1\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
try! "export PATH=/usr/bin:$PATH\n".write(to: home.appendingPathComponent(".zprofile"), atomically: true, encoding: .utf8)
let env = ["HOME": home.path, "PATH": bin.path + ":/usr/bin:/bin", "ZDOTDIR": zdot.path, "MARKVIEW_BIN": bin.path,
           "MARKVIEW_BROWSER_SPOOL": spool.path, "MARKVIEW_TERMINAL_ID": "7C9A1E2B-0000-4000-8000-000000000001",
           "BROWSER": bin.appendingPathComponent("markview-browser").path, "TERM": "dumb"]
let shellOut = run(["/bin/zsh", "-l", "-i", "-c", "echo \"open=$(command -v open) rc=$MV_USER_RC zdotdir=${ZDOTDIR-unset}\"; open http://localhost:4321/x"], environment: env)
check("wrapper first after the user's rc files", shellOut.contains("open=\(bin.path)/open"), shellOut)
check("user's .zshrc ran", shellOut.contains("rc=1"), shellOut)
check("ZDOTDIR restored for child shells", shellOut.contains("zdotdir=unset"), shellOut)
let requests = (try? fm.contentsOfDirectory(atPath: spool.path)) ?? []
let request = requests.first.flatMap { try? String(contentsOf: spool.appendingPathComponent($0), encoding: .utf8) } ?? ""
check("open URL dropped one request", requests.count == 1 && requests[0].hasSuffix(".url") && request.hasSuffix("http://localhost:4321/x\n"), "\(requests) \(request)")
let passOut = run([bin.appendingPathComponent("open").path, "-R", "/nonexistent-markview-path"], environment: env)
check("other uses go to /usr/bin/open", passOut.contains("does not exist") || passOut.contains("nonexistent"), passOut)
let missingOut = run([bin.appendingPathComponent("open").path, "/nonexistent-markview-notes.md"], environment: env)
check("a missing file goes to /usr/bin/open", missingOut.contains("does not exist") || missingOut.contains("nonexistent"), missingOut)
for name in (try? fm.contentsOfDirectory(atPath: spool.path)) ?? [] { try? fm.removeItem(at: spool.appendingPathComponent(name)) }
try! "# n".write(to: home.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
_ = run(["/bin/zsh", "-l", "-i", "-c", "cd \"$HOME\" && open notes.md"], environment: env)
let fileRequests = (try? fm.contentsOfDirectory(atPath: spool.path)) ?? []
let fileRequest = fileRequests.first.flatMap { try? String(contentsOf: spool.appendingPathComponent($0), encoding: .utf8) } ?? ""
let parsedFile = TerminalBrowserBridge.parse(fileRequest)?.url
check("open FILE drops a request with its absolute path", fileRequests.count == 1
      && parsedFile?.standardizedFileURL.resolvingSymlinksInPath().path == home.appendingPathComponent("notes.md").resolvingSymlinksInPath().path,
      "\(fileRequests) \(fileRequest)")
try? fm.removeItem(at: bridge)


// MARK: Probing a real server

func openListeningSocket() -> (fd: Int32, port: Int) {
    let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
    var reuse: Int32 = 1
    _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    _ = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    _ = Darwin.listen(fd, 8)
    var bound = sockaddr_in()
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &bound) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &len) }
    }
    return (fd, Int(UInt16(bigEndian: bound.sin_port)))
}

let (closedFD, closedPort) = openListeningSocket()
Darwin.close(closedFD)

let (serverFD, port) = openListeningSocket()
DispatchQueue.global(qos: .userInitiated).async {
    let response = Array("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok".utf8)
    while true {
        let client = Darwin.accept(serverFD, nil, nil)
        guard client >= 0 else { break }
        var buf = [UInt8](repeating: 0, count: 1024)
        _ = Darwin.read(client, &buf, buf.count)
        _ = response.withUnsafeBytes { raw in Darwin.write(client, raw.baseAddress!, raw.count) }
        Darwin.close(client)
    }
}
var probed: URL?
var probeDone = false
var deadPort: URL?
Task {
    probed = await WebAppPreview.firstAnswering([closedPort, port])
    deadPort = await WebAppPreview.firstAnswering([closedPort])
    probeDone = true
}
let probeEnd = Date().addingTimeInterval(20)
while !probeDone && Date() < probeEnd { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
Darwin.close(serverFD)
check("answering port found", probed?.absoluteString == "http://localhost:\(port)/", "\(String(describing: probed))")
check("silent port not reported", probeDone && deadPort == nil)

// BUG-076: a server that accepts connections but takes long to render a page is listening, though it does not answer a GET in
// time; nothing listens on a closed port.
let (slowFD, slowPort) = openListeningSocket()
var listening: URL?
var slowAnswering: URL?
var closedListening: URL?
var listenDone = false
Task {
    listening = await WebAppPreview.firstListening([closedPort, slowPort])
    slowAnswering = await WebAppPreview.firstAnswering([slowPort], timeout: 0.8)
    closedListening = await WebAppPreview.firstListening([closedPort])
    listenDone = true
}
let listenEnd = Date().addingTimeInterval(20)
while !listenDone && Date() < listenEnd { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
Darwin.close(slowFD)
check("BUG-076 a slow server is found listening", listening?.absoluteString == "http://localhost:\(slowPort)/", "\(String(describing: listening))")
check("BUG-076 the same server does not answer a GET within the probe's time", listenDone && slowAnswering == nil)
check("BUG-076 a closed port is not listening", listenDone && closedListening == nil)

// MARK: Converter in WebKit

func spin(until done: () -> Bool, timeout: TimeInterval = 15) {
    let end = Date().addingTimeInterval(timeout)
    while !done() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
}

let html = """
<html><head><title>Sample Page</title></head><body>
<nav><a href="/">Home</a> <a href="/blog">Blog</a></nav>
<header><h1>Site name</h1></header>
<article>
<h1>Main title</h1>
<p>Intro with <strong>bold</strong>, <em>italic</em>, <code>x = 1</code> and a <a href="/docs/a b">link</a>.</p>
<h2>List</h2>
<ul><li>One</li><li>Two<ul><li>Two A</li></ul></li><li><input type="checkbox" checked> Done</li></ul>
<ol start="3"><li>Third</li><li>Fourth</li></ol>
<pre><code class="language-swift">let a = 1
print(a)</code></pre>
<blockquote><p>Quoted line</p></blockquote>
<table><tr><th>Name</th><th>Value</th></tr><tr><td>a|b</td><td>2</td></tr></table>
<p id="sel">Selected <b>words</b> here.</p>
<img src="/img/logo.png" alt="Logo">
<div style="display:none">hidden text</div>
<script>var secret = 1;</script>
</article>
<footer>Copyright</footer>
</body></html>
"""

MainActor.assumeIsolated {
    BrowserSession.captureScriptURL = Bundle.main.url(forResource: "markview-page-markdown", withExtension: "js", subdirectory: "Editor/js")
    let prompts = ScriptedPrompts()
    let session = BrowserSession(url: nil, prompts: prompts)
    _ = session.webView.perform(NSSelectorFromString("saveSelection"))
    check("selection save reaches its browser session", session.saveRequest == .selection)
    session.saveRequest = nil
    _ = session.webView.perform(NSSelectorFromString("savePageAsPDF"))
    check("PDF save reaches its browser session", session.saveRequest == .page && session.saveFormat == .pdf)
    session.saveRequest = nil
    session.saveFormat = .markdown
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { session.close(); window.close() }
    window.contentView = session.webView
    session.webView.loadHTMLString(html, baseURL: URL(string: "https://example.com/post/")!)
    spin(until: { !session.webView.isLoading && session.title == "Sample Page" })

    @MainActor func capture(_ mode: PageCapture.Mode) -> PageCapture? {
        var result: PageCapture?
        var done = false
        Task { @MainActor in
            result = try? await session.capture(mode)
            done = true
        }
        spin(until: { done })
        return result
    }

    guard let page = capture(.page) else { check("page captured", false); return }
    let md = page.markdown
    check("page title", page.title == "Sample Page")
    check("article chosen, chrome dropped", md.hasPrefix("# Main title") && !md.contains("Home") && !md.contains("Copyright") && !md.contains("Site name"), md)
    check("inline marks", md.contains("Intro with **bold**, *italic*, `x = 1` and a [link](https://example.com/docs/a%20b)."), md)
    check("nested list", md.contains("- One\n- Two\n  - Two A\n- [x] Done"), md)
    check("ordered list start", md.contains("3. Third\n4. Fourth"), md)
    check("fenced code with language", md.contains("```swift\nlet a = 1\nprint(a)\n```"), md)
    check("blockquote", md.contains("> Quoted line"), md)
    check("table", md.contains("| Name | Value |\n| --- | --- |\n| a\\|b | 2 |"), md)
    check("image absolute", md.contains("![Logo](https://example.com/img/logo.png)"), md)
    check("hidden and script dropped", !md.contains("hidden text") && !md.contains("secret"), md)

    var selected = false
    session.webView.evaluateJavaScript("""
        var r = document.createRange(); r.selectNodeContents(document.getElementById('sel'));
        var s = getSelection(); s.removeAllRanges(); s.addRange(r); true
        """) { _, _ in selected = true }
    spin(until: { selected })
    let excerpt = capture(.selection)
    check("selection", excerpt?.hasSelection == true && excerpt?.markdown == "Selected **words** here.", excerpt?.markdown ?? "nil")
    // The page cannot reach the converter: it lives in the client content world.
    var pageSees: Any?
    var asked = false
    session.webView.evaluateJavaScript("typeof window.markviewPageMarkdown") { value, _ in pageSees = value; asked = true }
    spin(until: { asked })
    check("isolated from the page", (pageSees as? String) == "undefined", "\(String(describing: pageSees))")

    // The page's own alert and confirm reach the person through the prompter the tab was given (AR-22), under the page's host.
    @MainActor func pageAnswer(_ script: String) -> Any? {
        var value: Any?
        var answered = false
        session.webView.evaluateJavaScript(script) { result, _ in value = result; answered = true }
        spin(until: { answered })
        return value
    }
    prompts.script = [.press("OK")]
    let accepted = pageAnswer("confirm('Delete the draft?')") as? Bool
    check("page confirm: OK answers true", accepted == true, "\(String(describing: accepted))")
    check("page confirm: asked under the page's host, with its text and OK first",
          prompts.asked.last == UserPrompt(title: "example.com", detail: "Delete the draft?", buttons: ["OK", "Cancel"]),
          "\(String(describing: prompts.asked.last))")
    prompts.script = [.press("Cancel")]
    let declined = pageAnswer("confirm('Delete the draft?')") as? Bool
    check("page confirm: Cancel answers false", declined == false, "\(String(describing: declined))")
    prompts.script = [.dismiss]
    let unanswered = pageAnswer("confirm('Delete the draft?')") as? Bool
    check("page confirm: no answer is a refusal, and the page is not left waiting", unanswered == false, "\(String(describing: unanswered))")
    prompts.script = [.press("OK")]
    _ = pageAnswer("alert('Saved'); 1")
    check("page alert: shown as a notice with the page's text",
          prompts.asked.last == UserPrompt(title: "example.com", detail: "Saved", buttons: []), "\(String(describing: prompts.asked.last))")
    prompts.script = []
    check("page alert: a notice nobody answers does not hold the page", pageAnswer("alert('Again'); 2") as? Int == 2)
}


        print("Web preview hosted checks: \(checks)")
        XCTAssertEqual(failures, 0)
    }
}
