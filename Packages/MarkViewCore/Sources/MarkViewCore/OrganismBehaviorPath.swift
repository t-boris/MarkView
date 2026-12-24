import Foundation

extension OrganismBehavior {
    /// Reads one function body line by line into the steps it states.
    struct Path {
        var actions: [Action] = []
        var resume: String?
        var branches: [(level: Int, condition: String)] = []
        var condition: String? { branches.isEmpty ? nil : branches.map(\.condition).joined(separator: " · ") }
        var depth = 0

        mutating func read(_ line: String, at source: Location, resolve: (String) -> String?) {
            defer {
                for byte in line.utf8 where byte == 123 || byte == 125 { depth += byte == 123 ? 1 : -1 }
                while let last = branches.last, last.level > depth { branches.removeLast() }
            }
            if line.hasPrefix("}") {
                closeBlock(line)
                return
            }
            resumeAfterAwait(at: source)
            if readBranch(line, at: source)
                || readFork(line, at: source, resolve: resolve)
                || readDeferred(line, at: source, resolve: resolve) { return }
            readCall(line, at: source, resolve: resolve)
            if line.contains(#/^return\b/#) {
                actions.append(Action(kind: "Return", label: "Return to caller", source: source, condition: condition))
            }
        }

        private mutating func closeBlock(_ line: String) {
            resume = nil
            if line.contains("else"), branches.last?.level == depth {
                branches[branches.count - 1].condition = "Otherwise"
            }
        }

        private mutating func resumeAfterAwait(at source: Location) {
            guard let resume else { return }
            actions.append(Action(kind: "Resume", label: "Continue after " + resume, source: source,
                                  condition: condition, basis: "Next statement after a successful await"))
            self.resume = nil
        }

        private mutating func readBranch(_ line: String, at source: Location) -> Bool {
            // The opening brace is spelled as a scalar: tools that count braces in the source stay balanced.
            guard let branch = line.firstMatch(of: #/^(if|switch|while|for)\b([^{}]{0,160})\u{7B}/#) else { return false }
            let repeatable = branch.1 == "while" || branch.1 == "for"
            let label = String(branch.1 + branch.2).trimmingCharacters(in: .whitespaces)
            actions.append(Action(kind: repeatable ? "Repeat" : "Decision", label: label, source: source,
                                  condition: condition, basis: repeatable ? "Loop back while the condition holds" : nil))
            branches.append((depth + 1, label))
            return true
        }

        private mutating func readFork(_ line: String, at source: Location, resolve: (String) -> String?) -> Bool {
            guard let all = line.wholeMatch(of: #/await\s+Promise\.all\(\s*\[([\w(),. ]+)\]\s*\)\s*;?/#) else { return false }
            let parts = all.1.split(separator: ",")
            let names = parts.compactMap { $0.wholeMatch(of: #/\s*(\w+)\([^()]*\)\s*/#).map { String($0.1) } }
            guard names.count > 1, names.count == parts.count else { return true }
            actions.append(Action(kind: "Fork", label: "Promise.all", source: source, condition: condition))
            for (index, name) in names.enumerated() {
                actions.append(Action(kind: "Task", label: name, source: source, target: resolve(name),
                                      lane: "L\(source.line).\(index + 1)", condition: condition))
            }
            actions.append(Action(kind: "Wait", label: "await Promise.all", source: source, condition: condition))
            actions.append(Action(kind: "Join", label: "Successful fulfillment", source: source, condition: condition,
                                  basis: "Promise.all requires every input to fulfill. Rejection does not wait for the others."))
            resume = "Promise.all"
            return true
        }

        private mutating func readDeferred(_ line: String, at source: Location, resolve: (String) -> String?) -> Bool {
            guard let deferred = line.firstMatch(of: #/^(?:queueMicrotask\(\s*(\w+)\s*\)|go\s+([\w.]+)\()/#),
                  let target = deferred.1 ?? deferred.2 else { return false }
            actions.append(Action(kind: "Enqueue", label: String(target), source: source, target: resolve(String(target)),
                                  lane: "L\(source.line)", condition: condition,
                                  basis: deferred.1 == nil ? "Go statement" : "queueMicrotask"))
            return true
        }

        private mutating func readCall(_ line: String, at source: Location, resolve: (String) -> String?) {
            guard let call = line.firstMatch(of: #/^(?:return\s+)?(await\s+)?(\w+(?:\.\w+)?)\(/#) else { return }
            let name = String(call.2)
            if let id = resolve(name) {
                actions.append(Action(kind: "Call", label: name, source: source, target: id, condition: condition))
            }
            if call.1 != nil {
                actions.append(Action(kind: "Wait", label: "await " + name, source: source, condition: condition))
                if !line.hasPrefix("return ") { resume = name }
            }
        }
    }
}
