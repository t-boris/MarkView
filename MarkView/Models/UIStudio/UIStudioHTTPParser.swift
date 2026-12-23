import Foundation

// MARK: - Parser

/// A pure HTTP/1.x request parser and response serializer. `parse` is called again with the whole buffer each time more
/// bytes arrive; it keeps no state between calls.
enum StudioHTTPParser {
    struct Limits: Equatable, Sendable {
        var target = 8 * 1024
        var headerCount = 100
        var headBytes = 64 * 1024
        var body = 5 * 1024 * 1024
        static let standard = Limits()
    }

    struct Message: Equatable, Sendable {
        var method: String
        var target: String
        var headers: [String: String]
        var body: Data?
    }

    enum Result: Equatable, Sendable {
        case incomplete                       // need more bytes
        case expectContinue                   // head complete, body pending, client sent `Expect: 100-continue`
        case complete(Message, consumed: Int) // bytes of `data` used by this message
        case failure(status: Int, reason: String)
    }

    /// Parses one request from the start of `data`. Line endings are CRLF or bare LF; empty lines before the request line
    /// are skipped (and count towards the head size). A zero-length body is reported as no body (`nil`).
    static func parse(_ data: Data, limits: Limits = .standard) -> Result {
        data.withUnsafeBytes { raw -> Result in
            let buffer = Bytes(raw)
            switch parseHead(buffer, limits: limits) {
            case .incomplete: return .incomplete
            case .failure(let status, let reason): return .failure(status: status, reason: reason)
            case .head(let head): return parseBody(buffer, head: head, limits: limits)
            }
        }
    }

    /// The request head (body `nil`) once it is complete and valid, even while its body is still arriving. The gateway
    /// uses it to refuse a request before reading its body.
    static func head(_ data: Data, limits: Limits = .standard) -> Message? {
        data.withUnsafeBytes { raw -> Message? in
            guard case .head(let head) = parseHead(Bytes(raw), limits: limits) else { return nil }
            return Message(method: head.method, target: head.target, headers: head.headers, body: nil)
        }
    }

    /// HTTP/1.1 bytes for a response: drops framing and hop-by-hop headers given by the caller (content-length,
    /// transfer-encoding, connection, keep-alive, upgrade, proxy-*, te, trailer), then sets content-length,
    /// `connection: close` and `x-markview-simulation: 1`; a reason phrase from the status.
    ///
    /// A status outside 200...599 is sent as 500 (a final response cannot be informational). 204 and 304 carry no body
    /// and no content-length. Headers with an invalid name or a value containing CR, LF or other control characters are
    /// dropped, so a simulated value can never inject a header; names that differ only in case are sent once.
    static func serialize(_ response: StudioGatewayResponse) -> Data {
        serialize(response, includeBody: true)
    }

    /// `includeBody: false` answers a HEAD request: the same head (with the body's content-length) and no body.
    static func serialize(_ response: StudioGatewayResponse, includeBody: Bool) -> Data {
        let status = (200...599).contains(response.status) ? response.status : 500
        let bodyAllowed = status != 204 && status != 304
        let body = bodyAllowed ? (response.body ?? Data()) : Data()
        var head = "HTTP/1.1 \(status) \(reasonPhrase(status))\r\n"
        var sent = Set<String>()
        let ordered = response.headers.sorted { ($0.key.lowercased(), $0.key) < ($1.key.lowercased(), $1.key) }
        for (name, rawValue) in ordered {
            let lower = name.lowercased()
            guard !droppedResponseHeaders.contains(lower), !lower.hasPrefix("proxy-"), isToken(name),
                  let value = fieldValue(rawValue), sent.insert(lower).inserted else { continue }
            head += "\(name): \(value)\r\n"
        }
        if bodyAllowed { head += "content-length: \(body.count)\r\n" }
        head += "connection: close\r\nx-markview-simulation: 1\r\n\r\n"
        var data = Data(head.utf8)
        if includeBody { data.append(body) }
        return data
    }

    static func reasonPhrase(_ status: Int) -> String {
        if let phrase = reasonPhrases[status] { return phrase }
        switch status {
        case 200..<300: return "Success"
        case 300..<400: return "Redirection"
        case 400..<500: return "Client Error"
        default: return "Server Error"
        }
    }

    // MARK: Implementation

    private static let droppedResponseHeaders: Set<String> = [
        "content-length", "transfer-encoding", "connection", "keep-alive", "upgrade", "te", "trailer", "x-markview-simulation",
    ]

    private static let reasonPhrases: [Int: String] = [
        200: "OK", 201: "Created", 202: "Accepted", 203: "Non-Authoritative Information", 204: "No Content",
        205: "Reset Content", 206: "Partial Content", 207: "Multi-Status", 208: "Already Reported", 226: "IM Used",
        300: "Multiple Choices", 301: "Moved Permanently", 302: "Found", 303: "See Other", 304: "Not Modified",
        305: "Use Proxy", 307: "Temporary Redirect", 308: "Permanent Redirect",
        400: "Bad Request", 401: "Unauthorized", 402: "Payment Required", 403: "Forbidden", 404: "Not Found",
        405: "Method Not Allowed", 406: "Not Acceptable", 407: "Proxy Authentication Required", 408: "Request Timeout",
        409: "Conflict", 410: "Gone", 411: "Length Required", 412: "Precondition Failed", 413: "Content Too Large",
        414: "URI Too Long", 415: "Unsupported Media Type", 416: "Range Not Satisfiable", 417: "Expectation Failed",
        418: "I'm a teapot", 421: "Misdirected Request", 422: "Unprocessable Content", 423: "Locked",
        424: "Failed Dependency", 425: "Too Early", 426: "Upgrade Required", 428: "Precondition Required",
        429: "Too Many Requests", 431: "Request Header Fields Too Large", 451: "Unavailable For Legal Reasons",
        500: "Internal Server Error", 501: "Not Implemented", 502: "Bad Gateway", 503: "Service Unavailable",
        504: "Gateway Timeout", 505: "HTTP Version Not Supported", 506: "Variant Also Negotiates",
        507: "Insufficient Storage", 508: "Loop Detected", 510: "Not Extended", 511: "Network Authentication Required",
    ]

    static let lf: UInt8 = 0x0A, cr: UInt8 = 0x0D, sp: UInt8 = 0x20, tab: UInt8 = 0x09, colon: UInt8 = 0x3A
    static let maxMethod = 32
    static let maxChunkLine = 4096

    /// The buffer of one `parse` call, read through a raw pointer (no copy of a large body).
    struct Bytes {
        let raw: UnsafeRawBufferPointer
        init(_ raw: UnsafeRawBufferPointer) { self.raw = raw }
        var count: Int { raw.count }
        subscript(_ index: Int) -> UInt8 { raw[index] }

        /// The next line from `start`: its content without the terminator (LF or CRLF) and where the next line begins.
        func line(from start: Int) -> (content: Range<Int>, next: Int)? {
            guard start < count, let base = raw.baseAddress,
                  let found = memchr(base + start, Int32(StudioHTTPParser.lf), count - start) else { return nil }
            let newline = base.distance(to: UnsafeRawPointer(found))
            let end = newline > start && raw[newline - 1] == StudioHTTPParser.cr ? newline - 1 : newline
            return (start..<end, newline + 1)
        }

        /// UTF-8 when the bytes are valid UTF-8, otherwise ISO Latin 1 (every byte maps to a character).
        func string(_ range: Range<Int>) -> String {
            let slice = UnsafeRawBufferPointer(rebasing: raw[range])
            return String(bytes: slice, encoding: .utf8) ?? String(bytes: slice, encoding: .isoLatin1) ?? ""
        }

        func firstIndex(of byte: UInt8, in range: Range<Int>) -> Int? {
            var index = range.lowerBound
            while index < range.upperBound { if raw[index] == byte { return index }; index += 1 }
            return nil
        }
    }

    enum Framing { case none, length(Int), chunked }

    struct Head {
        var method: String
        var target: String
        var headers: [String: String]
        var end: Int            // offset of the first body byte
        var framing: Framing
        var expectsContinue: Bool
    }

    enum HeadResult {
        case incomplete
        case head(Head)
        case failure(Int, String)
    }

    /// Why reading a part of a request stops before its end: more bytes are needed, or it is refused.
    enum Stop: Error {
        case incomplete
        case refused(Int, String)
    }

    static func isTokenByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: return true
        case 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E, 0x5E, 0x5F, 0x60, 0x7C, 0x7E: return true
        default: return false
        }
    }

    private static func isToken(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy(isTokenByte)
    }

    /// A response header value without surrounding whitespace, or nil when it holds a control character.
    private static func fieldValue(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard trimmed.utf8.allSatisfy({ $0 == tab || ($0 >= 0x20 && $0 != 0x7F) }) else { return nil }
        return trimmed
    }
}
