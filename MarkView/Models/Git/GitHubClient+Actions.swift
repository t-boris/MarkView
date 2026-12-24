import Foundation

extension GitHubClient {
    // MARK: Actions

    func runs(workflow: Int?, branch: String?) async throws -> [GHRun] {
        var args = ["run", "list"] + r + ["--limit", "50", "--json", GHRun.fields]
        if let workflow { args += ["--workflow", String(workflow)] }
        if let branch, !branch.isEmpty { args += ["--branch", branch] }
        return try await decode([GHRun].self, args)
    }

    func run(_ id: Int) async throws -> GHRun {
        try await decode(GHRun.self, ["run", "view", String(id)] + r + ["--json", GHRun.fields])
    }

    func jobs(run id: Int) async throws -> [GHJob] {
        struct Jobs: Decodable { let jobs: [GHJob] }
        return try await decode(Jobs.self, ["run", "view", String(id)] + r + ["--json", "jobs"]).jobs
    }

    /// A finished job's whole log (GitHub serves logs once the job is complete).
    func jobLog(_ jobId: Int) async throws -> String {
        try await gh(["api", "repos/\(repo.slug)/actions/jobs/\(jobId)/logs"], timeout: 180)
    }

    func rerun(_ id: Int, failedOnly: Bool) async throws {
        try await gh(["run", "rerun", String(id)] + r + (failedOnly ? ["--failed"] : []))
    }

    func cancel(_ id: Int) async throws {
        try await gh(["run", "cancel", String(id)] + r)
    }

    func workflows() async throws -> [GHWorkflow] {
        try await decode([GHWorkflow].self, ["workflow", "list"] + r + ["--all", "--json", "id,name,path,state"])
    }

    /// Start a `workflow_dispatch` workflow on `ref` with `inputs`.
    func dispatch(workflow: Int, ref: String, inputs: [String: String]) async throws {
        var args = ["workflow", "run", String(workflow)] + r + ["--ref", ref]
        for (key, value) in inputs.sorted(by: { $0.key < $1.key }) { args += ["-f", "\(key)=\(value)"] }
        try await gh(args)
    }

    /// The workflow file as it is on the default branch.
    func workflowFile(_ path: String) async throws -> String {
        let text = try await gh(["api", "repos/\(repo.slug)/contents/\(path)", "-H", "Accept: application/vnd.github.raw"])
        return text
    }
}
