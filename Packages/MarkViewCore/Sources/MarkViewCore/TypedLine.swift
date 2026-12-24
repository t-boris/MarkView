import Foundation

/// Follows what the person types into a terminal, to know when they sent a line: an answer to a question the assistant asked there.
public struct TypedLine: Equatable, Sendable {
    /// A line the person sent. `exact` is false when it was edited in a way the keys alone do not tell (the cursor moved, a completion).
    public struct Sent: Equatable, Sendable {
        public let text: String
        public let exact: Bool
    }

    private var text = ""
    private var exact = true

    public init() {}

    /// Takes one piece of input as the terminal page sends it; the line it sent, if it sent one with something in it.
    public mutating func take(_ input: String) -> Sent? {
        if input.hasPrefix("\u{1b}[200~") {
            text += input.dropFirst(6).replacingOccurrences(of: "\u{1b}[201~", with: "")
            return nil
        }
        // An arrow, a function key, Escape or a mouse report; Escape alone leaves the line as it is.
        if input.hasPrefix("\u{1b}") {
            if input.count > 1, !text.isEmpty { exact = false }
            return nil
        }
        var sent: Sent?
        for character in input {
            switch character {
            case "\r":
                sent = send() ?? sent
            case "\u{7f}", "\u{8}":
                if !text.isEmpty { text.removeLast() }
            case "\u{3}", "\u{15}":
                self = TypedLine()
            case "\t":
                exact = false
            default:
                if character == "\n" || character.unicodeScalars.allSatisfy({ $0.value >= 0x20 }) { text.append(character) } else { exact = false }
            }
        }
        return sent
    }

    private mutating func send() -> Sent? {
        defer { self = TypedLine() }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A command for the CLI itself is not an answer.
        return line.isEmpty || line.hasPrefix("/") ? nil : Sent(text: line, exact: exact)
    }
}
