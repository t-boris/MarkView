import AppKit
import SwiftUI

extension QALiveRunView {
    // MARK: The end of every branch

    var results: some View {
        let completed = run.results.filter { $0.verdict.outcome != .uncovered }
        let uncovered = run.results.filter { $0.verdict.outcome == .uncovered }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Branch results").uiFont(size: 11, weight: .semibold)
                Text("\(run.results.count) / \(run.branchCount)").uiFont(size: 10).foregroundColor(palette.textDim)
                Spacer()
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    resultRows(completed: completed, uncovered: uncovered)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityRepresentation { accessibleResultRows(completed: completed, uncovered: uncovered) }
            }.frame(maxHeight: 240)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgSidebar)
    }

    private func accessibleResultRows(completed: [QACheckResult], uncovered: [QACheckResult]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(completed) { resultRow($0) }
            if !uncovered.isEmpty {
                Button("Not executed (\(uncovered.count))") { showUncovered.toggle() }
                    .accessibilityValue(showUncovered ? "Expanded" : "Collapsed")
                if showUncovered { uncoveredRows(uncovered) }
            }
            if let notice = run.notice { Text(notice).uiFont(size: 10.5).foregroundColor(palette.orange) }
        }
    }

    @ViewBuilder private func resultRows(completed: [QACheckResult], uncovered: [QACheckResult]) -> some View {
        ForEach(completed) { resultRow($0) }
        if !uncovered.isEmpty {
            DisclosureGroup(isExpanded: $showUncovered) {
                VStack(alignment: .leading, spacing: 8) { uncoveredRows(uncovered) }.padding(.top, 6)
            } label: {
                Text("Not executed (\(uncovered.count))").uiFont(size: 11, weight: .medium)
            }
        }
        if let notice = run.notice { Text(notice).uiFont(size: 10.5).foregroundColor(palette.orange) }
    }

    private func uncoveredRows(_ uncovered: [QACheckResult]) -> some View {
        ForEach(uncovered) { resultRow($0) }
    }

    private func resultRow(_ result: QACheckResult) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(result.verdict.outcome.label).uiFont(size: 10.5, weight: .semibold).foregroundColor(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(tint(result.verdict.outcome)))
                Text(run.labels[result.branch] ?? result.branch).uiFont(size: 11.5, weight: .medium).lineLimit(2)
                Spacer(minLength: 0)
                if result.verdict.outcome != .passed, let node = result.verdict.node ?? (result.verdict.outcome == .interrupted ? result.steps.last?.node : nil) {
                    retryButton(branch: result.branch, node: node)
                }
                if let video = run.videos[result.branch] {
                    videoButton(video)
                }
            }
            if !result.verdict.reason.isEmpty {
                Text(result.verdict.reason).uiFont(size: 10.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            if result.effort.interactions > 0 {
                Text(run.effortSummary(result)).uiFont(size: 10.5).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func retryButton(branch: String, node: String) -> some View {
        Button("Retry from this step") { onRestart(QAStartPoint(branch: branch, node: node)) }
            .buttonStyle(.borderless).uiFont(size: 10.5)
    }

    private func videoButton(_ video: URL) -> some View {
        Button { NSWorkspace.shared.open(video) } label: { Label("Video", systemImage: "play.rectangle") }
            .buttonStyle(.borderless).uiFont(size: 10.5)
    }

    private func tint(_ outcome: QAOutcome) -> Color {
        switch outcome {
        case .passed: return palette.green
        case .failed: return palette.red
        case .blocked, .interrupted: return palette.orange
        case .uncovered: return palette.textDim
        }
    }
}
