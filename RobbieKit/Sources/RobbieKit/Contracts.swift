import Foundation

/**
 The wire shapes this app uses, mirroring `packages/contracts` (spec §20.3) and Android's
 `Contracts.kt`. Hand-written; unknown keys are ignored, so a field added on the server is not a
 crash here. Missions and notes-in-missions shapes live beside their rules.
 */

/// RFC 9457. The `detail` is the useful part and is kept intact all the way to the interface.
public struct ProblemDetails: Codable, Sendable, Equatable {
    @Default<ProblemType> public var type: String
    @Default<ProblemTitle> public var title: String
    @Default<Defaults.Zero> public var status: Int
    public var detail: String?

    public struct ProblemType: DefaultValue { public static var value: String { "about:blank" } }
    public struct ProblemTitle: DefaultValue { public static var value: String { "Request failed" } }

    public init(type: String = "about:blank", title: String = "Request failed", status: Int = 0, detail: String? = nil) {
        self.type = type
        self.title = title
        self.status = status
        self.detail = detail
    }
}

public struct Space: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    /// `personal`, or a shared kind. Absent is read as shared: never assume private.
    @Default<Defaults.Project> public var kind: String
    @Default<Defaults.Reader> public var role: String
    public var createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, name, kind, role
        case createdAt = "created_at"
    }

    public init(id: String, name: String, kind: String = "project", role: String = "reader", createdAt: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.role = role
        self.createdAt = createdAt
    }
}

public struct Organization: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct User: Codable, Sendable, Equatable {
    public var id: String
    public var displayName: String

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }

    public init(id: String, displayName: String) { self.id = id; self.displayName = displayName }
}

public struct MeResponse: Codable, Sendable, Equatable {
    public var user: User
    public var deviceId: String?
    @Default<Defaults.List<Organization>> public var organizations: [Organization]
    @Default<Defaults.List<Space>> public var spaces: [Space]

    enum CodingKeys: String, CodingKey {
        case user, organizations, spaces
        case deviceId = "device_id"
    }

    public init(user: User, deviceId: String? = nil, organizations: [Organization] = [], spaces: [Space] = []) {
        self.user = user
        self.deviceId = deviceId
        self.organizations = organizations
        self.spaces = spaces
    }
}

/// Spec §17.2: the declaration that opens a resumable upload.
public struct CreateUploadBody: Codable, Sendable, Equatable {
    public var spaceId: String
    public var kind: String
    /// As recorded: `audio/mp4` from an iPhone.
    public var mediaType: String
    public var byteSize: Int64
    public var contentHash: String?
    public var title: String?
    /// As the recorder measured it, so a note has a length before it has a transcript.
    public var durationMs: Int64?
    public var missionId: String?
    public var language: String?
    public var diarize: Bool?
    /// When it was said, not when it was sent.
    public var occurredAt: String?

    enum CodingKeys: String, CodingKey {
        case kind, title, language, diarize
        case spaceId = "space_id"
        case mediaType = "media_type"
        case byteSize = "byte_size"
        case contentHash = "content_hash"
        case durationMs = "duration_ms"
        case missionId = "mission_id"
        case occurredAt = "occurred_at"
    }

    public init(
        spaceId: String, kind: String = "audio", mediaType: String, byteSize: Int64,
        contentHash: String? = nil, title: String? = nil, durationMs: Int64? = nil,
        missionId: String? = nil, language: String? = nil, diarize: Bool? = nil, occurredAt: String? = nil
    ) {
        self.spaceId = spaceId
        self.kind = kind
        self.mediaType = mediaType
        self.byteSize = byteSize
        self.contentHash = contentHash
        self.title = title
        self.durationMs = durationMs
        self.missionId = missionId
        self.language = language
        self.diarize = diarize
        self.occurredAt = occurredAt
    }
}

public struct UploadSession: Codable, Sendable, Equatable {
    public var uploadId: String
    public var spaceId: String
    public var status: String
    public var byteSize: Int64
    /// Where to continue from. The whole reason a dropped connection is survivable (§17.3).
    public var receivedBytes: Int64
    public var maxChunkBytes: Int
    public var expiresAt: String
    public var evidenceId: String?
    public var ingestState: String?

    enum CodingKeys: String, CodingKey {
        case status
        case uploadId = "upload_id"
        case spaceId = "space_id"
        case byteSize = "byte_size"
        case receivedBytes = "received_bytes"
        case maxChunkBytes = "max_chunk_bytes"
        case expiresAt = "expires_at"
        case evidenceId = "evidence_id"
        case ingestState = "ingest_state"
    }

    public init(
        uploadId: String, spaceId: String, status: String, byteSize: Int64, receivedBytes: Int64,
        maxChunkBytes: Int, expiresAt: String, evidenceId: String? = nil, ingestState: String? = nil
    ) {
        self.uploadId = uploadId
        self.spaceId = spaceId
        self.status = status
        self.byteSize = byteSize
        self.receivedBytes = receivedBytes
        self.maxChunkBytes = maxChunkBytes
        self.expiresAt = expiresAt
        self.evidenceId = evidenceId
        self.ingestState = ingestState
    }
}

public struct TranscriptSegment: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var ordinal: Int
    public var content: String
    public var startMs: Int?
    public var endMs: Int?
    /// `speaker_1`, `speaker_2`, … deliberately anonymous (ADR 0018).
    public var speaker: String?
    /// What the model produced, once a person has corrected this line.
    public var originalContent: String?
    public var originalSpeaker: String?
    public var editedAt: String?

    public var corrected: Bool { editedAt != nil }

    enum CodingKeys: String, CodingKey {
        case id, ordinal, content, speaker
        case startMs = "start_ms"
        case endMs = "end_ms"
        case originalContent = "original_content"
        case originalSpeaker = "original_speaker"
        case editedAt = "edited_at"
    }

    public init(
        id: String, ordinal: Int, content: String, startMs: Int? = nil, endMs: Int? = nil,
        speaker: String? = nil, originalContent: String? = nil, originalSpeaker: String? = nil, editedAt: String? = nil
    ) {
        self.id = id
        self.ordinal = ordinal
        self.content = content
        self.startMs = startMs
        self.endMs = endMs
        self.speaker = speaker
        self.originalContent = originalContent
        self.originalSpeaker = originalSpeaker
        self.editedAt = editedAt
    }
}

public struct AudioEvidence: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    public var title: String?
    /// The system derived `title`; shown quieter than a person's.
    @Default<Defaults.False> public var titleIsAuto: Bool
    public var mediaType: String?
    public var byteSize: Int64?
    public var ingestState: String
    public var ingestError: String?
    public var durationMs: Int64?
    public var language: String?
    public var speakerCount: Int?
    /// The model's own confidence, never the server's judgement (§11.3).
    public var transcriptConfidence: Double?
    public var transcriptEditedAt: String?
    /// Speaker labels were asked for and the worker had no diarizer (ADR 0018).
    @Default<Defaults.False> public var diarizationUnavailable: Bool
    public var createdAt: String
    public var occurredAt: String?
    @Default<Defaults.Internal> public var sensitivity: String

    enum CodingKeys: String, CodingKey {
        case id, title, language, sensitivity
        case spaceId = "space_id"
        case titleIsAuto = "title_is_auto"
        case mediaType = "media_type"
        case byteSize = "byte_size"
        case ingestState = "ingest_state"
        case ingestError = "ingest_error"
        case durationMs = "duration_ms"
        case speakerCount = "speaker_count"
        case transcriptConfidence = "transcript_confidence"
        case transcriptEditedAt = "transcript_edited_at"
        case diarizationUnavailable = "diarization_unavailable"
        case createdAt = "created_at"
        case occurredAt = "occurred_at"
    }

    public init(
        id: String, spaceId: String, title: String? = nil, titleIsAuto: Bool = false, mediaType: String? = nil,
        byteSize: Int64? = nil, ingestState: String, ingestError: String? = nil, durationMs: Int64? = nil,
        language: String? = nil, speakerCount: Int? = nil, transcriptConfidence: Double? = nil,
        transcriptEditedAt: String? = nil, diarizationUnavailable: Bool = false, createdAt: String,
        occurredAt: String? = nil, sensitivity: String = "internal"
    ) {
        self.id = id
        self.spaceId = spaceId
        self.title = title
        self.titleIsAuto = titleIsAuto
        self.mediaType = mediaType
        self.byteSize = byteSize
        self.ingestState = ingestState
        self.ingestError = ingestError
        self.durationMs = durationMs
        self.language = language
        self.speakerCount = speakerCount
        self.transcriptConfidence = transcriptConfidence
        self.transcriptEditedAt = transcriptEditedAt
        self.diarizationUnavailable = diarizationUnavailable
        self.createdAt = createdAt
        self.occurredAt = occurredAt
        self.sensitivity = sensitivity
    }
}

public struct AudioEvidenceList: Codable, Sendable, Equatable {
    @Default<Defaults.List<AudioEvidence>> public var items: [AudioEvidence]
    public var nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }

    public init(items: [AudioEvidence] = [], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }
}

public struct AudioEvidenceDetail: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    public var title: String?
    @Default<Defaults.False> public var titleIsAuto: Bool
    public var ingestState: String
    public var ingestError: String?
    public var durationMs: Int64?
    public var language: String?
    public var speakerCount: Int?
    public var transcriptConfidence: Double?
    public var transcriptEditedAt: String?
    @Default<Defaults.False> public var diarizationUnavailable: Bool
    public var createdAt: String
    @Default<Defaults.List<TranscriptSegment>> public var transcript: [TranscriptSegment]

    enum CodingKeys: String, CodingKey {
        case id, title, language, transcript
        case spaceId = "space_id"
        case titleIsAuto = "title_is_auto"
        case ingestState = "ingest_state"
        case ingestError = "ingest_error"
        case durationMs = "duration_ms"
        case speakerCount = "speaker_count"
        case transcriptConfidence = "transcript_confidence"
        case transcriptEditedAt = "transcript_edited_at"
        case diarizationUnavailable = "diarization_unavailable"
        case createdAt = "created_at"
    }

    public init(
        id: String, spaceId: String, title: String? = nil, titleIsAuto: Bool = false, ingestState: String,
        ingestError: String? = nil, durationMs: Int64? = nil, language: String? = nil, speakerCount: Int? = nil,
        transcriptConfidence: Double? = nil, transcriptEditedAt: String? = nil,
        diarizationUnavailable: Bool = false, createdAt: String, transcript: [TranscriptSegment] = []
    ) {
        self.id = id
        self.spaceId = spaceId
        self.title = title
        self.titleIsAuto = titleIsAuto
        self.ingestState = ingestState
        self.ingestError = ingestError
        self.durationMs = durationMs
        self.language = language
        self.speakerCount = speakerCount
        self.transcriptConfidence = transcriptConfidence
        self.transcriptEditedAt = transcriptEditedAt
        self.diarizationUnavailable = diarizationUnavailable
        self.createdAt = createdAt
        self.transcript = transcript
    }
}

/// One corrected line. A nil field is left alone; an empty `speaker` clears the label.
public struct TranscriptPatch: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var content: String?
    public var speaker: String?

    public init(id: String, content: String? = nil, speaker: String? = nil) {
        self.id = id
        self.content = content
        self.speaker = speaker
    }
}

/// One row of `GET /v1/missions` (§9.5). A nil count is "unknown", which is not "none".
public struct MissionListItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var title: String
    @Default<Defaults.Active> public var state: String
    public var spaceId: String?
    public var objective: String?
    public var priority: Int?
    public var dueAt: String?
    public var updatedAt: String?
    var openLoopCountRaw: FlexibleInt?
    var claimsNeedingReviewRaw: FlexibleInt?

    public var openLoopCount: Int? { openLoopCountRaw?.value.map(Int.init) }
    public var claimsInDoubt: Int? { claimsNeedingReviewRaw?.value.map(Int.init) }

    enum CodingKeys: String, CodingKey {
        case id, title, state, objective, priority
        case spaceId = "space_id"
        case dueAt = "due_at"
        case updatedAt = "updated_at"
        case openLoopCountRaw = "open_loop_count"
        case claimsNeedingReviewRaw = "claims_needing_review"
    }

    public init(
        id: String, title: String, state: String = "active", spaceId: String? = nil, objective: String? = nil,
        priority: Int? = nil, dueAt: String? = nil, updatedAt: String? = nil,
        openLoopCount: Int? = nil, claimsInDoubt: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.state = state
        self.spaceId = spaceId
        self.objective = objective
        self.priority = priority
        self.dueAt = dueAt
        self.updatedAt = updatedAt
        self.openLoopCountRaw = openLoopCount.map { FlexibleInt(Int64($0)) }
        self.claimsNeedingReviewRaw = claimsInDoubt.map { FlexibleInt(Int64($0)) }
    }
}

public struct MissionList: Codable, Sendable, Equatable {
    @Default<Defaults.List<MissionListItem>> public var items: [MissionListItem]
    public init(items: [MissionListItem] = []) { self.items = items }
}

/// An agent's suggested answer on `GET /v1/open-loops`: never a settled one (ADR 0023).
public struct OpenLoopProposal: Codable, Sendable, Equatable {
    public var answer: String
    public var proposedAt: String?
    public var proposedByAgentId: String?

    enum CodingKeys: String, CodingKey {
        case answer
        case proposedAt = "proposed_at"
        case proposedByAgentId = "proposed_by_agent_id"
    }

    public init(answer: String, proposedAt: String? = nil, proposedByAgentId: String? = nil) {
        self.answer = answer
        self.proposedAt = proposedAt
        self.proposedByAgentId = proposedByAgentId
    }
}

/// One row of `GET /v1/open-loops`: a question with or without a mission.
public struct OpenLoopListItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    public var missionId: String?
    public var missionTitle: String?
    public var question: String
    @Default<Defaults.Question> public var loopType: String
    @Default<Defaults.Open> public var status: String
    public var blockedOn: String?
    public var dueAt: String?
    public var answer: String?
    public var answeredAt: String?
    public var proposal: OpenLoopProposal?
    public var createdAt: String?
    public var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, question, status, answer, proposal
        case spaceId = "space_id"
        case missionId = "mission_id"
        case missionTitle = "mission_title"
        case loopType = "loop_type"
        case blockedOn = "blocked_on"
        case dueAt = "due_at"
        case answeredAt = "answered_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String, spaceId: String, missionId: String? = nil, missionTitle: String? = nil, question: String,
        loopType: String = "question", status: String = "open", blockedOn: String? = nil, dueAt: String? = nil,
        answer: String? = nil, answeredAt: String? = nil, proposal: OpenLoopProposal? = nil,
        createdAt: String? = nil, updatedAt: String? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.missionId = missionId
        self.missionTitle = missionTitle
        self.question = question
        self.loopType = loopType
        self.status = status
        self.blockedOn = blockedOn
        self.dueAt = dueAt
        self.answer = answer
        self.answeredAt = answeredAt
        self.proposal = proposal
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct OpenLoopList: Codable, Sendable, Equatable {
    @Default<Defaults.List<OpenLoopListItem>> public var items: [OpenLoopListItem]
    public var nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }

    public init(items: [OpenLoopListItem] = [], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }
}

/// Another claim, as a claim names it.
public struct ClaimRef: Codable, Sendable, Equatable {
    public var claimId: String
    public var statement: String

    enum CodingKeys: String, CodingKey {
        case statement
        case claimId = "claim_id"
    }

    public init(claimId: String, statement: String) {
        self.claimId = claimId
        self.statement = statement
    }
}

/**
 One claim waiting on a person (§3.4): `GET /v1/claims/review-queue`. A `proposed` claim is a
 suggestion nothing relies on yet; one with `needsReviewSince` was accepted and a premise beneath
 it has since moved (ADR 0012).
 */
public struct ReviewClaim: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    public var missionId: String?
    public var statement: String
    public var claimType: String?
    public var reviewState: String
    public var confidence: Double?
    public var sourceType: String?
    public var modelId: String?
    public var needsReviewReason: String?
    public var needsReviewSince: String?
    public var createdAt: String
    var supportCountRaw: FlexibleInt?
    var versionRaw: FlexibleInt?
    /// The note was corrected after this was made from it, and nobody has looked since.
    @Default<Defaults.False> public var sourceCorrected: Bool
    /// Accepting is refused without the version, even after a new reading.
    @Default<Defaults.False> public var versionRequired: Bool
    /// Earlier claims this one took the place of.
    @Default<Defaults.List<ClaimRef>> public var replaces: [ClaimRef]
    /// The accepted claim this proposal is a new wording of.
    public var correctionOf: ClaimRef?
    /// The note it came from; nil from an older server.
    public var evidenceId: String?

    /// What a command on this claim names as `expected_version`.
    public var version: Int? { versionRaw?.value.map(Int.init) }
    public var supportCount: Int { supportCountRaw?.value.map(Int.init) ?? 0 }
    /// Already believed, and in doubt because something it rests on moved.
    public var inDoubt: Bool { needsReviewSince != nil }
    /// Accepting needs the person's own word: nothing to cite, or the claim is in doubt.
    public var acceptNeedsAssertion: Bool { inDoubt || supportCount == 0 }

    enum CodingKeys: String, CodingKey {
        case id, statement, confidence, replaces
        case spaceId = "space_id"
        case missionId = "mission_id"
        case claimType = "claim_type"
        case reviewState = "review_state"
        case sourceType = "source_type"
        case modelId = "model_id"
        case needsReviewReason = "needs_review_reason"
        case needsReviewSince = "needs_review_since"
        case createdAt = "created_at"
        case supportCountRaw = "support_count"
        case versionRaw = "version"
        case sourceCorrected = "source_corrected"
        case versionRequired = "version_required"
        case correctionOf = "correction_of"
        case evidenceId = "evidence_id"
    }

    public init(
        id: String, spaceId: String, missionId: String? = nil, statement: String, claimType: String? = nil,
        reviewState: String = "proposed", confidence: Double? = nil, sourceType: String? = nil,
        modelId: String? = nil, needsReviewReason: String? = nil, needsReviewSince: String? = nil,
        createdAt: String = "", supportCount: Int = 0, version: Int? = nil, sourceCorrected: Bool = false,
        versionRequired: Bool = false, replaces: [ClaimRef] = [], correctionOf: ClaimRef? = nil,
        evidenceId: String? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.missionId = missionId
        self.statement = statement
        self.claimType = claimType
        self.reviewState = reviewState
        self.confidence = confidence
        self.sourceType = sourceType
        self.modelId = modelId
        self.needsReviewReason = needsReviewReason
        self.needsReviewSince = needsReviewSince
        self.createdAt = createdAt
        self.supportCountRaw = FlexibleInt(Int64(supportCount))
        self.versionRaw = version.map { FlexibleInt(Int64($0)) }
        self.sourceCorrected = sourceCorrected
        self.versionRequired = versionRequired
        self.replaces = replaces
        self.correctionOf = correctionOf
        self.evidenceId = evidenceId
    }
}

public struct ReviewQueue: Codable, Sendable, Equatable {
    @Default<Defaults.List<ReviewClaim>> public var items: [ReviewClaim]
    public init(items: [ReviewClaim] = []) { self.items = items }
}

/// One claim the brain currently believes: `GET /v1/claims/as-of`, read at "now".
public struct Belief: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    public var missionId: String?
    public var statement: String
    public var claimType: String?
    public var confidence: Double?
    public var sensitivity: String?
    public var acceptedAt: String?
    public var validTo: String?

    enum CodingKeys: String, CodingKey {
        case id, statement, confidence, sensitivity
        case spaceId = "space_id"
        case missionId = "mission_id"
        case claimType = "claim_type"
        case acceptedAt = "accepted_at"
        case validTo = "valid_to"
    }

    public init(
        id: String, spaceId: String, missionId: String? = nil, statement: String, claimType: String? = nil,
        confidence: Double? = nil, sensitivity: String? = nil, acceptedAt: String? = nil, validTo: String? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.missionId = missionId
        self.statement = statement
        self.claimType = claimType
        self.confidence = confidence
        self.sensitivity = sensitivity
        self.acceptedAt = acceptedAt
        self.validTo = validTo
    }
}

public struct Beliefs: Codable, Sendable, Equatable {
    @Default<Defaults.List<Belief>> public var items: [Belief]
    /// The server's word that there were more than were asked for.
    @Default<Defaults.False> public var truncated: Bool
    /// The order the server applied; absent from servers older than `order`.
    public var order: String?

    /// Whether a cut list left out old claims rather than recent ones. Only the server's own
    /// word counts, and an uncut list misses nothing.
    public var missesOnlyOlder: Bool { !truncated || order == "newest" }

    public init(items: [Belief] = [], truncated: Bool = false, order: String? = nil) {
        self.items = items
        self.truncated = truncated
        self.order = order
    }
}

public struct ClaimSupport: Codable, Sendable, Equatable {
    public var evidenceId: String?
    public var segmentId: String?
    public var excerpt: String?

    enum CodingKeys: String, CodingKey {
        case excerpt
        case evidenceId = "evidence_id"
        case segmentId = "segment_id"
    }
}

// MARK: - Queued commands (spec §10.4, §17.3)

/// One queued decision, as `POST /v1/client-commands/batch` reads it.
public struct CommandEnvelope: Codable, Sendable, Equatable {
    public var clientCommandId: String
    public var deviceId: String
    public var issuedAt: String
    public var spaceId: String
    public var commandType: String
    public var payloadHash: String
    public var payload: JSONValue
    /// Optimistic concurrency (§10.3): the revision the person saw.
    public var expectedVersion: Int?

    enum CodingKeys: String, CodingKey {
        case payload
        case clientCommandId = "client_command_id"
        case deviceId = "device_id"
        case issuedAt = "issued_at"
        case spaceId = "space_id"
        case commandType = "command_type"
        case payloadHash = "payload_hash"
        case expectedVersion = "expected_version"
    }

    public init(
        clientCommandId: String, deviceId: String, issuedAt: String, spaceId: String, commandType: String,
        payloadHash: String, payload: JSONValue, expectedVersion: Int? = nil
    ) {
        self.clientCommandId = clientCommandId
        self.deviceId = deviceId
        self.issuedAt = issuedAt
        self.spaceId = spaceId
        self.commandType = commandType
        self.payloadHash = payloadHash
        self.payload = payload
        self.expectedVersion = expectedVersion
    }
}

public struct ClientCommandBatch: Codable, Sendable, Equatable {
    public var commands: [CommandEnvelope]
    public init(commands: [CommandEnvelope]) { self.commands = commands }
}

public struct BatchedCommandResult: Codable, Sendable, Equatable {
    public var clientCommandId: String
    public var status: String
    public var commandId: String?
    public var problem: ProblemDetails?
    /// Whether sending this again could ever work, decided by the server that knows.
    @Default<Defaults.False> public var retryable: Bool
    /// What the command produced, e.g. `{"missionId": …}` for `mission.create`.
    public var result: JSONValue?

    enum CodingKeys: String, CodingKey {
        case status, problem, retryable, result
        case clientCommandId = "client_command_id"
        case commandId = "command_id"
    }

    public init(
        clientCommandId: String, status: String, commandId: String? = nil, problem: ProblemDetails? = nil,
        retryable: Bool = false, result: JSONValue? = nil
    ) {
        self.clientCommandId = clientCommandId
        self.status = status
        self.commandId = commandId
        self.problem = problem
        self.retryable = retryable
        self.result = result
    }
}

public struct ClientCommandBatchResult: Codable, Sendable, Equatable {
    @Default<Defaults.List<BatchedCommandResult>> public var results: [BatchedCommandResult]
    @Default<Defaults.Zero> public var accepted: Int
    @Default<Defaults.Zero> public var replayed: Int
    @Default<Defaults.Zero> public var rejected: Int

    public init(results: [BatchedCommandResult] = [], accepted: Int = 0, replayed: Int = 0, rejected: Int = 0) {
        self.results = results
        self.accepted = accepted
        self.replayed = replayed
        self.rejected = rejected
    }
}

/// The three calls the outbox needs; `BrainClient` conforms, tests supply a fake.
public protocol UploadApi: Sendable {
    func createUpload(_ body: CreateUploadBody) async throws -> UploadSession
    func uploadStatus(uploadId: String) async throws -> UploadSession
    func uploadChunk(uploadId: String, offset: Int64, chunk: Data) async throws -> UploadSession
}

/// The two calls draining the queue needs.
public protocol CommandApi: Sendable {
    func me() async throws -> MeResponse
    func submitClientCommands(_ commands: [CommandEnvelope]) async throws -> ClientCommandBatchResult
}

// MARK: - Device credentials (spec §7.5)

/// What the phone sends to redeem a pairing code. The private key has no field here.
public struct EnrollDeviceBody: Codable, Sendable, Equatable {
    public var code: String
    public var name: String
    /// The server's word for a phone, the same one Android sends.
    public var platform: String
    public var publicKey: String
    public var keyAlgorithm: String

    enum CodingKeys: String, CodingKey {
        case code, name, platform
        case publicKey = "public_key"
        case keyAlgorithm = "key_algorithm"
    }

    public init(code: String, name: String, platform: String = "mobile", publicKey: String, keyAlgorithm: String = "ecdsa-p256") {
        self.code = code
        self.name = name
        self.platform = platform
        self.publicKey = publicKey
        self.keyAlgorithm = keyAlgorithm
    }
}

public struct DeviceSession: Codable, Sendable, Equatable {
    public var deviceId: String
    public var organizationId: String
    public var accessToken: String
    /// Seconds. Short by design.
    public var expiresIn: Int64

    enum CodingKeys: String, CodingKey {
        case deviceId = "device_id"
        case organizationId = "organization_id"
        case accessToken = "access_token"
        case expiresIn = "expires_in"
    }

    public init(deviceId: String, organizationId: String, accessToken: String, expiresIn: Int64) {
        self.deviceId = deviceId
        self.organizationId = organizationId
        self.accessToken = accessToken
        self.expiresIn = expiresIn
    }
}

public struct ChallengeBody: Codable, Sendable, Equatable {
    public var deviceId: String
    enum CodingKeys: String, CodingKey { case deviceId = "device_id" }
    public init(deviceId: String) { self.deviceId = deviceId }
}

public struct Challenge: Codable, Sendable, Equatable {
    public var nonce: String
    public var expiresIn: Int64
    enum CodingKeys: String, CodingKey {
        case nonce
        case expiresIn = "expires_in"
    }
    public init(nonce: String, expiresIn: Int64) { self.nonce = nonce; self.expiresIn = expiresIn }
}

public struct DeviceTokenBody: Codable, Sendable, Equatable {
    public var deviceId: String
    public var nonce: String
    public var signature: String
    enum CodingKeys: String, CodingKey {
        case nonce, signature
        case deviceId = "device_id"
    }
    public init(deviceId: String, nonce: String, signature: String) {
        self.deviceId = deviceId
        self.nonce = nonce
        self.signature = signature
    }
}

// MARK: - Attention (spec §5.1)

/// One notification. `interrupt` is the server's decision, not a suggestion.
public struct BrainNotification: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String?
    public var kind: String
    @Default<Defaults.Normal> public var priority: String
    public var title: String
    public var body: String?
    public var subjectType: String?
    public var subjectId: String?
    @Default<Defaults.True> public var interrupt: Bool
    public var interruptReason: String?
    public var createdAt: String
    public var readAt: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, priority, title, body, interrupt
        case spaceId = "space_id"
        case subjectType = "subject_type"
        case subjectId = "subject_id"
        case interruptReason = "interrupt_reason"
        case createdAt = "created_at"
        case readAt = "read_at"
    }

    public init(
        id: String, spaceId: String? = nil, kind: String, priority: String = "normal", title: String,
        body: String? = nil, subjectType: String? = nil, subjectId: String? = nil, interrupt: Bool = true,
        interruptReason: String? = nil, createdAt: String, readAt: String? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.kind = kind
        self.priority = priority
        self.title = title
        self.body = body
        self.subjectType = subjectType
        self.subjectId = subjectId
        self.interrupt = interrupt
        self.interruptReason = interruptReason
        self.createdAt = createdAt
        self.readAt = readAt
    }
}

public struct NotificationList: Codable, Sendable, Equatable {
    @Default<Defaults.List<BrainNotification>> public var items: [BrainNotification]
    @Default<Defaults.Zero> public var unreadCount: Int

    enum CodingKeys: String, CodingKey {
        case items
        case unreadCount = "unread_count"
    }

    public init(items: [BrainNotification] = [], unreadCount: Int = 0) {
        self.items = items
        self.unreadCount = unreadCount
    }
}

public struct MarkNotificationsReadBody: Codable, Sendable, Equatable {
    public var ids: [String]?
    public init(ids: [String]?) { self.ids = ids }
}

public struct MarkNotificationsReadResult: Codable, Sendable, Equatable {
    @Default<Defaults.Zero> public var marked: Int
    @Default<Defaults.Zero> public var unreadCount: Int

    enum CodingKeys: String, CodingKey {
        case marked
        case unreadCount = "unread_count"
    }

    public init(marked: Int = 0, unreadCount: Int = 0) {
        self.marked = marked
        self.unreadCount = unreadCount
    }
}

public struct AttentionPreferences: Codable, Sendable, Equatable {
    public var quietFrom: String?
    public var quietTo: String?
    @Default<Defaults.Utc> public var timeZone: String
    @Default<Defaults.Four> public var maxInterruptionsPerHour: Int
    @Default<Defaults.Normal> public var minPriority: String
    @Default<Defaults.True> public var urgentOverridesQuiet: Bool

    enum CodingKeys: String, CodingKey {
        case quietFrom = "quiet_from"
        case quietTo = "quiet_to"
        case timeZone = "time_zone"
        case maxInterruptionsPerHour = "max_interruptions_per_hour"
        case minPriority = "min_priority"
        case urgentOverridesQuiet = "urgent_overrides_quiet"
    }

    public init(
        quietFrom: String? = nil, quietTo: String? = nil, timeZone: String = "UTC",
        maxInterruptionsPerHour: Int = 4, minPriority: String = "normal", urgentOverridesQuiet: Bool = true
    ) {
        self.quietFrom = quietFrom
        self.quietTo = quietTo
        self.timeZone = timeZone
        self.maxInterruptionsPerHour = maxInterruptionsPerHour
        self.minPriority = minPriority
        self.urgentOverridesQuiet = urgentOverridesQuiet
    }
}

public struct DeviceSummary: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var platform: String
    public var lastSeenAt: String?
    public var revokedAt: String?
    /// True for the device making the request.
    @Default<Defaults.False> public var current: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, platform, current
        case lastSeenAt = "last_seen_at"
        case revokedAt = "revoked_at"
    }

    public init(id: String, name: String, platform: String, lastSeenAt: String? = nil, revokedAt: String? = nil, current: Bool = false) {
        self.id = id
        self.name = name
        self.platform = platform
        self.lastSeenAt = lastSeenAt
        self.revokedAt = revokedAt
        self.current = current
    }
}

public struct DeviceListResponse: Codable, Sendable, Equatable {
    @Default<Defaults.List<DeviceSummary>> public var items: [DeviceSummary]
    public init(items: [DeviceSummary] = []) { self.items = items }
}

// MARK: - Search (§12.1)

public struct SearchBody: Codable, Sendable, Equatable {
    public var query: String
    public var spaceIds: [String]
    public var limit: Int

    enum CodingKeys: String, CodingKey {
        case query, limit
        case spaceIds = "space_ids"
    }

    public init(query: String, spaceIds: [String], limit: Int = 20) {
        self.query = query
        self.spaceIds = spaceIds
        self.limit = limit
    }
}

/// The passage that matched, quoted from the note.
public struct SearchCitation: Codable, Sendable, Equatable {
    public var segmentId: String
    public var evidenceId: String
    public var snippet: String

    enum CodingKeys: String, CodingKey {
        case snippet
        case segmentId = "segment_id"
        case evidenceId = "evidence_id"
    }

    public init(segmentId: String, evidenceId: String, snippet: String) {
        self.segmentId = segmentId
        self.evidenceId = evidenceId
        self.snippet = snippet
    }
}

public struct SearchHit: Codable, Sendable, Identifiable, Equatable {
    public var evidenceId: String
    public var spaceId: String
    public var title: String?
    @Default<Defaults.False> public var titleIsAuto: Bool
    public var score: Double?
    @Default<Defaults.List<SearchCitation>> public var citations: [SearchCitation]
    public var createdAt: String?
    public var sourceType: String?

    public var id: String { evidenceId }

    enum CodingKeys: String, CodingKey {
        case title, score, citations
        case evidenceId = "evidence_id"
        case spaceId = "space_id"
        case titleIsAuto = "title_is_auto"
        case createdAt = "created_at"
        case sourceType = "source_type"
    }

    public init(
        evidenceId: String, spaceId: String, title: String? = nil, titleIsAuto: Bool = false, score: Double? = nil,
        citations: [SearchCitation] = [], createdAt: String? = nil, sourceType: String? = nil
    ) {
        self.evidenceId = evidenceId
        self.spaceId = spaceId
        self.title = title
        self.titleIsAuto = titleIsAuto
        self.score = score
        self.citations = citations
        self.createdAt = createdAt
        self.sourceType = sourceType
    }
}

public struct SearchResponse: Codable, Sendable, Equatable {
    @Default<Defaults.List<SearchHit>> public var hits: [SearchHit]
    /// Why the search was less than asked for. Empty when it was not.
    @Default<Defaults.List<String>> public var degraded: [String]

    public init(hits: [SearchHit] = [], degraded: [String] = []) {
        self.hits = hits
        self.degraded = degraded
    }
}

/// The server's limit on a text note.
public let maxNoteChars = 1_000_000

/// What another app shared, as a note to edit before saving. Nil when nothing usable was shared.
public func sharedDraft(subject: String?, text: String?) -> (title: String, body: String)? {
    let body = text?.trimmed ?? ""
    if body.isEmpty { return nil }
    let title = (subject ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return (String(title.prefix(200)), body)
}

// MARK: - All notes

public let noteKindAudio = "audio"
public let noteKindText = "text"

public struct NoteClaimCounts: Codable, Sendable, Equatable {
    @Default<Defaults.Zero> public var proposed: Int
    @Default<Defaults.Zero> public var accepted: Int
    @Default<Defaults.Zero> public var inDoubt: Int

    enum CodingKeys: String, CodingKey {
        case proposed, accepted
        case inDoubt = "in_doubt"
    }

    public init(proposed: Int = 0, accepted: Int = 0, inDoubt: Int = 0) {
        self.proposed = proposed
        self.accepted = accepted
        self.inDoubt = inDoubt
    }
}

public struct NoNoteClaims: DefaultValue { public static var value: NoteClaimCounts { NoteClaimCounts() } }

public struct NoteListItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    public var kind: String
    public var sourceType: String?
    public var title: String?
    @Default<Defaults.False> public var titleIsAuto: Bool
    public var preview: String?
    public var capturedAt: String
    public var createdAt: String?
    @Default<Defaults.Available> public var ingestState: String
    public var durationMs: Int64?
    public var missionId: String?
    public var transcriptEditedAt: String?
    @Default<NoNoteClaims> public var claims: NoteClaimCounts

    enum CodingKeys: String, CodingKey {
        case id, kind, title, preview, claims
        case spaceId = "space_id"
        case sourceType = "source_type"
        case titleIsAuto = "title_is_auto"
        case capturedAt = "captured_at"
        case createdAt = "created_at"
        case ingestState = "ingest_state"
        case durationMs = "duration_ms"
        case missionId = "mission_id"
        case transcriptEditedAt = "transcript_edited_at"
    }

    public init(
        id: String, spaceId: String, kind: String, sourceType: String? = nil, title: String? = nil,
        titleIsAuto: Bool = false, preview: String? = nil, capturedAt: String, createdAt: String? = nil,
        ingestState: String = "available", durationMs: Int64? = nil, missionId: String? = nil,
        transcriptEditedAt: String? = nil, claims: NoteClaimCounts = NoteClaimCounts()
    ) {
        self.id = id
        self.spaceId = spaceId
        self.kind = kind
        self.sourceType = sourceType
        self.title = title
        self.titleIsAuto = titleIsAuto
        self.preview = preview
        self.capturedAt = capturedAt
        self.createdAt = createdAt
        self.ingestState = ingestState
        self.durationMs = durationMs
        self.missionId = missionId
        self.transcriptEditedAt = transcriptEditedAt
        self.claims = claims
    }
}

public struct NoteList: Codable, Sendable, Equatable {
    @Default<Defaults.List<NoteListItem>> public var items: [NoteListItem]
    public var nextCursor: String?
    /// Every match of the filters, not just this page.
    @Default<Defaults.Zero> public var total: Int

    enum CodingKeys: String, CodingKey {
        case items, total
        case nextCursor = "next_cursor"
    }

    public init(items: [NoteListItem] = [], nextCursor: String? = nil, total: Int = 0) {
        self.items = items
        self.nextCursor = nextCursor
        self.total = total
    }
}

public struct NoteSegment: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    @Default<Defaults.Zero> public var ordinal: Int
    public var content: String
    public var headingPath: [String]?
    public var speaker: String?

    enum CodingKeys: String, CodingKey {
        case id, ordinal, content, speaker
        case headingPath = "heading_path"
    }

    public init(id: String, ordinal: Int = 0, content: String, headingPath: [String]? = nil, speaker: String? = nil) {
        self.id = id
        self.ordinal = ordinal
        self.content = content
        self.headingPath = headingPath
        self.speaker = speaker
    }
}

/// `GET /v1/notes/{id}`.
public struct NoteDetail: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    @Default<Defaults.Text> public var kind: String
    public var title: String?
    @Default<Defaults.False> public var titleIsAuto: Bool
    public var capturedAt: String
    @Default<Defaults.Available> public var ingestState: String
    @Default<NoNoteClaims> public var claims: NoteClaimCounts
    @Default<Defaults.List<NoteSegment>> public var segments: [NoteSegment]
    /// The text of a note not yet processed. Not scanned for secrets: for reading only.
    public var unprocessedText: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, title, claims, segments
        case spaceId = "space_id"
        case titleIsAuto = "title_is_auto"
        case capturedAt = "captured_at"
        case ingestState = "ingest_state"
        case unprocessedText = "unprocessed_text"
    }

    public init(
        id: String, spaceId: String, kind: String = noteKindText, title: String? = nil, titleIsAuto: Bool = false,
        capturedAt: String, ingestState: String = "available", claims: NoteClaimCounts = NoteClaimCounts(),
        segments: [NoteSegment] = [], unprocessedText: String? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.kind = kind
        self.title = title
        self.titleIsAuto = titleIsAuto
        self.capturedAt = capturedAt
        self.ingestState = ingestState
        self.claims = claims
        self.segments = segments
        self.unprocessedText = unprocessedText
    }
}
