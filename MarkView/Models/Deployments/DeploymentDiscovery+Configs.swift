import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// One small text file of the project.
struct ProjectFile {
    let url: URL
    /// Relative to the project folder.
    let path: String
    /// The file name, lowercased.
    let name: String
    let text: String
}

/// The texts the scan reads further, each with its path.
struct ProjectTexts {
    var docs: [(String, String)] = []
    var compose: [(String, String)] = []
    var packages: [(String, String)] = []
    var pyprojects: [(String, String)] = []

    /// A file that is no platform's config: a compose file or a manifest of the app.
    mutating func addSource(_ file: ProjectFile) {
        if file.name.hasPrefix("docker-compose") || file.name.hasPrefix("compose.") { compose.append((file.path, file.text)) }
        else if file.name == "package.json" { packages.append((file.path, file.text)) }
        else if file.name == "pyproject.toml" { pyprojects.append((file.path, file.text)) }
        else if file.name == "manage.py" { pyprojects.append((file.path, "# django\n")) }
    }

    /// Keeps the text of docs and scripts, where hosts and ports are written down.
    mutating func addDocument(_ file: ProjectFile) {
        let name = file.name
        if name.hasSuffix(".md") || name.hasSuffix(".sh") || name == "makefile" || name.hasPrefix("deploy") || file.path.hasPrefix("scripts/") {
            docs.append((file.path, file.text))
        }
    }
}

extension DeploymentDiscovery {
    /// What a workflow or the config of a platform says; nil when the file is neither.
    static func configSuggestions(for file: ProjectFile) -> [DeploymentSuggestion]? {
        if file.path.hasPrefix(".github/workflows/") && (file.name.hasSuffix(".yml") || file.name.hasSuffix(".yaml")) {
            return workflow(file.text, path: file.path)
        }
        if file.name == "vercel.json" || file.path == ".vercel/project.json" { return [vercel(path: file.path)] }
        return hostingSuggestions(for: file) ?? infrastructureSuggestions(for: file)
    }

    private static func hostingSuggestions(for file: ProjectFile) -> [DeploymentSuggestion]? {
        let path = file.path
        switch file.name {
        case "firebase.json":
            return firebase(file.text, path: path, rc: read(file.url.deletingLastPathComponent().appendingPathComponent(".firebaserc")))
        case "fly.toml": return [fly(file.text, path: path)]
        case "netlify.toml": return [simpleCloud(id: "netlify", name: "Netlify", provider: "netlify", path: path, commands: [])]
        case "render.yaml": return [simpleCloud(id: "render", name: "Render", provider: "render", path: path, commands: [])]
        case "app.json", "procfile": return heroku(file.text, path: path, isProcfile: file.name == "procfile").map { [$0] } ?? []
        default: return nil
        }
    }

    private static func infrastructureSuggestions(for file: ProjectFile) -> [DeploymentSuggestion]? {
        let path = file.path, name = file.name
        if ["serverless.yml", "serverless.yaml", "cdk.json", "samconfig.toml"].contains(name) {
            return [simpleCloud(id: "aws", name: "AWS", provider: "aws", path: path, commands: [("identity", "Who am I", "aws sts get-caller-identity")])]
        }
        if name == "app.yaml" && file.text.contains("runtime") {
            return [simpleCloud(id: "gcloud-app-engine", name: "Google App Engine", provider: "gcloud", path: path, commands: [("services", "Services", "gcloud app services list")])]
        }
        if name == "chart.yaml" || path.hasPrefix("k8s/") || path.hasPrefix("kubernetes/") || path.hasPrefix("deploy/k8s/") {
            return [simpleCloud(id: "kubernetes", name: "Kubernetes", provider: "kubernetes", path: path, commands: [("pods", "Pods", "kubectl get pods"), ("deployments", "Deployments", "kubectl get deployments")])]
        }
        if name.hasSuffix(".tf") { return terraform(file.text, path: path).map { [$0] } ?? [] }
        return nil
    }

    /// `firebase.json` says what the project uses (hosting, functions, Firestore…), `.firebaserc` which Firebase projects
    /// it is (an alias per environment). One place per project; the commands only look.
    private static func firebase(_ text: String, path: String, rc: String?) -> [DeploymentSuggestion] {
        guard let data = text.data(using: .utf8), let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let services = ["hosting", "functions", "firestore", "database", "storage", "dataconnect", "apphosting"].filter { config[$0] != nil }
        var aliases: [(alias: String, project: String)] = []
        if let rc, let rcData = rc.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: rcData) as? [String: Any],
           let projects = object["projects"] as? [String: String] {
            aliases = projects.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        }
        let uses = services.isEmpty ? "" : " (" + services.joined(separator: ", ") + ")"
        if aliases.isEmpty {
            return [DeploymentSuggestion(id: "firebase", name: "Firebase", kind: .cloud, provider: "firebase",
                                         cloudCommands: [CloudCommand(id: "projects", title: "Projects", command: "firebase projects:list")],
                                         evidence: ["`\(path)`: Firebase" + uses],
                                         missing: ["No .firebaserc: the Firebase project id is not in the files. Add it with `firebase use --add`, or put `--project <id>` in the commands in Edit."], confidence: 70)]
        }
        var byProject: [String: [String]] = [:]
        for entry in aliases { byProject[entry.project, default: []].append(entry.alias) }
        return byProject.sorted { $0.key < $1.key }.map { project, names in
            let flag = " --project \(project)"
            var s = DeploymentSuggestion(id: DeploymentEnvironment.slug("firebase-" + project), name: "Firebase \(project)", kind: .cloud, provider: "firebase", confidence: 80)
            // Only commands of this project: `projects:list` would show every project of the account.
            var commands: [(String, String, String)] = []
            if config["hosting"] != nil {
                commands.append(("sites", "Hosting sites", "firebase hosting:sites:list\(flag)"))
                commands.append(("channels", "Hosting channels and the live version", "firebase hosting:channel:list\(flag)"))
                s.checks.append(DeploymentCheck(id: "hosting", title: "Hosting responds: \(project).web.app", kind: .http, target: "https://\(project).web.app"))
            }
            if config["functions"] != nil {
                commands.append(("functions", "Deployed functions", "firebase functions:list\(flag)"))
                s.logSources.append(LogSource(id: "functions", title: "Functions log", command: "firebase functions:log\(flag) --lines 100"))
            }
            s.cloudCommands = commands.map { CloudCommand(id: $0.0, title: $0.1, command: $0.2) }
            s.evidence = ["`\(path)`: Firebase" + uses, "`.firebaserc`: project \(project) (" + names.joined(separator: ", ") + ")"]
            s.missing = ["The CLI must be signed in (`firebase login`). The hosting address assumes the default site \(project).web.app; a custom domain is added in Edit."]
            return s
        }
    }

    private static func vercel(path: String) -> DeploymentSuggestion {
        simpleCloud(id: "vercel", name: "Vercel", provider: "vercel", path: path,
                    commands: [("deployments", "Deployments", "vercel ls"), ("who", "Account", "vercel whoami")])
    }

    private static func fly(_ text: String, path: String) -> DeploymentSuggestion {
        let app = matches(#"^app\s*=\s*['"]([^'"]+)['"]"#, in: text).first?[1] ?? ""
        let flag = app.isEmpty ? "" : " -a \(app)"
        var s = simpleCloud(id: "fly", name: app.isEmpty ? "Fly.io" : "Fly.io \(app)", provider: "fly", path: path,
                            commands: [("status", "Status", "fly status\(flag)"), ("checks", "Health checks", "fly checks list\(flag)"), ("logs", "Recent logs", "fly logs\(flag) --no-tail")])
        s.confidence = 80
        return s
    }

    private static func heroku(_ text: String, path: String, isProcfile: Bool) -> DeploymentSuggestion? {
        if !isProcfile {
            guard text.contains("\"heroku\"") || text.contains("buildpacks") || text.contains("\"addons\"") else { return nil }
        }
        let name = matches(#""name"\s*:\s*"([^"]+)""#, in: text).first?[1] ?? ""
        let flag = name.isEmpty ? "" : " -a \(name)"
        return simpleCloud(id: "heroku", name: "Heroku", provider: "heroku", path: path,
                           commands: [("ps", "Dynos", "heroku ps\(flag)"), ("releases", "Releases", "heroku releases\(flag)"), ("logs", "Recent logs", "heroku logs -n 200\(flag)")])
    }

    private static func terraform(_ text: String, path: String) -> DeploymentSuggestion? {
        let lower = text.lowercased()
        if lower.contains("provider \"aws\"") || lower.contains("hashicorp/aws") { return simpleCloud(id: "aws", name: "AWS", provider: "aws", path: path, commands: [("identity", "Who am I", "aws sts get-caller-identity")]) }
        if lower.contains("provider \"google\"") || lower.contains("hashicorp/google") { return simpleCloud(id: "gcloud", name: "Google Cloud", provider: "gcloud", path: path, commands: [("projects", "Projects", "gcloud projects list")]) }
        if lower.contains("provider \"azurerm\"") || lower.contains("hashicorp/azurerm") { return simpleCloud(id: "azure", name: "Azure", provider: "azure", path: path, commands: [("groups", "Resource groups", "az group list")]) }
        if lower.contains("digitalocean") { return simpleCloud(id: "digitalocean", name: "DigitalOcean", provider: "digitalocean", path: path, commands: [("droplets", "Droplets", "doctl compute droplet list")]) }
        return nil
    }

    private static func simpleCloud(id: String, name: String, provider: String, path: String, commands: [(String, String, String)]) -> DeploymentSuggestion {
        DeploymentSuggestion(id: id, name: name, kind: .cloud, provider: provider,
                             cloudCommands: commands.map { CloudCommand(id: $0.0, title: $0.1, command: $0.2) },
                             evidence: ["`\(path)`"], confidence: 70)
    }
}
