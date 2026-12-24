import Foundation

/// The request body: none, a fixed length or chunks.
extension StudioHTTPParser {
    /// The chunks of a complete chunked body, as ranges of the buffer.
    private struct Chunks {
        var ranges: [Range<Int>] = []
        var total = 0
        var end: Int          // offset after the trailer section
    }

    static func parseBody(_ buffer: Bytes, head: Head, limits: Limits) -> Result {
        let pending: Result = head.expectsContinue ? .expectContinue : .incomplete
        func message(_ body: Data?) -> Message {
            Message(method: head.method, target: head.target, headers: head.headers, body: body)
        }
        switch head.framing {
        case .none:
            return .complete(message(nil), consumed: head.end)
        case .length(let length):
            if length == 0 { return .complete(message(nil), consumed: head.end) }
            guard buffer.count - head.end >= length else { return pending }
            let range = head.end..<(head.end + length)
            return .complete(message(Data(UnsafeRawBufferPointer(rebasing: buffer.raw[range]))), consumed: range.upperBound)
        case .chunked:
            return decodeChunks(buffer, from: head.end, limits: limits, pending: pending, message: message)
        }
    }


    /// Validates the chunks first (jumping over their data, so a body that arrives in pieces is not copied again on every
    /// call) and builds the body only once the last chunk and the trailer section are complete.
    private static func decodeChunks(_ buffer: Bytes, from start: Int, limits: Limits, pending: Result,
                                     message: (Data?) -> Message) -> Result {
        let chunks: Chunks
        do {
            chunks = try readChunks(buffer, from: start, limits: limits)
        } catch Stop.refused(let status, let reason) {
            return .failure(status: status, reason: reason)
        } catch {
            return pending   // `Stop.incomplete`, the only other error reading chunks throws
        }
        guard chunks.total > 0 else { return .complete(message(nil), consumed: chunks.end) }
        var body = Data(capacity: chunks.total)
        for chunk in chunks.ranges { body.append(contentsOf: UnsafeRawBufferPointer(rebasing: buffer.raw[chunk])) }
        return .complete(message(body), consumed: chunks.end)
    }

    private static func readChunks(_ buffer: Bytes, from start: Int, limits: Limits) throws -> Chunks {
        var chunks = Chunks(end: start)
        while true {
            guard let sizeLine = buffer.line(from: chunks.end) else {
                if buffer.count - chunks.end > maxChunkLine { throw malformedChunkSize }
                throw Stop.incomplete
            }
            let size = try chunkSize(buffer, sizeLine.content)
            chunks.end = sizeLine.next
            if size == 0 {
                chunks.end = try afterTrailers(buffer, from: chunks.end, limits: limits)
                return chunks
            }
            guard chunks.total + size <= limits.body else { throw Stop.refused(413, "Request body too large.") }
            let data = chunks.end..<(chunks.end + size)
            chunks.end = try afterChunkData(buffer, at: data.upperBound)
            chunks.ranges.append(data)
            chunks.total += size
        }
    }

    private static var malformedChunkSize: Stop { .refused(400, "Malformed chunk size.") }

    /// The size line of a chunk: hexadecimal digits, then optionally `;` and extensions.
    private static func chunkSize(_ buffer: Bytes, _ content: Range<Int>) throws -> Int {
        guard content.count <= maxChunkLine else { throw malformedChunkSize }
        var index = content.lowerBound
        var size = 0
        while index < content.upperBound, let digit = hexValue(buffer[index]) {
            guard index - content.lowerBound < 15 else { throw Stop.refused(413, "Request body too large.") }
            size = size * 16 + digit
            index += 1
        }
        guard index > content.lowerBound else { throw malformedChunkSize }
        while index < content.upperBound, buffer[index] == sp || buffer[index] == tab { index += 1 }
        guard index == content.upperBound || buffer[index] == UInt8(ascii: ";") else { throw malformedChunkSize }
        return size
    }

    /// The trailer section: ignored, but bounded like the head. Returns where it ends.
    private static func afterTrailers(_ buffer: Bytes, from start: Int, limits: Limits) throws -> Int {
        let tooLarge = Stop.refused(431, "Request trailer fields too large.")
        var position = start
        var count = 0
        while true {
            guard let trailer = buffer.line(from: position) else {
                if buffer.count - start > limits.headBytes { throw tooLarge }
                throw Stop.incomplete
            }
            if trailer.next - start > limits.headBytes { throw tooLarge }
            position = trailer.next
            if trailer.content.isEmpty { return position }
            count += 1
            if count > limits.headerCount { throw Stop.refused(431, "Too many request trailer fields.") }
        }
    }

    /// The line end after a chunk's data, which ends at `dataEnd`. Returns where the next chunk starts.
    private static func afterChunkData(_ buffer: Bytes, at dataEnd: Int) throws -> Int {
        guard buffer.count > dataEnd else { throw Stop.incomplete }
        if buffer[dataEnd] == lf { return dataEnd + 1 }
        guard buffer[dataEnd] == cr else { throw Stop.refused(400, "Malformed chunk.") }
        guard buffer.count > dataEnd + 1 else { throw Stop.incomplete }
        guard buffer[dataEnd + 1] == lf else { throw Stop.refused(400, "Malformed chunk.") }
        return dataEnd + 2
    }

    private static func hexValue(_ byte: UInt8) -> Int? {
        switch byte {
        case 0x30...0x39: return Int(byte - 0x30)
        case 0x41...0x46: return Int(byte - 0x41 + 10)
        case 0x61...0x66: return Int(byte - 0x61 + 10)
        default: return nil
        }
    }
}
