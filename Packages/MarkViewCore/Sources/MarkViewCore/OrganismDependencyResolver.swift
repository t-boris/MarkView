import Foundation

/// Resolves the dependencies between source files: confirmed imports and inferred type references.
enum OrganismDependencyResolver {
    static func resolve(_ sources: OrganismSources) -> ([OrganismFileDependency], [OrganismModuleVessel]) {
        var ledger = OrganismDependencyLedger(fileSet: sources.fileSet, rawLinesByPath: sources.rawLines)
        recordImports(of: sources, into: &ledger)
        OrganismTypeReferences.record(of: sources, into: &ledger)
        let fileDependencies = ledger.fileDependencies()
        return (fileDependencies, ledger.moduleVessels(from: fileDependencies))
    }

    /// Confirmed imports across all the import languages.
    private static func recordImports(of sources: OrganismSources, into ledger: inout OrganismDependencyLedger) {
        let index = OrganismImportIndex(sources: sources)
        for path in sources.sortedPaths {
            let language = sources.language(of: path)
            guard OrganismModelBuilder.importLanguages.contains(language), let text = sources.texts[path] else { continue }
            for hit in OrganismImportResolver.imports(path: path, language: language, text: text, index: index) {
                ledger.record(source: path, target: hit.targetPath, line: hit.line, confidence: .confirmed)
            }
        }
    }
}
