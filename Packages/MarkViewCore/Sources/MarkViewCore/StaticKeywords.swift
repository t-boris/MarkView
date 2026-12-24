import Foundation

/// Words that are never the target of a call or reference.
enum StaticKeywords {
    /// Words after which an identifier is being declared, not used.
    static let declarationPrefixes: Set<String> = [
        "func", "function", "def", "fn", "fun",
        "class", "struct", "enum", "protocol", "actor", "extension",
        "interface", "trait", "impl", "mod", "namespace", "record", "object",
        "let", "var", "const", "val", "type", "typealias",
        "import", "from", "as", "for", "catch", "case", "goto", "package"
    ]

    static let controlAndLanguage: Set<String> = [
        "if", "else", "elif", "for", "while", "repeat", "do", "switch", "match",
        "guard", "return", "yield", "break", "continue", "fallthrough",
        "try", "catch", "except", "finally", "throw", "throws", "rethrows", "raise",
        "case", "default", "where", "when", "with", "defer", "pass", "del",
        "func", "function", "def", "fn", "fun", "init", "deinit", "subscript",
        "class", "struct", "enum", "protocol", "actor", "extension", "interface",
        "trait", "impl", "mod", "namespace", "record", "object", "type", "typealias",
        "let", "var", "const", "val", "mut", "static", "public", "private",
        "fileprivate", "internal", "open", "protected", "final", "override",
        "abstract", "virtual", "async", "await", "new", "delete", "typeof",
        "instanceof", "sizeof", "alignof", "super", "self", "Self", "this",
        "import", "export", "from", "as", "in", "is", "not", "and", "or",
        "true", "false", "True", "False", "nil", "null", "None", "undefined",
        "void", "Void", "some", "any", "Any", "inout", "get", "set", "willSet", "didSet",
        "lambda", "global", "nonlocal", "go", "chan", "select", "range", "pub", "use", "crate"
    ]

    static let builtinCalls: Set<String> = [
        "print", "println", "debugPrint", "dump", "assert", "assertionFailure",
        "precondition", "preconditionFailure", "fatalError", "NSLog", "console",
        "require", "len", "str", "int", "float", "bool", "list", "dict", "set", "tuple",
        "min", "max", "abs", "sum", "all", "zip", "enumerate", "sorted", "reversed",
        "isinstance", "issubclass", "hasattr", "getattr", "setattr", "delattr",
        "make", "append", "close", "panic", "recover", "cap", "copy", "complex",
        "String", "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16",
        "UInt32", "UInt64", "Double", "Float", "Bool", "Character", "Array",
        "Dictionary", "Set", "Optional", "Error", "Result", "Data", "URL", "Date",
        "UUID", "Number", "Object", "Promise", "Math", "JSON", "Map", "RegExp",
        "Symbol", "BigInt", "Boolean", "Function", "ArrayBuffer", "Uint8Array",
        "parseInt", "parseFloat", "isNaN", "isFinite", "setTimeout", "setInterval",
        "clearTimeout", "clearInterval", "Vec", "Option", "Some", "Ok", "Err", "Box"
    ]

    static let builtinTypesAndLiterals: Set<String> = [
        "Int", "Double", "Float", "Bool", "String", "Character", "Array", "Dictionary",
        "Set", "Optional", "AnyObject", "AnyHashable", "Never", "Error", "Codable",
        "Equatable", "Hashable", "Sendable", "Comparable", "Identifiable", "CustomStringConvertible",
        "number", "string", "boolean", "unknown", "never", "object", "symbol", "bigint",
        "i8", "i16", "i32", "i64", "isize", "u8", "u16", "u32", "u64", "usize", "f32", "f64",
        "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32", "uint64",
        "float32", "float64", "byte", "rune", "error", "char", "short", "long", "unsigned", "signed"
    ]

    static func isSkippedCall(_ identifier: String) -> Bool {
        controlAndLanguage.contains(identifier) || builtinCalls.contains(identifier)
    }

    static func isSkippedReference(_ identifier: String) -> Bool {
        isSkippedCall(identifier) || builtinTypesAndLiterals.contains(identifier)
    }
}
