
/// The lookups by module and file that every anatomy step reads from the program model.
struct OrganismModuleIndex {
    let modules: [OrganismModule]
    let moduleById: [String: OrganismModule]
    let filesByModule: [String: [OrganismFile]]
    let functionsByFile: [String: [OrganismFunction]]
    let functionsByModule: [String: [OrganismFunction]]
    let packagesByModule: [String: [String]]

    init(model: OrganismProgramModel) {
        modules = model.modules
        moduleById = Dictionary(uniqueKeysWithValues: model.modules.map { ($0.id, $0) })
        filesByModule = Dictionary(grouping: model.files, by: \.moduleId)
        functionsByFile = Dictionary(grouping: model.functions, by: \.fileId)
        functionsByModule = Dictionary(grouping: model.functions, by: \.moduleId)
        packagesByModule = filesByModule.mapValues { files in
            Set(files.compactMap { model.declaredPackages?[$0.filePath] }).sorted()
        }
    }
}
