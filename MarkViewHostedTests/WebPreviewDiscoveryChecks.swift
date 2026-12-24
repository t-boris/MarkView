// Which apps of a project the web preview offers, on which ports, from dev server output, scripts and preview.json.
import Foundation
import XCTest

@testable import MarkView

/// Dev server output, ports and discovery.
@MainActor
struct WebPreviewDiscoveryChecks: WebPreviewChecking, WebPreviewFixtures {
    let report: WebPreviewReport
    let tmp: URL

    func run() {
        devServerOutput()
        ports()
        discovery()
        servers()
        staticSites()
    }

    /// BUG-159: a static site in a folder of its own is the application of a project that has no other one.
    func staticSites() {
        // Beside `tmp`, not in it: the other checks list the applications of `tmp`.
        let tmp = tmp.deletingLastPathComponent().appendingPathComponent("markview-web-static-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let site = WebPreviewDiscoveryChecks(report: report, tmp: tmp.appendingPathComponent("static-project"))
        site.write("README.md", "# Brand")
        site.write("website/index.html", "<html></html>")
        site.write("docs/notes.md", "# Notes")
        site.write("website/pages/about.html", "<html></html>")
        site.write("reports/2026/summary.html", "<html></html>")
        site.write("coverage/index.html", "<html></html>")
        let found = WebAppPreview.targets(root: site.tmp)
        check("BUG-159 static pages below the root are found, the nearest folder for the ones under it, generated ones left out",
              found.map(\.label) == ["website", "reports/2026"] && found.allSatisfy(\.isStatic), "\(found.map(\.label))")
        check("BUG-159 a static site is served from its folder on PORT or 8000",
              found.first?.command == #"python3 -m http.server "${PORT:-8000}" --bind 127.0.0.1"# && found.first?.folder.lastPathComponent == "website")
        check("BUG-159 the one folder with an index.html is opened, loose pages beside it are not", WebAppPreview.single(of: found)?.label == "website")
        site.write("landing/index.html", "<html></html>")
        check("BUG-159 two sites are a choice", WebAppPreview.single(of: WebAppPreview.targets(root: site.tmp)) == nil)
        try? FileManager.default.removeItem(at: site.tmp.appendingPathComponent("landing"))
        site.write("app/package.json", #"{"scripts":{"dev":"vite"},"devDependencies":{"vite":"5"}}"#)
        let mixed = WebAppPreview.targets(root: site.tmp)
        check("BUG-159 the application with a server is opened, the static folders stay in the list",
              WebAppPreview.single(of: mixed)?.label == "app" && mixed.map(\.label) == ["app", "website", "reports/2026"], "\(mixed.map(\.label))")
        let ui = WebPreviewDiscoveryChecks(report: report, tmp: tmp.appendingPathComponent("ui-project"))
        ui.write("package.json", #"{"scripts":{"start":"node scripts/start.js"},"dependencies":{"react-dom":"18"}}"#)
        ui.write("panel/package.json", #"{"scripts":{"build":"tsc","dev:client":"vite --port 4180"}}"#)
        let apps = WebAppPreview.targets(root: ui.tmp)
        check("BUG-159 a React package with its own start script is an application", apps.first?.command == "npm start", "\(apps)")
        check("BUG-159 a web server under an unusual script name is found",
              apps.first { $0.label == "panel" }?.command == "npm run dev:client" && apps.first { $0.label == "panel" }?.ports.first == 4180, "\(apps)")
        let plain = WebPreviewDiscoveryChecks(report: report, tmp: tmp.appendingPathComponent("markdown-project"))
        plain.write("Notes.md", "# Notes")
        check("BUG-159 a project of documents has no application", WebAppPreview.targets(root: plain.tmp).isEmpty)
    }

    func devServerOutput() {
        let vite = "\u{1B}[32m\u{1B}[1mVITE\u{1B}[22m v5.0.0\u{1B}[39m  ready in 312 ms\n\n  \u{1B}[32m➜\u{1B}[39m  \u{1B}[1mLocal\u{1B}[22m:   \u{1B}[36mhttp://localhost:\u{1B}[1m5173\u{1B}[22m/\u{1B}[39m\n"
        check("vite address through colour codes", WebAppPreview.firstLocalURL(in: vite)?.absoluteString == "http://localhost:5173/")
        check("next address", WebAppPreview.firstLocalURL(in: "- ready started server on 0.0.0.0:3000, url: http://localhost:3000")?.absoluteString == "http://localhost:3000")
        check("0.0.0.0 becomes localhost", WebAppPreview.firstLocalURL(in: "Listening on http://0.0.0.0:8000/.")?.absoluteString == "http://localhost:8000/")
        check("127.0.0.1 kept", WebAppPreview.firstLocalURL(in: "Starting development server at http://127.0.0.1:8000/")?.absoluteString == "http://127.0.0.1:8000/")
        check("remote address ignored", WebAppPreview.firstLocalURL(in: "see https://vitejs.dev/config") == nil)
        check("angular", WebAppPreview.firstLocalURL(in: "** Angular Live Development Server is listening on localhost:4200, open your browser on http://localhost:4200/ **")?.absoluteString == "http://localhost:4200/")
    }

    func ports() {
        check("--port", WebAppPreview.explicitPorts(in: "vite --port 4000") == [4000])
        check("-p and PORT=", WebAppPreview.explicitPorts(in: "PORT=3005 next dev -p 3006") == [3005, 3006])
        check("--port=", WebAppPreview.explicitPorts(in: "astro dev --port=4555") == [4555])
        check("config port", WebAppPreview.configPorts(in: "export default defineConfig({ server: { port: 5199 } })") == [5199])
    }

    func discovery() {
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
        if let web { dependencies(of: web) }
        check("django app", targets.contains { $0.label == "server" && $0.command.contains("manage.py runserver") })
    }

    func dependencies(of web: WebAppTarget) {
        let fresh = WebAppPreview.missingDependencies(for: web, root: tmp)
        check("fresh app without lockfile installs without writing a lockfile", fresh?.folder == web.folder && fresh?.command.contains("--package-lock=false") == true)
        write("web/package-lock.json", "{}")
        check("npm lockfile selects npm ci", WebAppPreview.missingDependencies(for: web, root: tmp)?.command == "npm ci --no-audit --no-fund")
        try! fm.createDirectory(at: web.folder.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        check("existing dependencies are left alone", WebAppPreview.missingDependencies(for: web, root: tmp) == nil)
        check("failed install can be retried", WebAppPreview.missingDependencies(for: web, root: tmp, retry: true)?.command == "npm ci --no-audit --no-fund")
    }

    func writeServerFixtures() {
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
    }

    func servers() {
        writeServerFixtures()
        let other = WebAppPreview.targets(root: tmp)
        frameworkServers(other)
        explicitConfigurations(other)
        configurationProblems()
        isolatedBackend(other)
    }

    func frameworkServers(_ other: [WebAppTarget]) {
        check("FastAPI is started with uvicorn", other.first { $0.label == "python-fast" }?.command == "python3 -m uvicorn main:app --host 127.0.0.1 --port 8000")
        check("Starlette is started with uvicorn", other.first { $0.label == "python-starlette" }?.command.contains("-m uvicorn app:app") == true)
        check("a custom dynamic server is started without reusing a port", other.first { $0.label == "custom-dynamic" }?.reuseRunningServer == false && other.first { $0.label == "custom-dynamic" }?.ports == [])
        check("Flask is started with its CLI", other.first { $0.label == "python-flask" }?.command == "python3 -m flask --app app run --host 127.0.0.1 --port 5000")
        check("a factory is not guessed", !other.contains { $0.label == "python-library" })
        check("ASP.NET Web SDK starts its single project on loopback", other.first { $0.label == "dotnet" }?.command == "dotnet run --project 'My App.csproj' --no-launch-profile --urls http://127.0.0.1:5000")
        check("multiple ASP.NET web projects need configuration", !other.contains { $0.label == "dotnet-ambiguous" })
        check("Laravel is started on loopback", other.first { $0.label == "laravel" }?.command == "php artisan serve --host=127.0.0.1 --port=8000")
    }

    func explicitConfigurations(_ other: [WebAppTarget]) {
        check("explicit command takes precedence", other.first { $0.label == "custom" }?.command == "go run ./cmd/web --port 4322" && other.first { $0.label == "custom" }?.ports == [4322])
        check("invalid explicit ports are rejected", !other.contains { $0.label == "invalid" })
        check("BUG-155 a single \"port\" is read", other.first { $0.label == "custom-port" }?.ports == [4324] && other.first { $0.label == "custom-port" }?.command == "PORT=4324 node server/dev.js")
        check("BUG-155 \"port\" and \"ports\" together are both used", other.first { $0.label == "custom-both" }?.ports == [4325, 4326])
    }

    func problem(_ name: String, _ config: String?) -> String? {
        if let config { write(name + "/.markview/preview.json", config) } else { try? fm.createDirectory(at: tmp.appendingPathComponent(name), withIntermediateDirectories: true) }
        return WebAppPreview.configurationProblem(root: tmp.appendingPathComponent(name))?.reason
    }

    func configurationProblems() {
        check("BUG-155 no preview.json is no problem", problem("problem-none", nil) == nil)
        check("BUG-155 a usable preview.json is no problem", problem("problem-fine", #"{"command":"node a.js","port":3000}"#) == nil)
        check("BUG-155 a preview.json that is not JSON", problem("problem-json", "command: node a.js") == "it is not a JSON object")
        check("BUG-155 a preview.json without a command", problem("problem-command", #"{"port":3000}"#) == "it has no \"command\"")
        check("BUG-155 a preview.json without a port", problem("problem-port", #"{"command":"node a.js"}"#) == "it has no \"port\"")
        check("BUG-155 a port written as text", problem("problem-text", #"{"command":"node a.js","port":"3000"}"#) == "its \"port\" is not a number")
        check("BUG-155 ports outside the range", problem("problem-range", #"{"command":"echo test","ports":[0,70000]}"#) == "a port is outside 1-65535")
    }

    func isolatedBackend(_ other: [WebAppTarget]) {
        let titanium = other.first { $0.label == "titanium" }
        check("Titanium uses a separate data directory and an ephemeral port", titanium?.command == "./.venv/bin/titanium-platform --data-dir .dde/studio/titanium-data --port 0" && titanium?.ports == [] && titanium?.reuseRunningServer == false && titanium?.usesIsolatedBackend == true)
        check("JSON ready line identifies ephemeral port", WebAppPreview.firstLocalURL(in: "starting\n{\"ready\":true,\"port\":43210,\"pid\":123}\n")?.absoluteString == "http://127.0.0.1:43210/")
        check("incomplete and false ready lines ignored", WebAppPreview.firstLocalURL(in: "{\"ready\":false,\"port\":43210}\n{\"ready\":true,\"port\":0}") == nil)
    }
}
