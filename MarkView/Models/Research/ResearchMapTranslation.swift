import Foundation

/// Translating a research map (REQ-014, DEC-015).
///
/// The AI never sees or writes the map file. It receives the texts of a batch of nodes keyed by node id and
/// answers with the same texts in the other language. This module builds that request, reads and checks the
/// answer, and applies the texts onto a copy of the parsed map, so that whatever the model answers, ids,
/// parents, order, links, numbers, colours, icons, shapes, sizes, positions, layout, `visual`, evidence labels
/// and evidence sources stay exactly as they were. Foundation only: no UI, no AI call, no file access.
///
/// The job does the rest: for each batch of `batches(of:)` it asks `prompt(map:ids:language:)`, `parse`s the
/// answer, `check`s it, asks again for `repairIds` with `repairPrompt` (twice at most), `merged` the repairs
/// into the answer and `apply`s it.
enum ResearchMapTranslation {

    // MARK: - Languages and file names

    /// The languages the app offers, in menu order; the person may also type another.
    static var languages: [(name: String, code: String)] { ResearchMap.languages.map { ($0.name, $0.code) } }

    /// Names the person may type (English or native) and the file-name code of each.
    private static let codeByName: [String: String] = [
        "english": "en", "английский": "en", "russian": "ru", "русский": "ru", "german": "de", "deutsch": "de", "немецкий": "de",
        "spanish": "es", "español": "es", "испанский": "es", "french": "fr", "français": "fr", "французский": "fr",
        "italian": "it", "italiano": "it", "portuguese": "pt", "português": "pt", "chinese": "zh", "japanese": "ja",
        "korean": "ko", "ukrainian": "uk", "українська": "uk", "polish": "pl", "polski": "pl", "dutch": "nl", "turkish": "tr",
    ]
    private static let knownCodes = Set(codeByName.values)

    /// The code a translated map's file name carries for a language name: `en` for "English", `ru` for "Русский"; a name
    /// that is not known becomes its first ASCII letters ("Klingon" gives "klingon"), or "translated" when it has none.
    static func languageCode(for name: String) -> String {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let code = codeByName[key] { return code }
        if knownCodes.contains(key) { return key }
        var slug = ""
        for scalar in key.unicodeScalars where scalar.isASCII && CharacterSet.alphanumerics.contains(scalar) { slug.unicodeScalars.append(scalar) }
        slug = String(slug.prefix(12))
        return slug.isEmpty ? "translated" : slug
    }

    /// `plan.md` and "en" give `plan-en.md`; a language code the name already ends with is replaced
    /// (`plan-ru.md` and "en" give `plan-en.md`). The job picks a free name itself.
    static func translatedFileName(for file: String, code: String) -> String {
        let ns = file as NSString
        let ext = ns.pathExtension
        var stem = ns.deletingPathExtension
        if let dash = stem.lastIndex(of: "-"), dash != stem.startIndex {
            let suffix = String(stem[stem.index(after: dash)...]).lowercased()
            if knownCodes.contains(suffix) { stem = String(stem[..<dash]) }
        }
        return stem + "-" + code + (ext.isEmpty ? "" : "." + ext)
    }

    /// The copy written before a map is replaced by its translation: `plan.md` gives `plan-before-translation.md`.
    static func backupFileName(for file: String) -> String {
        let ns = file as NSString
        let ext = ns.pathExtension
        return ns.deletingPathExtension + "-before-translation" + (ext.isEmpty ? "" : "." + ext)
    }

    // MARK: - Batches

    static let batchSize = 20

    /// Node ids in map order, `size` at a time. The first batch holds the root, so it carries the title and the question.
    static func batches(of map: ResearchMap, size: Int = batchSize) -> [[String]] {
        let ids = map.nodes.map(\.id)
        let step = max(1, size)
        return stride(from: 0, to: ids.count, by: step).map { Array(ids[$0..<min($0 + step, ids.count)]) }
    }
}
