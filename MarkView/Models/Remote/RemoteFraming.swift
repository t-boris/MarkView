import Foundation

/// Keep encrypted HTTP frames below serverless request limits without shrinking file/tool support.
/// Fragment IDs are independent delivery IDs; the original ID still correlates the tool result.
enum RemoteFraming {
    static let maxEncryptedBytes = 2 * 1024 * 1024
    static let partBytes = 1024 * 1024

    static func frames(for message: RemoteMessage) throws -> [RemoteMessage] {
        let data = try JSONEncoder().encode(message)
        guard data.count <= RemoteMessage.maxBytes else { throw RemoteFailure.invalid("Remote message is too large.") }
        let encryptedSize = ((data.count + 28 + 2) / 3) * 4
        if encryptedSize <= maxEncryptedBytes { return [message] }
        let count = (data.count + partBytes - 1) / partBytes
        return stride(from: 0, to: data.count, by: partBytes).enumerated().map { index, offset in
            RemoteMessage("fragment", .object([
                "message": .string(message.id.uuidString), "index": .int(index), "count": .int(count),
                "data": .string(data.subdata(in: offset..<min(offset + partBytes, data.count)).base64EncodedString())]))
        }
    }
}

struct RemoteReassembler {
    /// One validated part of a fragmented message.
    private struct Fragment {
        let id: UUID
        let index: Int
        let count: Int
        let data: Data

        init(_ frame: RemoteMessage) throws {
            let invalid = RemoteFailure.invalid("Invalid remote message fragment.")
            guard let rawID = frame.payload["message"].string, let id = UUID(uuidString: rawID),
                  let index = frame.payload["index"].integer, let count = frame.payload["count"].integer,
                  (2...4).contains(count), index >= 0, index < count else { throw invalid }
            guard let encoded = frame.payload["data"].string, encoded.utf8.count <= 1_500_000,
                  let data = Data(base64Encoded: encoded), !data.isEmpty, data.count <= RemoteFraming.partBytes,
                  index == count - 1 || data.count == RemoteFraming.partBytes else { throw invalid }
            self.id = id; self.index = index; self.count = count; self.data = data
        }
    }

    private struct Assembly {
        var parts: [Data?]
        var bytes = 0
        var completed: RemoteMessage?
    }
    private var assemblies: [UUID: Assembly] = [:]
    private var totalBytes = 0
    private var acknowledged: Set<UUID> = []

    mutating func accept(_ frame: RemoteMessage) throws -> RemoteMessage? {
        guard acknowledged.count < 100000 else { throw RemoteFailure.invalid("Reconnect to continue this remote session.") }
        guard frame.kind == "fragment" else { return acknowledged.contains(frame.id) ? nil : frame }
        let fragment = try Fragment(frame)
        if acknowledged.contains(fragment.id) { return nil }
        var assembly = try openAssembly(for: fragment)
        let addedBytes = try store(fragment, in: &assembly)
        try completeIfWhole(&assembly, id: fragment.id)
        assemblies[fragment.id] = assembly
        totalBytes += addedBytes
        return assembly.completed
    }

    /// The assembly of the fragment's message; the first fragment opens it.
    private mutating func openAssembly(for fragment: Fragment) throws -> Assembly {
        if let assembly = assemblies[fragment.id] { return assembly }
        guard fragment.index == 0, assemblies.count < 4 else { throw RemoteFailure.invalid("Incomplete remote message.") }
        let opened = Assembly(parts: Array(repeating: nil, count: fragment.count))
        assemblies[fragment.id] = opened
        return opened
    }

    /// Puts the fragment's part in place; returns the bytes it added (0 for a repeated part).
    private func store(_ fragment: Fragment, in assembly: inout Assembly) throws -> Int {
        let data = fragment.data
        guard assembly.parts.count == fragment.count else { throw RemoteFailure.invalid("Fragment count changed.") }
        if let previous = assembly.parts[fragment.index] {
            guard previous == data else { throw RemoteFailure.invalid("Fragment contents changed.") }
            return 0
        }
        guard totalBytes + data.count <= RemoteMessage.maxBytes * 4,
              assembly.bytes + data.count <= RemoteMessage.maxBytes else { throw RemoteFailure.invalid("Remote assembly exceeds its size limit.") }
        assembly.parts[fragment.index] = data; assembly.bytes += data.count
        return data.count
    }

    private func completeIfWhole(_ assembly: inout Assembly, id: UUID) throws {
        let parts = assembly.parts.compactMap { $0 }
        guard assembly.completed == nil, parts.count == assembly.parts.count else { return }
        var joined = Data()
        for part in parts { joined.append(part) }
        let message = try JSONDecoder().decode(RemoteMessage.self, from: joined)
        guard message.id == id, message.kind != "fragment" else { throw RemoteFailure.invalid("Invalid assembled message.") }
        assembly.completed = message
    }

    /// Keep the completed value until the application handler succeeds. Retrying the final frame
    /// after a failed handler then returns the same operation rather than losing its earlier parts.
    mutating func acknowledge(_ id: UUID) {
        if let assembly = assemblies.removeValue(forKey: id) { totalBytes -= assembly.bytes }
        acknowledged.insert(id)
    }
}
