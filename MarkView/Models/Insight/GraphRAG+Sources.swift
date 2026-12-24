import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

extension GraphRAG {
    // MARK: - Payload limits (Recursive Insight)

    /// Per-file truncation cap (Decision 5 of tech-spec): files larger than this are truncated
    /// to the first 50 KB plus a `[truncated at 50KB]` marker before being placed in any prompt.
    private static let mapReducePerFileByteCap = 50 * 1024            // 50 KB
    /// Per-community payload cap (Decision 5): if the summed bytes of all XML-wrapped files of a
    /// community exceed this, the community is split into chunks ≤ 200 KB along file boundaries
    /// (XML tags are never broken). Each chunk becomes its own map call with the same label
    /// plus a `(chunk i/N)` suffix.
    static let mapReducePerCommunityByteCap = 200 * 1024      // 200 KB
    /// Above this much source text a prompt carries a catalog of the files instead of their
    /// bodies, and the CLI gets read-only access to the folder to open what it needs. There is
    /// no limit on the number of files.
    static let inlinePayloadBudget = 600 * 1024
    /// Per-section budget (up to five sections run at once).
    static let sectionPayloadBudget = 200 * 1024
    private static let catalogBudget = 120 * 1024

    /// One line per file (path, size, first heading); rolled up to folders when even the
    /// file list is too long.
    static func catalog(of files: [URL], relativeTo folderURL: URL) -> String {
        let base = folderURL.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var entries: [(path: String, bytes: Int, url: URL)] = []
        for url in files {
            let full = url.resolvingSymlinksInPath().standardizedFileURL.path
            let rel = full.hasPrefix(base) ? String(full.dropFirst(base.count)) : url.lastPathComponent
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            entries.append((rel, size, url))
        }
        entries.sort { $0.path < $1.path }
        var lines: [String] = []
        var bytes = 0
        for entry in entries {
            let head = (try? FileHandle(forReadingFrom: entry.url)).flatMap { handle -> String? in
                defer { try? handle.close() }
                let data = (try? handle.read(upToCount: 2048)) ?? Data()
                return String(decoding: data, as: UTF8.self).split(separator: "\n")
                    .first { $0.hasPrefix("#") }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) }
            } ?? ""
            let line = "- \(entry.path) (\(max(1, entry.bytes / 1024)) KB)" + (head.isEmpty ? "" : " — " + head)
            bytes += line.utf8.count
            lines.append(line)
            if bytes > catalogBudget { break }
        }
        if bytes <= catalogBudget { return lines.joined(separator: "\n") }
        // Too many files to list: one line per folder.
        var folders: [String: (count: Int, bytes: Int, samples: [String])] = [:]
        for entry in entries {
            let dir = (entry.path as NSString).deletingLastPathComponent
            var value = folders[dir] ?? (0, 0, [])
            value.count += 1
            value.bytes += entry.bytes
            if value.samples.count < 5 { value.samples.append((entry.path as NSString).lastPathComponent) }
            folders[dir] = value
        }
        return folders.sorted { $0.key < $1.key }.map { dir, v in
            return "- \(dir.isEmpty ? "." : dir)/ — \(v.count) files, \(max(1, v.bytes / 1024)) KB, e.g. " + v.samples.joined(separator: ", ")
        }.joined(separator: "\n")
    }

    static let folderAccessNote = """
    The source is too large to include in full. You get a catalog of its files instead; the \
    working directory is that folder and you may read any file in it (read-only) to ground \
    what you write. Read the files most relevant to your task; do not guess their content.
    """

    /// Total bytes the inline payload would take (each file capped like the payload itself).
    static func inlineBytes(_ files: [URL]) -> Int {
        files.reduce(0) { total, url in
            total + min((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0, mapReducePerFileByteCap)
        }
    }

    /// Allowed-character set for percent-encoding XML attribute values (file paths, community
    /// labels). Built from `.urlPathAllowed` minus the five XML metacharacters (`&<>"'`) and
    /// backtick. Without the explicit subtraction `&` and `'` would pass through unencoded —
    /// the round-2 fix tightens this so any attribute value is safe regardless of which quote
    /// style the wrapping uses, and so future maintainers cannot accidentally regress by
    /// switching to single-quoted attributes.
    private static let xmlAttrSafeCharacters: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.subtract(CharacterSet(charactersIn: "&'\"<>`"))
        return set
    }()

    // MARK: - Source files in a prompt

    /// The analysed folder, symlinks resolved, for containment checks and relative paths. The prefix ends with "/" so that
    /// `/Users/foo` does not contain `/Users/foobar`.
    struct SourceFolder {
        let path: String
        let prefix: String

        init(_ url: URL) {
            path = url.resolvingSymlinksInPath().standardizedFileURL.path
            prefix = path.hasSuffix("/") ? path : path + "/"
        }

        /// The path of `url` below the folder; nil for a file outside it.
        func relativePath(of url: URL) -> String? {
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
            if resolved == path { return url.lastPathComponent }
            return resolved.hasPrefix(prefix) ? String(resolved.dropFirst(prefix.count)) : nil
        }
    }

    /// One file as the prompt carries it: capped at 50 KB (Decision 5), its body unable to close the envelope, its path
    /// safe as an attribute.
    static func fileElement(path: String, body: String) -> String {
        // Body escaping: defeat prompt-injection envelope breakout by rewriting any literal
        // `<file>` / `</file>` / `<community>` / `</community>` inside data with a backslash
        // (see escapeXMLEnvelopeBreakout docstring). The system prompts tell the model
        // about this convention so it doesn't treat `<\/file>` as meaningful content.
        let escapedBody = escapeXMLEnvelopeBreakout(truncated(body))
        return "<file path=\"\(attributeValue(path))\">\n\(escapedBody)\n</file>"
    }

    /// Per-file 50 KB truncation (Decision 5). Strict `>` — exactly 50 KB is kept.
    private static func truncated(_ body: String) -> String {
        guard body.utf8.count > mapReducePerFileByteCap else { return body }
        let bytes = Array(body.utf8.prefix(mapReducePerFileByteCap))
        return String(decoding: bytes, as: UTF8.self) + "\n\n[truncated at 50KB]\n"
    }

    /// Attribute escaping: percent-encode the value, explicitly subtracting the five XML
    /// metacharacters (`&<>"'`) plus backtick from `.urlPathAllowed` so they all encode
    /// as `%XX` regardless of whether the wrapping uses double or single quotes.
    static func attributeValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: xmlAttrSafeCharacters)
            ?? value.replacingOccurrences(of: "\"", with: "%22")
    }

    /// Defeats prompt-injection envelope breakout by neutralising any literal occurrence of
    /// `<file ...>`, `</file>`, `<community ...>`, `</community>` inside file body data.
    /// Without this transform a single attacker-planted `.md` file could close the data
    /// envelope from the model's point of view (the system prompt instruction-isolation hint
    /// is a hint, not a parser) and inject fresh instructions. We rewrite the slash with a
    /// backslash prefix (`<\/file>`, `<\file `) which is unambiguous to the model and
    /// reversible by a human reader if they want to quote the original. Case-insensitive and
    /// whitespace-tolerant variants are also handled (`< /file >`, `</  file>`) so the
    /// attacker cannot bypass with whitespace tricks.
    ///
    /// Pure function; safe to call on potentially huge bodies (a few extra passes over the
    /// string are negligible compared to the LLM round-trip).
    private static func escapeXMLEnvelopeBreakout(_ body: String) -> String {
        // Order matters: handle the longer alternatives first so they don't shadow the shorter
        // ones (e.g. neutralise `</community>` before any opportunistic `<community` would
        // re-match). All four use case-insensitive regex so attempts like `</FILE>` are caught.
        // The replacement inserts a backslash between `<` and the rest, which the model is
        // told (in the map system prompt) is the escape convention.
        //
        // ESCAPE-LEVEL NOTE (round-2 fix): the replacement string is consumed TWICE — once by
        // the Swift compiler (literal-string escape: `\\` -> 1 backslash) and once by the
        // NSRegularExpression template engine (template escape: `\\` -> 1 literal backslash;
        // a lone `\` before a non-special char is silently dropped). To emit ONE literal
        // backslash into the output we therefore need FOUR backslashes in the Swift source:
        // Swift `"\\\\"` -> in-memory `\\` -> template-emitted `\`.
        //
        // SANITY: escapeXMLEnvelopeBreakout("a</file>b") MUST equal "a<\/file>b" and must NOT
        // contain the substring "</file>". Trace:
        //   regex `<\s*/\s*file\s*>` matches `</file>`
        //   Swift literal "<\\\\/file>" -> in-memory `<\\/file>` (4 chars between < and /file>)
        //   NSRegularExpression template `<\\/file>` -> emitted `<\/file>` (one literal `\`)
        //   final: "a<\/file>b" — `<` is followed by `\`, not `/`, so the closing tag is broken.
        var out = body
        let patterns: [(pattern: String, replacement: String)] = [
            (#"<\s*/\s*file\s*>"#, "<\\\\/file>"),       // -> emits literal `<\/file>`
            (#"<\s*/\s*community\s*>"#, "<\\\\/community>"), // -> emits literal `<\/community>`
            (#"<\s*file(\s)"#, "<\\\\file$1"),       // opening `<file ` with attrs -> `<\file `
            (#"<\s*community(\s)"#, "<\\\\community$1") // opening `<community ` with attrs
        ]
        for (pattern, replacement) in patterns {
            out = out.replacingOccurrences(
                of: pattern,
                with: replacement,
                options: [.regularExpression, .caseInsensitive]
            )
        }
        return out
    }
}
