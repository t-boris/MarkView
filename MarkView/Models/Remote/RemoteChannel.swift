import Foundation
import MarkViewCore
import OSLog

/// Acknowledged HTTPS mailboxes. Only successfully handled messages advance the cursor.
/// Retried sends retain their ID; a relay must deduplicate before assigning a sequence.
actor RemoteChannel {
    private let invitation: RemoteInvitation
    private let role: RemoteRole
    private let session: URLSession
    private let consumer = UUID().uuidString
    private var epoch: String?
    private var cursor = 0
    private var closed = false
    private var pending: [(RemoteMessage, CheckedContinuation<Void, Error>)] = []
    private var sending = false
    private var reassembler = RemoteReassembler()

    init(invitation: RemoteInvitation, role: RemoteRole, session: URLSession? = nil) {
        self.invitation = invitation; self.role = role
        if let session { self.session = session }
        else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 35
            config.timeoutIntervalForResource = 40
            config.httpShouldSetCookies = false
            config.urlCache = nil
            self.session = URLSession(configuration: config, delegate: RemoteNoRedirects(), delegateQueue: nil)
        }
    }

    func register(accessKey: String = "") async throws {
        guard accessKey.utf8.count <= 1024, !accessKey.contains("\r"), !accessKey.contains("\n"), !accessKey.contains("\0") else {
            throw RemoteFailure.invalid("The relay access key is invalid. Paste the key without a line break.")
        }
        if invitation.isPersistent { try await requirePersistentSupport() }
        let body = RemoteJSON.object([
            "room": .string(invitation.room.uuidString.lowercased()),
            "persistent": .bool(invitation.isPersistent),
            "homeToken": .string(invitation.token(for: .home)),
            "workToken": .string(invitation.token(for: .work))])
        try await createRoom(body, accessKey: accessKey)
    }

    private func requirePersistentSupport() async throws {
        let health = try await request("GET", path: "healthz")
        guard health["persistentConnections"].bool == true else {
            throw RemoteFailure.invalid("Update the MarkView relay service to support saved connections.")
        }
    }

    private func createRoom(_ body: RemoteJSON, accessKey: String) async throws {
        // Managed free services may need a cold start. Retrying registration is safe because the
        // same invitation and credentials are retained; an existing room returns success.
        for attempt in 0..<3 {
            do { _ = try await request("POST", path: "v1/rooms", body: body, registrationKey: accessKey); return }
            catch {
                if Task.isCancelled { throw CancellationError() }
                if case RemoteFailure.invalid = error { throw error }
                if case RemoteFailure.expired = error { throw error }
                if attempt == 2 { throw error }
                try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
            }
        }
    }

    /// A new epoch discards old transport queues before either endpoint can execute more tools.
    func prepareSession(reset: Bool) async throws {
        guard invitation.isPersistent else { return }
        let path = "v1/rooms/" + invitation.room.uuidString.lowercased() + "/session/" + role.rawValue
        let next = UUID().uuidString.lowercased()
        let value = try await request(reset ? "POST" : "GET", path: path,
                                      body: reset ? .object(["session": .string(next)]) : nil)
        guard let value = value["session"].string, UUID(uuidString: value) != nil else {
            throw RemoteFailure.invalid("Waiting for the other Mac to start this connection.")
        }
        epoch = value; cursor = 0; reassembler = RemoteReassembler()
    }

    func send(_ message: RemoteMessage) async throws {
        guard !closed else { throw RemoteFailure.disconnected }
        guard pending.count < 256 else { throw RemoteFailure.invalid("The remote connection is not keeping up.") }
        try await withCheckedThrowingContinuation { continuation in
            pending.append((message, continuation))
            // task: drains the send queue; `sending` keeps it to one drain, and the channel's close ends it
            if !sending { sending = true; Task { await drain() } }
        }
    }

    private func drain() async {
        while !pending.isEmpty && !closed {
            let (message, continuation) = pending.removeFirst()
            do {
                for frame in try RemoteFraming.frames(for: message) { try await post(frame) }
                continuation.resume()
            } catch { continuation.resume(throwing: error) }
        }
        sending = false
    }

    /// Delivers one frame, retrying what a later attempt can still deliver.
    private func post(_ frame: RemoteMessage) async throws {
        let body = try invitation.seal(frame, sender: role)
        var lastError: Error = RemoteFailure.disconnected
        for attempt in 0..<4 {
            do {
                _ = try await request("POST", path: mailbox, body: .object([
                    "id": .string(frame.id.uuidString), "body": .string(body)]))
                return
            } catch {
                lastError = error
                if case RemoteFailure.expired = error { break }
                if case RemoteFailure.sessionChanged = error { break }
                try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000)
            }
        }
        throw lastError
    }

    func receive(_ handle: @Sendable (RemoteMessage) async throws -> Void) async throws {
        var failures = 0
        while !closed {
            try Task.checkCancellation()
            do {
                try await poll(handle)
                failures = 0
            } catch is CancellationError { throw CancellationError() }
            catch {
                if closed { return }
                failures += 1
                try await backOff(after: error, failures: failures)
            }
        }
    }

    private func poll(_ handle: @Sendable (RemoteMessage) async throws -> Void) async throws {
        let response = try await request("GET", path: mailbox,
            query: [URLQueryItem(name: "after", value: String(cursor)), URLQueryItem(name: "consumer", value: consumer)])
        guard let messages = response["messages"].array, messages.count <= 256 else {
            throw RemoteFailure.invalid("Invalid relay response.")
        }
        for value in messages { try await accept(value, handle) }
    }

    /// The cursor advances only once the message has been handled.
    private func accept(_ value: RemoteJSON, _ handle: @Sendable (RemoteMessage) async throws -> Void) async throws {
        guard let sequence = value["seq"].integer, sequence > cursor,
              let body = value["body"].string else { throw RemoteFailure.invalid("Invalid message sequence.") }
        let frame = try invitation.open(body, sender: role.peer)
        if let message = try reassembler.accept(frame) {
            try await handle(message)
            reassembler.acknowledge(message.id)
        }
        cursor = sequence
    }

    /// Waits before the next poll, or throws the error when polling again cannot help.
    private func backOff(after error: Error, failures: Int) async throws {
        if case RemoteFailure.expired = error { throw error }
        if case RemoteFailure.sessionChanged = error { throw error }
        guard failures < 5 else { throw error }
        try await Task.sleep(nanoseconds: UInt64(min(failures, 4)) * 1_000_000_000)
    }

    func close() {
        closed = true
        for (_, continuation) in pending { continuation.resume(throwing: RemoteFailure.disconnected) }
        pending.removeAll()
        reassembler = RemoteReassembler()
        session.invalidateAndCancel()
    }

    func revokeAccess() async throws {
        do { _ = try await request("DELETE", path: "v1/rooms/" + invitation.room.uuidString.lowercased()) }
        catch RemoteFailure.expired {
            // Already revoked is success.
            AppLog.app.debug("Remote room was already revoked on the relay")
        }
        close()
    }

    func revoke() async {
        do {
            _ = try await request("DELETE", path: "v1/rooms/" + invitation.room.uuidString.lowercased())
        } catch {
            // Best effort: this end closes whether or not the relay could be told.
            AppLog.app.warning("Remote room could not be revoked on the relay: \(error.localizedDescription)")
        }
        close()
    }

    private var mailbox: String { "v1/rooms/" + invitation.room.uuidString.lowercased() + "/" + role.rawValue }

    private func request(_ method: String, path: String, body: RemoteJSON? = nil, query: [URLQueryItem] = [], registrationKey: String = "") async throws -> RemoteJSON {
        guard !closed else { throw RemoteFailure.disconnected }
        let request = try urlRequest(method, path: path, body: body, query: query, registrationKey: registrationKey)
        var iterator = responses(to: request).makeAsyncIterator()
        guard let (data, response) = try await iterator.next() else { throw CancellationError() }
        try checkStatus(of: response, method: method, path: path)
        guard data.count <= RemoteMessage.maxBytes * 3 else { throw RemoteFailure.invalid("Relay response is too large.") }
        return data.isEmpty ? .null : try JSONDecoder().decode(RemoteJSON.self, from: data)
    }

    private func urlRequest(_ method: String, path: String, body: RemoteJSON?, query: [URLQueryItem], registrationKey: String) throws -> URLRequest {
        guard var components = URLComponents(url: invitation.relay.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw RemoteFailure.invalid("Invalid relay address.")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw RemoteFailure.invalid("Invalid relay address.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let epoch { request.setValue(epoch, forHTTPHeaderField: "X-MarkView-Session") }
        request.setValue("Bearer " + invitation.token(for: role), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !registrationKey.isEmpty { request.setValue(registrationKey, forHTTPHeaderField: "X-Registration-Token") }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// Not async on purpose: the URLSession task is created before the actor suspends. Otherwise close()
    /// can invalidate the session while data(for:) is still scheduling its task,
    /// and Foundation raises an Objective-C exception instead of a Swift error.
    private func responses(to request: URLRequest) -> AsyncThrowingStream<(Data, URLResponse), Error> {
        AsyncThrowingStream { continuation in
            let task = session.dataTask(with: request) { data, response, error in
                if let error { continuation.finish(throwing: error) }
                else if let data, let response { continuation.yield((data, response)); continuation.finish() }
                else { continuation.finish(throwing: RemoteFailure.disconnected) }
            }
            continuation.onTermination = { _ in task.cancel() }
            task.resume()
        }
    }

    private func checkStatus(of response: URLResponse, method: String, path: String) throws {
        guard let http = response as? HTTPURLResponse else { throw RemoteFailure.invalid("Invalid relay response.") }
        if method == "POST", path == "v1/rooms", [401, 403].contains(http.statusCode) {
            throw RemoteFailure.invalid("The relay access key was rejected. Check the home connection settings.")
        }
        if http.statusCode == 409, invitation.isPersistent { throw RemoteFailure.sessionChanged }
        guard ![401, 403, 404, 410].contains(http.statusCode) else { throw RemoteFailure.expired }
        guard (200..<300).contains(http.statusCode) else { throw RemoteFailure.relay(http.statusCode) }
    }
}

private final class RemoteNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
