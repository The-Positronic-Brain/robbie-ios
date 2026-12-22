import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A Problem Details response, surfaced with its `detail` intact.
public struct BrainError: Error, LocalizedError, Sendable {
    public let problem: ProblemDetails

    public init(_ problem: ProblemDetails) { self.problem = problem }

    public var status: Int { problem.status }
    public var errorDescription: String? { problem.detail ?? problem.title }

    /// A 4xx is the server's considered answer; a 5xx, 408, 429 or a dropped socket (status 0)
    /// is worth another attempt. So is a 401: it says who was asking, not what was sent, and a
    /// revoked phone must not mark its unsent recordings refused.
    public var isRetryable: Bool {
        status == 0 || status >= 500 || status == 408 || status == 429 || status == 401
    }
}

/// How a request leaves the phone. Tests supply their own.
public typealias HTTPTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

public enum SetupError: Error, LocalizedError {
    case invalidAddress
    public var errorDescription: String? { "That is not a valid server address." }
}

/// The URL building and error reading both clients share.
struct Wire: Sendable {
    let base: URL
    let transport: HTTPTransport

    init(baseURL: String, transport: HTTPTransport?) throws {
        var trimmed = baseURL.trimmed
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil
        else { throw SetupError.invalidAddress }
        self.base = url
        self.transport = transport ?? Wire.urlSession()
    }

    /// Generous: a chunk on a weak connection is slow rather than broken.
    static func urlSession() -> HTTPTransport {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        let session = URLSession(configuration: configuration)
        return { request in
            #if canImport(FoundationNetworking)
            let (data, response): (Data, URLResponse) = try await withCheckedThrowingContinuation { continuation in
                session.dataTask(with: request) { data, response, error in
                    if let error { continuation.resume(throwing: error) }
                    else if let data, let response { continuation.resume(returning: (data, response)) }
                    else { continuation.resume(throwing: URLError(.badServerResponse)) }
                }.resume()
            }
            #else
            let (data, response) = try await session.data(for: request)
            #endif
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http)
        }
    }

    func url(_ segments: [String], query: [(String, String)] = []) -> URL {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        for segment in segments {
            path += "/" + (segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment)
        }
        components.percentEncodedPath = path
        if !query.isEmpty {
            var safe = CharacterSet.alphanumerics
            safe.insert(charactersIn: "-._~,")
            components.percentEncodedQuery = query.map { name, value in
                // `+` and friends encoded: the server would read a bare one as a space.
                "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")"
            }.joined(separator: "&")
        }
        return components.url!
    }

    /// The body of a success, or a `BrainError` carrying the server's own words.
    func execute(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as BrainError {
            throw error
        } catch {
            throw BrainError(ProblemDetails(title: "The server could not be reached", status: 0, detail: error.localizedDescription))
        }
        if (200..<300).contains(response.statusCode) { return data }
        var problem = (try? JSONDecoder().decode(ProblemDetails.self, from: data)) ?? ProblemDetails()
        // The response line decides: a body must not make a 503 look terminal to the outbox.
        problem.status = response.statusCode
        throw BrainError(problem)
    }

    static func decode<T: Decodable>(_ data: Data) throws -> T {
        try JSONDecoder().decode(T.self, from: data)
    }
}

/**
 The Brain Server, as this app sees it (spec §20). Authentication is a device key (§7.5,
 `DeviceAuth`): this class asks for a token, and asks once more with `force` after a 401.
 Writes other than uploads go through the queue in `CommandSender`.
 */
public final class BrainClient: UploadApi, CommandApi, NotesApi, MissionSuggestionsApi, DeletionApi, Sendable {

    private let wire: Wire
    private let organizationId: String
    private let accessToken: @Sendable (_ force: Bool) async throws -> String?

    public init(
        baseURL: String,
        organizationId: String,
        accessToken: @escaping @Sendable (_ force: Bool) async throws -> String?,
        transport: HTTPTransport? = nil
    ) throws {
        self.wire = try Wire(baseURL: baseURL, transport: transport)
        self.organizationId = organizationId
        self.accessToken = accessToken
    }

    /// With a token already in hand (tests against a live server).
    public convenience init(baseURL: String, token: String, organizationId: String) throws {
        try self.init(baseURL: baseURL, organizationId: organizationId, accessToken: { _ in token })
    }

    private func attempt(
        _ method: String, _ url: URL, body: Data?, contentType: String, force: Bool
    ) async throws -> Data {
        guard let token = try await accessToken(force) else {
            throw BrainError(ProblemDetails(title: "Not paired", status: 401, detail: "This phone is not paired to a Brain Server."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        request.setValue(organizationId, forHTTPHeaderField: "x-robbie-organization")
        if let body {
            request.setValue(contentType, forHTTPHeaderField: "content-type")
            request.httpBody = body
        }
        return try await wire.execute(request)
    }

    /// Exactly one retry: a second 401 means revoked, or a wrong clock.
    private func send(
        _ method: String, _ url: URL, body: Data? = nil, contentType: String = "application/json"
    ) async throws -> Data {
        do {
            return try await attempt(method, url, body: body, contentType: contentType, force: false)
        } catch let error as BrainError where error.status == 401 {
            return try await attempt(method, url, body: body, contentType: contentType, force: true)
        }
    }

    private func get<T: Decodable>(_ segments: [String], query: [(String, String)] = []) async throws -> T {
        try Wire.decode(await send("GET", wire.url(segments, query: query)))
    }

    private func post<T: Decodable>(_ segments: [String], _ body: some Encodable) async throws -> T {
        try Wire.decode(await send("POST", wire.url(segments), body: JSONEncoder().encode(body)))
    }

    private func spaces(_ ids: [String]) -> (String, String) { ("space_ids", ids.joined(separator: ",")) }
    private func clamp(_ value: Int, _ top: Int) -> String { String(min(max(value, 1), top)) }

    // MARK: - Endpoints

    public func me() async throws -> MeResponse {
        try await get(["v1", "me"])
    }

    /// §17.2: declare what is coming before sending any of it.
    public func createUpload(_ body: CreateUploadBody) async throws -> UploadSession {
        try await post(["v1", "uploads"], body)
    }

    public func uploadStatus(uploadId: String) async throws -> UploadSession {
        try await get(["v1", "uploads", uploadId])
    }

    /// Append one chunk at an explicit offset. Re-sending is safe.
    public func uploadChunk(uploadId: String, offset: Int64, chunk: Data) async throws -> UploadSession {
        try Wire.decode(await send(
            "PATCH", wire.url(["v1", "uploads", uploadId], query: [("offset", String(offset))]),
            body: chunk, contentType: "application/octet-stream"
        ))
    }

    /// Every note, spoken and written, newest first. A 404 means the server predates it.
    public func notes(_ query: NotesQuery, cursor: String? = nil, limit: Int = notesPageSize) async throws -> NoteList {
        var items = [spaces(query.spaceIds)]
        if let kind = query.kind { items.append(("kind", kind)) }
        if !query.text.trimmed.isEmpty { items.append(("q", query.text.trimmed)) }
        if let cursor { items.append(("cursor", cursor)) }
        items.append(("limit", clamp(limit, 100)))
        return try await get(["v1", "notes"], query: items)
    }

    public func note(_ noteId: String) async throws -> NoteDetail {
        try await get(["v1", "notes", noteId])
    }

    public func deletionPreview(_ evidenceId: String) async throws -> DeletionPreview {
        try await get(["v1", "evidence", evidenceId, "deletion"])
    }

    public func deleteEvidence(_ evidenceId: String) async throws {
        _ = try await send("DELETE", wire.url(["v1", "evidence", evidenceId]))
    }

    public func renameNote(_ evidenceId: String, title: String?) async throws -> NoteName {
        let body = JSONValue.object(["title": title.map(JSONValue.string) ?? .null])
        let url = wire.url(["v1", "evidence", evidenceId])
        return try Wire.decode(await send("PATCH", url, body: JSONEncoder().encode(body)))
    }

    /// Whether the server can rename at all. `-` is no note's id, so nothing can be changed: the
    /// route answers that it is not one (400), a server without the route answers 404.
    public func hasRenameRoute() async throws -> Bool {
        do {
            let body = JSONValue.object(["title": .null])
            _ = try await send("PATCH", wire.url(["v1", "evidence", "-"]), body: JSONEncoder().encode(body))
        } catch let error as BrainError where [400, 404, 405].contains(error.status) {
            return error.status == 400
        }
        return true
    }

    public func missionMove(_ missionId: String, to spaceId: String? = nil) async throws -> MissionMovePreview {
        try await get(["v1", "missions", missionId, "move"], query: spaceId.map { [("to", $0)] } ?? [])
    }

    public func moveMission(_ missionId: String, to spaceId: String, expectedVersion: Int?) async throws -> MissionMoved {
        let body = JSONValue.object([
            "to_space_id": .string(spaceId),
            "expected_version": expectedVersion.map { JSONValue.number(Double($0)) } ?? .null,
        ])
        return try await post(["v1", "missions", missionId, "move"], body)
    }

    /// A note's missions, linked and suggested. A 404 also means a server that predates it.
    public func noteMissions(_ noteId: String) async throws -> NoteMissions {
        try await get(["v1", "evidence", noteId, "missions"])
    }

    public func missionSuggestions(spaceIds: [String], cursor: String? = nil) async throws -> MissionSuggestionList {
        var items = [spaces(spaceIds)]
        if let cursor { items.append(("cursor", cursor)) }
        items.append(("limit", "50"))
        return try await get(["v1", "mission-suggestions"], query: items)
    }

    /// The people, projects and places of these spaces, busiest first.
    public func entities(spaceIds: [String]) async throws -> EntityList {
        try await get(["v1", "entities"], query: [spaces(spaceIds), ("limit", "500")])
    }

    public func listVoiceNotes(spaceIds: [String]) async throws -> AudioEvidenceList {
        // Scope is explicit on every query (§3.6).
        try await get(["v1", "evidence", "audio"], query: [spaces(spaceIds)])
    }

    public func voiceNote(_ evidenceId: String) async throws -> AudioEvidenceDetail {
        try await get(["v1", "evidence", evidenceId, "audio"])
    }

    /// The recording itself, for playback.
    public func voiceNoteContent(_ evidenceId: String) async throws -> Data {
        do {
            return try await send("GET", wire.url(["v1", "evidence", evidenceId, "content"]))
        } catch let error as BrainError where error.status != 0 {
            throw BrainError(ProblemDetails(title: "Could not read the recording", status: error.status))
        }
    }

    /// Open missions, for choosing where a cited line goes (§9.5).
    public func listMissions(spaceIds: [String]) async throws -> MissionList {
        try await get(["v1", "missions"], query: [spaces(spaceIds), ("states", "draft,active,blocked,review")])
    }

    /// Every mission, closed ones included.
    public func allMissions(spaceIds: [String]) async throws -> MissionList {
        try await get(["v1", "missions"], query: [spaces(spaceIds), ("limit", "200")])
    }

    public func mission(_ missionId: String, spaceIds: [String]) async throws -> MissionSnapshot {
        try await get(["v1", "missions", missionId], query: [spaces(spaceIds)])
    }

    public func missionTimeline(_ missionId: String, spaceIds: [String], limit: Int = 200) async throws -> MissionTimeline {
        try await get(["v1", "missions", missionId, "timeline"], query: [spaces(spaceIds), ("limit", clamp(limit, 500))])
    }

    /// One page of questions, newest first.
    public func openLoops(
        spaceIds: [String], status: String = "open", cursor: String? = nil, limit: Int = 200
    ) async throws -> OpenLoopList {
        var items = [spaces(spaceIds), ("status", status), ("limit", clamp(limit, 200))]
        if let cursor { items.append(("cursor", cursor)) }
        return try await get(["v1", "open-loops"], query: items)
    }

    /// Every open question, following `next_cursor` to the end.
    public func allOpenLoops(spaceIds: [String]) async throws -> [OpenLoopListItem] {
        try await collectAllPages { cursor in
            let page = try await self.openLoops(spaceIds: spaceIds, cursor: cursor)
            return (page.items, page.nextCursor)
        }
    }

    public func createMission(_ body: CreateMissionBody) async throws -> CreateMissionResult {
        try await post(["v1", "missions"], body)
    }

    public func transitionMission(_ missionId: String, _ body: TransitionMissionBody) async throws -> TransitionMissionResult {
        try await post(["v1", "missions", missionId, "transitions"], body)
    }

    /// Claims waiting on this person (§3.4). Read-only.
    public func reviewQueue(spaceIds: [String]) async throws -> ReviewQueue {
        try await get(["v1", "claims", "review-queue"], query: [spaces(spaceIds)])
    }

    /// What the brain believes now, newest first.
    public func beliefs(spaceIds: [String], limit: Int = 500) async throws -> Beliefs {
        try await get(["v1", "claims", "as-of"], query: [spaces(spaceIds), ("limit", clamp(limit, 500)), ("order", "newest")])
    }

    /// Read corrected notes of one space again (ADR 0028); call again while `more` is true.
    public func rereadCorrected(spaceId: String, clientCommandId: String) async throws -> RereadCorrectedResult {
        try await post(["v1", "evidence", "reread-corrected"], ["client_command_id": clientCommandId, "space_id": spaceId])
    }

    /// Asked with an empty body, which changes nothing: 400 means the route exists.
    public func supportsRereadCorrected() async throws -> Bool {
        do {
            _ = try await send("POST", wire.url(["v1", "evidence", "reread-corrected"]), body: Data("{}".utf8))
            return true
        } catch let error as BrainError where error.status == 400 {
            return true
        } catch let error as BrainError where error.status == 404 {
            return false
        }
    }

    /// The newest `limit` claims, what they rest on, and their missions.
    public func beliefGraph(spaceIds: [String], limit: Int = 200) async throws -> BeliefGraph {
        try await get(["v1", "graph"], query: [spaces(spaceIds), ("limit", clamp(limit, 500)), ("entities", "true")])
    }

    /// §12.1. Online only.
    public func search(_ query: String, spaceIds: [String], limit: Int = 20) async throws -> SearchResponse {
        try await post(["v1", "search"], SearchBody(query: query, spaceIds: spaceIds, limit: min(max(limit, 1), 100)))
    }

    /// Ordered and not atomic: each command is answered separately.
    public func submitClientCommands(_ commands: [CommandEnvelope]) async throws -> ClientCommandBatchResult {
        try await post(["v1", "client-commands", "batch"], ClientCommandBatch(commands: commands))
    }

    /// `undelivered` asks only for what has not been shown out loud, and marks it delivered.
    public func notifications(undelivered: Bool = false, all: Bool = false) async throws -> NotificationList {
        var items: [(String, String)] = []
        if all { items.append(("status", "all")) }
        if undelivered { items.append(("undelivered", "true")) }
        return try await get(["v1", "notifications"], query: items)
    }

    /// Omit `ids` to clear everything.
    public func markNotificationsRead(_ ids: [String]? = nil) async throws -> MarkNotificationsReadResult {
        try await post(["v1", "notifications", "read"], MarkNotificationsReadBody(ids: ids))
    }

    public func attentionPreferences() async throws -> AttentionPreferences {
        try await get(["v1", "attention", "preferences"])
    }

    public func updateAttentionPreferences(_ body: AttentionPreferences) async throws -> AttentionPreferences {
        try Wire.decode(await send("PUT", wire.url(["v1", "attention", "preferences"]), body: JSONEncoder().encode(body)))
    }

    public func devices() async throws -> DeviceListResponse {
        try await get(["v1", "devices"])
    }

    public func revokeDevice(_ deviceId: String) async throws {
        _ = try await send("DELETE", wire.url(["v1", "devices", deviceId]))
    }
}

/// The device-auth endpoints (§7.5): the one part of the API that carries no bearer token.
public struct HttpDeviceAuthApi: DeviceAuthApi {
    private let wire: Wire

    public init(baseURL: String, transport: HTTPTransport? = nil) throws {
        self.wire = try Wire(baseURL: baseURL, transport: transport)
    }

    public func enroll(_ body: EnrollDeviceBody) async throws -> DeviceSession { try await post("enroll", body) }
    public func challenge(_ body: ChallengeBody) async throws -> Challenge { try await post("challenges", body) }
    public func token(_ body: DeviceTokenBody) async throws -> DeviceSession { try await post("tokens", body) }

    private func post<T: Decodable>(_ path: String, _ body: some Encodable) async throws -> T {
        var request = URLRequest(url: wire.url(["v1", "devices", path]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(body)
        return try Wire.decode(await wire.execute(request))
    }
}
