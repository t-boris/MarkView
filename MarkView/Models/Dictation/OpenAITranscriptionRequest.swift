import Foundation

/// The upload of one recording to OpenAI's /v1/audio/transcriptions.
enum OpenAITranscriptionRequest {
    private static let endpoint: URL = {
        guard let url = URL(string: "https://api.openai.com/v1/audio/transcriptions") else {
            preconditionFailure("The OpenAI transcription address is a constant and always parses")
        }
        return url
    }()

    static func make(audio: Data, apiKey: String, model: String) -> URLRequest {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = multipartBody(audio: audio, model: model, boundary: boundary)
        // Long dictation uploads megabytes: allow time for them on a slow connection.
        request.timeoutInterval = 30 + Double(audio.count) / 200_000
        return request
    }

    private static func multipartBody(audio: Data, model: String, boundary: String) -> Data {
        var body = Data()
        func append(_ text: String) { body.append(Data(text.utf8)) }

        // Model field
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"model\"\r\n\r\n")
        append("\(model)\r\n")

        // Prompt hint — helps Whisper understand the context
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"prompt\"\r\n\r\n")
        append("The user is giving instructions about documentation, software architecture, and code.\r\n")

        // Audio file
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n")
        append("Content-Type: audio/wav\r\n\r\n")
        body.append(audio)
        append("\r\n")

        // End boundary
        append("--\(boundary)--\r\n")
        return body
    }
}
