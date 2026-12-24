import Foundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Window coordinator for saving PDF passage citations into feature research notes and requirements,
/// and reopening saved citations from Markdown back to the highlighted passage in the PDF reader.
@MainActor
final class PDFCitationCoordinator: PDFCitationHost {
    private weak var host: (any FeatureFlowTabs)?
    private let project: ProjectContext
    private let tabs: TabsController
    private let features: FeatureStore

    init(host: any FeatureFlowTabs, project: ProjectContext, tabs: TabsController, features: FeatureStore) {
        self.host = host
        self.project = project
        self.tabs = tabs
        self.features = features
    }

    var projectRoot: URL? { project.projectFolder ?? features.root }

    func destinations() -> [PDFCitationDestination] {
        guard let root = projectRoot else { return [] }
        let activeSlug = features.activeSlug
        let sortedFeatures = features.features.sorted { lhs, rhs in
            let lhsActive = lhs.slug == activeSlug
            let rhsActive = rhs.slug == activeSlug
            if lhsActive != rhsActive { return lhsActive }
            let order = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.slug < rhs.slug
        }

        var result: [PDFCitationDestination] = []
        for feature in sortedFeatures {
            let research = feature.list(.research).sorted {
                $0.id.localizedStandardCompare($1.id) == .orderedAscending
            }
            let requirements = feature.list(.requirement).sorted {
                $0.id.localizedStandardCompare($1.id) == .orderedAscending
            }
            for object in research + requirements {
                result.append(PDFCitationDestination(
                    id: "\(feature.slug)/\(object.id)",
                    featureSlug: feature.slug,
                    featureTitle: feature.title,
                    objectID: object.id,
                    objectTitle: object.title,
                    kind: object.kind == .research ? .researchNote : .requirement,
                    url: object.url,
                    projectRoot: root,
                    claimCount: (object.front["claims"]?.list ?? []).count
                ))
            }
        }
        return result
    }

    func saveCitation(_ selection: PDFCitationSelection, from pdfURL: URL, allowsCopying: Bool,
                      to destination: PDFCitationDestination) throws -> PDFCitation {
        guard allowsCopying else { throw PDFCitationError.copyingProhibited }
        guard !selection.quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PDFCitationError.emptySelection
        }
        guard PDFCitationPaths.projectRelativePath(for: destination.url, in: destination.projectRoot) != nil,
              let relativePDF = PDFCitationPaths.projectRelativePath(for: pdfURL, in: destination.projectRoot) else {
            throw PDFCitationError.outsideProject
        }

        let diskText: String
        do {
            diskText = try String(contentsOf: destination.url, encoding: .utf8)
        } catch {
            throw PDFCitationError.destinationUnavailable
        }

        let draft = PDFCitation(
            id: "",
            document: relativePDF,
            passage: .init(page: selection.page, quote: selection.quote, prefix: selection.prefix, suffix: selection.suffix),
            anchor: .init(documentHash: selection.documentHash, pageRanges: selection.pageRanges)
        )
        let today = FeatureStore.today
        let (updated, saved) = try PDFCitationMarkdown.appending(
            draft,
            noteURL: destination.url,
            projectRoot: destination.projectRoot,
            to: diskText,
            updatedDate: today
        )

        do {
            try AtomicFile.write(updated, to: destination.url)
        } catch {
            throw PDFCitationError.writeFailed(error.localizedDescription)
        }

        tabs.fileRewritten(destination.url, content: updated) { edited in
            adding(saved, toEdited: edited, of: destination, on: today)
        }
        features.reloadSync(destination.featureSlug)
        return saved
    }

    /// The citation added to the note's unsaved text too, so saving the tab does not drop it; nil when that text cannot take it.
    private func adding(_ citation: PDFCitation, toEdited edited: String, of destination: PDFCitationDestination,
                        on date: String) -> String? {
        do {
            return try PDFCitationMarkdown.appending(
                citation,
                noteURL: destination.url,
                projectRoot: destination.projectRoot,
                to: edited,
                updatedDate: date
            ).markdown
        } catch {
            // The tab keeps its unsaved text as it is; the citation is in the note on disk.
            AppLog.workspace.error("Could not add the PDF citation to the edited note: \(error.localizedDescription)")
            return nil
        }
    }

    func openNote(_ url: URL) {
        host?.openFile(url)
    }

    func openCitation(id: String, fromNote noteURL: URL?) {
        guard let noteURL else { return }
        let markdown = tabs.content(ofOpen: noteURL) ?? (try? String(contentsOf: noteURL, encoding: .utf8))
        guard let markdown, let citation = PDFCitationMarkdown.citation(id: id, in: markdown) else { return }

        guard let noteProjectRoot = PDFCitationPaths.projectRoot(forNote: noteURL, openProjectRoot: projectRoot),
              let pdfURL = PDFCitationPaths.resolve(relativePath: citation.document, in: noteProjectRoot) else {
            persistReviewStatus(
                citationID: id,
                needsReview: true,
                reason: PDFCitationMatcher.ReviewReason.documentMissing.message,
                inNote: noteURL
            )
            return
        }

        host?.openFile(pdfURL)
        guard let reader = pdfReader(for: pdfURL) else { return }
        reader.openCitationWhenReady(citation, url: pdfURL) { [weak self] outcome in
            switch outcome {
            case .resolved:
                self?.persistReviewStatus(citationID: id, needsReview: false, reason: nil, inNote: noteURL)
            case .needsReview(let reason):
                self?.persistReviewStatus(citationID: id, needsReview: true, reason: reason.message, inNote: noteURL)
            }
        }
    }

    func persistReviewStatus(citationID: String, needsReview: Bool, reason: String?, inNote noteURL: URL) {
        guard let diskText = try? String(contentsOf: noteURL, encoding: .utf8) else { return }
        let today = FeatureStore.today
        guard let (updated, changed) = try? PDFCitationMarkdown.updatingReviewStatus(
            id: citationID,
            needsReview: needsReview,
            reason: reason,
            in: diskText,
            updatedDate: today
        ), changed else { return }

        do {
            try AtomicFile.write(updated, to: noteURL)
        } catch {
            AppLog.workspace.error("Could not persist PDF citation review status: \(error.localizedDescription)")
            return
        }

        tabs.fileRewritten(noteURL, content: updated) { edited in
            do {
                return try PDFCitationMarkdown.updatingReviewStatus(
                    id: citationID,
                    needsReview: needsReview,
                    reason: reason,
                    in: edited,
                    updatedDate: today
                ).markdown
            } catch {
                // The tab keeps its unsaved text as it is; the status is in the note on disk.
                AppLog.workspace.error("Could not apply the PDF citation review status to the edited note: \(error.localizedDescription)")
                return nil
            }
        }
        if let located = features.locate(noteURL) {
            features.reloadSync(located.feature.slug)
        }
    }

    private func pdfReader(for pdfURL: URL) -> PDFReaderController? {
        let target = pdfURL.standardizedFileURL
        if let tab = tabs.openTabs.first(where: { $0.url.standardizedFileURL == target }),
           case .pdf(let reader) = tab.kind {
            return reader
        }
        let resolved = target.resolvingSymlinksInPath()
        if let tab = tabs.openTabs.first(where: { $0.url.resolvingSymlinksInPath().standardizedFileURL == resolved }),
           case .pdf(let reader) = tab.kind {
            return reader
        }
        if case .pdf(let reader)? = tabs.activeTab?.kind {
            return reader
        }
        return nil
    }
}
