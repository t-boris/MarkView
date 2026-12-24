import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// What a person does with an environment: ask the assistant about it, read its logs and run commands on it.
extension EnvironmentDetail {
    /// Ask the assistant about this environment; it looks with the markview_deployments tools.
    var assistantCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundColor(palette.purple)
                Text("ASK THE AI ABOUT THIS ENVIRONMENT").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            }
            DictationInput(text: $question, isFocused: { questionFocused }, resetOn: env.id) { voice in
                questionField(voice)
            }
            quickQuestionRow
            AdvisorAnswers(advisor: host.advisor, envID: env.id) { q in askInAgents(q) }
            Text("MarkView looks at the environment, reads the logs that matter (read-only) and your project's assistant answers from that. To go further, continue in the Agents tab: there it can run more commands, and anything that changes something is shown to you here first.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgSidebar).cornerRadius(6)
    }

    private var quickQuestionRow: some View {
        HStack(spacing: 6) {
            ForEach(quickQuestions, id: \.self) { q in
                Button(q) { ask(q) }.buttonStyle(.bordered).controlSize(.small)
            }
            Spacer(minLength: 0)
        }
    }

    private var quickQuestions: [String] {
        state.problem != nil
            ? ["Help me connect", "What could be wrong?"]
            : ["Is it healthy?", "Look for errors in the logs", "Why is it slow?"]
    }

    private func questionField(_ voice: DictationParts) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField("e.g. Why is it slow? Is the database fine? What failed in the last hour?", text: $question)
                    .textFieldStyle(.roundedBorder).onSubmit { ask(question) }
                    .focused($questionFocused)
                voice.mic()
                Button("Ask") { ask(question) }.disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("MarkView looks, reads the logs and the assistant answers here")
                Button { askInAgents(question) } label: { Image(systemName: "terminal") }
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Ask in the Agents tab instead: the assistant there can run more commands (changes ask you first)")
            }
            voice.status
        }
    }

    /// The answer appears here: state and logs are read by MarkView, the project's own assistant reads them.
    func ask(_ text: String, log: String? = nil, logTitle: String? = nil) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        host.advise(q, env: env, log: log.map { (logTitle ?? "Log", $0) })
        question = ""
    }

    /// The same question in the Agents tab, where the assistant can run commands (with your approval for changes).
    private func askInAgents(_ text: String, log: String? = nil, logTitle: String? = nil) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        host.askAssistant(env.id, question: q, logTitle: logTitle, log: log)
        question = ""
    }

    var logs: some View {
        let sources = store.logSources(env.id)
        return VStack(alignment: .leading, spacing: 6) {
            Text("LOGS").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            logControls(sources)
            if logText.isEmpty && !running {
                Text("Pick a log and Fetch. These are read-only commands: the system's journal and one log per service and container.").uiFont(size: 10).foregroundColor(palette.textDim)
            }
            if !logText.isEmpty {
                logView
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgSidebar).cornerRadius(6)
        .onAppear { if logSource.isEmpty { logSource = sources.first?.id ?? "" } }
    }

    private func logControls(_ sources: [LogSource]) -> some View {
        HStack {
            Picker("", selection: $logSource) {
                ForEach(sources) { Text($0.title).tag($0.id) }
            }.labelsHidden().frame(maxWidth: 220)
            Button("Fetch") { fetchLog() }.disabled(running || logSource.isEmpty)
            TextField("Filter", text: $logFilter).textFieldStyle(.roundedBorder).frame(minWidth: 80, maxWidth: 160)
            if !logText.isEmpty {
                askAboutLogButton(title: sources.first { $0.id == logSource }?.title)
            }
            Spacer(minLength: 0)
        }
    }

    private func askAboutLogButton(title: String?) -> some View {
        Button { ask("Read this log: what stands out, and what should I do?", log: logText, logTitle: title) } label: { Label("Ask AI", systemImage: "sparkles") }
            .help("Send what is on screen to the assistant")
    }

    private var logView: some View {
        ScrollView {
            Text(filteredLog).uiFont(size: 10, design: .monospaced).foregroundColor(palette.text).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: 240).padding(6).background(palette.bgInput).cornerRadius(4)
    }

    private var filteredLog: String {
        guard !logFilter.isEmpty else { return logText }
        return logText.split(separator: "\n", omittingEmptySubsequences: false).filter { $0.localizedCaseInsensitiveContains(logFilter) }.joined(separator: "\n")
    }

    private func fetchLog() {
        guard let source = store.logSources(env.id).first(where: { $0.id == logSource }) else { return }
        store.startLogFetch(source.command, on: env.id)
    }

    var commandBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("RUN A COMMAND").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            HStack {
                TextField(env.kind == .cloud ? "e.g. vercel logs my-deployment" : "e.g. journalctl -u myapp -n 100 --no-pager", text: $command)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11, design: .monospaced)).onSubmit(runCommand)
                Button("Run", action: runCommand).disabled(running || command.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !command.trimmingCharacters(in: .whitespaces).isEmpty { riskChip }
            if let output {
                ScrollView { Text(output).uiFont(size: 10, design: .monospaced).foregroundColor(palette.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 260).padding(6).background(palette.bgInput).cornerRadius(4)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgSidebar).cornerRadius(6)
    }

    @ViewBuilder private var riskChip: some View {
        switch CommandPolicy.classify(command) {
        case .readOnly: Label("Read-only: runs at once", systemImage: "eye").uiFont(size: 10).foregroundColor(palette.green)
        case .needsConfirmation(let why): Label("Asks you first: \(why)", systemImage: "hand.raised").uiFont(size: 10).foregroundColor(palette.orange)
        case .blocked(let why): Label(why, systemImage: "nosign").uiFont(size: 10).foregroundColor(palette.red)
        }
    }

    private func runCommand() {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running else { return }
        store.startCommand(text, on: env.id)
    }

    var activity: some View {
        let entries = store.log.filter { $0.environment == env.id && $0.origin != "Refresh" }.suffix(8).reversed()
        return Group {
            if !entries.isEmpty {
                EnvironmentActivityList(entries: Array(entries))
            }
        }
    }
}

/// The last commands run on an environment, by the person and by the assistant.
struct EnvironmentActivityList: View {
    @Environment(\.palette) private var palette
    let entries: [CommandLogEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("RECENT COMMANDS").uiFont(size: 9, weight: .semibold).foregroundColor(palette.textDim)
            ForEach(entries) { e in row(e) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(palette.bgSidebar).cornerRadius(6)
    }

    private func row(_ e: CommandLogEntry) -> some View {
        HStack(spacing: 8) {
            Text(e.time.formatted(date: .omitted, time: .standard)).uiFont(size: 10).foregroundColor(palette.textDim)
            Text(e.origin).uiFont(size: 10, weight: .medium).foregroundColor(e.origin == "You" ? palette.blue : palette.purple)
            Text(e.command).uiFont(size: 10, design: .monospaced).foregroundColor(palette.text).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(e.outcome + (e.status.map { " (\($0))" } ?? "")).uiFont(size: 10).foregroundColor(e.outcome == "ran" ? palette.textDim : palette.orange)
        }
    }
}
