import Foundation

/// The short text on a channel that says what travels on it.
struct OrganismPayloadLabel {
    let primary: OrganismTransportProtocol
    let channelKind: OrganismChannelKind
    let signalCount: Int
    let targetName: String?

    func text(for elements: [OrganismChannelFlowElement]) -> String {
        if channelKind == .staticImport {
            return "Static Import (\(signalCount) \(signalCount == 1 ? "ref" : "refs"))"
        }
        let runtimeFirst = elements.first { $0.kind != "import" && $0.kind != "typeRef" }
        guard let wording = protocolWording else { return directCall(first: runtimeFirst, elements: elements) }
        return runtimeFirst.map { "\(wording.prefix) · \($0.name)" } ?? wording.unnamed
    }

    /// Nil for in-process calls, which are worded by the call itself.
    private var protocolWording: (prefix: String, unnamed: String)? {
        switch primary {
        case .bridge: return ("Bridge", "WebView JS Bridge")
        case .grpc: return ("gRPC", "gRPC / Protobuf RPC")
        case .httpRpc: return ("HTTP", "HTTP / REST RPC")
        case .ipcQueue: return ("IPC", "Subprocess / IPC Pipe")
        case .storage: return ("SQL / Storage", "SQL / Storage I/O")
        case .messageBus: return ("Events", "Message Bus")
        case .inProcess: return nil
        }
    }

    private func directCall(first: OrganismChannelFlowElement?, elements: [OrganismChannelFlowElement]) -> String {
        if let call = first {
            let extra = max(0, elements.filter { $0.kind == "call" }.count - 1)
            return extra > 0 ? "Calls \(call.name) (+\(extra))" : "Calls \(call.name)"
        }
        if let targetName, !targetName.isEmpty { return "Direct Calls → \(targetName) (\(signalCount))" }
        return "Direct Calls (\(signalCount))"
    }
}
