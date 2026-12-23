import Foundation

/// `markview_flow_answer`: the answers an agent gives to the open questions of an Explore round, each checked against
/// the question and against whose decision it is, then recorded as one step.
@MainActor
extension ControlToolRunner {
    private static let personalAnswer = "Answering with an option, your own words or the recommended answer"

    static func flowAnswer(_ target: Target, _ args: [String: Any]) async throws -> Reply {
        let feature = try feature(args, in: target)
        let slug = feature.slug
        let open = feature.openQuestions
        guard !open.isEmpty else { throw Invalid(message: "\(slug) has no open question.\n\n" + describe(target, slug)) }
        var given = try listedAnswers(args, open: open, slug: slug)
        try answerRest(args, open: open, into: &given)
        guard !given.isEmpty else { throw Invalid(message: "Give `answers` or `all`.\n\n" + describe(target, slug)) }
        let answers = open.compactMap { given[$0.id] }
        let assistant = target.workspace.controlFeatures.assistant
        let next = args["next"] as? Bool ?? true
        let job = try await start(target, key: "answer:" + slug) { _ in
            await assistant.answerBatch(slug, answers: answers, next: next)
            let delegated = answers.contains { $0.delegated }
            return "Recorded \(answers.count) answer(s) for \(slug)" + (delegated ? " (delegated ones are proposed decisions)." : ".")
        }
        return await settle(target, job, seconds: ControlAgentTools.seconds(args["wait_s"]), slug: slug)
    }

    /// The entries of `answers`, by question id.
    private static func listedAnswers(_ args: [String: Any], open: [FeatureObject], slug: String) throws -> [String: FeatureAssistant.QuestionAnswer] {
        var given: [String: FeatureAssistant.QuestionAnswer] = [:]
        for item in args["answers"] as? [[String: Any]] ?? [] {
            let id = (item["question"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard let question = open.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
                throw Invalid(message: "“\(id)” is not an open question of \(slug). Open: \(open.map(\.id).joined(separator: ", ")).")
            }
            given[question.id] = try listedAnswer(item, to: question, args: args)
        }
        return given
    }

    /// One entry of `answers`: exactly one of option, text, recommended, delegate. Only delegating needs no person.
    private static func listedAnswer(_ item: [String: Any], to question: FeatureObject, args: [String: Any]) throws -> FeatureAssistant.QuestionAnswer {
        let option = (item["option"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let text = (item["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let delegate = item["delegate"] as? Bool == true
        let modes = [!option.isEmpty, !text.isEmpty, item["recommended"] as? Bool == true, delegate].filter { $0 }.count
        guard modes == 1 else { throw Invalid(message: "\(question.id): give exactly one of option, text, recommended, delegate.") }
        if delegate {
            return .init(id: question.id, answer: FeatureAssistant.recommendedAnswer(question), delegated: true)
        }
        try requirePerson(args, personalAnswer, answer: true)
        if !option.isEmpty { return .init(id: question.id, answer: try optionAnswer(option, of: question)) }
        if !text.isEmpty { return .init(id: question.id, answer: text) }
        let recommended = FeatureAssistant.recommendedAnswer(question)
        guard !recommended.isEmpty else { throw Invalid(message: "\(question.id) has no recommended answer; answer it or delegate it.") }
        return .init(id: question.id, answer: recommended)
    }

    private static func optionAnswer(_ option: String, of question: FeatureObject) throws -> String {
        let options = question.front["options"]?.list ?? []
        guard let match = options.first(where: { ($0["label"]?.string ?? "").caseInsensitiveCompare(option) == .orderedSame }) else {
            throw Invalid(message: "\(question.id) has no option “\(option)”. Options: \(options.compactMap { $0["label"]?.string }.joined(separator: ", ")).")
        }
        return "\(match["label"]?.string ?? option). \(match["text"]?.string ?? "")"
    }

    /// `all`: every open question not answered in `answers` is delegated, or takes its recommended answer.
    private static func answerRest(_ args: [String: Any], open: [FeatureObject], into given: inout [String: FeatureAssistant.QuestionAnswer]) throws {
        guard let all = args["all"] as? String, !all.isEmpty else { return }
        guard ["recommended", "delegate"].contains(all) else { throw Invalid(message: "`all` must be recommended or delegate.") }
        for question in open where given[question.id] == nil {
            let recommended = FeatureAssistant.recommendedAnswer(question)
            if all == "delegate" {
                given[question.id] = .init(id: question.id, answer: recommended, delegated: true)
            } else {
                try requirePerson(args, personalAnswer, answer: true)
                guard !recommended.isEmpty else { throw Invalid(message: "\(question.id) has no recommended answer; answer it or use all: delegate.") }
                given[question.id] = .init(id: question.id, answer: recommended)
            }
        }
    }
}
