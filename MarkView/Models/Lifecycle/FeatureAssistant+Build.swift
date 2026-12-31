import Foundation

extension FeatureAssistant {
    // MARK: - Build (spec §24–26)

    /// Propose implementation issues covering the approved requirements.
    func decompose(_ slug: String) async {
        preparing.insert("decompose:" + slug)
        defer { preparing.remove("decompose:" + slug) }
        guard let feature = store.feature(slug) else { return }
        let approved = feature.activeRequirements.filter { $0.status == "approved" }
        let pool = approved.isEmpty ? feature.activeRequirements : approved
        let prompt = await context(feature, focus: pool.map(\.id), budget: 70_000) + """

        Task: decompose the requirements \(pool.map(\.id).joined(separator: ", ")) into implementation issues \
        (an epic of 2–10 issues), each a coherent, independently reviewable piece of work: title, one-paragraph \
        summary, the requirement ids it implements and the decision ids it follows. Every listed requirement \
        must be covered by at least one issue. Do not write code.
        """
        let issueSchema = Self.object(["title": Self.string, "summary": Self.string,
                                       "requirements": Self.strings, "decisions": Self.strings])
        let schema = Self.object(["epic_title": Self.string, "issues": Self.array(issueSchema)])
        guard let result = await run("decompose:" + slug, as: .decompose, for: .feature(slug), prompt: prompt, schema: schema, options: AskOptions(timeout: 600)),
              let object = result.structured as? [String: Any] else { return }
        let issues = (object["issues"] as? [[String: Any]] ?? []).enumerated().map { index, i in
            PlannedIssue(id: "I-\(index + 1)", title: i["title"] as? String ?? "Issue \(index + 1)",
                         summary: i["summary"] as? String ?? "", requirements: i["requirements"] as? [String] ?? [],
                         decisions: i["decisions"] as? [String] ?? [])
        }
        store.savePlan(slug, title: object["epic_title"] as? String ?? feature.title, issues: issues, epic: nil)
    }

    /// Create the GitHub issues of the plan (and the epic), keeping requirement and decision
    /// references both in the issues and in the requirement files.
    func createIssues(_ slug: String) async {
        guard let feature = store.feature(slug) else { return }
        guard let client = gitHubClient() else {
            error = "Turn on the GitHub integration (Settings → GitHub) in a folder with a GitHub remote."
            return
        }
        guard claimRunning("issues:" + slug) else { return }
        defer { releaseRunning("issues:" + slug) }
        var issues = feature.planIssues
        let title = feature.planFront.string("title").isEmpty ? feature.title : feature.planFront.string("title")
        do {
            for index in issues.indices where issues[index].github == nil {
                let number = try await fileIssue(issues[index], of: feature, with: client)
                issues[index].github = number
                linkIssue(number, to: issues[index].requirements, in: slug)
                store.savePlan(slug, title: title, issues: issues, epic: feature.epic)
            }
            var epic = feature.epic
            if epic == nil { epic = try await fileEpic(title, issues: issues, of: feature, with: client) }
            store.savePlan(slug, title: title, issues: issues, epic: epic)
            store.markImplementing(slug, handoff: "Create issues")
        } catch {
            store.savePlan(slug, title: title, issues: issues, epic: feature.epic)
            self.error = "Creating issues: \(error.localizedDescription)"
        }
    }

    /// Creates the GitHub issue of one planned issue and returns its number.
    private func fileIssue(_ issue: PlannedIssue, of feature: Feature, with client: GitHubClient) async throws -> Int {
        let url = try await client.createIssue(title: issue.title, body: issueBody(issue, of: feature))
        guard let number = Int(url.split(separator: "/").last ?? "") else {
            // Created, but its number is unknown: stop rather than create it again on retry.
            throw GitHubError(message: "Created \"\(issue.title)\" but could not read its number from \(url); add it to the plan by hand.")
        }
        return number
    }

    private func issueBody(_ issue: PlannedIssue, of feature: Feature) -> String {
        var body = issue.summary + "\n\n### Requirements\n\n"
        body += issue.requirements.map { id in
            let req = feature.object(id)
            return "- **\(id)** \(req?.title ?? "")" + (req.map { " — `\(store.relativePath($0.url))`" } ?? "")
        }.joined(separator: "\n")
        if !issue.decisions.isEmpty {
            body += "\n\n### Decisions\n\n" + issue.decisions.map { id in
                "- **\(id)** \(feature.object(id)?.title ?? "")"
            }.joined(separator: "\n")
        }
        body += "\n\n_Feature: `\(store.relativePath(feature.folder))` · generated from the specification._"
        return body
    }

    private func linkIssue(_ number: Int, to requirements: [String], in slug: String) {
        for id in requirements {
            store.update(id, in: slug) { front, _ in
                front.set("issues", list: Array(Set(front.strings("issues") + ["#\(number)"])).sorted())
            }
        }
    }

    /// The epic that lists the filed issues; its number, when it can be read from its address.
    private func fileEpic(_ title: String, issues: [PlannedIssue], of feature: Feature, with client: GitHubClient) async throws -> Int? {
        let list = issues.compactMap { i in i.github.map { "- [ ] #\($0) \(i.title)" } }.joined(separator: "\n")
        let url = try await client.createIssue(title: "Epic: \(title)",
                                               body: "Implementation of `\(store.relativePath(feature.folder))`.\n\n\(list)\n")
        return Int(url.split(separator: "/").last ?? "")
    }

    /// Pull requests that close a GitHub issue (traceability: requirement → issue → PR).
    func pullRequests(closing issue: Int) async -> [(number: Int, title: String, url: String)] {
        guard let client = gitHubClient(),
              let text = try? await client.gh(["issue", "view", String(issue), "-R", client.repo.slug,
                                               "--json", "closedByPullRequestsReferences"]),
              let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return [] }
        return (object["closedByPullRequestsReferences"] as? [[String: Any]] ?? []).compactMap { pr in
            guard let number = pr["number"] as? Int else { return nil }
            return (number, pr["title"] as? String ?? "", pr["url"] as? String ?? "")
        }
    }

    /// Files changed by a pull request (impact: potentially affected code).
    func files(of pullRequest: Int) async -> [String] {
        guard let client = gitHubClient(),
              let text = try? await client.gh(["pr", "view", String(pullRequest), "-R", client.repo.slug, "--json", "files", "-q", ".files[].path"])
        else { return [] }
        return text.split(separator: "\n").map(String.init)
    }
}
