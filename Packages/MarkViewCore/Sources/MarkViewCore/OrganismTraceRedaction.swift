import Foundation

/// Removes credentials and response bodies from the diagnostics a trace carries.
enum OrganismTraceRedaction {
    // Libraries may embed arbitrary response bodies or credentials in a
    // diagnostic. Preserve the error code, exception type and interval.
    static func screenedMessage(_ value: String?) -> String? {
        OrganismTraceJSON.nonEmpty(value).map { _ in "[REDACTED]" }
    }

    static func sensitive(_ key: String) -> Bool {
        let name = key.lowercased().filter { $0.isLetter || $0.isNumber }
        return ["authorization", "cookie", "password", "credential", "secret", "apikey",
                "statusmessage", "exceptionmessage", "stacktrace", "errormessage",
                "token", "header", "documentbody", "documentcontent", "requestbody", "responsebody"]
            .contains { name.contains($0) }
    }

    static func screened(
        _ attributes: [String: String], legacy: Bool = false, types: [String: String]? = nil
    ) -> [String: String] {
        var safe = attributes
        for (key, value) in attributes {
            if sensitive(key) && !key.hasPrefix("markview.payload.field.") {
                safe[key] = "[REDACTED]"
            } else if legacy && isLegacyCollection(value, type: types?[key]) {
                // The old delimiter format cannot recover nested sensitive
                // keys or values reliably. Do not expose or compare it.
                safe[key] = "[REDACTED]"
            }
        }
        return safe
    }

    private static func isLegacyCollection(_ value: String, type: String?) -> Bool {
        if let type { return type == "array" || type == "key/value list" }
        return (value.hasPrefix("[") && value.hasSuffix("]")) || (value.hasPrefix("{") && value.hasSuffix("}"))
    }
}
