import Foundation

extension GitClient {
    struct CommitReceipt: Equatable {
        let id = UUID()
        let message: String
    }

    struct GitFileStatus: Identifiable {
        let id = UUID()
        let status: String  // M, A, D, ?, etc.
        let file: String
        var isStaged: Bool

        var statusIcon: String {
            switch status {
            case "M": return "pencil.circle"
            case "A", "?": return "plus.circle"
            case "D": return "minus.circle"
            case "R": return "arrow.right.circle"
            default: return "circle"
            }
        }

        var statusColor: String {
            switch status {
            case "M": return "orange"
            case "A", "?": return "green"
            case "D": return "red"
            default: return "textDim"
            }
        }
    }

    struct GitCommit: Identifiable {
        var id: String { hash }
        let hash: String
        let message: String
        let author: String
        let date: String
        let parents: [String]
        let refs: String
    }

    /// The one-line status the file tree and the commit bar use: staged wins over unstaged.
    static func changedFile(_ entry: GitStatusEntry) -> GitFileStatus? {
        switch entry.special {
        case .ignored?: return nil
        case .untracked?: return GitFileStatus(status: "U", file: entry.path, isStaged: false)
        case .conflicted?: return GitFileStatus(status: "!", file: entry.path, isStaged: false)
        default:
            if let index = entry.index { return GitFileStatus(status: index.letter, file: entry.path, isStaged: true) }
            if let worktree = entry.worktree { return GitFileStatus(status: worktree.letter, file: entry.path, isStaged: false) }
            return nil
        }
    }
}
