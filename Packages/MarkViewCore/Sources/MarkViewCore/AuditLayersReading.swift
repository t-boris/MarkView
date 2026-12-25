import Foundation

// MARK: - Reading what files use

extension AuditLayers {
    /// Reads what every source file uses: other files of the project, with the line of the first use, and the frameworks a
    /// pure layer must not use. The links are the ones the X-Ray draws (`SourceLinks`). `texts` holds the sources and the
    /// configuration files that say how imports are resolved; `only` limits the files whose uses are read (the files of a
    /// change).
    public static func read(texts: [String: String], only: Set<String>? = nil) -> AuditDependencies {
        read(texts: texts, links: SourceLinks.read(texts: texts, only: only), only: only)
    }

    static func read(texts: [String: String], links: SourceLinks, only: Set<String>? = nil) -> AuditDependencies {
        var reader = UseReader()
        var uncovered: Set<String> = []
        for path in texts.keys.sorted() where only?.contains(path) != false {
            guard let described = AuditLanguage.describe(path: path) else { continue }
            guard SourceLinks.covers(path) else {
                uncovered.insert(described.name)
                continue
            }
            reader.read(path, text: texts[path] ?? "", links: links)
        }
        reader.found.notCovered = uncovered.sorted()
        return reader.found
    }
}

/// Collects what each file uses, each file and each framework once.
private struct UseReader {
    /// Languages whose frameworks are named the same way.
    private enum Family { case swift, jvm, dotnet, script, python, cInclude, go, rust, ruby }

    /// A line of a file, where a use is recorded.
    private struct Place {
        let path: String
        let line: Int
    }

    var found = AuditDependencies()

    private static func family(of path: String) -> Family? {
        switch OrganismModelBuilder.detectLanguage(for: path) {
        case "swift": return .swift
        case "java", "kotlin": return .jvm
        case "csharp": return .dotnet
        case "javascript", "typescript", "html": return .script
        case "python": return .python
        case "c", "cpp", "objectivec", "objectivecpp": return .cInclude
        case "go": return .go
        case "rust": return .rust
        case "ruby": return .ruby
        default: return nil
        }
    }

    mutating func read(_ path: String, text: String, links: SourceLinks) {
        var targets: Set<String> = [path]
        for found in (links.references[path] ?? []).sorted(by: { $0.line < $1.line }) where targets.insert(found.file).inserted {
            self.found.uses.append(AuditDependency(path: path, line: found.line, target: found.file, what: "uses \(found.name)"))
        }
        let family = Self.family(of: path)
        let verb = family == .cInclude ? "includes" : "imports"
        var names: Set<String> = []
        for found in links.imports[path] ?? [] where names.insert(found.name).inserted {
            switch found.target {
            case .file(let file), .folder(let file):
                if targets.insert(file).inserted {
                    self.found.uses.append(AuditDependency(path: path, line: found.line, target: file, what: "\(verb) \(found.name)"))
                }
            case .module, .package:
                if let family { framework(found.name, family: family, at: Place(path: path, line: found.line)) }
            }
        }
        switch family {
        case .swift: foundationUses(path: path, text: text)
        case .jvm, .dotnet: moduleImports(path: path, text: text, family: family == .jvm ? .jvm : .dotnet)
        default: break
        }
    }

    // MARK: Frameworks

    /// Foundation types that are storage, network or process work, which `import Foundation` does not show.
    private static let foundationTypes: [String: String] = [
        "URLSession": "network", "FileManager": "storage", "UserDefaults": "storage", "Process": "process",
    ]

    private mutating func foundationUses(path: String, text: String) {
        var missing = Self.foundationTypes.filter { OrganismTextScan.contains(text, $0.key) }
        guard !missing.isEmpty else { return }
        for (index, line) in StaticDependencyTracer.stripCommentsAndStrings(text, language: .swift).enumerated() {
            for word in line.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }) {
                guard let kind = missing.removeValue(forKey: String(word)) else { continue }
                found.frameworks.append(AuditFrameworkUse(path: path, line: index + 1, kind: kind, what: "uses \(word)"))
            }
            if missing.isEmpty { return }
        }
    }

    private static let frameworks: [Family: [String: String]] = [
        .swift: ["SwiftUI": "UI", "UIKit": "UI", "AppKit": "UI", "WebKit": "UI", "Cocoa": "UI", "WatchKit": "UI",
                 "CoreData": "storage", "SwiftData": "storage", "SQLite3": "storage", "GRDB": "storage", "RealmSwift": "storage",
                 "CloudKit": "storage", "Network": "network", "Alamofire": "network"],
        .script: ["react": "UI", "react-dom": "UI", "react-native": "UI", "vue": "UI", "svelte": "UI", "@angular/core": "UI",
                  "electron": "UI", "fs": "storage", "fs/promises": "storage", "pg": "storage", "mysql": "storage", "mysql2": "storage",
                  "sqlite3": "storage", "better-sqlite3": "storage", "mongodb": "storage", "mongoose": "storage", "redis": "storage",
                  "@prisma/client": "storage", "http": "network", "https": "network", "net": "network", "axios": "network",
                  "node-fetch": "network", "express": "network", "ws": "network", "child_process": "process"],
        .python: ["tkinter": "UI", "PyQt5": "UI", "PyQt6": "UI", "PySide6": "UI", "sqlite3": "storage", "sqlalchemy": "storage",
                  "psycopg2": "storage", "pymongo": "storage", "redis": "storage", "requests": "network", "urllib": "network",
                  "http": "network", "socket": "network", "aiohttp": "network", "httpx": "network", "flask": "network",
                  "fastapi": "network", "django": "network", "subprocess": "process"],
        .jvm: ["javax.swing": "UI", "java.awt": "UI", "javafx": "UI", "android.view": "UI", "android.widget": "UI",
               "androidx.compose": "UI", "java.sql": "storage", "javax.persistence": "storage", "jakarta.persistence": "storage",
               "androidx.room": "storage", "java.net": "network", "okhttp3": "network", "retrofit2": "network"],
        .dotnet: ["System.Windows": "UI", "Microsoft.Maui": "UI", "System.Data": "storage", "Microsoft.EntityFrameworkCore": "storage",
                  "System.IO": "storage", "System.Net": "network", "System.Diagnostics.Process": "process"],
        .cInclude: ["Cocoa/Cocoa.h": "UI", "UIKit/UIKit.h": "UI", "AppKit/AppKit.h": "UI", "sqlite3.h": "storage",
                    "curl/curl.h": "network", "sys/socket.h": "network"],
        .go: ["database/sql": "storage", "github.com/jackc/pgx": "storage", "github.com/lib/pq": "storage", "github.com/mattn/go-sqlite3": "storage",
              "modernc.org/sqlite": "storage", "gorm.io/gorm": "storage", "github.com/redis/go-redis": "storage", "net": "network",
              "google.golang.org/grpc": "network", "github.com/nats-io/nats.go": "network", "github.com/gorilla/websocket": "network",
              "os/exec": "process"],
        .rust: ["std::fs": "storage", "sqlx": "storage", "diesel": "storage", "rusqlite": "storage", "std::net": "network", "reqwest": "network",
                "hyper": "network", "tonic": "network", "std::process": "process"],
        .ruby: ["sqlite3": "storage", "pg": "storage", "active_record": "storage", "net/http": "network", "socket": "network", "open3": "process"],
    ]

    /// What separates the parts of a name, for families where a framework is named by the start of what is imported.
    private static let separators: [Family: String] = [.jvm: ".", .dotnet: ".", .python: ".", .script: "/", .go: "/", .rust: "::"]

    /// Records the use of a framework: `react-dom/client` is `react-dom`, `java.sql.Connection` is `java.sql`.
    private mutating func framework(_ name: String, family: Family, at place: Place) {
        guard let table = Self.frameworks[family] else { return }
        var candidate = name.hasPrefix("node:") ? String(name.dropFirst(5)) : name
        while true {
            if let kind = table[candidate] {
                found.frameworks.append(AuditFrameworkUse(path: place.path, line: place.line, kind: kind, what: "imports \(candidate)"))
                return
            }
            guard let separator = Self.separators[family], let end = candidate.range(of: separator, options: .backwards) else { return }
            candidate = String(candidate[..<end.lowerBound])
        }
    }

    /// `import a.b.C;`, `import static a.b.C.d;`, `using A.B;`: files of these languages are tied by types, so only what is
    /// from outside is read here.
    private mutating func moduleImports(path: String, text: String, family: Family) {
        for (index, line) in StaticDependencyTracer.stripCommentsAndStrings(text, language: .cFamily).enumerated() {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == ";" }).map(String.init)
            guard parts.count >= 2, parts[0] == (family == .dotnet ? "using" : "import") else { continue }
            let name = parts[1] == "static" && parts.count >= 3 ? parts[2] : parts[1]
            framework(name, family: family, at: Place(path: path, line: index + 1))
        }
    }
}
