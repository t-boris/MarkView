import Foundation

/// The names by which other modules can call into one module.
struct OrganismTargetSymbols {
    private let packagePrefix: String
    private var functionNames = Set<String>()
    private var typeNames = Set<String>()
    private var fileBySymbol: [String: String] = [:]

    init(moduleName: String?, functions: [OrganismFunction]) {
        let packageName = (moduleName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        packagePrefix = (!packageName.isEmpty && packageName != ".") ? "\(packageName)." : ""
        for function in functions {
            if function.name.count >= 3 && !OrganismSnippetReader.ignoredCallNames.contains(function.name) {
                functionNames.insert(function.name)
                fileBySymbol[function.name] = function.filePath
            }
            if let enclosing = function.enclosingType, enclosing.count >= 3 {
                typeNames.insert(enclosing)
                fileBySymbol[enclosing] = function.filePath
            }
        }
    }

    struct Match {
        /// The call names the module or package itself.
        let isQualified: Bool
        /// The file declaring the symbol, when it is known.
        let filePath: String?
    }

    /// A qualified module/package call like `billing.Charge(req)`, or a direct call to a known target function
    /// or target type method (`TargetType.foo(...)`). Nil for a call that goes elsewhere.
    func match(_ callName: String) -> Match? {
        if !packagePrefix.isEmpty, callName.hasPrefix(packagePrefix) {
            return Match(isQualified: true, filePath: fileBySymbol[String(callName.dropFirst(packagePrefix.count))])
        }
        let parts = callName.split(separator: ".").map(String.init)
        let matchedType = parts.first.map { typeNames.contains($0) } ?? false
        let matchedFunction = parts.count == 1 && functionNames.contains(callName)
        guard matchedType || matchedFunction else { return nil }
        return Match(isQualified: false, filePath: fileBySymbol[parts.first ?? callName] ?? fileBySymbol[callName])
    }
}
