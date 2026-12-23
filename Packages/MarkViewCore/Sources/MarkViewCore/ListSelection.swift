/// Finder-like selection in a list (the Files sidebar, the feature navigator): a click selects
/// one item, ⌘-click adds or removes one, ⇧-click selects the range from the anchor — the last
/// item clicked without ⇧ — to the clicked one, in the list's order.
public struct ListSelection<Item: Hashable>: Equatable {
    /// Starts with nothing selected.
    public init() {}
    public private(set) var items: Set<Item> = []
    public private(set) var anchor: Item?

    /// How an item was clicked: without a modifier, with ⌘ or with ⇧.
    public enum Click { case plain, toggle, range }

    public var count: Int { items.count }
    public var isEmpty: Bool { items.isEmpty }
    /// Whether `item` is selected.
    public func contains(_ item: Item) -> Bool { items.contains(item) }

    /// The selected items in the list's order.
    public func ordered(_ order: [Item]) -> [Item] { order.filter(items.contains) }

    /// Applies a click on `item`; `order` is the list as shown, which a range click follows.
    public mutating func click(_ item: Item, _ kind: Click, in order: [Item]) {
        switch kind {
        case .plain:
            items = [item]
            anchor = item
        case .toggle:
            if items.contains(item) { items.remove(item) } else { items.insert(item) }
            anchor = item
        case .range:
            guard let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: item) else {
                items = [item]
                self.anchor = item
                return
            }
            items = Set(order[min(from, to)...max(from, to)])
        }
    }

    /// Selects nothing and forgets the anchor.
    public mutating func clear() {
        items = []
        anchor = nil
    }

    /// Forget items that are no longer listed (deleted, moved, filtered out).
    public mutating func keep(only order: [Item]) {
        items.formIntersection(order)
        if let anchor, !order.contains(anchor) { self.anchor = nil }
    }
}
