/// One pass over the bytes of a JSON (or JSONC) document that collects its keys and list entries. It does not validate, so a
/// file that is still being typed has an outline too.
struct JSONOutlineScanner {
    /// An object or array that is still open; `index` numbers the next container inside an array.
    private struct Container {
        let isObject: Bool
        var index = 0
        var current: StructureOutline.Step?
    }

    private let bytes: [UInt8]
    private let maxDepth: Int
    private var position = 0
    private var line = 1
    private var expectKey = false
    private var stack: [Container] = []
    private var items: [StructureOutline.Item] = []

    init(bytes: [UInt8], maxDepth: Int) {
        self.bytes = bytes
        self.maxDepth = maxDepth
    }

    mutating func scan() -> [StructureOutline.Item] {
        while position < bytes.count, items.count < StructureOutline.maximumItems {
            step()
        }
        return items
    }

    private mutating func step() {
        switch bytes[position] {
        case UInt8(ascii: "\n"): line += 1; position += 1
        case UInt8(ascii: "\""): readString()
        case UInt8(ascii: "{"): open(isObject: true)
        case UInt8(ascii: "["): open(isObject: false)
        case UInt8(ascii: "}"), UInt8(ascii: "]"): close()
        case UInt8(ascii: ","): separate()
        case UInt8(ascii: "/") where byte(at: position + 1) == UInt8(ascii: "/"): skipComment()
        default: position += 1
        }
    }

    private func byte(at index: Int) -> UInt8? {
        index < bytes.count ? bytes[index] : nil
    }

    private mutating func add(_ title: String, line: Int, depth: Int) {
        guard depth < maxDepth, items.count < StructureOutline.maximumItems else { return }
        items.append(StructureOutline.Item(id: items.count, title: title, line: line, depth: depth,
                                           path: stack.compactMap(\.current)))
    }

    private mutating func open(isObject: Bool) {
        if let top = stack.last, !top.isObject {
            stack[stack.count - 1].current = .index(top.index)
            add("[\(top.index)]", line: line, depth: stack.count - 1)
            stack[stack.count - 1].index += 1
        }
        stack.append(Container(isObject: isObject))
        expectKey = isObject
        position += 1
    }

    private mutating func close() {
        if !stack.isEmpty { stack.removeLast() }
        expectKey = false
        position += 1
    }

    private mutating func separate() {
        if let top = stack.last, top.isObject { expectKey = true }
        position += 1
    }

    /// A `//` comment (jsonc), up to but not including its newline.
    private mutating func skipComment() {
        while position < bytes.count, bytes[position] != UInt8(ascii: "\n") { position += 1 }
    }

    private mutating func readString() {
        let startLine = line
        let raw = consumeStringBody()
        if let top = stack.last, top.isObject, expectKey {
            readKey(raw, line: startLine)
        }
    }

    /// The bytes between the quotes, escapes kept; leaves `position` after the closing quote.
    private mutating func consumeStringBody() -> [UInt8] {
        var index = position + 1
        var raw: [UInt8] = []
        while index < bytes.count, bytes[index] != UInt8(ascii: "\"") {
            if bytes[index] == UInt8(ascii: "\\"), index + 1 < bytes.count { raw.append(bytes[index]); index += 1 }
            if bytes[index] == UInt8(ascii: "\n") { line += 1 }
            raw.append(bytes[index]); index += 1
        }
        position = index + 1
        return raw
    }

    /// The string is a key when a colon follows it.
    private mutating func readKey(_ raw: [UInt8], line startLine: Int) {
        let spaces: [UInt8] = [UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\r"), UInt8(ascii: "\n")]
        var index = position
        while index < bytes.count, spaces.contains(bytes[index]) {
            if bytes[index] == UInt8(ascii: "\n") { line += 1 }
            index += 1
        }
        guard byte(at: index) == UInt8(ascii: ":") else { return }
        let name = String(decoding: raw, as: UTF8.self).replacingOccurrences(of: "\\\"", with: "\"")
        stack[stack.count - 1].current = .key(name)
        add(name, line: startLine, depth: stack.count - 1)
        expectKey = false
        position = index + 1
    }
}
