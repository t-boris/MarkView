import Foundation

/// How a file, or an element derived from files, differs from the baseline of a Development session.
public enum DevelopmentStatus: String, Codable, Equatable, Sendable {
    case added, modified, removed
}

/// One file whose content differs from the session baseline now. A file that is identical to the baseline again is not a
/// change, whatever happened to it in between.
public struct DevelopmentFileChange: Equatable, Sendable {
    public var path: String
    public var status: DevelopmentStatus
    /// Identity of the file's content now (empty for a removed file): another value means the file changed again.
    public var fingerprint: String

    /// The file at `path`, which differs from the baseline as `status` says and now has the content `fingerprint` names.
    public init(path: String, status: DevelopmentStatus, fingerprint: String) {
        self.path = path
        self.status = status
        self.fingerprint = fingerprint
    }
}

/// The part of the project one X-Ray tab shows.
public enum DevelopmentScope: Equatable, Sendable {
    case project
    /// One folder, by its path in the project.
    case folder(String)
    /// The files of the change a tab shows (the pull request tab).
    case files(Set<String>)

    /// Whether the file at the project path `path` is inside the scope.
    public func contains(_ path: String) -> Bool {
        switch self {
        case .project: return true
        case .folder(let folder): return folder.isEmpty || path.hasPrefix(folder + "/")
        case .files(let files): return files.contains(path)
        }
    }

    /// The path the scope's own X-Ray names the file by: a folder's X-Ray names its files from the folder.
    public func local(_ path: String) -> String {
        guard case .folder(let folder) = self, !folder.isEmpty, path.hasPrefix(folder + "/") else { return path }
        return String(path.dropFirst(folder.count + 1))
    }

    public var isRestricted: Bool { self != .project && self != .folder("") }
}

/// How many shown files differ from the baseline: in the whole project, inside a tab's scope and outside it.
public struct DevelopmentCounts: Equatable, Codable, Sendable {
    public var project: Int
    public var inScope: Int
    public var outside: Int

    /// Counts of files that differ in the project, of which `inScope` are inside the tab's scope.
    public init(project: Int, inScope: Int) {
        self.project = project
        self.inScope = inScope
        self.outside = project - inScope
    }
}

public enum DevelopmentSessionDiff {
    /// The changes the Development view shows: those of files the X-Ray has an element for. A change to any other
    /// file produces nothing, not even a count.
    public static func shown(_ changes: [DevelopmentFileChange], represented: Set<String>) -> [DevelopmentFileChange] {
        changes.filter { represented.contains($0.path) }
    }

    /// The shown changes counted for a tab of `scope`.
    public static func counts(_ shown: [DevelopmentFileChange], scope: DevelopmentScope) -> DevelopmentCounts {
        DevelopmentCounts(project: shown.count, inScope: shown.filter { scope.contains($0.path) }.count)
    }
}

/// When each differing file last changed: the activity indicator animates while a file changed within the last
/// `window` seconds and is static after. A file that is identical to the baseline again is forgotten at once, so its
/// animation ends with its mark.
public struct DevelopmentActivity: Sendable {
    /// Seconds after a file's last change during which its elements animate.
    public static let window: TimeInterval = 60

    private struct Entry: Sendable {
        var fingerprint: String
        var changedAt: Date
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    /// Record the files that differ at `now`: a file seen for the first time, or with another content than before,
    /// changed now; a file that no longer differs is forgotten.
    public mutating func observe(_ changes: [DevelopmentFileChange], at now: Date) {
        var next: [String: Entry] = [:]
        next.reserveCapacity(changes.count)
        for change in changes {
            if let known = entries[change.path], known.fingerprint == change.fingerprint {
                next[change.path] = known
            } else {
                next[change.path] = Entry(fingerprint: change.fingerprint, changedAt: now)
            }
        }
        entries = next
    }

    /// When the differing file at `path` last changed; nil for a file that does not differ.
    public func lastChange(of path: String) -> Date? { entries[path]?.changedAt }

    /// Whether the differing file at `path` changed within the last `window` seconds before `now`.
    public func isActive(_ path: String, at now: Date) -> Bool {
        guard let changedAt = entries[path]?.changedAt else { return false }
        return now.timeIntervalSince(changedAt) < Self.window
    }

    /// The next moment after `now` at which a file stops being active, so the view can be drawn again then.
    public func nextQuietMoment(after now: Date) -> Date? {
        entries.values.map { $0.changedAt.addingTimeInterval(Self.window) }.filter { $0 > now }.min()
    }
}
