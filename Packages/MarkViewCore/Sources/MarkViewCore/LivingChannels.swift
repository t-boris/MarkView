import Foundation

/// How functions reach each other: calls, callbacks, and the carriers between processes.
extension LivingMap {
    /// Carriers in the order of a brick's `channels` bits; wires also use `callChannel` and `callbackChannel`.
    static let carriers: [OrganismTransportProtocol] = [.bridge, .httpRpc, .grpc, .messageBus, .storage, .ipcQueue]
    public static let callChannel = 6
    public static let callbackChannel = 7
    /// A name more functions than this share is a common word, not one end-to-end route.
    static let namedCrowd = 12

    private static let quoted = OrganismRegex.compile(#"["'`]([A-Za-z0-9_{}$*-]*[/.:][A-Za-z0-9_{}$*/.:-]*)["'`]"#)

    /// Adds the carriers each block speaks, and wires blocks that name the same route, topic or table on one carrier.
    /// `lines` gives the source lines of a file of the map.
    public mutating func addChannels(lines: (String) -> [String]) {
        var named: [String: [Int]] = [:]
        var texts: [Int: [String]] = [:]
        for number in bricks.indices {
            let brick = bricks[number]
            let source = texts[brick.file] ?? lines(files[brick.file])
            texts[brick.file] = source
            let first = max(1, brick.line), last = min(source.count, brick.end)
            guard first <= last else { continue }
            let text = source[(first - 1)..<last].joined(separator: "\n")
            let signals = OrganismModuleSignals.protocolSignals(in: text, filePath: files[brick.file])
            var mask = 0
            for (bit, carrier) in Self.carriers.enumerated() where signals[carrier, default: 0] > 0 { mask |= 1 << bit }
            guard mask != 0, let quoted = Self.quoted else { continue }
            bricks[number].channels = mask
            var names = Set<String>()
            for match in quoted.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let name = String(text[range])
                if name.count >= 5 && name.count <= 80 && name.contains(where: \.isLetter) { names.insert(name) }
            }
            for name in names {
                for bit in Self.carriers.indices where mask & 1 << bit != 0 { named["\(bit) \(name)", default: []].append(number) }
            }
        }
        var seen = Set<[Int]>()
        for key in named.keys.sorted() {
            let members = named[key] ?? []
            // Only across classes: inside one, the name says nothing about a channel.
            guard members.count > 1, members.count <= Self.namedCrowd, let bit = Int(key.prefix(1)) else { continue }
            for (position, from) in members.enumerated() {
                for to in members.dropFirst(position + 1) where bricks[from].unit != bricks[to].unit && seen.insert([from, to, bit]).inserted {
                    wires.append(.init(from: from, to: to, channel: bit, name: String(key.dropFirst(2))))
                }
            }
        }
    }
}
