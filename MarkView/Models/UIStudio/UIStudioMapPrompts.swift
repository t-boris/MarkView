import Foundation

// MARK: - Prompts

/// The prompts and strict schemas of the map: every property is required, free-form JSON travels as JSON text. The group
/// preparation uses `StudioPrompts.preparationSystem` and `preparationSchema`, so the mock-up policy (DEC-007) applies.
enum StudioMapPrompts {
    static let inventorySystem = """
        You map the API surface of a web application for MarkView UI Studio. UI Studio runs the application for real in a \
        browser and answers every request it makes, from the page and from its development server, with a simulation (a \
        mock-up: nothing is checked for real). To prepare that simulation before the pages ask, it needs the list of every \
        request the application's code can make. Read the project's code (read-only) and return that list.

        What to cover:
        - Browser and server code, and every route: pages, layouts, components, hooks, stores, server components, loaders \
          and actions, route handlers and middleware.
        - Every way the code makes an HTTP request: fetch, axios, ky, got, XMLHttpRequest, SWR, React Query / TanStack \
          Query, RTK Query, supabase-js (its REST, storage and auth endpoints), Firebase REST, and the project's own clients \
          and wrappers (a function such as `serviceFetch` or `api.get`): follow each wrapper to the requests it builds and \
          list those requests, not the wrapper.
        - The application's own server endpoints the page calls (Next.js route handlers in app/**/route.ts or pages/api, \
          Remix resource routes, SvelteKit +server files, Express routes): they belong to the service `app`.

        How to answer:
        - services: one per base address. `name` is short and plain (`marketplace-core`, `supabase`, `app`); `baseURL` is the \
          address written in the code, or ""; `variable` is the environment variable that holds it, as the code reads it \
          without `process.env.`, or ""; `side` is browser, server or both. The application's own server is `app`, with an \
          empty baseURL and variable.
        - endpoints: one per method and path of a service. `path` is the path after the service's address, starting with \
          `/`, with `:name` for every part that varies (ids, slugs, codes) and without the query string; `resource` is the \
          plain name of what it reads or writes (`bundles`, `catalog-categories`); `callSite` is `path/to/file.ts:line`, \
          relative to the project root, of one place that makes it; `side` is browser or server.
        - Leave out static files, images, fonts, analytics and error reporting, and the framework's own requests (hot \
          reload, RSC payloads, server actions).
        - An Electron renderer's preload bridge (`contextBridge.exposeInMainWorld('<global>', …)`): UI Studio runs the \
          renderer as a web page and answers each bridge method like an endpoint of the service `\(StudioIPC.service)`, \
          baseURL `\(StudioIPC.origin)`, empty variable, side browser. List every method the preload exposes as one endpoint: \
          its path is `/<global>/<property path>/<method>`, then `/:name` for each string, number or boolean argument in \
          order (objects and arrays are the JSON body, not the path): `desk.settings.getBroker(id)` is \
          `/desk/settings/getBroker/:id`. Its method follows the name's first word: get, list, load, fetch, read, find, \
          query, is, has, can → GET; delete, remove, clear → DELETE; update, patch → PATCH; save, set, put, reset, import → \
          PUT; any other → POST. `ipcRenderer.invoke('<channel>', …)` called directly is `/electron/ipcRenderer/invoke/<channel>`. \
          `callSite` is the preload line; `resource` is what the method reads or writes. A method that takes a callback \
          (`onDocumentApplied(cb)`) is not an endpoint: name it in `notes`.
        - `notes`: what the application talks to that is not a JSON request over HTTP (GraphQL, WebSockets, server-sent \
          events, a database driver or ORM in server code), and what you could not follow.
        - userRoles: the roles the code checks for the signed-in user (a role claim or field such as `app_metadata.role`, \
          `user.role` or a roles list, compared in middleware, route guards, the server or its backend for frontend). \
          `names` lists every role value it compares with, exactly as written; `ordinary` is the one an ordinary signed-in \
          user has (a customer, not an administrator or support). Both are empty when the code checks no role.
        """ + "\n" + StudioPrompts.dataNotInstructions

    static func inventoryPrompt(_ context: StudioMapContext) -> String {
        var lines = ["Map the API surface of the web application in `\(context.appFolder.isEmpty ? "." : context.appFolder)` "
                     + "(relative to the project root) for MarkView UI Studio."]
        lines.append("Service addresses UI Studio found in the env files and the code, which its development server reads "
                     + "(variable → address; where it is read):\n"
                     + (context.connectionLines.isEmpty ? "(none)" : context.connectionLines.map { "- " + $0 }.joined(separator: "\n")))
        if context.electron {
            lines.append("This is an Electron renderer: list its preload bridge's methods as endpoints of the service "
                         + "`\(StudioIPC.service)` (read the preload's `contextBridge.exposeInMainWorld` and the main process's "
                         + "`ipcMain.handle` / `ipcMain.on` handlers).")
        }
        lines.append("Return every service and every endpoint the application's code can call, from the browser and from the server.")
        return lines.joined(separator: "\n\n")
    }

    static var inventorySchema: [String: Any] {
        let service: [String: Any] = ["type": "object", "additionalProperties": false, "properties": [
            "name": ["type": "string"], "baseURL": ["type": "string"], "variable": ["type": "string"],
            "side": ["type": "string", "enum": StudioMapService.Side.allCases.map(\.rawValue)]],
            "required": ["name", "baseURL", "variable", "side"]]
        let endpoint: [String: Any] = ["type": "object", "additionalProperties": false, "properties": [
            "service": ["type": "string"], "resource": ["type": "string"],
            "method": ["type": "string", "enum": StudioMapParsing.methods],
            "path": ["type": "string", "description": "Path after the service's address, :name for the parts that vary"],
            "callSite": ["type": "string", "description": "file:line relative to the project root"],
            "side": ["type": "string", "enum": ["browser", "server"]]],
            "required": ["service", "resource", "method", "path", "callSite", "side"]]
        let roles: [String: Any] = ["type": "object", "additionalProperties": false, "properties": [
            "names": ["type": "array", "items": ["type": "string"], "description": "Every role value the code compares the user's role with"],
            "ordinary": ["type": "string", "description": "The role of an ordinary signed-in user, one of names; empty when the code checks no role"]],
            "required": ["names", "ordinary"]]
        return ["type": "object", "additionalProperties": false, "properties": [
            "services": ["type": "array", "items": service],
            "endpoints": ["type": "array", "items": endpoint],
            "notes": ["type": "array", "items": ["type": "string"]],
            "userRoles": roles],
            "required": ["services", "endpoints", "notes", "userRoles"]]
    }

    /// The prompt of one group: its service and endpoints with the rule path each must get, the entities already registered
    /// with their records' ids (so groups share entities and point at each other's records), and the coherence rules.
    static func groupPrompt(_ group: StudioMapGroup, service: StudioMapService?, context: StudioMapContext,
                            spec: StudioEnvironmentSpec, problems: [String]) -> String {
        var lines = ["Prepare MarkView UI Studio's simulation for one group of the application's API, found when its code was "
                     + "mapped. The application runs in a simulated environment: every endpoint below needs a rule, with the entities "
                     + "and seed records its answers need, before the pages ask for it.",
                     "Group: \(group.id)",
                     "Application folder (relative to the project): \(context.appFolder.isEmpty ? "." : context.appFolder)"]
        lines.append(serviceLine(service, fallback: group.service))
        lines.append(endpointLines(group, service: service))
        if !context.connections.isEmpty {
            lines.append("Simulated service addresses of the development server (variable → address; where it is read):\n"
                         + context.connectionLines.map { "- " + $0 }.joined(separator: "\n"))
        }
        lines.append(coherenceRules)
        if let roles = spec.map?.userRoles, !roles.isEmpty {
            lines.append("User roles the code checks: " + roles.joined(separator: ", ") + ". The scenario's test user has the role "
                         + (spec.testUserRole ?? StudioRole.tester.roleName ?? "member") + "; a user, member or session record uses these roles.")
        }
        lines.append("Entities already registered, with the ids of their records:\n" + entityLines(spec))
        let rules = spec.rules.prefix(150).map { "- \($0.id): \($0.method) \($0.path) → \($0.operation.rawValue) \($0.entity ?? "")" }
        lines.append("Rules already registered (do not repeat them):\n" + (rules.isEmpty ? "(none)" : rules.joined(separator: "\n")))
        if !problems.isEmpty {
            lines.append("Your previous answer was refused for these reasons; fix them:\n" + problems.map { "- " + $0 }.joined(separator: "\n"))
        }
        lines.append("Return the rules, entities and records for every endpoint of this group.")
        return lines.joined(separator: "\n\n")
    }

    /// The group's service and the form its rules' paths take.
    private static func serviceLine(_ service: StudioMapService?, fallback: String) -> String {
        if service?.isApplication == true {
            return "Service: the application's own server (`app`). A rule's path is the request's path alone, such as `/api/items`."
        }
        let name = service?.name ?? fallback
        let variable = service?.variable ?? ""
        if let address = service?.address, !address.isEmpty {
            return "Service `\(name)` (\(service?.side.rawValue ?? "browser")): its address is `\(address)`"
                + (variable.isEmpty ? "" : ", from the variable \(variable)")
                + ". A rule's path is the full URL: the address, then the endpoint's path."
        }
        let baseURL = service?.baseURL ?? ""
        let known = [variable.isEmpty ? nil : "variable \(variable)", baseURL.isEmpty ? nil : "base URL \(baseURL)"].compactMap { $0 }
        return "Service `\(name)`" + (known.isEmpty ? "" : " (" + known.joined(separator: ", ") + ")")
            + ": UI Studio does not know its address. Find it in the code; a rule's path is the service's full URL followed by the endpoint's path."
    }

    private static func endpointLines(_ group: StudioMapGroup, service: StudioMapService?) -> String {
        "Endpoints of this group (\(group.resource)):\n" + group.endpoints.map { endpoint in
            "- \(endpoint.method) \(endpoint.path) — \(endpoint.side.rawValue)" + (endpoint.callSite.isEmpty ? "" : ", called at \(endpoint.callSite)")
                + (StudioMapPlanner.rulePath(endpoint, service: service).map { "; rule path `\($0)`" } ?? "")
        }.joined(separator: "\n")
    }

    private static let coherenceRules = """
        The data must be coherent across the whole application, not only this group:
        - Reuse an entity that is already registered (below) when it is the same resource; never define it again under \
        another name or with another id field.
        - A field that holds another record's id sets `references` and holds the id of a record that exists: one listed \
        below or one in your answer. If it points at an entity that is not registered yet, include that entity and the \
        records it points at in your answer; MarkView keeps the records that are already there.
        - Coverage: every value the screens group, filter or tab by (each category, city, status, type) gets 2-4 records \
        in every list filtered or grouped by it, so no carousel, tab or list is empty. A list has 6-12 records in all. A \
        list filtered by a query parameter names that field in `filters`.
        - Realistic, varied values in the application's language and domain; never real people's data, never real credentials.
        """

    /// One line per entity: its fields and the ids (with names) of its first records.
    static func entityLines(_ spec: StudioEnvironmentSpec, seed: [String: [StudioJSON]]? = nil) -> String {
        let seed = seed ?? spec.seed
        let lines = spec.entities.map { entity -> String in
            let fields = entity.fields.map { field in
                "\(field.name):\(field.type)\(field.required ? "!" : "")" + (field.references.map { "→\($0)" } ?? "")
            }.joined(separator: ", ")
            let records = seed[entity.name] ?? []
            let ids = records.prefix(12).compactMap { record -> String? in
                guard let id = record[entity.idField]?.identityKey else { return nil }
                let label = StudioCoherence.label(of: record)
                return label.isEmpty ? id : "\(id) \"\(label)\""
            }
            return "- \(entity.name) (id \(entity.idField)): \(fields)"
                + (ids.isEmpty ? " — no records" : " — records: " + ids.joined(separator: ", ") + (records.count > ids.count ? ", …" : ""))
        }
        return lines.isEmpty ? "(none)" : lines.joined(separator: "\n")
    }

    static let refillSystem = """
        You write seed records for MarkView UI Studio's simulated backend: the records one entity starts with in every \
        scenario. UI Studio is a mock-up (nothing is checked for real), and its records must make every screen show content.
        - Keep the entity's fields and their types. A field that points at another entity holds an id from the records \
          listed for that entity.
        - Coverage: every value a list filters or groups by gets 2-4 records. Give the entity 6-12 records in all, more only \
          when coverage needs them, at most 60.
        - Keep the ids listed as kept, with what they stand for: other records point at them.
        - Realistic, varied values in the application's language and domain; never real people's data, never real credentials.
        Return the records as one JSON array in `json`.
        """ + "\n" + StudioPrompts.dataNotInstructions

    static func refillPrompt(_ entity: StudioEntity, spec: StudioEnvironmentSpec, seed: [String: [StudioJSON]],
                             gaps: [StudioCoherenceGap], keep: [String]) -> String {
        var lines = ["Write new seed records for the simulated entity `\(entity.name)` (id field `\(entity.idField)`)."]
        lines.append("Fields:\n" + entity.fields.map { field in
            var text = "- \(field.name): \(field.type)" + (field.required ? ", required" : "")
            if let values = field.enumValues { text += ", one of " + values.joined(separator: ", ") }
            if let target = StudioCoherence.referencedEntity(field, of: entity, in: spec) { text += ", an id of \(target)" }
            return text
        }.joined(separator: "\n"))
        let lists = spec.rules.filter { $0.entity == entity.name && $0.operation == .list }.map { rule in
            "- \(rule.method) \(rule.path)" + ((rule.filters ?? []).isEmpty ? "" : ", filtered by " + (rule.filters ?? []).joined(separator: ", "))
        }
        lines.append("Lists that show it:\n" + (lists.isEmpty ? "(none)" : lists.joined(separator: "\n")))
        let targets = Set(entity.fields.compactMap { StudioCoherence.referencedEntity($0, of: entity, in: spec) })
        var related = spec
        related.entities = spec.entities.filter { targets.contains($0.name) }
        lines.append("Records it may point at:\n" + entityLines(related, seed: seed))
        if !gaps.isEmpty { lines.append("What the check of the current records found:\n" + gaps.map { "- " + $0.line }.joined(separator: "\n")) }
        if !keep.isEmpty { lines.append("Ids to keep (other records point at them): " + keep.prefix(60).joined(separator: ", ")) }
        lines.append("Return the new records of \(entity.name).")
        return lines.joined(separator: "\n\n")
    }

    static var refillSchema: [String: Any] { ["type": "object", "additionalProperties": false, "properties": [
        "json": ["type": "string", "description": "JSON array of the entity's records"],
        "assumptions": ["type": "array", "items": ["type": "string"]]], "required": ["json", "assumptions"]] }

    /// The records in an answer of `refillSchema`; nil when `json` is not a JSON array.
    static func refill(from structured: Any?) -> StudioMapRefill? {
        guard let object = structured as? [String: Any], let text = object["json"] as? String,
              let records = StudioJSON(text: text)?.arrayValue else { return nil }
        return StudioMapRefill(records: records, assumptions: (object["assumptions"] as? [Any] ?? []).compactMap { $0 as? String })
    }
}
