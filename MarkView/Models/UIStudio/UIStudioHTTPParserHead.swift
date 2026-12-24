import Foundation

/// The request head: the request line, the header fields and how the body is framed.
extension StudioHTTPParser {
    private struct RequestLine {
        var method: String
        var target: String
        var minorVersion: Int
    }

    static func parseHead(_ buffer: Bytes, limits: Limits) -> HeadResult {
        do {
            return .head(try readHead(buffer, limits: limits))
        } catch Stop.refused(let status, let reason) {
            return .failure(status, reason)
        } catch {
            return .incomplete   // `Stop.incomplete`, the only other error reading a head throws
        }
    }

    private static func readHead(_ buffer: Bytes, limits: Limits) throws -> Head {
        let start = afterEmptyLines(buffer)
        if start > limits.headBytes { throw headTooLarge }
        guard let line = buffer.line(from: start) else {
            throw partialRequestLine(buffer, from: start, limits: limits)
        }
        let request = try requestLine(buffer, line.content, limits: limits)
        if line.next > limits.headBytes { throw headTooLarge }
        let fields = try headerFields(buffer, from: line.next, limits: limits)
        let bodyFraming = try framing(fields.headers, limits: limits)
        let expectsContinue = request.minorVersion >= 1
            && fields.headers["expect"]?.trimmingCharacters(in: .whitespaces).lowercased() == "100-continue"
        return Head(method: request.method, target: request.target, headers: fields.headers, end: fields.end, framing: bodyFraming,
                    expectsContinue: expectsContinue)
    }

    private static var headTooLarge: Stop { .refused(431, "Request header fields too large.") }
    private static var malformedRequestLine: Stop { .refused(400, "Malformed request line.") }

    private static func afterEmptyLines(_ buffer: Bytes) -> Int {
        var position = 0
        while position < buffer.count {
            if buffer[position] == lf { position += 1 } else if buffer[position] == cr, position + 1 < buffer.count,
                                                                  buffer[position + 1] == lf { position += 2 } else { break }
        }
        return position
    }

    // MARK: Request line

    /// METHOD SP target SP HTTP/1.x
    private static func requestLine(_ buffer: Bytes, _ line: Range<Int>, limits: Limits) throws -> RequestLine {
        guard let firstSpace = buffer.firstIndex(of: sp, in: line),
              let secondSpace = buffer.firstIndex(of: sp, in: (firstSpace + 1)..<line.upperBound) else {
            throw malformedRequestLine
        }
        let methodRange = line.lowerBound..<firstSpace
        let targetRange = (firstSpace + 1)..<secondSpace
        guard !methodRange.isEmpty, methodRange.count <= maxMethod, methodRange.allSatisfy({ isTokenByte(buffer[$0]) }) else {
            throw malformedRequestLine
        }
        try checkTarget(buffer, targetRange, limits: limits)
        let minor = try minorVersion(buffer.string((secondSpace + 1)..<line.upperBound))
        return RequestLine(method: buffer.string(methodRange).uppercased(), target: buffer.string(targetRange), minorVersion: minor)
    }

    private static func checkTarget(_ buffer: Bytes, _ range: Range<Int>, limits: Limits) throws {
        guard !range.isEmpty else { throw malformedRequestLine }
        if range.count > limits.target { throw Stop.refused(414, "Request target too long.") }
        guard range.allSatisfy({ (0x21...0x7E).contains(buffer[$0]) }) else { throw Stop.refused(400, "Malformed request target.") }
        guard buffer[range.lowerBound] == UInt8(ascii: "/") else {
            throw Stop.refused(400, "Only origin-form request targets are accepted.")
        }
    }

    /// The `x` of `HTTP/1.x`.
    private static func minorVersion(_ version: String) throws -> Int {
        let bytes = Array(version.utf8)
        guard bytes.count == 8, version.hasPrefix("HTTP/"), bytes[6] == UInt8(ascii: "."),
              (0x30...0x39).contains(bytes[5]), (0x30...0x39).contains(bytes[7]) else {
            throw malformedRequestLine
        }
        guard bytes[5] == UInt8(ascii: "1") else { throw Stop.refused(505, "HTTP version not supported.") }
        return Int(bytes[7] - 0x30)
    }

    /// Limits of a request line that has not ended yet: refuse what can no longer become valid instead of waiting.
    private static func partialRequestLine(_ buffer: Bytes, from start: Int, limits: Limits) -> Stop {
        let available = start..<buffer.count
        if let firstSpace = buffer.firstIndex(of: sp, in: available) {
            guard firstSpace > start, (start..<firstSpace).allSatisfy({ isTokenByte(buffer[$0]) }) else {
                return .refused(400, "Malformed request line.")
            }
            let targetEnd = buffer.firstIndex(of: sp, in: (firstSpace + 1)..<buffer.count) ?? buffer.count
            if targetEnd - (firstSpace + 1) > limits.target { return .refused(414, "Request target too long.") }
        } else {
            // Still the method: it must be a short token (this also refuses a TLS handshake at once).
            guard available.count <= maxMethod, available.allSatisfy({ isTokenByte(buffer[$0]) || buffer[$0] == cr }) else {
                return .refused(400, "Malformed request line.")
            }
        }
        if buffer.count > limits.headBytes { return .refused(431, "Request header fields too large.") }
        return .incomplete
    }

    // MARK: Header fields

    /// Header fields until the empty line; `end` is the offset of the first body byte.
    private static func headerFields(_ buffer: Bytes, from start: Int, limits: Limits) throws -> (headers: [String: String], end: Int) {
        var headers: [String: String] = [:]
        var fieldCount = 0
        var position = start
        while true {
            guard let field = buffer.line(from: position) else {
                if buffer.count > limits.headBytes { throw headTooLarge }
                throw Stop.incomplete
            }
            if field.next > limits.headBytes { throw headTooLarge }
            position = field.next
            if field.content.isEmpty { return (headers, position) }
            fieldCount += 1
            if fieldCount > limits.headerCount { throw Stop.refused(431, "Too many request header fields.") }
            let (name, value) = try headerField(buffer, field.content)
            if let existing = headers[name] { headers[name] = existing + ", " + value } else { headers[name] = value }
        }
    }

    /// One `name: value` line; the name comes lowercased.
    private static func headerField(_ buffer: Bytes, _ content: Range<Int>) throws -> (name: String, value: String) {
        if buffer[content.lowerBound] == sp || buffer[content.lowerBound] == tab {
            throw Stop.refused(400, "Folded header lines are not accepted.")
        }
        guard let separator = buffer.firstIndex(of: colon, in: content) else { throw Stop.refused(400, "Malformed header line.") }
        let nameRange = content.lowerBound..<separator
        guard !nameRange.isEmpty, nameRange.allSatisfy({ isTokenByte(buffer[$0]) }) else {
            throw Stop.refused(400, "Malformed header name.")
        }
        let valueRange = withoutSurroundingSpace(buffer, (separator + 1)..<content.upperBound)
        guard valueRange.allSatisfy({ let byte = buffer[$0]; return byte == tab || (byte >= 0x20 && byte != 0x7F) }) else {
            throw Stop.refused(400, "Malformed header value.")
        }
        return (buffer.string(nameRange).lowercased(), buffer.string(valueRange))
    }

    private static func withoutSurroundingSpace(_ buffer: Bytes, _ range: Range<Int>) -> Range<Int> {
        var start = range.lowerBound, end = range.upperBound
        while start < end, buffer[start] == sp || buffer[start] == tab { start += 1 }
        while end > start, buffer[end - 1] == sp || buffer[end - 1] == tab { end -= 1 }
        return start..<end
    }

    // MARK: Body framing

    private static func framing(_ headers: [String: String], limits: Limits) throws -> Framing {
        let transferEncoding = headers["transfer-encoding"], contentLength = headers["content-length"]
        if transferEncoding != nil && contentLength != nil {
            throw Stop.refused(400, "Both Content-Length and Transfer-Encoding are present.")
        }
        if let transferEncoding { return try chunkedFraming(transferEncoding) }
        if let contentLength { return try lengthFraming(contentLength, limits: limits) }
        return .none
    }

    private static func chunkedFraming(_ transferEncoding: String) throws -> Framing {
        let codings = transferEncoding.lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) }.filter { !$0.isEmpty }
        guard !codings.isEmpty else { throw Stop.refused(400, "Malformed Transfer-Encoding.") }
        guard codings.allSatisfy({ $0 == "chunked" }) else { throw Stop.refused(501, "Transfer coding not supported.") }
        guard codings.count == 1 else { throw Stop.refused(400, "Malformed Transfer-Encoding.") }
        return .chunked
    }

    private static func lengthFraming(_ contentLength: String, limits: Limits) throws -> Framing {
        let values = contentLength.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) }
        guard values.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (0x30...0x39).contains($0) } }) else {
            throw Stop.refused(400, "Malformed Content-Length.")
        }
        let normalized = values.map { value -> Substring in
            let digits = value.drop { $0 == "0" }
            return digits.isEmpty ? "0" : digits
        }
        guard Set(normalized).count == 1, let digits = normalized.first else { throw Stop.refused(400, "Conflicting Content-Length values.") }
        guard digits.count <= 18, let length = Int(digits), length <= limits.body else {
            throw Stop.refused(413, "Request body too large.")
        }
        return .length(length)
    }
}
