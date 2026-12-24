import CryptoKit
import Foundation
import Network

/// A long-lived connection the gateway hands to the session instead of answering one request (REQ-015): a WebSocket
/// after its Upgrade handshake, or a `text/event-stream` response held open.
enum StudioGatewayStreamKind: Equatable, Sendable {
    case webSocket(protocols: [String])
    case eventSource
}

/// What happens on a stream, in order, for the session's channel handler.
enum StudioGatewayStreamEvent: Sendable {
    /// A client asks to open a stream; the session answers with `acceptStream` or `refuseStream`.
    case open(UInt64, StudioGatewayStreamKind, StudioGatewayRequest)
    case text(UInt64, String)
    case binary(UInt64, Data)
    /// The client closed the stream or went away (`code` from its close frame).
    case closed(UInt64, Int?)
}

/// What a simulated channel sends on one connection: through the gateway, or to the page through the bridge.
enum StudioChannelFrame: Equatable, Sendable {
    case text(String)
    case binary(Data)
    /// A server-sent event.
    case event(name: String?, data: String, id: String?)
    case close(code: Int, reason: String)

    /// The frame as the page runtime reads it.
    var bridgeValue: [String: Any] {
        switch self {
        case .text(let text): return ["type": "text", "data": text]
        case .binary(let data): return ["type": "binary", "data": data.base64EncodedString()]
        case .event(let name, let data, let id): return ["type": "event", "event": name ?? "message", "data": data, "id": id ?? ""]
        case .close(let code, let reason): return ["type": "close", "code": code, "reason": reason]
        }
    }
}

/// The state of one stream on the gateway's queue.
final class StudioGatewayStream {
    let kind: StudioGatewayStreamKind
    let key: String
    var decoder = StudioWebSocketCodec.Decoder()
    var accepted = false
    var closing = false

    init(kind: StudioGatewayStreamKind, key: String) {
        self.kind = kind
        self.key = key
    }
}

/// RFC 6455 for the server side: the handshake, frames (masked client frames, text, binary, ping/pong, close,
/// fragmentation) and size limits; and the framing of server-sent events.
enum StudioWebSocketCodec {
    static let guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    /// The largest payload of one frame and of one (reassembled) message.
    static let maxMessage = 1_048_576

    enum Opcode: UInt8 {
        case continuation = 0, text = 1, binary = 2, close = 8, ping = 9, pong = 10
    }

    /// `Sec-WebSocket-Accept` for a client's `Sec-WebSocket-Key`.
    static func acceptKey(_ key: String) -> String {
        Data(Insecure.SHA1.hash(data: Data((key.trimmingCharacters(in: .whitespaces) + guid).utf8))).base64EncodedString()
    }

    /// The stream a request asks for; nil for a plain request. A WebSocket needs GET, `Upgrade: websocket`, `Connection:
    /// Upgrade` and a key; a server-sent event stream is a GET that accepts `text/event-stream`.
    static func kind(method: String, headers: [String: String]) -> StudioGatewayStreamKind? {
        guard method == "GET" else { return nil }
        let upgrade = headers["upgrade"]?.lowercased() ?? ""
        let connection = headers["connection"]?.lowercased() ?? ""
        if upgrade.contains("websocket"), connection.contains("upgrade"), headers["sec-websocket-key"] != nil {
            let protocols = (headers["sec-websocket-protocol"] ?? "").split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return .webSocket(protocols: protocols)
        }
        if headers["accept"]?.lowercased().contains("text/event-stream") == true { return .eventSource }
        return nil
    }

    static func handshake(key: String, protocol chosen: String?) -> Data {
        var head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(acceptKey(key))\r\n"
        if let chosen, !chosen.isEmpty { head += "Sec-WebSocket-Protocol: \(chosen)\r\n" }
        head += "X-MarkView-Simulation: 1\r\n\r\n"
        return Data(head.utf8)
    }

    static func eventStreamHead() -> Data {
        Data(("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n"
              + "X-MarkView-Simulation: 1\r\n\r\n").utf8)
    }

    /// One server-sent event: `event:`, one `data:` line per line of `data`, `id:`, and the blank line that ends it.
    static func event(name: String?, data: String, id: String?) -> Data {
        var text = ""
        if let name, !name.isEmpty, name != "message" { text += "event: \(name.replacingOccurrences(of: "\n", with: " "))\n" }
        for line in data.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            text += "data: \(line)\n"
        }
        if let id, !id.isEmpty { text += "id: \(id.replacingOccurrences(of: "\n", with: " "))\n" }
        return Data((text + "\n").utf8)
    }

    /// One frame. Server frames are not masked; `masked` is for clients (and tests).
    static func frame(_ opcode: Opcode, _ payload: Data, masked: Bool = false, fin: Bool = true) -> Data {
        var bytes: [UInt8] = [(fin ? 0x80 : 0) | opcode.rawValue]
        let mask: UInt8 = masked ? 0x80 : 0
        let count = payload.count
        if count < 126 {
            bytes.append(mask | UInt8(count))
        } else if count <= 0xFFFF {
            bytes += [mask | 126, UInt8(count >> 8), UInt8(count & 0xFF)]
        } else {
            bytes.append(mask | 127)
            for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8((UInt64(count) >> UInt64(shift)) & 0xFF)) }
        }
        if masked {
            let key = (0..<4).map { _ in UInt8.random(in: 0...255) }
            bytes += key
            bytes += payload.enumerated().map { $0.element ^ key[$0.offset % 4] }
        } else {
            bytes += payload
        }
        return Data(bytes)
    }

    static func closeFrame(code: Int, reason: String) -> Data {
        var payload = Data([UInt8((code >> 8) & 0xFF), UInt8(code & 0xFF)])
        payload.append(Data(reason.utf8.prefix(123)))
        return frame(.close, payload)
    }

    /// Reads a client's frames as they arrive in pieces.
    struct Decoder {
        enum Output: Equatable {
            case text(String)
            case binary(Data)
            case ping(Data)
            case pong(Data)
            case close(Int?, String)
        }

        /// A violation; the connection is closed with `code`.
        struct Failure: Error, Equatable {
            var code: Int
            var reason: String
        }

        /// Clients must mask every frame (RFC 6455 §5.1).
        var requireMask = true
        private var buffer: [UInt8] = []
        private var fragments: [UInt8]?
        private var fragmentOpcode = Opcode.text

        private struct FrameHeader {
            var opcode: Opcode
            var fin: Bool
            var masked: Bool
        }

        private struct Frame {
            var opcode: Opcode
            var fin: Bool
            var payload: [UInt8]
        }

        mutating func feed(_ data: Data) throws -> [Output] {
            buffer += data
            var outputs: [Output] = []
            while let frame = try nextFrame() {
                guard let meaning = try output(of: frame) else { continue }
                outputs.append(meaning)
                if case .close = meaning { break }
            }
            return outputs
        }

        /// The first two bytes of the next frame; nil until they arrived.
        private func frameHeader() throws -> FrameHeader? {
            guard buffer.count >= 2 else { return nil }
            let first = buffer[0], second = buffer[1]
            guard first & 0x70 == 0 else { throw Failure(code: 1002, reason: "Reserved bits are set") }
            guard let opcode = Opcode(rawValue: first & 0x0F) else { throw Failure(code: 1002, reason: "Unknown opcode") }
            let masked = second & 0x80 != 0
            if requireMask, !masked { throw Failure(code: 1002, reason: "Client frames must be masked") }
            return FrameHeader(opcode: opcode, fin: first & 0x80 != 0, masked: masked)
        }

        /// The payload length and the offset after it, from the second byte and its extension; nil until they arrived.
        private func payloadLength() -> (length: UInt64, offset: Int)? {
            let short = UInt64(buffer[1] & 0x7F)
            if short == 126 {
                guard buffer.count >= 4 else { return nil }
                return (UInt64(buffer[2]) << 8 | UInt64(buffer[3]), 4)
            }
            if short == 127 {
                guard buffer.count >= 10 else { return nil }
                return ((2..<10).reduce(UInt64(0)) { $0 << 8 | UInt64(buffer[$1]) }, 10)
            }
            return (short, 2)
        }

        /// Takes the next whole frame off the buffer, unmasked; nil until all of it arrived.
        private mutating func nextFrame() throws -> Frame? {
            guard let header = try frameHeader(), let (length, offset) = payloadLength() else { return nil }
            guard length <= UInt64(StudioWebSocketCodec.maxMessage) else { throw Failure(code: 1009, reason: "The frame is too large") }
            let isControl = header.opcode.rawValue >= 8
            if isControl, !header.fin || length > 125 { throw Failure(code: 1002, reason: "A control frame is fragmented or too long") }
            let maskLength = header.masked ? 4 : 0
            let total = offset + maskLength + Int(length)
            guard buffer.count >= total else { return nil }
            var payload = Array(buffer[(offset + maskLength)..<total])
            if header.masked {
                let key = Array(buffer[offset..<(offset + 4)])
                for index in payload.indices { payload[index] ^= key[index % 4] }
            }
            buffer.removeFirst(total)
            return Frame(opcode: header.opcode, fin: header.fin, payload: payload)
        }

        /// What a frame means; nil for a fragment of a message that is not complete yet.
        private mutating func output(of frame: Frame) throws -> Output? {
            switch frame.opcode {
            case .ping: return .ping(Data(frame.payload))
            case .pong: return .pong(Data(frame.payload))
            case .close: return Self.close(frame.payload)
            case .continuation: return try continued(by: frame)
            case .text, .binary: return try started(by: frame)
            }
        }

        private static func close(_ payload: [UInt8]) -> Output {
            let code = payload.count >= 2 ? Int(payload[0]) << 8 | Int(payload[1]) : nil
            let reason = payload.count > 2 ? String(decoding: payload[2...], as: UTF8.self) : ""
            return .close(code, reason)
        }

        private mutating func continued(by frame: Frame) throws -> Output? {
            guard var pending = fragments else { throw Failure(code: 1002, reason: "A continuation without a message") }
            pending += frame.payload
            guard pending.count <= StudioWebSocketCodec.maxMessage else { throw Failure(code: 1009, reason: "The message is too large") }
            guard frame.fin else {
                fragments = pending
                return nil
            }
            fragments = nil
            return try Self.message(fragmentOpcode, pending)
        }

        private mutating func started(by frame: Frame) throws -> Output? {
            guard fragments == nil else { throw Failure(code: 1002, reason: "A new message inside a fragmented one") }
            guard frame.fin else {
                fragments = frame.payload
                fragmentOpcode = frame.opcode
                return nil
            }
            return try Self.message(frame.opcode, frame.payload)
        }

        private static func message(_ opcode: Opcode, _ payload: [UInt8]) throws -> Output {
            guard opcode == .text else { return .binary(Data(payload)) }
            guard let text = String(bytes: payload, encoding: .utf8) else { throw Failure(code: 1007, reason: "The text is not UTF-8") }
            return .text(text)
        }
    }
}

// MARK: - Streams (REQ-015)

extension StudioGateway {
    /// Completes the handshake of stream `id` (101 Switching Protocols, or the event-stream head) and starts reading frames.
    func acceptStream(_ id: UInt64, protocol chosen: String?) {
        queue.async { [self] in
            guard let link = links[id], link.phase == .upgrading, let stream = link.stream else { return }
            stream.accepted = true
            link.phase = .streaming
            switch stream.kind {
            case .webSocket:
                link.connection.send(content: StudioWebSocketCodec.handshake(key: stream.key, protocol: chosen), completion: .idempotent)
                if !link.buffer.isEmpty {
                    let pending = link.buffer
                    link.buffer = Data()
                    // A receive is already waiting; the replay must not start a second one.
                    streamReceived(link, pending, ended: false, rearm: false)
                }
            case .eventSource:
                link.connection.send(content: StudioWebSocketCodec.eventStreamHead(), completion: .idempotent)
            }
        }
    }

    /// Answers a stream request with a plain HTTP response instead (no channel answers it).
    func refuseStream(_ id: UInt64, status: Int, _ text: String) {
        queue.async { [self] in
            guard let link = links[id], link.phase == .upgrading else { return }
            link.stream = nil
            answer(link, with: Self.plain(status, text))
        }
    }

    /// Sends one frame of a channel on stream `id`; a close frame ends the stream.
    func sendStream(_ id: UInt64, _ frame: StudioChannelFrame) {
        queue.async { [self] in
            guard let link = links[id], link.phase == .streaming, let stream = link.stream, !stream.closing else { return }
            switch (stream.kind, frame) {
            case (.webSocket, .text(let text)):
                link.connection.send(content: StudioWebSocketCodec.frame(.text, Data(text.utf8)), completion: .idempotent)
            case (.webSocket, .binary(let data)):
                link.connection.send(content: StudioWebSocketCodec.frame(.binary, data), completion: .idempotent)
            case (.webSocket, .event(_, let data, _)):
                link.connection.send(content: StudioWebSocketCodec.frame(.text, Data(data.utf8)), completion: .idempotent)
            case (.eventSource, .text(let text)):
                link.connection.send(content: StudioWebSocketCodec.event(name: nil, data: text, id: nil), completion: .idempotent)
            case (.eventSource, .event(let name, let data, let eventID)):
                link.connection.send(content: StudioWebSocketCodec.event(name: name, data: data, id: eventID), completion: .idempotent)
            case (.eventSource, .binary):
                break
            case (_, .close(let code, let reason)):
                endStream(link, code: code, reason: reason)
            }
        }
    }

    func beginStream(_ link: Link, kind: StudioGatewayStreamKind, message: StudioHTTPParser.Message, ended: Bool) {
        if case .webSocket = kind, message.headers["sec-websocket-version"]?.trimmingCharacters(in: .whitespaces) != "13" {
            var response = Self.plain(426, "This simulated service speaks WebSocket version 13.")
            response.headers["sec-websocket-version"] = "13"
            return answer(link, with: response)
        }
        let stream = StudioGatewayStream(kind: kind, key: message.headers["sec-websocket-key"] ?? "")
        link.stream = stream
        link.phase = .upgrading
        if !ended { receive(link) }
        let request = StudioGatewayRequest(variable: link.variable, method: message.method, target: message.target,
                                           headers: message.headers, body: message.body)
        emit(.open(link.id, kind, request))
    }


    /// Bytes of an open stream: frames for a WebSocket (pings answered here, close echoed), nothing for an event stream.
    func streamReceived(_ link: Link, _ data: Data?, ended: Bool, rearm: Bool = true) {
        guard let stream = link.stream else { return drop(link.id) }
        if let data, !data.isEmpty, !consume(data, of: stream, on: link) { return }
        if ended { return drop(link.id) }
        if rearm { receive(link) }
    }

    /// Takes the bytes in; false when they ended the connection.
    private func consume(_ data: Data, of stream: StudioGatewayStream, on link: Link) -> Bool {
        if link.phase == .upgrading || !stream.accepted {
            link.buffer.append(data)
            guard link.buffer.count > StudioWebSocketCodec.maxMessage else { return true }
            drop(link.id)
            return false
        }
        guard case .webSocket = stream.kind else { return true }
        do {
            for output in try stream.decoder.feed(data) {
                guard handle(output, of: stream, on: link) else { return false }
            }
        } catch let failure as StudioWebSocketCodec.Decoder.Failure {
            stream.closing = true
            emit(.closed(link.id, failure.code))
            finish(link, with: StudioWebSocketCodec.closeFrame(code: failure.code, reason: failure.reason))
            return false
        } catch {
            drop(link.id)
            return false
        }
        return true
    }

    /// Hands one decoded frame on; false after a close frame, which ends the stream.
    private func handle(_ output: StudioWebSocketCodec.Decoder.Output, of stream: StudioGatewayStream, on link: Link) -> Bool {
        switch output {
        case .text(let text): emit(.text(link.id, text))
        case .binary(let bytes): emit(.binary(link.id, bytes))
        case .ping(let payload): link.connection.send(content: StudioWebSocketCodec.frame(.pong, payload), completion: .idempotent)
        case .pong: break
        case .close(let code, _):
            stream.closing = true
            emit(.closed(link.id, code))
            let echo = code.map { StudioWebSocketCodec.closeFrame(code: $0 == 1005 || $0 == 1006 ? 1000 : $0, reason: "") }
                ?? StudioWebSocketCodec.frame(.close, Data())
            finish(link, with: echo)
            return false
        }
        return true
    }

    private func endStream(_ link: Link, code: Int, reason: String) {
        guard let stream = link.stream else { return }
        stream.closing = true
        switch stream.kind {
        case .webSocket: finish(link, with: StudioWebSocketCodec.closeFrame(code: code, reason: reason))
        case .eventSource: finish(link, with: Data())
        }
    }

    /// Sends the last bytes of a stream and closes the connection once they are handed to the system.
    private func finish(_ link: Link, with data: Data) {
        link.phase = .writing
        let id = link.id
        link.connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.drop(id)
        })
    }
}
