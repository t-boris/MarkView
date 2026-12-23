import Foundation

/// Totals over a set of module diffs, and the one-line summary they produce.
struct OrganismDiffTally {
    let addedModules: Int
    let modifiedModules: Int
    let removedModules: Int
    let unchangedModules: Int
    let addedFiles: Int
    let modifiedFiles: Int
    let removedFiles: Int
    let locDelta: Int

    init(modules: [OrganismModuleDiff]) {
        addedModules = modules.filter { $0.status == .added }.count
        modifiedModules = modules.filter { $0.status == .modified }.count
        removedModules = modules.filter { $0.status == .removed }.count
        unchangedModules = modules.filter { $0.status == .unchanged }.count
        addedFiles = modules.reduce(0) { $0 + $1.addedFiles.count }
        modifiedFiles = modules.reduce(0) { $0 + $1.modifiedFiles.count }
        removedFiles = modules.reduce(0) { $0 + $1.removedFiles.count }
        locDelta = modules.reduce(0) { $0 + $1.locDelta }
    }

    var summary: String {
        if addedModules == 0 && modifiedModules == 0 && removedModules == 0 {
            return "No production architectural differences"
        }
        var parts: [String] = []
        if addedModules > 0 { parts.append("+\(addedModules) new") }
        if modifiedModules > 0 { parts.append("~\(modifiedModules) modified") }
        if removedModules > 0 { parts.append("-\(removedModules) removed") }
        let totalChangedFiles = addedFiles + modifiedFiles + removedFiles
        if totalChangedFiles > 0 {
            parts.append("\(totalChangedFiles) \(totalChangedFiles == 1 ? "file" : "files")")
        }
        if locDelta != 0 {
            parts.append(locDelta > 0 ? "+\(locDelta) LOC" : "\(locDelta) LOC")
        }
        return parts.joined(separator: " · ")
    }
}
