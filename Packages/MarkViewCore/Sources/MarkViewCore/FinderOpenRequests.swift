import Foundation

/// Finder Quick Action requests (`AR-19`): the action writes the path of what to open into `markview_open_path.txt`, and the app
/// picks it up. One poll serves the whole app; the app delegate starts it at launch, so a request is taken with or without a window
/// (the app queues what it takes until a window shows it). It is a job of the app's `PollingScheduler` that keeps its cadence while
/// the app is in the background, because the action writes the file while another app (Finder) is in front. A request file is read
/// as `AR-12` and `FU-09` require: no symbolic link, a regular file owned by the user, at most 64 KB, and deleted as soon as it is read.
@MainActor
public final class FinderOpenRequests {
    public static let shared = FinderOpenRequests()
    nonisolated static let fileName = "markview_open_path.txt"
    /// Both the per-user temporary directory and `/tmp`: the action may write to either.
    nonisolated static var standardCandidates: [String] {
        [FileManager.default.temporaryDirectory.appendingPathComponent(fileName).path, "/tmp/" + fileName]
    }

    private static let pollKey = "finder-open-requests"
    private let scheduler: PollingScheduler
    private let candidates: [String]
    private let interval: TimeInterval

    init(candidates: [String] = FinderOpenRequests.standardCandidates, interval: TimeInterval = 1, scheduler: PollingScheduler? = nil) {
        self.candidates = candidates
        self.interval = interval
        self.scheduler = scheduler ?? .app
    }

    var isPolling: Bool { scheduler.keys.contains(Self.pollKey) }

    /// Starts the poll unless it runs; `handler` takes each request on the main actor.
    public func start(handler: @escaping @MainActor ([URL]) -> Void) {
        guard !isPolling else { return }
        let candidates = candidates
        scheduler.every(interval, key: Self.pollKey, pausesWhenHidden: false) {
            if let url = await Self.takeRequest(from: candidates) { handler([url]) }
        }
    }

    /// Ends the poll; `start` begins it again.
    public func stop() { scheduler.stop(key: Self.pollKey) }

    /// The request in the first of `paths` that holds one, which is deleted; nil when none does. It reads files, so it runs off the
    /// main thread.
    nonisolated static func takeRequest(from paths: [String]) async -> URL? {
        for path in paths {
            guard let data = readOwnedFile(at: path) else { continue }
            // Delete immediately so the request is not processed twice.
            deleteRequestFile(at: path)
            guard let content = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !content.isEmpty else { continue }
            return URL(fileURLWithPath: content)
        }
        return nil
    }

    /// The first 64 KB of the file at `path`; nil when it is missing, a symbolic link, not a regular file or another user's.
    private nonisolated static func readOwnedFile(at path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == getuid() else { return nil }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while data.count < 65536 {
            let n = Darwin.read(fd, &buf, buf.count)
            if n > 0 { data.append(buf, count: n) } else { break }
        }
        return data
    }

    /// A request that cannot be deleted is still taken, as the person asked for it; the next poll will find it again, so
    /// the failure is logged.
    private nonisolated static func deleteRequestFile(at path: String) {
        do {
            try FileManager.default.removeItem(atPath: path)
        } catch {
            let failure = error as NSError
            AppLog.finder.error("FinderOpenRequests: could not delete a request file (\(failure.domain, privacy: .public) \(failure.code))")
        }
    }
}
