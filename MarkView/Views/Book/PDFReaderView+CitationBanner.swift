import SwiftUI

/// The bar under the search field: what happened to the citation that was followed, or the one just saved.
extension PDFReaderView {
    @ViewBuilder
    var citationBanner: some View {
        if let notice = reader.citationNotice {
            switch notice {
            case .needsReview(let citation, let reason):
                reviewBanner(citation, reason: reason)
            case .relocated(let citation, let toPage):
                relocatedBanner(citation, toPage: toPage)
            }
        } else if let saved = savedCitation {
            savedBanner(saved.citation, to: saved.destination)
        }
    }

    @ViewBuilder
    private func reviewBanner(_ citation: PDFCitation, reason: PDFCitationMatcher.ReviewReason) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(palette.orange)
                .padding(.top, 2)
            reviewDetails(citation, reason: reason)
            Spacer(minLength: 8)
            icon("xmark", "Dismiss citation notice") { reader.clearCitationNotice() }
                .foregroundColor(palette.textDim)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(palette.bgBanner.overlay(palette.orange.opacity(0.14)))
        Divider()
    }

    private func reviewDetails(_ citation: PDFCitation, reason: PDFCitationMatcher.ReviewReason) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("Citation needs review")
                    .uiFont(size: 12, weight: .semibold)
                    .foregroundColor(palette.textBright)
                Text(citation.id)
                    .uiFont(size: 10, design: .monospaced)
                    .foregroundColor(palette.textDim)
            }
            Text(reason.message)
                .uiFont(size: 11)
                .foregroundColor(palette.text)
            Text("Original p. \(citation.page): “\(singleLinePreview(citation.quote))”")
                .uiFont(size: 11)
                .foregroundColor(palette.textDim)
                .lineLimit(2)
            let contextPreview = singleLinePreview(citation.surroundingText)
            if !contextPreview.isEmpty {
                Text("Context: \(contextPreview)")
                    .uiFont(size: 10)
                    .foregroundColor(palette.textDim)
                    .lineLimit(2)
            }
        }
    }

    @ViewBuilder
    private func relocatedBanner(_ citation: PDFCitation, toPage: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundColor(palette.accent)
            Text("Relocated citation to page \(toPage) (originally page \(citation.page))")
                .uiFont(size: 11)
                .foregroundColor(palette.text)
            Spacer(minLength: 8)
            icon("xmark", "Dismiss citation notice") { reader.clearCitationNotice() }
                .foregroundColor(palette.textDim)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(palette.bgBanner)
        Divider()
    }

    @ViewBuilder
    private func savedBanner(_ citation: PDFCitation, to destination: PDFCitationDestination) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(palette.green)
            Text("Saved \(citation.id) to \(destination.objectID) (\(destination.objectTitle))")
                .uiFont(size: 11)
                .foregroundColor(palette.text)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Open Note") {
                citationHost?.openNote(destination.url)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            icon("xmark", "Dismiss saved confirmation") { savedCitation = nil }
                .foregroundColor(palette.textDim)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(palette.bgBanner)
        Divider()
    }

    private func singleLinePreview(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
