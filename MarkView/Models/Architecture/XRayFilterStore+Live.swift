import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Answers that are still being written: their places and ratings are shown as they arrive.
extension XRayFilterStore {
    func receiveSearch(_ activity: CLICompletion.Activity, filterId: String, root: URL,
                       sections: [ArchitectureStore.BookSection]) {
        switch activity {
        case .read(let path):
            let base = root.standardizedFileURL.path + "/"
            host.setStatus("AI is reading " + (path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path))
        case .answerDelta(let text):
            liveSearch[filterId, default: ""] += text
            guard liveSearchPending.insert(filterId).inserted else { return }
            showLivePlacesSoon(filterId: filterId, root: root, sections: sections)
        default:
            break
        }
    }

    /// Shows the places of the answer written so far, after a short pause that gathers further text.
    private func showLivePlacesSoon(filterId: String, root: URL, sections: [ArchitectureStore.BookSection]) {
        let token = understandingTokens[filterId]
        tasks.store(Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            liveSearchPending.remove(filterId)
            guard !Task.isCancelled, understandingTokens[filterId] == token, let answer = liveSearch[filterId] else { return }
            let places = await Task.detached {
                XRaySearch.places(from: XRayDigest.completedObjects(in: answer, key: "steps"), root: root)
            }.value
            guard !Task.isCancelled, !places.isEmpty, var next = host.snapshot, liveSearch[filterId] != nil, understandingTokens[filterId] == token else { return }
            // Keyword candidates stay dashed until the answer is complete.
            var table = next.ratings[filterId] ?? [:]
            for (key, value) in Self.searchTable(places, sections: sections, confirmed: true) where value.level == "strong" {
                table[key] = value
            }
            next.ratings[filterId] = table
            if understandingAnswers[filterId] != nil { understandingRatings[filterId] = table }
            host.show(next)     // live; saved when the answer is complete
            host.bump()
        }, for: "live-search:" + filterId)
    }

    /// Ratings from the search's places: "strong" for every file with a place (and every
    /// document section a place falls in), "none" for nothing else — unrated means uncoloured.
    nonisolated static func searchTable(_ places: [XRaySearch.Place], sections: [ArchitectureStore.BookSection],
                                                confirmed: Bool) -> [String: ImportanceRater.Rating] {
        var table: [String: ImportanceRater.Rating] = [:]
        let byPath = Dictionary(grouping: places, by: \.path)
        for (path, found) in byPath {
            table["p:" + path] = .init(level: "strong", reason: XRaySearch.reason(for: found), provisional: !confirmed)
        }
        // Every section whose lines a place touches: nested sections and their parents alike.
        let sectionsByPath = Dictionary(grouping: sections, by: \.path)
        for (path, found) in byPath {
            for section in sectionsByPath[path] ?? [] {
                let inside = found.filter { $0.start <= section.end && $0.end >= section.line }
                if !inside.isEmpty {
                    table[section.id] = .init(level: "strong", reason: XRaySearch.reason(for: inside), provisional: !confirmed)
                }
            }
        }
        return table
    }

    /// Streamed rating answers, shown before the answer is complete.
    func receiveRatings(_ text: String, filter: ImportanceRater.Filter, keys: Set<String>) {
        let filterId = filter.id
        liveRatings[filterId, default: ""] += text
        guard liveRatingsPending.insert(filterId).inserted else { return }
        tasks.store(Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            liveRatingsPending.remove(filterId)
            guard !Task.isCancelled, let answer = liveRatings[filterId], var next = host.snapshot else { return }
            let rows = XRayDigest.completedObjects(in: answer, key: "ratings")
            let parsed = ImportanceRater.parse(["ratings": rows], keys: keys, filter: filter)
            guard !parsed.isEmpty else { return }
            for (k, value) in parsed { next.ratings[filterId, default: [:]][k] = value }
            host.show(next)     // live; saved when the answer is complete
            host.bump()
        }, for: "live-ratings:" + filterId)
    }
}
