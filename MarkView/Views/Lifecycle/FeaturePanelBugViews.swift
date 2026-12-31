import SwiftUI

// Bug investigation: a bug report's open questions, the discussion box and the attachments.

/// A bug report's investigation: the questions still open, what was answered, and the fix.
struct BugPanelView: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    @EnvironmentObject private var flow: FeatureFlowCoordinator
    @ObservedObject var store: FeatureStore
    let bug: BugReport
    @State private var showAnswered = false

    private var checking: Bool { assistant.isRunning("validity:bug:" + bug.key) }
    private var answering: Bool { assistant.isRunning("discuss:bug:" + bug.key) }
    /// Answering in the discussion or investigating: the report is still changing (BUG-141).
    private var busy: Bool { assistant.isWorkingOnBug(bug.key) }

    /// The end of the conversation, scrolled into view when a new entry arrives.
    static let conversationEnd = "bug-conversation-end"

    var body: some View {
        let reportPath = store.relativePath(bug.url)
        VStack(alignment: .leading, spacing: 10) {
            reportHeader
            IssueLifecycleSection(store: store, kind: .bug, issue: bug.key, reportPath: reportPath, status: bug.status)
                .id("lifecycle-bug-\(reportPath)")
            CycleTimeLink(kind: .bug, issue: bug.key)
            if let root = store.root { TaskUsageLine(task: .bug(bug.key), root: root) }
            investigation
            if !bug.validity.isEmpty { markdownSection("Validity check", bug.validity) }
            if !bug.discussion.isEmpty { markdownSection("Discussion", bug.discussion) }
            // The questions follow the conversation that asked them, right above the discussion box.
            if !bug.openQuestions.isEmpty { openQuestions }
            Color.clear.frame(height: 1).id(Self.conversationEnd)
            answered
        }
    }

    private var reportHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "ladybug").uiFont(size: 10)
                    .foregroundColor(["critical", "high"].contains(bug.severity) ? palette.red : palette.orange)
                Text(bug.key).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
                if !bug.severity.isEmpty {
                    Text(bug.severity.uppercased()).uiFont(size: 8, weight: .bold).foregroundColor(palette.textDim)
                }
                IssueLinks(numbers: bug.issueNumbers)
                Spacer()
                statusMenu
            }
            Text(bug.title).uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusMenu: some View {
        let reportPath = store.relativePath(bug.url)
        return Menu {
            ForEach(store.lifecycle.workflow.bug.statuses) { status in
                Button((status.id == IssueStatus.normalize(bug.status) ? "✓ " : "") + status.title) {
                    LifecycleStatusChange.start(store: store, kind: .bug, issue: bug.key, reportPath: reportPath, to: status.id)
                }
            }
        } label: {
            Text(bug.status.capitalized).uiFont(size: 10, weight: .semibold)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Bug status")
    }

    private var investigation: some View {
        PanelSection(title: "Investigation") {
            progress
            readinessHint
            investigationActions
        }
    }

    @ViewBuilder
    private var progress: some View {
        if busy {
            Working(text: answering ? "Answering in the discussion…"
                        : checking ? "Checking whether the bug still exists on main…"
                        : "Investigating — reading the code and refining the report…")
        }
    }

    @ViewBuilder
    private var readinessHint: some View {
        if bug.openQuestions.isEmpty && !busy {
            Text(bug.readyToFix
                 ? "The assistant proposes handing this bug to development: confirm the handoff, or keep discussing below."
                 : "Discuss the bug below: the assistant answers, asks what is still open, and proposes the handoff when nothing that matters is left.")
                .uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var investigationActions: some View {
        FlowButtons {
            if bug.readyToFix && store.lifecycle.canStartByHandoff(.bug, bug.key) {
                SmallButton(title: "Confirm handoff", icon: "checkmark.circle", prominent: true) {
                    flow.fixBugWithAI(bug.url)
                }
                .disabled(busy)
                .help("Confirm the AI's readiness proposal and hand this bug to implementation")
            }
            SmallButton(title: "Fix with AI", icon: "hammer", prominent: true) { flow.fixBugWithAI(bug.url) }
                .disabled(busy)
                .help(busy ? "Wait until the assistant has answered or finished investigating (or stop it); the report is still changing."
                           : "The report goes to the assistant in the Terminal tab: reproduce, find the root cause, fix, verify. Status becomes Fixing.")
            SmallButton(title: "Investigate", icon: "magnifyingglass") { assistant.start("bug:" + bug.key) { await $0.investigateBug(bug.url) } }
                .disabled(busy)
                .help("First checks whether the bug still exists on main (an already fixed bug is closed). Otherwise the AI reads the code again with the discussion so far, rewrites the report and asks what is still missing")
        }
    }

    private func markdownSection(_ title: String, _ text: String) -> some View {
        PanelSection(title: title) {
            Text(panelMarkdown(text)).uiFont(size: 10)
                .foregroundColor(palette.text).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var openQuestions: some View {
        PanelSection(title: "Open questions") {
            ForEach(bug.openQuestions) { question in
                BugQuestionCard(bug: bug, question: question, busy: busy)
            }
        }
    }

    @ViewBuilder
    private var answered: some View {
        if !bug.answeredQuestions.isEmpty {
            Button(action: { showAnswered.toggle() }) {
                HStack(spacing: 4) {
                    Image(systemName: showAnswered ? "chevron.down" : "chevron.right").uiFont(size: 8)
                    Text("ANSWERED (\(bug.answeredQuestions.count))").uiFont(size: 9, weight: .bold)
                }.foregroundColor(palette.textDim)
            }.buttonStyle(.plain)
            if showAnswered {
                ForEach(bug.answeredQuestions) { answeredRow($0) }
            }
        }
    }

    private func answeredRow(_ question: BugQuestion) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(question.id)  \(question.text)").uiFont(size: 10).foregroundColor(palette.text)
            Text("→ " + question.answer).uiFont(size: 10)
                .foregroundColor(question.status == "skipped" ? palette.textDim : palette.green)
        }.fixedSize(horizontal: false, vertical: true)
    }
}

struct BugDiscussionInput: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    let bug: BugReport
    @State private var text = ""
    @State private var attachments: [URL] = []
    @State private var focused = false
    @State private var failed: String?

    var body: some View {
        DictationInput(text: $text, isFocused: { focused }, resetOn: bug.url) { voice in
            composer(voice)
        }
    }

    private func composer(_ voice: DictationParts) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            IntakeTextEditor(text: $text, focused: $focused, attach: { add($0) }, failed: { failed = $0 })
                .frame(height: 72)
            BugAttachmentControls(attachments: $attachments, failed: $failed)
            sendRow(voice)
            voice.status
            if let failed { Text(failed).uiFont(size: 10).foregroundColor(.red) }
        }
        .padding(8).background(palette.bgInput)
        .onChange(of: bug.url) { _ in text = ""; attachments = []; failed = nil }
    }

    private func sendRow(_ voice: DictationParts) -> some View {
        HStack {
            Text("Discuss this bug; paste a screenshot with ⌘V")
                .uiFont(size: 10).foregroundColor(palette.textDim)
            Spacer()
            voice.mic()
            if assistant.isWorkingOnBug(bug.key) {
                ProgressView().scaleEffect(0.45).frame(width: 14, height: 14)
            } else {
                sendButton
            }
        }
    }

    private var sendButton: some View {
        Button(action: send) { Image(systemName: "arrow.up.circle.fill").uiFont(size: 15).foregroundColor(palette.blue) }
            .buttonStyle(.plain)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty)
    }

    private func add(_ urls: [URL]) { attachments += urls.filter { !attachments.contains($0) } }

    private func send() {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty || !attachments.isEmpty else { return }
        let files = attachments
        let started = assistant.start("discuss:bug:" + bug.key) { await $0.discussBug(bug.url, message: message, attachments: files) }
        if started {
            text = ""
            attachments = []
        }
    }
}

struct BugAttachmentControls: View {
    @Binding var attachments: [URL]
    @Binding var failed: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Add Files…") { chooseFiles() }
                .uiFont(size: 10)
            if !attachments.isEmpty { attachmentStrip }
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            attachments += panel.urls.filter { !attachments.contains($0) }
        }
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                ForEach(attachments, id: \.self) { attachmentChip($0) }
            }
        }
    }

    private func attachmentChip(_ url: URL) -> some View {
        HStack(spacing: 3) {
            IntakeAttachmentThumbnail(url: url)
            Text(url.lastPathComponent).uiFont(size: 10).lineLimit(1)
            Button { attachments.removeAll { $0 == url } } label: {
                Image(systemName: "xmark.circle.fill")
            }.buttonStyle(.plain)
        }
    }
}

/// An open question about a bug: choose an option, answer in your own words, or "I don't know".
struct BugQuestionCard: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var assistant: FeatureAssistant
    let bug: BugReport
    let question: BugQuestion
    let busy: Bool
    @State private var answer = ""
    @State private var attachments: [URL] = []
    @State private var focused = false
    @State private var failed: String?

    var body: some View {
        FeatureCard {
            Text(question.id).uiFont(size: 9, design: .monospaced).foregroundColor(palette.textDim)
            Text(question.text).uiFont(size: 11, weight: .semibold).foregroundColor(palette.textBright)
                .fixedSize(horizontal: false, vertical: true)
            if !question.why.isEmpty {
                Text(question.why).uiFont(size: 10).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(question.options, id: \.self) { optionRow($0) }
            if !busy { answerControls }
        }
    }

    private func optionRow(_ option: BugQuestion.Option) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text(option.label).uiFont(size: 10, weight: .bold, design: .monospaced).foregroundColor(palette.blue)
            Text(option.text).uiFont(size: 10).foregroundColor(palette.text).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var answerControls: some View {
        choiceButtons
        answerEditor
        BugAttachmentControls(attachments: $attachments, failed: $failed)
        if let failed { Text(failed).uiFont(size: 10).foregroundColor(.red) }
        SmallButton(title: "Answer", action: submit)
    }

    private var choiceButtons: some View {
        FlowButtons {
            ForEach(question.options, id: \.self) { option in
                SmallButton(title: "Choose \(option.label)", prominent: true) { send("\(option.label). \(option.text)") }
            }
            SmallButton(title: "I don't know") { send("") }
        }
    }

    private var answerEditor: some View {
        DictationInput(text: $answer, isFocused: { focused }, resetOn: question.id) { voice in
            VStack(alignment: .leading, spacing: 4) {
                IntakeTextEditor(text: $answer, focused: $focused, attach: { add($0) }, failed: { failed = $0 })
                    .frame(height: 64)
                    .overlay(alignment: .bottomTrailing) { voice.mic().padding(4) }
                voice.status
            }
        }
    }

    private func add(_ urls: [URL]) { attachments += urls.filter { !attachments.contains($0) } }

    private func submit() {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        send(text)
    }

    /// An answer is a turn of the bug's discussion: one at a time per bug, so it runs as the discussion's job (BUG-141).
    private func send(_ text: String) {
        let files = attachments
        let started = assistant.start("discuss:bug:" + bug.key) {
            await $0.answerBug(bug.url, question: question.id, answer: text, attachments: files)
        }
        if started {
            answer = ""
            attachments = []
        }
    }
}
