import Foundation

// Reading a context plan from the assistant's answer: what cannot be read becomes a parse problem, never a guess.
extension StudioContextPlan {
    /// The plan in an edit plan's `context` object. Empty strings, zeros and `false` mean "not given".
    init(structured: Any?) {
        self.init()
        guard let object = structured as? [String: Any] else {
            parseProblems = ["The answer has no `context` object."]
            return
        }
        readTexts(object)
        data = records(Self.text(object["data"]), field: "data")
        addedData = records(Self.text(object["addData"]), field: "addData")
        readUser(Self.text(object["userJSON"]))
        readOverrides((object["overrides"] as? [Any]) ?? [])
        readSteps((object["steps"] as? [Any]) ?? [])
        readTestTime(Self.text(object["testTime"]))
        readTheme(Self.text(object["theme"]))
    }

    private static func text(_ value: Any?) -> String { (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

    private static func number(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }

    /// A number where zero means "not given".
    private static func given(_ value: Any?) -> Int? { number(value).flatMap { $0 == 0 ? nil : $0 } }

    private static func texts(_ value: Any?) -> [String] { ((value as? [Any]) ?? []).map(text).filter { !$0.isEmpty } }

    private mutating func readTexts(_ object: [String: Any]) {
        name = Self.text(object["name"])
        description = Self.text(object["description"])
        route = Self.text(object["route"])
        expectedPath = Self.text(object["expectedPath"])
        expectedSelector = Self.text(object["expectedSelector"])
        locale = Self.text(object["locale"])
        timeZone = Self.text(object["timeZone"])
        unsupported = Self.texts(object["unsupported"])
        dropOverrides = Self.texts(object["dropOverrides"])
    }

    private mutating func readUser(_ text: String) {
        guard !text.isEmpty else { return }
        if let value = StudioJSON(text: text), value.objectValue != nil { user = value } else {
            parseProblems.append("`userJSON` is not JSON text of an object.")
        }
    }

    private mutating func readOverrides(_ items: [Any]) {
        for (index, item) in items.enumerated() {
            guard let item = item as? [String: Any] else {
                parseProblems.append("Override \(index + 1) is not an object.")
                continue
            }
            var override = StudioOverride()
            override.ruleId = Self.text(item["ruleId"]).nonEmpty
            override.method = Self.text(item["method"]).nonEmpty?.uppercased()
            override.path = Self.text(item["path"]).nonEmpty
            override.status = Self.given(item["status"])
            if let body = Self.text(item["body"]).nonEmpty {
                if let json = StudioJSON(text: body) { override.body = json } else {
                    parseProblems.append("Override \(index + 1): `body` is not JSON text.")
                }
            }
            override.empty = item["empty"] as? Bool == true ? true : nil
            override.hang = item["hang"] as? Bool == true ? true : nil
            override.delayMs = Self.given(item["delayMs"])
            overrides.append(override)
        }
    }

    private mutating func readSteps(_ items: [Any]) {
        for (index, item) in items.enumerated() {
            guard let item = item as? [String: Any] else {
                parseProblems.append("Step \(index + 1) is not an object.")
                continue
            }
            let action = Self.text(item["action"])
            guard let parsed = StudioStep.Action(rawValue: action) else {
                parseProblems.append("Step \(index + 1): unknown action \"\(action)\" (click, type, wait, navigate or press).")
                continue
            }
            // A typed or pressed text keeps its spaces.
            let typed = (item["text"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            steps.append(StudioStep(action: parsed, selector: Self.text(item["selector"]).nonEmpty, text: typed, ms: Self.given(item["ms"])))
        }
    }

    private mutating func readTestTime(_ time: String) {
        guard !time.isEmpty else { return }
        if let date = Self.date(time) { testTime = date } else {
            parseProblems.append("`testTime` \"\(time)\" is not an ISO 8601 date and time.")
        }
    }

    private mutating func readTheme(_ themeText: String) {
        guard !themeText.isEmpty else { return }
        if let parsed = StudioScenario.Theme(rawValue: themeText) { theme = parsed } else {
            parseProblems.append("`theme` must be light, dark or empty, not \"\(themeText)\".")
        }
    }

    /// Records by entity in JSON text of `{"<entity>": [records]}`; nil when the text is empty or not of that form (a
    /// parse problem then says why).
    private mutating func records(_ text: String, field: String) -> [String: [StudioJSON]]? {
        guard !text.isEmpty else { return nil }
        guard text.count <= StudioValidator.maxSize else {
            parseProblems.append("`\(field)` is too large (\(text.count) characters).")
            return nil
        }
        guard let groups = StudioJSON(text: text)?.objectValue else {
            parseProblems.append("`\(field)` is not JSON text of an object {\"<entity>\": [records]}.")
            return nil
        }
        var records: [String: [StudioJSON]] = [:]
        for (entity, value) in groups {
            guard let list = value.arrayValue else {
                parseProblems.append("`\(field)`.\(entity) is not an array of records.")
                continue
            }
            records[entity] = list
        }
        return records.isEmpty ? nil : records
    }

    /// An ISO 8601 date and time, with or without fractional seconds, or a date alone (midnight UTC).
    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds], [.withFullDate]] {
            formatter.formatOptions = options
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
