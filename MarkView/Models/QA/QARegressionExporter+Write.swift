import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// Writing an export bundle to disk: the leak scan, the path checks and the atomic writes.

extension QARegressionExporter {
    private static let binaryExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]

    /// Writes every file of `bundle` atomically inside `directory` and returns the written `.spec.mjs` URL.
    @discardableResult
    static func write(
        _ bundle: QARegressionExportBundle,
        to directory: URL,
        allowedRoot: URL? = nil
    ) throws -> URL {
        try scanForLeakedSecrets(in: bundle.files)
        try validateDestination(directory, allowedRoot: allowedRoot)

        try validateRelativePath(bundle.specFileName)
        for file in bundle.files {
            try validateRelativePath(file.relativePath)
        }

        let canonicalDirectory = ProjectPaths.canonical(directory)
        let destinations = try destinations(of: bundle.files, in: canonicalDirectory)

        let specURL = canonicalDirectory.appendingPathComponent(bundle.specFileName)
        guard ProjectPaths.containsStrictly(specURL, root: canonicalDirectory) else {
            throw QARegressionExportError.invalidDestination(
                "Spec file name \"\(bundle.specFileName)\" escapes the export directory."
            )
        }

        try writeAtomically(destinations, in: canonicalDirectory)
        return specURL
    }

    private static func validateDestination(_ directory: URL, allowedRoot: URL?) throws {
        guard directory.isFileURL else {
            throw QARegressionExportError.invalidDestination("Destination must be a file URL.")
        }
        if let allowedRoot {
            guard ProjectPaths.containsStrictly(directory, root: allowedRoot) else {
                throw QARegressionExportError.invalidDestination(
                    "Destination \"\(directory.path)\" must be strictly inside \"\(allowedRoot.path)\"."
                )
            }
        }
    }

    private static func destinations(
        of files: [QARegressionExportFile],
        in canonicalDirectory: URL
    ) throws -> [(file: QARegressionExportFile, url: URL)] {
        var destinations: [(file: QARegressionExportFile, url: URL)] = []
        destinations.reserveCapacity(files.count)
        for file in files {
            let destination = canonicalDirectory.appendingPathComponent(file.relativePath)
            guard ProjectPaths.containsStrictly(destination, root: canonicalDirectory) else {
                throw QARegressionExportError.invalidDestination(
                    "File path \"\(file.relativePath)\" escapes the export directory."
                )
            }
            destinations.append((file, destination))
        }
        return destinations
    }

    private static func writeAtomically(
        _ destinations: [(file: QARegressionExportFile, url: URL)],
        in canonicalDirectory: URL
    ) throws {
        do {
            try FileManager.default.createDirectory(at: canonicalDirectory, withIntermediateDirectories: true)
            for item in destinations {
                let parent = item.url.deletingLastPathComponent()
                if parent.path != canonicalDirectory.path {
                    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                try AtomicFile.write(item.file.data, to: item.url)
            }
        } catch let error as QARegressionExportError {
            throw error
        } catch {
            throw QARegressionExportError.writeFailed(error.localizedDescription)
        }
    }

    static func scanForLeakedSecrets(in files: [QARegressionExportFile]) throws {
        var findings: [String] = []
        var seen = Set<String>()
        for file in files {
            let ext = URL(fileURLWithPath: file.relativePath).pathExtension.lowercased()
            if binaryExtensions.contains(ext) { continue }
            guard let text = file.text else { continue }
            for label in QASecretGuard.detectLeakedSecrets(in: text) {
                let entry = "\(file.relativePath): \(label)"
                if seen.insert(entry).inserted {
                    findings.append(entry)
                }
            }
        }
        if !findings.isEmpty {
            throw QARegressionExportError.secretLeak(findings)
        }
    }

    private static func validateRelativePath(_ relativePath: String) throws {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QARegressionExportError.invalidDestination("Export file path cannot be empty.")
        }
        guard !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~"), !trimmed.contains("\\"), !trimmed.contains("\0") else {
            throw QARegressionExportError.invalidDestination("Unsafe export file path \"\(relativePath)\".")
        }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        for component in components {
            if component.isEmpty || component == "." || component == ".." {
                throw QARegressionExportError.invalidDestination("Path traversal or empty segment in \"\(relativePath)\".")
            }
        }
    }
}
