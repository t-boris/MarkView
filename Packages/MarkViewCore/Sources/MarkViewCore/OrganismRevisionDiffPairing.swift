import Foundation

/// One entry seen while comparing two snapshots; at least one side has it.
enum OrganismDiffPair<Value> {
    case added(Value)
    case removed(Value)
    case kept(base: Value, target: Value)

    init?(base: Value?, target: Value?) {
        switch (base, target) {
        case let (base?, target?): self = .kept(base: base, target: target)
        case let (base?, nil): self = .removed(base)
        case let (nil, target?): self = .added(target)
        case (nil, nil): return nil
        }
    }

    var base: Value? {
        switch self {
        case .added: return nil
        case .removed(let value), .kept(let value, _): return value
        }
    }

    var target: Value? {
        switch self {
        case .removed: return nil
        case .added(let value), .kept(_, let value): return value
        }
    }

    /// The target side when it exists, otherwise what was removed.
    var current: Value {
        switch self {
        case .added(let value), .removed(let value), .kept(_, let value): return value
        }
    }
}

extension OrganismRevisionDiffAnalyzer {
    /// Every key of either side, in key order, with what each side holds for it.
    static func paired<Value>(_ base: [String: Value], _ target: [String: Value])
        -> [(key: String, pair: OrganismDiffPair<Value>)] {
        Set(base.keys).union(target.keys).sorted().compactMap { key in
            OrganismDiffPair(base: base[key], target: target[key]).map { (key, $0) }
        }
    }

    static func statusRank(_ status: OrganismDiffStatus) -> Int {
        switch status {
        case .added: return 0
        case .modified: return 1
        case .removed: return 2
        case .unchanged: return 3
        }
    }

    /// Sort key for modules and files: by status, then the largest size change, then path.
    static func changeOrder(_ status: OrganismDiffStatus, _ locDelta: Int, _ path: String) -> (Int, Int, String) {
        (statusRank(status), -abs(locDelta), path)
    }
}
