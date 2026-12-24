import Foundation

extension WhisperClient {
    // MARK: - Self test

    /// Record for `seconds`, transcribe, and report exactly what happened.
    /// Used by the DDE Settings diagnostics panel so a failure shows its real cause
    /// (permission, key, model, language, HTTP status) instead of nothing at all.
    func runSelfTest(seconds: Double = 3.0) async -> String {
        switch Self.microphoneStatus {
        case .authorized, .notDetermined:
            break
        case .denied, .restricted:
            return "❌ Microphone access denied. System Settings → Privacy & Security → Microphone."
        @unknown default:
            return "❌ Microphone status unknown."
        }

        error = nil
        transcribedText = nil
        startRecording()

        // startRecording may go through an async permission prompt; wait for the
        // recorder to actually come up before starting the clock.
        let startDeadline = Date().addingTimeInterval(5)
        while !isRecording, error == nil, Date() < startDeadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if let error { return "❌ Could not start recording: \(error)" }
        guard isRecording else { return "❌ Recording did not start (timed out waiting for the microphone)." }

        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))

        guard isRecording else {
            return "⚠️ Interrupted: another microphone (terminal, voice note or intake) started during the test."
        }
        let engineName = Self.engineName
        let text = await stopRecording()
        if let error { return "❌ \(error)" }
        guard let text else { return "❌ No transcript returned and no error reported." }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let level = lastPeakDB.map { " (the recording peaked at \($0) dB)" } ?? ""
            return "⚠️ Recognition succeeded but the transcript is empty — \(engineName) heard no words\(level). \(nothingHeard.nextStep)"
        }
        return "✅ \(engineName): \"\(trimmed)\""
    }

    /// What dictates now, for diagnostics and Settings: "OpenAI whisper-1" or "macOS built-in (Russian (Russia))".
    static var engineName: String {
        switch engine {
        case .openAI:
            return "OpenAI \(selectedModel)"
        case .onDevice:
            switch OnDeviceSpeech.resolveLanguage() {
            case .success(let identifier): return "macOS built-in (\(OnDeviceSpeech.displayName(identifier)))"
            case .failure: return "macOS built-in"
            }
        }
    }
}
