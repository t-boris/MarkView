import Foundation
import MarkViewCore
import XCTest
@testable import MarkView

extension ResearchMapControllerSuite {
    func checkJobNotes() {
        let env = makeProject("notes")
        let key = env.map.standardizedFileURL.path
        env.controller.jobCreated[key] = "n2"
        env.controller.jobNotice[key] = "Report saved."
        func shot(_ text: String) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(env.controller.snapshotJSON(text: text, file: env.map).utf8)) as? [String: Any]) ?? [:]
        }
        let first = shot(read(env.map))
        let second = shot(read(env.map))
        check(first["created"] as? String == "n2" && first["notice"] as? String == "Report saved.", "the next snapshot carries the node and the notice a job left")
        check(second["created"] as? String == "" && second["notice"] as? String == "", "and only that one: they are used up")
        check(shot("not a map")["ok"] as? Bool == false, "text that is not a map gets the page's unreadable snapshot")
    }

    func checkInterruptedMap() {
        let env = makeProject("interrupted", complete: false)
        env.window.tabs = [.init(url: env.map, text: read(env.map), modified: false)]
        let id = env.window.tabs[0].id
        check(parsed(read(env.map))?.status == .researching, "a new map says it is researching")
        let reply = snapshot(env.controller.handleAction("snapshot", payload: [:], documentID: id))
        check(parsed(read(env.map))?.status == .incomplete && reply["status"] as? String == "incomplete"
              && (reply["incomplete"] as? String) == "the research was interrupted", "with no job working on it the map becomes incomplete, so Continue is offered")

        let stopped = makeProject("stopped", complete: false)
        stopped.window.tabs = [.init(url: stopped.map, text: read(stopped.map), modified: false)]
        _ = stopped.controller.handleAction("cancel", payload: [:], documentID: stopped.window.tabs[0].id)
        check(parsed(read(stopped.map))?.incompleteReason == "stopped", "Stop on a map no job works on says it was stopped")
    }

    func checkRunningJobKeepsResearching() async {
        // With a job working on the map, nothing is settled.
        let running = makeProject("running", complete: false)
        running.window.tabs = [.init(url: running.map, text: read(running.map), modified: false)]
        running.controller.jobs.launch(kind: .mapDevelop, file: running.map, title: "Expand topic: x") { job in
            job.update("Writing the map")
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 10_000_000) }
            return nil
        }
        _ = await waitUntil { running.controller.jobs.mapJobInfo(for: running.map)?.step == "Writing the map" }
        let shot = snapshot(running.controller.handleAction("snapshot", payload: [:], documentID: running.window.tabs[0].id))
        check(parsed(read(running.map))?.status == .researching && (shot["job"] as? [String: Any])?["kind"] as? String == "develop"
              && (shot["job"] as? [String: Any])?["step"] as? String == "Writing the map", "while a job works on it the map stays researching and the snapshot names the job and its step")
        running.tasks.cancelAll()
        _ = await waitUntil { running.controller.jobs.jobs.isEmpty }
    }

    func checkNodePicture() async {
        let env = makeProject("picture")
        env.window.tabs = [.init(url: env.map, text: read(env.map), modified: false)]
        let id = env.window.tabs[0].id
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
        let failure = await env.controller.attachImage(["id": "n1", "name": "pic.png", "data": png], documentID: id)
        let node = parsed(read(env.map))?.node("n1")
        check(failure == "" && node?.image == "images/pic.png"
              && fm.fileExists(atPath: env.map.deletingLastPathComponent().appendingPathComponent("images/pic.png").path),
              "a picture is saved into images/ beside the map and set on the node")
        check(env.window.tab(env.map)?.text == read(env.map), "and the tab shows the node with it")
        let unreadable = await env.controller.attachImage(["id": "n1", "name": "x.png", "data": "!!!"], documentID: id)
        check(unreadable == "The picture could not be read.", "data that is not a picture is refused with the reason")
        let notPicture = await env.controller.attachImage(["id": "n1", "name": "x.png", "data": Data("hello".utf8).base64EncodedString()], documentID: id)
        check(notPicture == "Use a PNG, JPEG, GIF or WebP picture.", "a file of another kind is refused")
        let noNode = await env.controller.attachImage(["id": "", "name": "x.png", "data": png], documentID: id)
        check(noNode == "That node no longer exists.", "a picture for no node is refused")
        let closed = await env.controller.attachImage(["id": "n1", "name": "y.png", "data": png], documentID: UUID())
        check(closed == "" && parsed(read(env.map))?.node("n1")?.image == "images/pic.png", "a picture for a tab that is closed changes nothing")
    }

    func checkJobsOnOneMap() async {
        let env = makeProject("jobs")
        let jobs = env.controller.jobs
        var finished: [String] = []
        launchWaitingJobs(env) { finished.append($0) }
        let ids = jobs.jobs.map(\.id)
        check(ids.count == 2 && jobs.isRunning(on: env.map) && ids.allSatisfy { env.tasks.contains(key: "research.job.\($0)") },
              "every job's task is in the window's bag")
        check(jobs.mapJobInfo(for: env.map)?.kind == "develop" && jobs.mapJobInfo(for: env.map)?.label == "Expand topic: a", "the map view is told about the first job on the map")
        let busy = jobs.developMap(file: env.map, node: "n1", direction: "")
        check(busy == "An AI job is already working on this map; develop the branch when it has finished.", "a second action on a map a job works on is refused")

        // The person's own Stop (the jobs bar): one job.
        jobs.cancel(ids[0])
        check(await waitUntil { jobs.jobs.count == 1 } && finished == ["first"] && jobs.message == "Developing the branch stopped.",
              "Cancel in the jobs bar ends that job only, and its message is shown")
        // Closing the folder or the window: everything.
        env.tasks.cancelAll()
        check(await waitUntil { jobs.jobs.isEmpty } && finished.sorted() == ["first", "second"], "cancelling the window's bag stops every job that is left")
        check(!jobs.isRunning(on: env.map), "and the map is free for the next action")
    }

    /// Two jobs on the map that run until they are cancelled; `ended` is told which one ended.
    private func launchWaitingJobs(_ env: Env, ended: @escaping @MainActor (String) -> Void) {
        let jobs = env.controller.jobs
        jobs.launch(kind: .mapDevelop, file: env.map, title: "Expand topic: a") { job in
            job.update("Thinking")
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 10_000_000) }
            ended("first")
            return "Developing the branch stopped."
        }
        jobs.launch(kind: .mapDescribe, file: env.map, title: "Expand description: b") { _ in
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 10_000_000) }
            ended("second")
            return nil
        }
    }

    func checkStopOnMap() async {
        let again = makeProject("again")
        again.controller.jobs.launch(kind: .mapDevelop, file: again.map, title: "one") { _ in
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 10_000_000) }
            return nil
        }
        again.controller.jobs.launch(kind: .mapDescribe, file: again.map, title: "two") { _ in
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 10_000_000) }
            return nil
        }
        again.controller.jobs.cancelJobs(on: again.map)
        check(await waitUntil { again.controller.jobs.jobs.isEmpty }, "Stop on a map ends every job working on it")
        again.tasks.cancelAll()
    }

    func checkResearchScope() async {
        let project = sandbox.appendingPathComponent("scope", isDirectory: true)
        let outside = sandbox.appendingPathComponent("scope-outside", isDirectory: true)
        write("# a", to: project.appendingPathComponent("docs/a.md"))
        write("let x = 1", to: project.appendingPathComponent("docs/sub/b.swift"))
        write("secret", to: outside.appendingPathComponent("secret.md"))
        try? Data([0x00, 0x01, 0x02, 0x00]).write(to: project.appendingPathComponent("docs/blob.bin"))
        try? fm.createSymbolicLink(at: project.appendingPathComponent("docs/escape.md"), withDestinationURL: outside.appendingPathComponent("secret.md"))
        let found = await ResearchScope.targetFiles(root: project, targets: [project.appendingPathComponent("docs")])
        check(found == ["docs/a.md", "docs/sub/b.swift"], "a folder target expands to its readable text files, never a binary or a link out of the project (found: \(found))")
        let single = await ResearchScope.targetFiles(root: project, targets: [project.appendingPathComponent("docs/a.md"), outside.appendingPathComponent("secret.md")])
        check(single == ["docs/a.md"], "a file target is kept, one outside the project is not")
        let listed = await ResearchScope.files(root: project, always: ["docs/a.md", "attached.md"])
        check(listed.contains("docs/a.md") && listed.contains("attached.md") && listed.filter { $0 == "docs/a.md" }.count == 1,
              "the files of a research always include its targets and attachments, once")
    }
}
