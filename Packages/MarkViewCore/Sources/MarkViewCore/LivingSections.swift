extension LivingMap {
    /// How many bodies one picture shows so that each can be seen and named. A level that holds more is divided.
    public static let levelCapacity = 40

    /// Divides every module that holds more classes than one picture shows into the groups the calls between its own
    /// classes make, and a group again while it is too large. Only classes that have functions count: the others are
    /// not drawn. What calls nothing inside a divided level stands together in one last group, which is not divided:
    /// the code gives no reason to.
    mutating func divideLargeLevels() {
        sections = []
        for number in units.indices { units[number].section = nil }
        let drawn = Set(bricks.map(\.unit))
        var outgoing: [Int: [Link]] = [:]
        var users = Array(repeating: 0, count: units.count)
        for link in links {
            outgoing[link.from, default: []].append(link)
            users[link.to] += 1
        }
        var levels: [[Int]: [Int]] = [:]
        for number in units.indices where drawn.contains(number) {
            levels[[units[number].system, units[number].module], default: []].append(number)
        }
        for key in levels.keys.sorted(by: { ($0[0], $0[1]) < ($1[0], $1[1]) }) {
            divide(levels[key] ?? [], inside: nil, outgoing: outgoing, users: users)
        }
    }

    private mutating func divide(_ members: [Int], inside parent: Int?, outgoing: [Int: [Link]], users: [Int]) {
        guard members.count > Self.levelCapacity, let first = members.first else { return }
        let local = Dictionary(uniqueKeysWithValues: members.enumerated().map { ($1, $0) })
        var edges: [(Int, Int, Double)] = []
        for (position, member) in members.enumerated() {
            for link in outgoing[member] ?? [] {
                if let other = local[link.to] { edges.append((position, other, Double(min(link.count, 25)))) }
            }
        }
        let community = SourceCommunities.detect(count: members.count, edges: edges)
        var found: [Int: [Int]] = [:]
        for (position, value) in community.enumerated() { found[value, default: []].append(members[position]) }
        let linked = found.values.filter { $0.count > 1 }.sorted { ($1.count, $0[0]) < ($0.count, $1[0]) }
        let loose = found.values.filter { $0.count == 1 }.map { $0[0] }.sorted()
        // One group that holds everything says nothing new: the level stays as it is.
        guard linked.count + (loose.isEmpty ? 0 : 1) > 1 else { return }
        // A group never carries the name of what holds it: the path would read the same name twice.
        let system = units[first].system, module = units[first].module
        var taken: Set<String> = [parent.map { sections[$0].name } ?? systems[system].modules[module]]
        for group in linked {
            // A group is told by what the rest of the program uses most in it, a class before a file of functions.
            let ranked = group.sorted { (users[$1], units[$1].isClass ? 1 : 0, $0) < (users[$0], units[$0].isClass ? 1 : 0, $1) }
            var name = "Around " + units[ranked[0]].name
            for other in ranked.dropFirst() where taken.contains(name) { name = "Around " + units[ranked[0]].name + " and " + units[other].name }
            if taken.contains(name) { name += " (\(taken.count))" }
            taken.insert(name)
            let number = add(.init(name: name, system: system, module: module, parent: parent), holding: group)
            divide(group, inside: number, outgoing: outgoing, users: users)
        }
        if !loose.isEmpty {
            _ = add(.init(name: Self.looseName, system: system, module: module, parent: parent), holding: loose)
        }
    }

    private mutating func add(_ section: Section, holding members: [Int]) -> Int {
        sections.append(section)
        for member in members { units[member].section = sections.count - 1 }
        return sections.count - 1
    }
}
