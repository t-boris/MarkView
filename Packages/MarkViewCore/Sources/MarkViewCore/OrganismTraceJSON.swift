import Foundation

/// Strict readers for recording-bundle JSON values and the coders used for the stored artifacts.
enum OrganismTraceJSON {
    static func strictBool(_ raw: Any?) -> Bool? {
        guard let num = raw as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() else { return nil }
        return num.boolValue
    }

    static func strictInt(_ raw: Any?) -> Int? {
        guard let num = raw as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        let dbl = num.doubleValue
        return (dbl.isFinite && dbl == floor(dbl)) ? num.intValue : nil
    }

    static func strictDouble(_ raw: Any?) -> Double? {
        guard let num = raw as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        let dbl = num.doubleValue
        return dbl.isFinite ? dbl : nil
    }

    static func int64(_ raw: Any?) -> Int64? {
        guard let raw, !(raw is NSNull) else { return nil }
        if let s = raw as? String { return strictBase10Int64(s) }
        guard let num = raw as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        switch CFNumberGetType(num) {
        case .float32Type, .float64Type, .floatType, .doubleType, .cgFloatType:
            let dbl = num.doubleValue
            return Int64(exactly: dbl)
        default:
            return num.int64Value
        }
    }

    static func strictBase10Int64(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let body = (trimmed.first == "-" || trimmed.first == "+") ? trimmed.dropFirst() : trimmed[...]
        guard !body.isEmpty, body.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int64(trimmed)
    }

    static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
