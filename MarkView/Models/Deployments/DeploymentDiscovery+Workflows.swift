import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension DeploymentDiscovery {
    /// What a workflow says about where it deploys.
    private struct WorkflowFacts {
        let environments: [String]
        /// Secrets or variables that hold a host name.
        let secretHosts: [String]
        let usesSSH: Bool
        /// "cloud" when no known service is named.
        let provider: String
    }

    /// The services a workflow can name, with the words that give each away; the first match counts.
    private static let workflowProviders: [(provider: String, words: [String])] = [
        ("firebase", ["firebase"]), ("vercel", ["vercel"]), ("fly", ["flyctl", "fly deploy"]), ("heroku", ["heroku"]),
        ("kubernetes", ["kubectl", "helm"]), ("gcloud", ["gcloud"]), ("aws", ["aws"])
    ]

    static func workflow(_ text: String, path: String) -> [DeploymentSuggestion] {
        let lower = text.lowercased()
        let deploys = ["deploy", "appleboy/ssh-action", "ssh-action", "rsync", "scp ", "kubectl", "vercel", "flyctl", "fly deploy", "aws-actions", "aws ecs", "gcloud", "heroku", "azure/", "docker push", "helm "]
        guard deploys.contains(where: { lower.contains($0) }) else { return [] }
        let facts = workflowFacts(text, lower: lower)
        let names = facts.environments.isEmpty ? facts.secretHosts.map { secretEnvironmentName($0) } : facts.environments
        // A deploy to a cloud service has no host to name: the service itself is the place.
        if names.isEmpty && !facts.usesSSH && facts.provider != "cloud" { return [cloudService(facts.provider, path: path)] }
        return (names.isEmpty && facts.usesSSH ? ["Server"] : names).map { workflowPlace($0, facts: facts, path: path) }
    }

    private static func workflowFacts(_ text: String, lower: String) -> WorkflowFacts {
        let environments = Array(Set(matches(#"^\s*environment:\s*['"]?([A-Za-z0-9_.-]+)['"]?\s*$"#, in: text).map { $0[1] })).sorted()
        let secretHosts = Array(Set(matches(#"\$\{\{\s*(?:secrets|vars)\.((?:[A-Za-z0-9]+_)*(?:HOST|SERVER|IP)(?:NAME|ADDRESS)?S?(?:_[A-Za-z0-9]+)*)\s*\}\}"#, in: text).map { $0[1] })).sorted()
        let usesSSH = lower.contains("ssh") || lower.contains("rsync") || lower.contains("scp ")
        let provider = workflowProviders.first { entry in entry.words.contains { lower.contains($0) } }?.provider ?? "cloud"
        return WorkflowFacts(environments: environments, secretHosts: secretHosts, usesSSH: usesSSH, provider: provider)
    }

    private static func cloudService(_ provider: String, path: String) -> DeploymentSuggestion {
        var s = DeploymentSuggestion(id: provider, name: providerTitle(provider), kind: .cloud, provider: provider)
        s.evidence = ["`\(path)`: deploys with \(providerTitle(provider))"]
        s.confidence = 60
        return s
    }

    private static func workflowPlace(_ name: String, facts: WorkflowFacts, path: String) -> DeploymentSuggestion {
        let secret = facts.secretHosts.first { secretEnvironmentName($0).lowercased() == name.lowercased() } ?? facts.secretHosts.first
        let isEnvironment = facts.environments.contains(name)
        var s = DeploymentSuggestion(id: DeploymentEnvironment.slug(name), name: name.prefix(1).uppercased() + name.dropFirst(), kind: facts.usesSSH ? .ssh : .cloud)
        if !facts.usesSSH { s.provider = facts.provider }
        s.evidence = ["`\(path)`: deploys" + (isEnvironment ? " to the environment \(name)" : "")]
        if let secret {
            s.evidence.append("`\(path)`: host is the secret \(secret)")
            if facts.usesSSH { s.missing.append("The host is the repository secret \(secret): read it from the repository settings or ask your team.") }
        }
        s.confidence = isEnvironment ? 70 : 55
        return s
    }

    private static func providerTitle(_ provider: String) -> String {
        ["firebase": "Firebase", "vercel": "Vercel", "fly": "Fly.io", "heroku": "Heroku", "kubernetes": "Kubernetes", "gcloud": "Google Cloud", "aws": "AWS"][provider] ?? provider
    }

    private static func secretEnvironmentName(_ secret: String) -> String {
        let cleaned = secret.replacingOccurrences(of: #"_?(HOST|SERVER|IP|ADDRESS)S?$"#, with: "", options: .regularExpression)
        let words = cleaned.lowercased().split(separator: "_").map(String.init)
        return words.isEmpty ? "Server" : words.joined(separator: " ").capitalized
    }
}
