import Foundation

extension OrganismSystemSites {
    // Keep only an address with no credentials, path or query. The transport
    // index uses this same port when it can follow a connection variable.
    static func natsConnection(_ code: String, raw: String, at site: OrganismSourceLocation) -> Port? {
        guard code.contains(".Connect(") else { return nil }
        let broker = raw.firstMatch(of: #/\.Connect\(\s*"nats://([\w.-]+(?::\d+)?)"\s*[,)]/#)
        guard code.contains("nats.Connect(") || broker != nil else { return nil }
        var port = Port(mechanism: "NATS", operation: "Open bus connection", direction: "provider",
                        source: site, destination: broker.map { $0.1.lowercased() })
        let assignment = code.firstMatch(of: #/^\s*(?:var\s+)?(\w+)\s*(?:,\s*\w+\s*)?:?=\s*\w+\.Connect\(/#)
        port.binding = assignment.map { String($0.1) }
        return port
    }

    // Use the stripped line to gate each operation. Read only the routing token and
    // simple argument names from the original. Never persist headers, query or body text.
    static func port(_ code: String, raw: String, at site: OrganismSourceLocation) -> Port? {
        guard code.utf8.contains(40), OrganismTextScan.containsAny(code, [
            "fetch(", "http.", "axios.", "app.", "router.", "mvBridge.", "messages.on", "messageHandlers.",
            "ipc.", "ipcMain.", "ipcRenderer.", "queue.", "sendToQueue(", ".consume(", "net.Dial(",
            "net.Listen(", "nats.Connect(", ".Invoke(", ".NewStream(", "grpc.", "res.json(", ".Encode(",
            ".json(", ".text(", ".Decode(", ".Connect(", "res.sendStatus(", "res.status("
        ]) else { return nil }
        let route = raw.firstMatch(of: #/(?:fetch|http\.(?:Get|Post|HandleFunc|Handle)|(?:axios|router|app)\.\w+|grpc\.Dial|mvBridge\.send|messages\.on|(?:ipcRenderer|ipcMain|ipc|queue|channel|ch)\.\w+)\(\s*["']([a-zA-Z0-9_./: -]+)(?:[?#][^"']*)?["']/#).map { String($0.1) }
        // The first recognizer that matches wins.
        return natsConnection(code, raw: raw, at: site)
            ?? bridgePort(code, route: route, at: site)
            ?? channelPort(code, route: route, at: site)
            ?? socketPort(code, raw: raw, at: site)
            ?? grpcPort(code, raw: raw, route: route, at: site)
            ?? statusPort(code, at: site)
            ?? jsonResponsePort(code, at: site)
            ?? readResponsePort(code, at: site)
            ?? httpPort(code, raw: raw, route: route, at: site)
    }

    private static func bridgePort(_ code: String, route: String?, at site: OrganismSourceLocation) -> Port? {
        if code.contains("mvBridge.send(") {
            return Port(mechanism: "Bridge", operation: "Send", direction: "outbound", source: site, destination: route)
        }
        if code.contains("messages.on(") {
            var result = Port(mechanism: "Bridge", operation: "Register handler", direction: "inbound",
                              source: site, destination: route)
            if let type = code.firstMatch(of: #/messages\.on\((?:\w+\.)*(\w+)\.self\)/#) {
                result.inputType = String(type.1)
            }
            if code.contains(#/messages\.on\([^)]*\)\s*\x7B/#) { result.inlineHandler = true }
            return result
        }
        guard let m = code.firstMatch(of: #/messageHandlers\.(\w+)\.postMessage\(/#) else { return nil }
        return Port(mechanism: "Bridge", operation: "Post message", direction: "outbound",
                    source: site, destination: String(m.1))
    }

    /// Electron IPC and queue calls.
    private static func channelPort(_ code: String, route: String?, at site: OrganismSourceLocation) -> Port? {
        guard let match = code.firstMatch(of: #/\b(ipcRenderer|ipcMain|ipc|queue|channel|ch)\.(sendToQueue|consume|invoke|send|on|handle|enqueue|dequeue)\(/#) else { return nil }
        let method = String(match.2)
        let kind = match.1.hasPrefix("ipc") ? "IPC" : "Queue"
        let input = ["consume", "on", "handle", "dequeue"].contains(method)
        var result = Port(mechanism: kind, operation: method, direction: input ? "inbound" : "outbound",
                          source: site, destination: route)
        if input {
            result.handler = code.firstMatch(of: #/\(\s*,\s*(\w+)\s*\)/#).map { String($0.1) }
        } else if kind == "IPC", let argument = code.firstMatch(of: #/\(\s*,\s*([\w.]+)\s*\)/#) {
            result.request = String(argument.1)
        }
        return result
    }

    private static func socketPort(_ code: String, raw: String, at site: OrganismSourceLocation) -> Port? {
        guard let socket = code.firstMatch(of: #/net\.(Dial|Listen)\(/#) else { return nil }
        let path = raw.firstMatch(of: #/net\.\w+\(\s*"(unix|tcp|udp)"\s*,\s*"([\w./:-]+)"/#)
        return Port(mechanism: "IPC", operation: String(socket.1), direction: socket.1 == "Dial" ? "outbound" : "inbound",
                    source: site, destination: path.map { String($0.1) + " " + $0.2 })
    }

    private static func grpcPort(_ code: String, raw: String, route: String?, at site: OrganismSourceLocation) -> Port? {
        if let call = code.firstMatch(of: #/\.(Invoke|NewStream)\(/#),
           let path = raw.firstMatch(of: #/"\/((?:\w+\.)*\w+\/\w+)"/#) {
            var result = Port(mechanism: "gRPC", operation: String(call.1), direction: "outbound",
                              source: site, destination: String(path.1))
            result.pattern = call.1 == "Invoke" ? "Unary" : "Stream"
            return result
        }
        guard code.contains("grpc.Dial(") else { return nil }
        return Port(mechanism: "gRPC", operation: "Dial", direction: "outbound", source: site, destination: route)
    }

    private static func statusPort(_ code: String, at site: OrganismSourceLocation) -> Port? {
        guard let status = code.firstMatch(of: #/res\.(sendStatus|status)\(([1-5]\d\d)\)(?:\.(json|send|end)\()?/#),
              status.1 == "sendStatus" || status.3 != nil else { return nil }
        var result = Port(mechanism: "HTTP", operation: "Send status", direction: "response", source: site)
        result.response = "HTTP " + status.2 + (status.3 == "json" ? " · JSON" : "")
        return result
    }

    private static func jsonResponsePort(_ code: String, at site: OrganismSourceLocation) -> Port? {
        let sends = code.contains("res.json(") && !code.contains("res.json()")
        guard sends || code.contains("json.NewEncoder(") && code.contains(".Encode(") else { return nil }
        var result = Port(mechanism: "HTTP", operation: "Encode JSON response", direction: "response", source: site)
        result.response = code.firstMatch(of: #/(?:res\.json|\.Encode)\(\s*([\w.]+)\s*\)/#).map { "JSON · " + $0.1 } ?? "JSON"
        return result
    }

    private static func readResponsePort(_ code: String, at site: OrganismSourceLocation) -> Port? {
        let reader = code.firstMatch(of: #/(\w+)\.(?:json|text)\(\s*\)/#)
        guard reader != nil || code.contains("res.Body).Decode(") else { return nil }
        var result = Port(mechanism: "HTTP", operation: "Read response", direction: "response", source: site)
        result.binding = reader.map { String($0.1) } ?? "res"
        let format = code.contains(".text(") ? "Text" : code.contains(".json(") ? "JSON" : "Decoded value"
        let value = code.firstMatch(of: #/(?:const|let|var)\s+(\w+(?:\s*:\s*\w+)?)\s*=/#)
        result.response = value.map { format + " · " + $0.1 } ?? format
        return result
    }

    /// An HTTP request this code makes, or a route it serves.
    private static func httpPort(_ code: String, raw: String, route first: String?, at site: OrganismSourceLocation) -> Port? {
        let handler = code.contains("http.HandleFunc(") || code.contains("http.Handle(")
        let fetch = code.contains("fetch(")
        let method = code.firstMatch(of: #/\b(axios|app|router|http)\.(get|post|put|delete|patch|Get|Post)\(/#)
        guard handler || fetch || method != nil else { return nil }
        let inbound = handler || method?.1 == "app" || method?.1 == "router"
        var verb = fetch ? fetchVerb(raw) : method.map { $0.2.uppercased() } ?? "Method unknown"
        var route = first
        if handler, let pattern = methodPattern(first) { (verb, route) = pattern }
        var result = Port(mechanism: "HTTP", operation: verb, direction: inbound ? "inbound" : "outbound",
                          source: site, destination: route)
        readEndpoint(code, inbound: inbound, into: &result)
        readStringifiedArgument(code, into: &result)
        return result
    }

    private static func readStringifiedArgument(_ code: String, into port: inout Port) {
        guard let arg = code.firstMatch(of: #/JSON\.stringify\(\s*(\w+)\s*\)/#) else { return }
        port.argument = String(arg.1)
        port.request = "JSON.stringify(" + arg.1 + ")"
    }

    /// The method and path of a Go route pattern such as "GET /items".
    private static func methodPattern(_ route: String?) -> (verb: String, route: String?)? {
        guard let parts = route?.split(separator: " "), parts.count == 2 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    private static func fetchVerb(_ raw: String) -> String {
        if let method = raw.firstMatch(of: #/method\s*:\s*["']([a-zA-Z]+)["']/#) { return method.1.uppercased() }
        return raw.contains(",") ? "Method unknown" : "GET"
    }

    /// A served route names its handler; a request names the variable that receives the answer.
    private static func readEndpoint(_ code: String, inbound: Bool, into port: inout Port) {
        guard inbound else {
            port.binding = code.firstMatch(of: #/(\w+)(?:\s*,\s*\w+)?\s*:?=\s*(?:await\s+)?(?:fetch|http\.\w+|axios\.\w+)\(/#).map { String($0.1) }
            return
        }
        port.handler = code.firstMatch(of: #/\(\s*,\s*(\w+)\s*\)/#).map { String($0.1) }
        if code.contains(#/\(\s*,\s*(?:async\s+)?(?:\([^)]*\)\s*=>|func\s*\([^)]*\))\s*\x7B\s*$/#) {
            port.inlineHandler = true
        }
    }
}
