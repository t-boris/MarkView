// The GraphQL parser and simulation, without a page.
import AppKit
import MarkViewCore
import CryptoKit
import os
import Darwin
import WebKit
import XCTest
@testable import MarkView

@MainActor
final class StudioGraphQLModelChecks {
    var app: String = ""
    var gsim: StudioSimulator!
    var requestCounter: Int = 0

    func request(_ method: String, _ path: String, body: String? = nil, headers: [String: String] = [:]) -> StudioHTTPRequest {
        requestCounter += 1
        return StudioHTTPRequest(method: method, url: URL(string: app + path)!, headers: headers, body: body, requestId: "r\(requestCounter)")
    }

    func json(_ text: String) -> StudioJSON { StudioJSON(text: text) ?? .null }

    func answer(_ outcome: StudioSimOutcome) -> (Int, StudioJSON?) {
        guard case .respond(let response, _) = outcome else { return (-1, nil) }
        return (response.status, response.body.flatMap { StudioJSON(text: $0) })
    }

    // Which requests are GraphQL.
    func post(_ path: String, _ body: String, headers: [String: String] = ["content-type": "application/json"]) -> StudioHTTPRequest {
        request("POST", path, body: body, headers: headers)
    }

    func graph(_ query: String, variables: String = "{}", id: String? = nil) -> (Int, StudioJSON?) {
        var input = post("/graphql", StudioJSON.object(["query": .string(query), "variables": json(variables)]).text, headers: [:])
        if let id { input.requestId = id }
        return answer(gsim.handle(input))
    }
}

extension StudioGraphQLModelChecks {
    func checkGraphQLDocuments() {
        app = "http://localhost:5173"
        requestCounter = 0
        // Documents: operations, variables with defaults, aliases, arguments, fragments, directives, block strings, comments.
        let source = """
            # The feed
            query Feed($first: Int = 2, $skipAuthor: Boolean!) {
              latest: posts(first: $first, where: {status: {_eq: "published"}}) { ...postFields author @skip(if: $skipAuthor) { name } }
              ... on Query { me { id } }
            }
            fragment postFields on Post { id title __typename body: text(format: \"\"\"
                block
                \"\"\") }
            """
        let document = try? StudioGraphQLParser.parse(source)
        studioCheck("GraphQL: a document with a fragment and a named operation is read", document?.operations.count == 1
              && document?.operations.first?.name == "Feed" && document?.fragments["postFields"] != nil
              && document?.operations.first?.defaults["first"] == .constant(.number(2)))
        if let document, let operation = document.operations.first {
            let roots = StudioGraphQLExecutor.fields(operation.selections, fragments: document.fragments, variables: ["skipAuthor": .bool(true)])
            studioCheck("GraphQL: inline fragments are spread into the root fields", roots.map(\.responseKey) == ["latest", "me"], "\(roots.map(\.responseKey))")
            let nested = roots.first.map { StudioGraphQLExecutor.fields($0.selections, fragments: document.fragments, variables: ["skipAuthor": .bool(true)]) } ?? []
            studioCheck("GraphQL: fragment spreads, aliases and @skip apply", nested.map(\.responseKey) == ["id", "title", "__typename", "body"],
                  "\(nested.map(\.responseKey))")
            if case .constant(.string(let block))? = nested.last?.arguments["format"] {
                studioCheck("GraphQL: a block string loses its indentation", block == "block", block)
            } else { studioCheck("GraphQL: block string argument", false) }
        }
        studioCheck("GraphQL: an unterminated selection set is a syntax error", (try? StudioGraphQLParser.parse("{ posts { id }")) == nil)
        studioCheck("GraphQL: an empty selection set is a syntax error", (try? StudioGraphQLParser.parse("query { }")) == nil)
    }

    func checkGraphQLRequestDetection() {
        studioCheck("GraphQL: POST JSON with a document is GraphQL", (try? StudioGraphQLRequest.read(post("/graphql", #"{"query":"{ me { id } }"}"#))?.get()) != nil)
        studioCheck("GraphQL: GET ?query= is GraphQL", (try? StudioGraphQLRequest.read(request("GET", "/graphql?query=%7B%20me%20%7B%20id%20%7D%20%7D"))?.get()) != nil)
        studioCheck("GraphQL: application/graphql is GraphQL",
              (try? StudioGraphQLRequest.read(post("/api/gql", "query { me { id } }", headers: ["content-type": "application/graphql"]))?.get()) != nil)
        studioCheck("GraphQL: a REST search with a query field is not GraphQL", StudioGraphQLRequest.read(post("/api/search", #"{"query":"red shoes"}"#)) == nil
              && StudioGraphQLRequest.read(request("GET", "/api/search?query=hello")) == nil)
        if case .failure(let failure)? = StudioGraphQLRequest.read(post("/graphql", #"{"extensions":{"persistedQuery":{"version":1,"sha256Hash":"abc"}}}"#)) {
            studioCheck("GraphQL: a persisted query hash asks for the document", failure.code == "PERSISTED_QUERY_NOT_FOUND")
        } else { studioCheck("GraphQL: persisted query", false) }
        if case .failure(let failure)? = StudioGraphQLRequest.read(post("/graphql", #"{"query":"query A { me { id } } query B { me { id } }"}"#)) {
            studioCheck("GraphQL: several operations need an operationName", failure.message.contains("operation name"))
        } else { studioCheck("GraphQL: several operations", false) }
    }

    func prepareGraphQLState() {
        // Answers from the state.
        var gspec = StudioEnvironmentSpec()
        gspec.entities = [StudioEntity(name: "users", fields: [StudioField(name: "name", type: "string", required: true)]),
                          StudioEntity(name: "posts", fields: [StudioField(name: "title", type: "string", required: true),
                                                               StudioField(name: "authorId", type: "integer", references: "users"),
                                                               StudioField(name: "status", type: "string")])]
        gspec.seed = ["users": [json(#"{"id":1,"name":"Ada"}"#), json(#"{"id":2,"name":"Lin"}"#)],
                      "posts": [json(#"{"id":1,"title":"One","authorId":1,"status":"published"}"#), json(#"{"id":2,"title":"Two","authorId":2,"status":"draft"}"#),
                                json(#"{"id":3,"title":"Three","authorId":1,"status":"published"}"#)]]
        gspec.graphQL = [
            StudioGraphQLOperation(id: "q-posts", kind: .query, field: "posts", action: .list, entity: "posts"),
            StudioGraphQLOperation(id: "q-post", kind: .query, field: "post", action: .get, entity: "posts"),
            StudioGraphQLOperation(id: "q-feed", kind: .query, field: "feed", action: .list, entity: "posts", connection: true),
            StudioGraphQLOperation(id: "q-page", kind: .query, field: "postPage", action: .list, entity: "posts", envelope: "items"),
            StudioGraphQLOperation(id: "q-me", kind: .query, field: "me", action: .respond, response: json(#"{"id":"u-1","name":"Test {{args.x}}"}"#)),
            StudioGraphQLOperation(id: "m-create", kind: .mutation, field: "createPost", action: .create, entity: "posts"),
            StudioGraphQLOperation(id: "m-update", kind: .mutation, field: "updatePost", action: .update, entity: "posts"),
            StudioGraphQLOperation(id: "m-delete", kind: .mutation, field: "deletePost", action: .delete, entity: "posts"),
        ]
        gsim = StudioSimulator(spec: gspec, scenario: StudioScenario(id: "g", name: "G", kind: .populated), appOrigin: app)
    }

    func checkGraphQLReads() {
        let (listStatus, list) = graph(#"{ posts(where: {status: {_eq: "published"}}) { id title author { name } __typename } }"#)
        studioCheck("GraphQL: a list filters by where, resolves author from authorId and names the type",
              listStatus == 200 && list?["data"]?["posts"] == json(#"[{"id":1,"title":"One","author":{"name":"Ada"},"__typename":"Post"},{"id":3,"title":"Three","author":{"name":"Ada"},"__typename":"Post"}]"#),
              list?.text ?? "nil")
        let (_, detail) = graph("query($id: ID!) { a: post(id: $id) { title } b: post(id: 1) { title } }", variables: #"{"id":"2"}"#)
        studioCheck("GraphQL: a detail by variable and aliases", detail?["data"] == json(#"{"a":{"title":"Two"},"b":{"title":"One"}}"#), detail?.text ?? "nil")
        let (_, feed) = graph("{ feed(first: 2) { totalCount edges { cursor node { id } } pageInfo { hasNextPage endCursor } } }")
        studioCheck("GraphQL: a Relay connection pages with cursors",
              feed?["data"]?["feed"] == json(#"{"totalCount":3,"edges":[{"cursor":"1","node":{"id":1}},{"cursor":"2","node":{"id":2}}],"pageInfo":{"hasNextPage":true,"endCursor":"2"}}"#),
              feed?.text ?? "nil")
        let (_, after) = graph(#"{ feed(first: 2, after: "2") { edges { node { id } } } }"#)
        studioCheck("GraphQL: after continues from the cursor", after?["data"]?["feed"]?["edges"] == json(#"[{"node":{"id":3}}]"#), after?.text ?? "nil")
        let (_, page) = graph("{ postPage(limit: 1) { total items { title } } }")
        studioCheck("GraphQL: an envelope wraps the list", page?["data"]?["postPage"] == json(#"{"total":3,"items":[{"title":"One"}]}"#), page?.text ?? "nil")
        let (_, me) = graph(#"{ me(x: "A") { name } __typename }"#)
        studioCheck("GraphQL: a respond operation fills its arguments", me?["data"] == json(#"{"me":{"name":"Test A"},"__typename":"Query"}"#), me?.text ?? "nil")
        if case .unknown(let contract) = gsim.handle(post("/graphql", #"{"query":"{ comments { id } posts { id } }"}"#)) {
            studioCheck("GraphQL: a field without an operation is prepared, by its contract", contract == "GRAPHQL /graphql query comments", contract)
        } else { studioCheck("GraphQL: an unknown field is unknown", false) }
    }

    func checkGraphQLWrites() {
        let create = #"mutation { createPost(input: {title: "New", authorId: 2}) { id title author { name } } }"#
        let (_, created) = graph(create, id: "gm-1")
        _ = graph(create, id: "gm-1")
        studioCheck("GraphQL: a mutation creates the record once per request id",
              created?["data"]?["createPost"] == json(#"{"id":4,"title":"New","author":{"name":"Lin"}}"#) && gsim.state["posts"]?.count == 4,
              "\(created?.text ?? "nil") \(gsim.state["posts"]?.count ?? 0)")
        let (_, restList) = graph("{ posts { title } }")
        studioCheck("GraphQL: the list shows the new record", restList?["data"]?["posts"]?.arrayValue?.count == 4)
        let (_, updated) = graph(#"mutation { updatePost(id: 1, input: {title: "Uno"}) { id title } }"#)
        studioCheck("GraphQL: an update changes the record", updated?["data"]?["updatePost"] == json(#"{"id":1,"title":"Uno"}"#), updated?.text ?? "nil")
        let (_, deleted) = graph("mutation { deletePost(id: 3) { id title } }")
        studioCheck("GraphQL: a delete answers the record it removed", deleted?["data"]?["deletePost"] == json(#"{"id":3,"title":"Three"}"#)
              && gsim.state["posts"]?.count == 3, deleted?.text ?? "nil")
        let (_, invalid) = graph("mutation { createPost(input: {authorId: 1}) { id } }")
        studioCheck("GraphQL: a write the schema refuses is an error with a null field",
              invalid?["data"]?["createPost"] == .null && invalid?["errors"]?.arrayValue?.first?["message"]?.stringValue?.contains("title is required") == true,
              invalid?.text ?? "nil")
        if case .unsupported(_, let reason) = gsim.handle(post("/graphql", #"{"query":"subscription { postAdded { id } }"}"#)) {
            studioCheck("GraphQL: a subscription over HTTP is named as not simulated", reason.contains("subscriptions over HTTP"), reason)
        } else { studioCheck("GraphQL: subscription over HTTP", false) }
        var failing = StudioScenario(id: "f", name: "F", kind: .error)
        failing.overrides = [StudioOverride(ruleId: "q-posts", status: 500)]
        gsim.activate(failing)
        studioCheck("GraphQL: a scenario override fails the operation", graph("{ posts { id } }").0 == 500)
    }
}
