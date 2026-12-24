import XCTest
@testable import MarkView

/// The gateway's HTTP parser and serializer.
extension UIStudioLifetimeHostTests {
    @MainActor func testGatewayParser() {
        let checks = GatewayParserChecks()
        checks.simpleRequests()
        checks.bodies()
        checks.chunkedBodies()
        checks.expectContinue()
        checks.headLimits()
        checks.sizeLimits()
        checks.framing()
        checks.serializerHeaders()
        checks.serializerStatuses()
    }
}

@MainActor
private final class GatewayParserChecks: StudioFailureChecking {
    let chunkedHead = "POST /upload HTTP/1.1\r\nHost: 127.0.0.1:4100\r\nTransfer-Encoding: chunked\r\n\r\n"

    private func parse(_ text: String, _ limits: StudioHTTPParser.Limits = .standard) -> StudioHTTPParser.Result {
        StudioHTTPParser.parse(Data(text.utf8), limits: limits)
    }
    private func failure(_ result: StudioHTTPParser.Result) -> Int? {
        if case .failure(let status, _) = result { return status }
        return nil
    }
    private func message(_ result: StudioHTTPParser.Result) -> (StudioHTTPParser.Message, Int)? {
        if case .complete(let message, let consumed) = result { return (message, consumed) }
        return nil
    }

    func simpleRequests() {
        // A simple GET: method, origin-form target with query, lowercased names, repeated headers joined, no body.
        let get = "get /api/v1/core/fx/rates?base=EUR HTTP/1.1\r\nHost: 127.0.0.1:4100\r\nX-Trace: a\r\nx-trace: b\r\nAccept:  */* \r\n\r\n"
        let simple = message(parse(get))
        check("gateway parser reads a simple GET", simple?.0.method == "GET" && simple?.0.target == "/api/v1/core/fx/rates?base=EUR"
              && simple?.0.headers["host"] == "127.0.0.1:4100" && simple?.0.headers["accept"] == "*/*" && simple?.0.body == nil,
              "\(String(describing: simple))")
        check("gateway parser joins repeated headers with a comma", simple?.0.headers["x-trace"] == "a, b")
        check("gateway parser reports the bytes the request used", simple?.1 == get.utf8.count)
        let bareLF = message(parse("GET / HTTP/1.0\nHost: localhost:1\n\nextra"))
        check("gateway parser accepts bare LF line endings", bareLF?.0.target == "/" && bareLF?.1 == 34, "\(String(describing: bareLF))")
        check("gateway parser waits for the end of the head", parse("GET / HTTP/1.1\r\nHost: a\r\n") == .incomplete && parse("") == .incomplete
              && parse("GE") == .incomplete)
    }

    func bodies() {
        // A POST whose body arrives in several pieces.
        let postHead = "POST /api/orders HTTP/1.1\r\nHost: 127.0.0.1:4100\r\nContent-Length: 11\r\nContent-Type: application/json\r\n\r\n"
        check("gateway parser: a split head is incomplete", parse(String(postHead.prefix(30))) == .incomplete)
        check("gateway parser: a partial body is incomplete", parse(postHead + "{\"id\":") == .incomplete)
        let post = message(parse(postHead + "{\"id\":\"42\"}GET /next"))
        check("gateway parser completes the body from Content-Length", post?.0.body == Data("{\"id\":\"42\"}".utf8)
              && post?.1 == postHead.utf8.count + 11, "\(String(describing: post))")
        check("gateway parser: Content-Length 0 is no body", message(parse("POST / HTTP/1.1\r\nContent-Length: 0\r\n\r\n"))?.0.body == nil)
        check("gateway parser accepts identical repeated Content-Length values",
              message(parse("POST / HTTP/1.1\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\nok"))?.0.body == Data("ok".utf8))
    }

    func chunkedBodies() {
        // Chunked transfer coding with extensions and a trailer.
        let chunks = "4;name=value\r\nWiki\r\n5 ; ext\r\npedia\r\nE\r\n in\r\n\r\nchunks.\r\n0;last\r\nX-Checksum: abc\r\n\r\n"
        let chunked = message(parse(chunkedHead + chunks))
        check("gateway parser decodes chunks, ignoring extensions and trailers", chunked?.0.body == Data("Wikipedia in\r\n\r\nchunks.".utf8)
              && chunked?.1 == (chunkedHead + chunks).utf8.count, "\(String(describing: chunked))")
        check("gateway parser: chunks cut anywhere are incomplete", (1..<chunks.utf8.count).allSatisfy {
            parse(chunkedHead + String(decoding: Array(chunks.utf8.prefix($0)), as: UTF8.self)) == .incomplete
        })
        check("gateway parser: a malformed chunk size is refused", failure(parse(chunkedHead + "zz\r\nab\r\n0\r\n\r\n")) == 400)
        check("gateway parser: chunk data without its line end is refused", failure(parse(chunkedHead + "2\r\nabc\r\n0\r\n\r\n")) == 400)
    }

    func expectContinue() {
        // Expect: 100-continue.
        let expectHead = "PUT /api/doc HTTP/1.1\r\nHost: 127.0.0.1:4100\r\nExpect: 100-continue\r\nContent-Length: 5\r\n\r\n"
        check("gateway parser asks for 100-continue while the body is pending", parse(expectHead) == .expectContinue
              && parse(expectHead + "he") == .expectContinue)
        check("gateway parser completes an expect-continue request with its body", message(parse(expectHead + "hello"))?.0.body == Data("hello".utf8))
        check("gateway parser ignores 100-continue in HTTP/1.0", parse(expectHead.replacingOccurrences(of: "HTTP/1.1", with: "HTTP/1.0")) == .incomplete)
    }

    func headLimits() {
        // Limits.
        let longTarget = "/" + String(repeating: "a", count: 8 * 1024)
        check("gateway parser: a target over the limit is 414", failure(parse("GET \(longTarget) HTTP/1.1\r\n\r\n")) == 414)
        check("gateway parser: a target over the limit is 414 before its line ends", failure(parse("GET \(longTarget)")) == 414)
        check("gateway parser: a target longer than the whole head limit is still 414",
              failure(parse("GET /\(String(repeating: "b", count: 70 * 1024)) HTTP/1.1\r\n\r\n")) == 414)
        check("gateway parser: a target at the limit is accepted",
              message(parse("GET \(String(longTarget.dropLast())) HTTP/1.1\r\n\r\n")) != nil)
        let manyHeaders = (0...100).map { "X-H\($0): v\r\n" }.joined()
        check("gateway parser: more than 100 headers is 431", failure(parse("GET / HTTP/1.1\r\n\(manyHeaders)\r\n")) == 431)
        check("gateway parser: more than 100 headers is 431 before the head ends", failure(parse("GET / HTTP/1.1\r\n\(manyHeaders)")) == 431)
        check("gateway parser: 100 headers are accepted",
              message(parse("GET / HTTP/1.1\r\n\((0..<100).map { "X-H\($0): v\r\n" }.joined())\r\n"))?.0.headers.count == 100)
    }

    func sizeLimits() {
        let bigValue = String(repeating: "v", count: 64 * 1024)
        check("gateway parser: a head over 64 KB is 431", failure(parse("GET / HTTP/1.1\r\nX-Big: \(bigValue)\r\n\r\n")) == 431)
        check("gateway parser: a head over 64 KB is 431 before it ends", failure(parse("GET / HTTP/1.1\r\nX-Big: \(bigValue)")) == 431)
        check("gateway parser: a Content-Length over 5 MB is 413 before the body is read",
              failure(parse("POST / HTTP/1.1\r\nContent-Length: \(5 * 1024 * 1024 + 1)\r\n\r\n")) == 413
              && failure(parse("POST / HTTP/1.1\r\nContent-Length: 99999999999999999999999\r\n\r\n")) == 413)
        check("gateway parser: a chunk over the body limit is 413 before its data arrives",
              failure(parse(chunkedHead + String(5 * 1024 * 1024 + 1, radix: 16) + "\r\n")) == 413)
        var small = StudioHTTPParser.Limits.standard
        small.body = 8
        check("gateway parser: chunks that add up over the body limit are 413",
              failure(parse(chunkedHead + "5\r\nhello\r\n5\r\n", small)) == 413 && message(parse(chunkedHead + "8\r\n12345678\r\n0\r\n\r\n", small)) != nil)
    }

    func framing() {
        // Malformed and refused framing.
        check("gateway parser: Content-Length with Transfer-Encoding is 400",
              failure(parse("POST / HTTP/1.1\r\nContent-Length: 3\r\nTransfer-Encoding: chunked\r\n\r\n")) == 400)
        check("gateway parser: conflicting Content-Length values are 400",
              failure(parse("POST / HTTP/1.1\r\nContent-Length: 3\r\nContent-Length: 4\r\n\r\nabcd")) == 400
              && failure(parse("POST / HTTP/1.1\r\nContent-Length: 3, 4\r\n\r\nabcd")) == 400)
        check("gateway parser: a negative or non-numeric Content-Length is 400",
              failure(parse("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n")) == 400 && failure(parse("POST / HTTP/1.1\r\nContent-Length: 1x\r\n\r\n")) == 400)
        check("gateway parser: other transfer codings are 501", failure(parse("POST / HTTP/1.1\r\nTransfer-Encoding: gzip, chunked\r\n\r\n")) == 501)
        check("gateway parser: an absolute-form target is 400", failure(parse("GET http://127.0.0.1:4100/api HTTP/1.1\r\n\r\n")) == 400)
        check("gateway parser: asterisk and authority forms are 400", failure(parse("OPTIONS * HTTP/1.1\r\n\r\n")) == 400
              && failure(parse("CONNECT example.com:443 HTTP/1.1\r\n\r\n")) == 400)
        check("gateway parser: folded header lines are 400", failure(parse("GET / HTTP/1.1\r\nX-A: a\r\n  continued\r\n\r\n")) == 400)
        check("gateway parser: malformed lines are 400", failure(parse("GET /\r\n\r\n")) == 400 && failure(parse("GET  / HTTP/1.1\r\n\r\n")) == 400
              && failure(parse("GET / HTTP/1.1\r\nNoColon\r\n\r\n")) == 400 && failure(parse("GET / HTTP/1.1\r\nX-A : a\r\n\r\n")) == 400
              && failure(parse("GET / HTTP/1.1\r\nX-A: a\rb\r\n\r\n")) == 400 && failure(parse("GET / FTP/1.1\r\n\r\n")) == 400)
        check("gateway parser: HTTP/2 in a request line is 505", failure(parse("GET / HTTP/2.0\r\n\r\n")) == 505)
        check("gateway parser: a TLS handshake is refused at once", failure(StudioHTTPParser.parse(Data([0x16, 0x03, 0x01, 0x02, 0x00]))) == 400)
    }

    func serializerHeaders() {
        // Serializer.
        let response = StudioGatewayResponse(status: 404, headers: [
            "Content-Type": "application/json", "Content-Length": "999", "Transfer-Encoding": "chunked", "Connection": "keep-alive",
            "Keep-Alive": "timeout=5", "Upgrade": "h2c", "Proxy-Authenticate": "Basic", "TE": "trailers", "Trailer": "X-Checksum",
            "X-Markview-Simulation": "0", "X-Request-Id": "r-1", "X-Injected": "a\r\nSet-Cookie: evil=1", "Bad Name": "x",
        ], body: Data(#"{"error":"missing"}"#.utf8))
        let wire = String(decoding: StudioHTTPParser.serialize(response), as: UTF8.self)
        let lines = wire.components(separatedBy: "\r\n")
        let lowered = Set(lines.dropFirst().map { $0.lowercased() })
        check("gateway serializer writes the status line with its reason", lines.first == "HTTP/1.1 404 Not Found", lines.first ?? "")
        check("gateway serializer keeps the caller's ordinary headers", lowered.contains("content-type: application/json") && lowered.contains("x-request-id: r-1"))
        check("gateway serializer drops framing and hop-by-hop headers", !wire.lowercased().contains("chunked") && !wire.contains("keep-alive")
              && !wire.contains("timeout=5") && !wire.contains("h2c") && !wire.contains("Proxy-") && !wire.contains("trailers")
              && !wire.contains("Trailer") && !lowered.contains("content-length: 999") && !lowered.contains("x-markview-simulation: 0"), wire)
        serializerOwnHeaders(wire: wire, lines: lines, lowered: lowered)
    }

    private func serializerOwnHeaders(wire: String, lines: [String], lowered: Set<String>) {
        check("gateway serializer sets content-length, connection: close and the simulation mark",
              lowered.contains("content-length: 19") && lowered.contains("connection: close") && lowered.contains("x-markview-simulation: 1")
              && lines.filter { $0.lowercased().hasPrefix("connection:") }.count == 1, wire)
        check("gateway serializer never lets a value inject a header", !wire.contains("Set-Cookie") && !wire.contains("Bad Name"), wire)
        check("gateway serializer appends the body after the head", wire.hasSuffix("\r\n\r\n{\"error\":\"missing\"}"))
    }

    func serializerStatuses() {
        let noContent = String(decoding: StudioHTTPParser.serialize(StudioGatewayResponse(status: 204, headers: [:], body: Data("x".utf8))), as: UTF8.self)
        check("gateway serializer: 204 has neither body nor content-length", noContent.hasPrefix("HTTP/1.1 204 No Content\r\n")
              && !noContent.contains("content-length") && noContent.hasSuffix("\r\n\r\n"), noContent)
        let invalid = String(decoding: StudioHTTPParser.serialize(StudioGatewayResponse(status: 101, headers: [:], body: nil)), as: UTF8.self)
        check("gateway serializer: an informational or invalid status is sent as 500", invalid.hasPrefix("HTTP/1.1 500 Internal Server Error\r\n")
              && invalid.contains("content-length: 0\r\n"), invalid)
        check("gateway serializer: an unknown status gets its class as the reason",
              String(decoding: StudioHTTPParser.serialize(StudioGatewayResponse(status: 299, headers: [:])), as: UTF8.self).hasPrefix("HTTP/1.1 299 Success\r\n"))
        let headOnly = StudioHTTPParser.serialize(StudioGatewayResponse(status: 200, headers: [:], body: Data("abc".utf8)), includeBody: false)
        check("gateway serializer answers HEAD with the length and no body",
              String(decoding: headOnly, as: UTF8.self).contains("content-length: 3\r\n") && String(decoding: headOnly, as: UTF8.self).hasSuffix("\r\n\r\n"))
    }
}
