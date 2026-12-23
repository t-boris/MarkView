import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The answers to the questions asked about an environment, with what the assistant is doing while it works.
struct AdvisorAnswers: View {
    @Environment(\.palette) private var palette
    @ObservedObject var advisor: DeploymentAdvisor
    let envID: String
    let continueInAgents: (String) -> Void

    var body: some View {
        if let exchange = advisor.latest(envID) {
            VStack(alignment: .leading, spacing: 6) {
                header(exchange)
                progress(exchange.state)
                if !exchange.answer.isEmpty {
                    Text(rendered(exchange.answer)).uiFont(size: 11).foregroundColor(palette.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }
                if !exchange.evidence.isEmpty {
                    Text("Read: " + exchange.evidence.joined(separator: " · ")).uiFont(size: 9).foregroundColor(palette.textDim).lineLimit(2)
                }
                if exchange.state == .done {
                    answerActions(exchange)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bg).cornerRadius(6)
        }
    }

    private func header(_ exchange: DeploymentAdvisor.Exchange) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(exchange.question).uiFont(size: 11, weight: .semibold).foregroundColor(palette.text).lineLimit(2)
            Spacer(minLength: 4)
            if case .working = exchange.state { Button("Stop") { advisor.cancel(envID) }.controlSize(.small) }
            else { clearButton }
        }
    }

    private var clearButton: some View {
        Button { advisor.clear(envID) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundColor(palette.textDim).help("Clear")
    }

    @ViewBuilder private func progress(_ state: DeploymentAdvisor.Exchange.State) -> some View {
        switch state {
        case .working(let step):
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text(step).uiFont(size: 10).foregroundColor(palette.textDim) }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").uiFont(size: 10).foregroundColor(palette.red).textSelection(.enabled)
        case .done: EmptyView()
        }
    }

    private func answerActions(_ exchange: DeploymentAdvisor.Exchange) -> some View {
        HStack(spacing: 8) {
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(exchange.answer, forType: .string) }
            Button("Continue in Agents") { continueInAgents(exchange.question) }
                .help("Ask the same in the Agents tab, where the assistant can run more commands")
        }.controlSize(.small)
    }

    private func rendered(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
