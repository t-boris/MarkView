import Foundation

/// Splits a command line into the commands of its pipeline, as words. Only `|` outside quotes may join commands: any
/// other way of chaining, redirecting or substituting is thrown, so that the command is confirmed by the person.
struct CommandSplitter {
    /// Why a command line is not a plain pipeline, in the words shown to the person.
    struct ChainError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private let chars: [Character]
    private var index = 0
    private var commands: [[String]] = []
    private var words: [String] = []
    private var current = ""
    private var inWord = false
    private var quote: Character?

    private init(_ command: String) { chars = Array(command) }

    /// The words of every non-empty command of the pipeline.
    static func pipeline(of command: String) throws -> [[String]] {
        var splitter = CommandSplitter(command)
        try splitter.read()
        return splitter.commands.filter { !$0.isEmpty }
    }

    private var next: Character? { index + 1 < chars.count ? chars[index + 1] : nil }

    private mutating func read() throws {
        while index < chars.count {
            if let open = quote {
                try readQuoted(chars[index], inside: open)
            } else {
                try readUnquoted(chars[index])
            }
            index += 1
        }
        if quote != nil { throw ChainError("An unclosed quote.") }
        endCommand()
    }

    private mutating func readQuoted(_ c: Character, inside open: Character) throws {
        // Double quotes still run `$( )` and backticks.
        if open == "\"", c == "`" || c == "$" && next == "(" { throw ChainError("Command substitution is not on the read-only list.") }
        if c == open {
            quote = nil
        } else if c == "\\", open == "\"", next != nil {
            takeEscaped()
        } else {
            current.append(c)
        }
    }

    private mutating func readUnquoted(_ c: Character) throws {
        switch c {
        case "'", "\"": quote = c; inWord = true
        case "\\": takeEscaped()
        case " ", "\t": endWord()
        case "|": try readPipe()
        case ";", "&", "`", "<", "(", ")", "{", "}": try readOperator(c)
        case ">": try readRedirect(c)
        case "$": try readDollar(c)
        default: append(c)
        }
    }

    private mutating func readPipe() throws {
        if next == "|" { throw ChainError("Chained commands are not on the read-only list.") }
        endCommand()
    }

    /// "2>&1" is the one use of & that only merges output.
    private mutating func readOperator(_ c: Character) throws {
        guard c == "&", index > 0, chars[index - 1] == ">" else { throw ChainError("Chaining, background jobs or redirects are not on the read-only list.") }
        append(c)
    }

    /// "2>/dev/null" and "2>&1" only drop or merge output.
    private mutating func readRedirect(_ c: Character) throws {
        let rest = String(chars[index...])
        guard rest.hasPrefix(">/dev/null") || rest.hasPrefix(">&1") else { throw ChainError("Writing to a file is not on the read-only list.") }
        append(c)
    }

    private mutating func readDollar(_ c: Character) throws {
        if next == "(" { throw ChainError("Command substitution is not on the read-only list.") }
        append(c)
    }

    /// The character after a backslash, taken as it is. A backslash at the very end adds nothing.
    private mutating func takeEscaped() {
        guard let escaped = next else { return }
        index += 1
        append(escaped)
    }

    private mutating func append(_ c: Character) {
        current.append(c)
        inWord = true
    }

    private mutating func endWord() {
        guard inWord else { return }
        words.append(current)
        current = ""
        inWord = false
    }

    private mutating func endCommand() {
        endWord()
        commands.append(words)
        words = []
    }
}
