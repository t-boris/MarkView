import Foundation

// Text the exported files are written with: escaping, comment labels and the navigation argument of a URL.

extension QARegressionExporter {
    /// `text` without surrounding blanks decides whether an optional field is worth writing; the value itself is returned unchanged.
    static func nonBlank(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    static func setupMaintainerLabel(for setup: QAExternalSetup) -> String {
        let trimmed = setup.maintainer.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? QAExternalSetup.defaultMaintainer : trimmed
    }

    static func setupMaintainerComment(for setup: QAExternalSetup) -> String {
        let label = setupMaintainerLabel(for: setup)
        if label.caseInsensitiveCompare(QAExternalSetup.defaultMaintainer) == .orderedSame {
            return "Maintained by: project team"
        }
        return "Maintained by: \(oneLine(label))"
    }

    static func oneLine(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    static func jsString(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes]),
              let json = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return String(json.dropFirst().dropLast())
    }

    static func jsNumber(_ value: Double) -> String {
        if value.isFinite && value == floor(value) && abs(value) < 1e12 {
            return String(Int(value))
        }
        return String(value)
    }

    static func defaultPort(for url: URL) -> Int? {
        switch url.scheme?.lowercased() {
        case "http": return 80
        case "https": return 443
        default: return nil
        }
    }

    static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let lScheme = lhs.scheme?.lowercased(),
              let rScheme = rhs.scheme?.lowercased(),
              let lHost = lhs.host?.lowercased(),
              let rHost = rhs.host?.lowercased() else {
            return false
        }
        let lPort = lhs.port ?? defaultPort(for: lhs)
        let rPort = rhs.port ?? defaultPort(for: rhs)
        return lScheme == rScheme && lHost == rHost && lPort == rPort
    }

    /// Preserves a relative path when `rawURL` shares the origin of `targetURL`, so overriding `QA_BASE_URL`
    /// cleanly targets either the buggy or fixed revision.
    static func navigationArgument(for rawURL: String, targetURL: String) -> String {
        let scrubbed = QASecretGuard.scrubURL(rawURL).url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !scrubbed.isEmpty else { return "" }

        let normalizedBase = QARegressionApproval.normalizeTarget(targetURL)
        let normalizedStep = QARegressionApproval.normalizeTarget(scrubbed)
        if !normalizedBase.isEmpty && normalizedStep == normalizedBase {
            return ""
        }

        guard let stepURL = URL(string: scrubbed), stepURL.scheme != nil, stepURL.host != nil,
              let baseURL = URL(string: targetURL), sameOrigin(stepURL, baseURL) else {
            return scrubbed
        }
        return relativeReference(of: stepURL)
    }

    /// The URL without its scheme, host, port and credentials, always starting with `/`, `?` or `#`.
    private static func relativeReference(of url: URL) -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = nil
        components?.host = nil
        components?.port = nil
        components?.user = nil
        components?.password = nil
        let relative = components?.string ?? "/"
        if relative.isEmpty { return "/" }
        return relative.hasPrefix("/") || relative.hasPrefix("?") || relative.hasPrefix("#")
            ? relative
            : "/\(relative)"
    }
}
