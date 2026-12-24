import Foundation

extension XRayCommand {
    /// The Development view: its toggle, "Start over", a file's line-by-line difference and the way to the whole project.
    static let developmentParsers: [String: Parser] = [
        "developmentSet": { p in (p["on"] as? Bool).map { .development(.turn(on: $0)) } },
        "developmentStartOver": { _ in .development(.startOver) },
        "developmentDiff": { p in
            guard let path = p.identifier("path", limit: 4096), !path.hasPrefix("/"),
                  !path.split(separator: "/").contains("..") else { return nil }
            return .development(.openDiff(path: path))
        },
        "developmentWholeProject": { _ in .development(.wholeProject) }
    ]
}
