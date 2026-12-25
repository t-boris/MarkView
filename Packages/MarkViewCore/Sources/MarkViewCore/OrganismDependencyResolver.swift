import Foundation

/// Turns the links between source files into the model's dependencies: confirmed imports and inferred type references.
enum OrganismDependencyResolver {
    static func resolve(_ sources: OrganismSources, index: SourceIndexSnapshot? = nil, moduleByFile: [String: String] = [:]) -> ([OrganismFileDependency], [OrganismModuleVessel]) {
        var ledger = OrganismDependencyLedger(fileSet: sources.fileSet, rawLinesByPath: sources.rawLines, moduleByFile: moduleByFile)
        let links = index?.links ?? SourceLinks.read(texts: sources.texts)
        for path in sources.sortedPaths {
            for found in links.imports[path] ?? [] {
                if let file = found.file { ledger.record(source: path, target: file, line: found.line, confidence: .confirmed) }
            }
            for found in links.references[path] ?? [] {
                ledger.record(source: path, target: found.file, line: found.line, confidence: .inferred)
            }
        }
        let fileDependencies = ledger.fileDependencies()
        return (fileDependencies, ledger.moduleVessels(from: fileDependencies))
    }
}
