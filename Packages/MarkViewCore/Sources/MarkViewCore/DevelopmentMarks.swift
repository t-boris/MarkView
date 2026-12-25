import Foundation

/// An element of a diagram, as far as the Development view needs it: where it sits and which file or folder it is
/// derived from. An element with no `path` has no file origin of its own and follows the elements inside it.
public struct DevelopmentElement: Equatable, Sendable {
    public var id: String
    public var parent: String?
    public var path: String?
    public var extraPaths: [String]
    public var name: String
    public var kind: String

    /// The element `id` under `parent`, derived from the file or folder at `path` (plus any semantic `extraPaths`).
    public init(id: String, parent: String?, path: String?, name: String, kind: String, extraPaths: [String] = []) {
        self.id = id
        self.parent = parent
        self.path = path
        self.extraPaths = extraPaths
        self.name = name
        self.kind = kind
    }

}

/// What the view knows about one differing file when it draws marks.
public struct DevelopmentFileState: Equatable, Sendable {
    public var status: DevelopmentStatus
    /// The file changed within the last 60 seconds.
    public var active: Bool
    /// What is known about the file's inside is older than its content.
    public var behind: Bool

    /// A differing file with its status, whether it changed lately and whether its analysis is behind.
    public init(status: DevelopmentStatus, active: Bool, behind: Bool) {
        self.status = status
        self.active = active
        self.behind = behind
    }
}

/// The work-in-progress mark of one element. An element without a mark is dimmed.
public struct DevelopmentMark: Equatable, Codable, Sendable {
    public var status: DevelopmentStatus
    public var active: Bool
    public var behind: Bool
    /// How many differing files the element stands for.
    public var files: Int
}

/// A part of a file (a declaration the diagram draws inside the file) as it was at the session baseline.
public struct DevelopmentPart: Equatable, Sendable {
    public var name: String

    /// The part called `name`.
    public init(name: String) { self.name = name }
}

/// An element that was there at the session baseline and is gone: drawn under what still stands for its place, with a
/// 'removed' badge. It is told from the session's own files, so every diagram of the project shows it, also one that
/// was first drawn after the element went.
public struct DevelopmentGhost: Equatable, Codable, Sendable {
    public var id: String
    public var parent: String?
    public var name: String
    public var kind: String
    public var path: String
}

/// The marks and ghosts of one diagram.
public struct DevelopmentPresentation: Equatable, Sendable {
    public var marks: [String: DevelopmentMark]
    public var ghosts: [DevelopmentGhost]
}

public enum DevelopmentMarks {
    static let ghostPrefix = "dev:ghost:"
    /// The kinds of the elements a diagram draws inside a file.
    private static let partKinds: Set<String> = ["entity", "collection", "group"]

    /// Marks and ghosts of a diagram whose elements are `current`, given the `files` that differ from the session
    /// baseline (by the paths the diagram itself uses) and, for the files whose parts the diagram draws, the parts
    /// they had at the baseline.
    public static func presentation(
        current: [DevelopmentElement], files: [String: DevelopmentFileState], baselineParts: [String: [DevelopmentPart]] = [:]
    ) -> DevelopmentPresentation {
        let ghosts = ghosts(current: current, files: files, baselineParts: baselineParts)
        let ghostElements = ghosts.map {
            DevelopmentElement(id: $0.id, parent: $0.parent, path: $0.path, name: $0.name, kind: $0.kind)
        }
        var marks = marks(elements: current + ghostElements, files: files)
        for ghost in ghosts { marks[ghost.id]?.status = .removed }
        return DevelopmentPresentation(marks: marks, ghosts: ghosts)
    }

    /// The mark of every element that stands for a differing file: an element derived from such a file, a folder that
    /// holds one, and every parent of a marked element. A container all of whose files were added is itself added.
    static func marks(elements: [DevelopmentElement], files: [String: DevelopmentFileState]) -> [String: DevelopmentMark] {
        guard !files.isEmpty else { return [:] }
        let inside = filesByFolder(files.keys)
        let parents = Dictionary(elements.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        var covered: [String: Set<String>] = [:]
        /// Every file an element holds, differing or not.
        var held: [String: Set<String>] = [:]
        let folders = folderPaths(of: elements)
        for element in elements {
            let own = ownFiles(of: element, files: files, inside: inside)
            let directFiles = ([element.path].compactMap { $0 } + element.extraPaths)
                .filter { !$0.isEmpty && !folders.contains($0) }
            guard !own.isEmpty || !directFiles.isEmpty else { continue }
            var id: String? = element.id
            var seen = Set<String>()
            while let current = id, seen.insert(current).inserted {
                if !own.isEmpty { covered[current, default: []].formUnion(own) }
                if !directFiles.isEmpty { held[current, default: []].formUnion(directFiles) }
                id = parents[current] ?? nil
            }
        }
        let byId = Dictionary(elements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var marks: [String: DevelopmentMark] = [:]
        marks.reserveCapacity(covered.count)
        for (id, paths) in covered {
            guard let element = byId[id] else { continue }
            let states = paths.compactMap { files[$0] }
            marks[id] = DevelopmentMark(
                status: status(of: element, paths: paths, files: files, held: held[id] ?? []),
                active: states.contains { $0.active }, behind: states.contains { $0.behind }, files: paths.count)
        }
        return marks
    }

    /// A dependency is marked when the element at either of its ends is.
    public static func isMarked(linkFrom source: String, to target: String, marks: [String: DevelopmentMark]) -> Bool {
        marks[source] != nil || marks[target] != nil
    }

    // MARK: - Files of an element

    private static func folder(of path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// Every differing file by each folder above it.
    private static func filesByFolder<Paths: Sequence>(_ paths: Paths) -> [String: [String]] where Paths.Element == String {
        var inside: [String: [String]] = [:]
        for path in paths {
            var above = folder(of: path)
            while !above.isEmpty {
                inside[above, default: []].append(path)
                above = folder(of: above)
            }
        }
        return inside
    }

    /// Every folder above a path an element names: a path that is not among them is a file's.
    private static func folderPaths(of elements: [DevelopmentElement]) -> Set<String> {
        var folders = Set<String>()
        for element in elements {
            guard let path = element.path, !path.isEmpty else { continue }
            var above = folder(of: path)
            while !above.isEmpty, folders.insert(above).inserted { above = folder(of: above) }
        }
        return folders
    }

    /// The differing files an element is derived from itself: its own file, its semantic implementation files,
    /// or the files of its folder. An element that stands for the whole project (an empty path) follows what is inside it.
    private static func ownFiles(
        of element: DevelopmentElement, files: [String: DevelopmentFileState], inside: [String: [String]]
    ) -> [String] {
        var matched: [String] = []
        if let path = element.path, !path.isEmpty {
            if files[path] != nil {
                matched.append(path)
            } else if let nested = inside[path] {
                matched.append(contentsOf: nested)
            }
        }
        for path in element.extraPaths where !path.isEmpty {
            if files[path] != nil {
                matched.append(path)
            } else if let nested = inside[path] {
                matched.append(contentsOf: nested)
            }
        }
        return matched
    }

    private static func status(
        of element: DevelopmentElement, paths: Set<String>, files: [String: DevelopmentFileState], held: Set<String>
    ) -> DevelopmentStatus {
        if let path = element.path, let own = files[path] { return own.status }
        let allAdded = paths.allSatisfy { files[$0]?.status == .added }
        return allAdded && held.isSubset(of: paths) ? .added : .modified
    }

    // MARK: - Ghosts

    /// What a diagram draws now, as the ghosts are placed by it.
    private struct Drawn {
        /// The element that stands for a file or a folder, by its path; the whole project's by the empty path.
        var byPath: [String: DevelopmentElement] = [:]
        /// The parent of a file drawn in a folder, by that folder: where a file of a folder with no box of its own goes.
        var besideFiles: [String: String] = [:]
        /// Every folder with something drawn in or under it.
        var occupied = Set<String>()
        /// How many parts of each name a file shows, by the file's path.
        var parts: [String: [String: Int]] = [:]

        init(_ elements: [DevelopmentElement]) {
            for element in elements {
                guard let path = element.path else { continue }
                if DevelopmentMarks.partKinds.contains(element.kind) {
                    if element.kind == "entity" { parts[path, default: [:]][element.name, default: 0] += 1 }
                    continue
                }
                if byPath[path] == nil { byPath[path] = element }
                guard !path.isEmpty else { continue }
                var above = DevelopmentMarks.folder(of: path)
                if let parent = element.parent, besideFiles[above] == nil { besideFiles[above] = parent }
                while !above.isEmpty, occupied.insert(above).inserted { above = DevelopmentMarks.folder(of: above) }
            }
        }

        /// The element a removed thing of the folder `path` is drawn under: the folder's own box, the box its other
        /// files are in, or the nearest box above.
        func place(inFolder path: String) -> String? {
            var above = path
            while true {
                if let box = byPath[above] { return box.id }
                if let beside = besideFiles[above] { return beside }
                guard !above.isEmpty else { return nil }
                above = DevelopmentMarks.folder(of: above)
            }
        }
    }

    /// The elements of the session baseline that are gone: a removed file with the parts it had, the folder that went
    /// with its files, and a part removed from a file that is still there. A removed file the diagram still draws is
    /// no ghost: it is marked in place.
    static func ghosts(
        current: [DevelopmentElement], files: [String: DevelopmentFileState], baselineParts: [String: [DevelopmentPart]]
    ) -> [DevelopmentGhost] {
        guard !files.isEmpty else { return [] }
        let drawn = Drawn(current)
        var ghosts: [DevelopmentGhost] = []
        var goneFolders: [String: String] = [:]
        for path in files.keys.sorted() where files[path]?.status == .removed && drawn.byPath[path] == nil {
            let id = ghostPrefix + "file:" + path
            let own = folder(of: path)
            if own.isEmpty || drawn.occupied.contains(own) {
                ghosts.append(DevelopmentGhost(
                    id: id, parent: drawn.place(inFolder: own), name: (path as NSString).lastPathComponent, kind: "file", path: path))
            } else {
                // The folder went with its files: one ghost for the highest folder that has nothing left.
                var top = own
                while case let above = folder(of: top), !above.isEmpty, !drawn.occupied.contains(above) { top = above }
                if goneFolders[top] == nil {
                    let folderId = ghostPrefix + "dir:" + top
                    goneFolders[top] = folderId
                    ghosts.append(DevelopmentGhost(
                        id: folderId, parent: drawn.place(inFolder: folder(of: top)), name: (top as NSString).lastPathComponent,
                        kind: "dir", path: top))
                }
                ghosts.append(DevelopmentGhost(
                    id: id, parent: goneFolders[top], name: String(path.dropFirst(top.count + 1)), kind: "file", path: path))
            }
            for (index, part) in (baselineParts[path] ?? []).enumerated() {
                ghosts.append(DevelopmentGhost(id: ghostPrefix + "part:\(path)#\(index)", parent: id, name: part.name, kind: "entity", path: path))
            }
        }
        for path in baselineParts.keys.sorted() where files[path]?.status == .modified {
            guard let file = drawn.byPath[path], let parts = baselineParts[path] else { continue }
            var left = drawn.parts[path] ?? [:]
            for (index, part) in parts.enumerated() {
                if let count = left[part.name], count > 0 { left[part.name] = count - 1; continue }
                ghosts.append(DevelopmentGhost(
                    id: ghostPrefix + "part:\(path)#\(index)", parent: file.id, name: part.name, kind: "entity", path: path))
            }
        }
        return ghosts
    }
}
