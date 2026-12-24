import SwiftUI
import AppKit
import AVFoundation
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Voice input: the microphone, and either OpenAI (key, model) or macOS's built-in recognition (permission, language).
extension DDESettingsView {
    var voiceInputSection: some View {
        GroupBox("Voice input") {
            VStack(alignment: .leading, spacing: 6) {
                microphoneRow
                engineRow
                if WhisperClient.engine == .openAI {
                    openAIEngineSettings
                } else {
                    onDeviceEngineSettings
                }

                whisperTestControls
            }.padding(8)
        }
        .task { installedLanguages = await Task.detached { OnDeviceSpeech.installedLanguages() }.value }
    }

    private var microphoneRow: some View {
        HStack {
            Text("Microphone:").uiFont(.caption)
            micStatusView
            Spacer()
            if WhisperClient.microphoneStatus != .authorized {
                Button("Open System Settings") { openPrivacyPane("Privacy_Microphone") }
                    .uiFont(.caption)
            }
        }
    }

    private var engineRow: some View {
        HStack {
            Text("Engine:").uiFont(.caption)
            Text(WhisperClient.engineName).uiFont(.caption)
            Spacer()
            Text(WhisperClient.engine == .openAI ? "Audio is sent to OpenAI" : "Runs on this Mac, nothing is sent")
                .uiFont(size: 9).foregroundColor(palette.textDim)
        }
    }

    @ViewBuilder
    private var openAIEngineSettings: some View {
        HStack {
            Text("OpenAI key:").uiFont(.caption)
            Label("Set", systemImage: "checkmark.circle.fill")
                .uiFont(.caption).foregroundColor(.green)
            Spacer()
        }
        Picker("Model:", selection: $whisperModel) {
            ForEach(WhisperClient.availableModels, id: \.self) { model in
                Text(model).tag(model)
            }
        }.pickerStyle(.menu)
    }

    @ViewBuilder
    private var onDeviceEngineSettings: some View {
        HStack {
            Text("Speech Recognition:").uiFont(.caption)
            speechStatusView
            Spacer()
            if OnDeviceSpeech.authorization == .denied || OnDeviceSpeech.authorization == .restricted {
                Button("Open System Settings") { openPrivacyPane("Privacy_SpeechRecognition") }
                    .uiFont(.caption)
            }
        }
        Picker("Language:", selection: $dictationLanguage) {
            Text("Automatic (system languages)").tag("")
            ForEach(languageChoices, id: \.self) { identifier in
                Text(OnDeviceSpeech.displayName(identifier)).tag(identifier)
            }
        }.pickerStyle(.menu)
        Text("macOS recognizes one language at a time and cannot detect it, so pick the language you dictate in. More languages: System Settings \u{2192} Keyboard \u{2192} Dictation (each downloads once). For mixed languages or the best accuracy, add an OpenAI key above.")
            .uiFont(size: 9).foregroundColor(palette.textDim)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var whisperTestControls: some View {
        HStack {
            Button(whisperTesting ? "Recording..." : "Record 3s and transcribe") {
                runWhisperTest()
            }
            .disabled(whisperTesting)
            if whisperTesting { ProgressView().scaleEffect(0.5) }
            Spacer()
        }
        if let result = whisperTestResult {
            Text(result)
                .uiFont(size: 10, design: .monospaced)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Voice input diagnostics

    /// The installed languages for the picker, plus the stored choice when it is not installed (so
    /// the picker never shows a selection it has no row for).
    private var languageChoices: [String] {
        var choices = installedLanguages ?? []
        let stored = DictationLanguage.normalized(dictationLanguage)
        if !stored.isEmpty, !choices.contains(stored) { choices.append(stored) }
        return choices
    }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    @ViewBuilder
    private var speechStatusView: some View {
        switch OnDeviceSpeech.authorization {
        case .authorized:
            Label("Allowed", systemImage: "checkmark.circle.fill")
                .uiFont(.caption).foregroundColor(.green)
        case .denied, .restricted:
            Label("Denied", systemImage: "xmark.circle.fill")
                .uiFont(.caption).foregroundColor(.red)
        case .notDetermined:
            Label("Asked on first use", systemImage: "questionmark.circle")
                .uiFont(.caption).foregroundColor(.orange)
        @unknown default:
            Label("Unknown", systemImage: "questionmark.circle")
                .uiFont(.caption).foregroundColor(palette.textDim)
        }
    }

    @ViewBuilder
    private var micStatusView: some View {
        switch WhisperClient.microphoneStatus {
        case .authorized:
            Label("Allowed", systemImage: "checkmark.circle.fill")
                .uiFont(.caption).foregroundColor(.green)
        case .denied, .restricted:
            Label("Denied", systemImage: "xmark.circle.fill")
                .uiFont(.caption).foregroundColor(.red)
        case .notDetermined:
            Label("Not requested yet", systemImage: "questionmark.circle")
                .uiFont(.caption).foregroundColor(.orange)
        @unknown default:
            Label("Unknown", systemImage: "questionmark.circle")
                .uiFont(.caption).foregroundColor(palette.textDim)
        }
    }

    private func runWhisperTest() {
        whisperTesting = true
        whisperTestResult = nil
        tasks.store(Task {
            let result = await whisperClient.runSelfTest()
            guard !Task.isCancelled else { return }
            whisperTestResult = result
            whisperTesting = false
        }, for: "whisper-test")
    }
}
