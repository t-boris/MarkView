import Foundation
import AVFoundation
import AVFAudio
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// Voice input — records audio and turns it into text: with an OpenAI key by the Whisper API,
/// without one by macOS's own recognition on this Mac (`OnDeviceSpeech`). Everything that dictates
/// (terminals, text fields, voice notes, audio files) goes through this class.
@MainActor
class WhisperClient: ObservableObject {
    /// What turns the recording into text.
    enum Engine: Equatable {
        /// OpenAI's transcription API; the audio is sent to OpenAI and billed to the user's key.
        case openAI
        /// macOS speech recognition on this Mac; needs no key and sends nothing anywhere.
        case onDevice
    }

    /// OpenAI when a key is set, else the built-in recognition.
    static var engine: Engine {
        let key = loadAPIKey() ?? ""
        return key.isEmpty ? .onDevice : .openAI
    }

    @Published var isRecording = false
    @Published var transcribedText: String?
    @Published var error: String?
    /// The last error is fixed in DDE Settings (API key, model): callers can offer to open them.
    @Published private(set) var errorOpensSettings = false
    /// The language the built-in recognition listens for in this recording ("Russian (Russia)");
    /// nil with an OpenAI key, which detects the language itself.
    @Published private(set) var language: String?
    /// Loudest point of the last recording in dBFS, for diagnostics; nil before the first one.
    private(set) var lastPeakDB: Int?

    private var audioRecorder: AVAudioRecorder?
    /// A new file per recording, so a late cleanup never deletes a newer recording.
    private var recordingURL: URL?
    /// Bumped by `cancel()`: a transcription started before it delivers nothing.
    private var generation = 0
    private var transcription: Task<String?, Never>?

    /// The recording in progress anywhere in the app — only one microphone at a time.
    private static weak var active: WhisperClient?

    /// Longest recording: 16 kHz mono WAV grows ~1.9 MB a minute, so 10 minutes stays well
    /// under Whisper's 25 MB upload limit. The recorder stops by itself at this length.
    static let maxRecordingDuration: TimeInterval = 600

    /// Transcription models OpenAI accepts on /v1/audio/transcriptions.
    static let availableModels = ["whisper-1", "gpt-4o-transcribe", "gpt-4o-mini-transcribe"]
    static let defaultModel = Setting.whisperModel.defaultValue

    /// Model used for transcription, configurable in DDE Settings.
    static var selectedModel: String {
        let stored = Settings.standard.value(Setting.whisperModel)
        return availableModels.contains(stored) ? stored : defaultModel
    }

    /// Microphone authorization, for the Settings diagnostics panel.
    static var microphoneStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    // MARK: - Recording

    func startRecording() {
        guard !isRecording else { return }
        error = nil
        errorOpensSettings = false
        transcribedText = nil
        language = nil
        // Request microphone permission first
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginRecordingWhenAllowed()
        case .notDetermined:
            // Cancelled while the permission prompt is up: the answer must not start recording.
            let requested = generation
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { self.microphoneAnswered(granted: granted, requested: requested) }
            }
        case .denied, .restricted:
            error = Self.microphoneDenied
        @unknown default:
            error = "Microphone not available"
        }
    }

    private static let microphoneDenied = "Microphone access denied. Enable in System Settings → Privacy → Microphone."

    private func microphoneAnswered(granted: Bool, requested: Int) {
        guard generation == requested else { return }
        if granted { beginRecordingWhenAllowed() }
        else { error = Self.microphoneDenied }
    }

    /// The microphone is allowed. The built-in recognition also needs its own permission and a
    /// language with an installed model: both are settled before recording starts, so nobody
    /// dictates for a minute and only then learns it cannot be transcribed.
    private func beginRecordingWhenAllowed() {
        guard Self.engine == .onDevice else { beginRecording(); return }
        switch OnDeviceSpeech.resolveLanguage() {
        case .failure(let failure): fail(failure); return
        case .success(let identifier): language = OnDeviceSpeech.displayName(identifier)
        }
        switch OnDeviceSpeech.authorization {
        case .authorized:
            beginRecording()
        case .notDetermined:
            let requested = generation
            // task: asks the system for speech access; the generation check drops the answer when the recording was cancelled
            Task {
                let status = await OnDeviceSpeech.requestAuthorization()
                guard generation == requested else { return }
                if status == .authorized { beginRecording() } else { fail(.speechDenied) }
            }
        case .denied, .restricted:
            fail(.speechDenied)
        @unknown default:
            fail(.speechDenied)
        }
    }

    private func beginRecording() {
        // A second start while the permission prompt was up: one recording is enough.
        guard !isRecording else { return }
        // Starting a microphone elsewhere discards the recording in progress there.
        if let other = Self.active, other !== self, other.isRecording { other.cancel() }

        // Use WAV format — reliable for Whisper
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]

        // One file per recording: two recordings (terminal, voice note, intake) never share a file.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("markview_whisper_\(UUID().uuidString).wav")
        recordingURL = url

        do {
            audioRecorder = try AVAudioRecorder(url: url, settings: settings)
            audioRecorder?.isMeteringEnabled = true
            audioRecorder?.prepareToRecord()
            let started = audioRecorder?.record(forDuration: Self.maxRecordingDuration) ?? false
            isRecording = started
            if started {
                Self.active = self
                AppLog.dictation.notice("Recording started")
            } else {
                do {
                    try FileManager.default.removeItem(at: url)
                } catch {
                    // Nothing was recorded into it; it stays in the temporary folder for macOS to clear.
                    let reason = error as NSError
                    AppLog.dictation.notice("Could not delete the unused recording file: \(reason.domain) \(reason.code)")
                }
                error = "Failed to start recording — check microphone"
                AppLog.dictation.notice("record() returned false")
            }
        } catch {
            self.error = "Microphone error: \(error.localizedDescription)"
            AppLog.dictation.error("Recording error: \(error)")
        }
    }

    func stopRecording() async -> String? {
        guard isRecording, let recorder = audioRecorder, let url = recordingURL else { return nil }
        recorder.stop()
        isRecording = false
        audioRecorder = nil
        recordingURL = nil
        let fm = FileManager.default
        defer { try? fm.removeItem(at: url) }

        // Check file exists and has content
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int, size > 100 else {
            AppLog.dictation.error("Recording file empty or missing")
            error = "Recording failed — no audio captured"
            return nil
        }
        let started = generation
        // A silent recording (muted, wrong input device) is told apart from speech nobody recognized.
        let peak = await Task.detached(priority: .userInitiated) { () -> Float? in
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            return RecordingLevel.peak(ofWAV: data)
        }.value
        lastPeakDB = peak.map(RecordingLevel.decibels)
        let peakText = lastPeakDB.map { "\($0) dB" } ?? "unknown"
        let engineName = Self.engine == .openAI ? "OpenAI" : "on this Mac"
        AppLog.dictation.notice("Recording stopped, file size: \(size) bytes, peak \(peakText), transcribing (\(engineName))...")
        guard generation == started else { return nil }
        if let peak, RecordingLevel.isSilent(peak) {
            fail(.silence(peakDB: RecordingLevel.decibels(peak)))
            return nil
        }

        let task = Task { await transcribe(fileURL: url) }
        transcription = task
        let text = await task.value
        if generation != started {
            // Cancelled while transcribing: nothing is delivered, not even the cancellation error.
            error = nil
            transcribedText = nil
            return nil
        }
        transcription = nil
        return text
    }

    /// Stops a recording or transcription without a result and deletes the audio.
    func cancel() {
        generation += 1
        transcription?.cancel()
        transcription = nil
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        if let url = recordingURL { try? FileManager.default.removeItem(at: url) }
        recordingURL = nil
    }

    // MARK: - Transcription

    /// Text of a recorded or imported audio file, by the engine the key decides (`engine`).
    func transcribe(fileURL: URL) async -> String? {
        errorOpensSettings = false
        switch Self.engine {
        case .openAI:
            language = nil
            return await transcribeWithOpenAI(fileURL: fileURL)
        case .onDevice:
            return await transcribeOnDevice(fileURL: fileURL)
        }
    }

    /// What to tell when a recording was transcribed but holds no words; names the language the built-in
    /// recognition listened for, since it understands only one.
    var nothingHeard: TranscriptionFailure { .noSpeech(language: language) }

    /// Recognized by macOS on this Mac. Asks for Speech Recognition access if it was not asked
    /// yet (audio files reach this without a recording having started it).
    private func transcribeOnDevice(fileURL: URL) async -> String? {
        var status = OnDeviceSpeech.authorization
        if status == .notDetermined { status = await OnDeviceSpeech.requestAuthorization() }
        guard status == .authorized else { fail(.speechDenied); return nil }
        let language: String
        switch OnDeviceSpeech.resolveLanguage() {
        case .success(let identifier): language = identifier
        case .failure(let failure): fail(failure); return nil
        }
        self.language = OnDeviceSpeech.displayName(language)
        do {
            let text = try await OnDeviceSpeech.transcribe(fileURL: fileURL, language: language)
            AppLog.dictation.notice("Recognized \(text.count) characters in \(language)")
            transcribedText = text
            return text
        } catch OnDeviceSpeech.Failure.languageNotInstalled(let name) {
            fail(.languageNotInstalled(name))
            return nil
        } catch {
            // Cancelled on purpose (`cancel()`): not a failure to report.
            if Task.isCancelled || error is CancellationError { return nil }
            let nsError = error as NSError
            AppLog.dictation.error("Recognition failed: \(nsError.domain) \(nsError.code)")
            fail(.recognition(domain: nsError.domain, code: nsError.code))
            return nil
        }
    }

    // MARK: Whisper API

    private func transcribeWithOpenAI(fileURL: URL) async -> String? {
        guard let apiKey, !apiKey.isEmpty else {
            fail(.missingKey)
            return nil
        }

        guard let audioData = try? Data(contentsOf: fileURL) else {
            error = "Could not read recording"
            return nil
        }

        let request = OpenAITranscriptionRequest.make(audio: audioData, apiKey: apiKey, model: Self.selectedModel)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                // Read the status outside the guard binding — it is not in scope here.
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let failure = TranscriptionFailure.http(status: status, body: data, model: Self.selectedModel)
                // Status and error code only: the body can echo part of the API key.
                AppLog.dictation.error("Transcription failed: \(failure.tag ?? "HTTP \(status)")")
                fail(failure)
                return nil
            }

            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = json["text"] as? String else {
                fail(.unreadableResponse)
                return nil
            }

            AppLog.dictation.notice("Transcribed \(text.count) characters")
            transcribedText = text
            return text
        } catch {
            // Cancelled on purpose (`cancel()`): not a failure to report.
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return nil }
            AppLog.dictation.error("Transcription request failed: \(error)")
            fail(.network(error))
            return nil
        }
    }

    private func fail(_ failure: TranscriptionFailure) {
        errorOpensSettings = failure.fixInSettings
        error = failure.message
    }
}
