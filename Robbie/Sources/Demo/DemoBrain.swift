#if DEBUG
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import RobbieKit

/*
 An invented Brain Server held in memory, for screenshots and for trying the screens without a
 server. Every name in it is made up. Not compiled into a release build.
 */

enum DemoIds {
    static let user = "demo-user-ines"
    static let device = "demo-device-phone"
    static let personal = "demo-space-personal"
    static let meridian = "demo-space-meridian"
    static let halcyon = "demo-space-halcyon"
    static let voiceNote = "demo-note-standup"
    static let writtenNote = "demo-note-porto"
    static let mission = "demo-mission-meridian"
}

private func ago(_ hours: Double) -> String {
    ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hours * 3600))
}

final class DemoBrain: @unchecked Sendable {

    private let lock = NSLock()
    private var written: [NoteListItem] = []
    private var writtenTexts: [String: String] = [:]
    private var read: Set<String> = []
    private var revoked: Set<String> = []
    private var deleted: Set<String> = []
    private var preferences = AttentionPreferences(quietFrom: "23:00", quietTo: "07:00", timeZone: TimeZone.current.identifier)

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// The app's whole network in the demo. Nothing leaves the process.
    func respond(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let parts = url.path.split(separator: "/").map(String.init)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var values: [String: String] = [:]
        for item in query { values[item.name] = item.value ?? "" }
        let method = request.httpMethod ?? "GET"
        // A recording cannot be sent here, so one stays waiting on the phone.
        if parts.count >= 2 && parts[1] == "uploads" { throw URLError(.notConnectedToInternet) }
        let body = locked { answer(method, Array(parts.dropFirst()), values, request.httpBody) }
        // The question whether there is a rename route: `-` is no note's id.
        let status = method == "PATCH" && url.path.hasSuffix("/evidence/-") ? 400 : body == nil ? 404 : 200
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badServerResponse)
        }
        return (body ?? Data("{}".utf8), response)
    }

    private func json(_ value: some Encodable) -> Data? { try? JSONEncoder().encode(value) }

    private func answer(_ method: String, _ path: [String], _ query: [String: String], _ body: Data?) -> Data? {
        let spaces = Set((query["space_ids"] ?? "").split(separator: ",").map(String.init))
        func seen(_ spaceId: String) -> Bool { spaces.isEmpty || spaces.contains(spaceId) }
        switch path.first ?? "" {
        case "me": return json(me)
        case "notes":
            if path.count == 2 { return noteDetail(path[1]).flatMap { json($0) } }
            return json(noteList(query, seen))
        case "evidence":
            if path.count == 3 && path[2] == "deletion" {
                return json(DeletionPreview(canDelete: true, claimsDeleted: 2, claimsFlagged: 1, missions: 1))
            }
            if method == "DELETE" && path.count == 2 {
                deleted.insert(path[1])
                return Data("{}".utf8)
            }
            if method == "PATCH" && path.count == 2 {
                let asked = body.flatMap { try? JSONDecoder().decode(NoteName.self, from: $0) }
                return json(NoteName(title: asked?.title))
            }
            return evidence(path)
        case "mission-suggestions": return json(MissionSuggestionList(items: waiting.filter { seen($0.spaceId) }))
        case "missions":
            if path.count == 3 && path[2] == "move" {
                if method == "POST" { return json(MissionMoved(spaceId: DemoIds.halcyon, version: 2)) }
                return json(MissionMovePreview(canMove: true, notesUnlinked: 3, claimsUnlinked: 2))
            }
            if path.count == 3 { return json(MissionTimeline(items: timeline)) }
            if path.count == 2 { return snapshot(path[1]).flatMap { json($0) } }
            return json(MissionList(items: missions.filter { seen($0.spaceId ?? "") }))
        case "open-loops": return json(OpenLoopList(items: loops.filter { seen($0.spaceId) }))
        case "claims":
            if path.last == "review-queue" { return json(ReviewQueue(items: review.filter { seen($0.spaceId) })) }
            return json(Beliefs(items: beliefs.filter { seen($0.spaceId) }))
        case "graph": return json(graph.inSpaces { seen($0) })
        case "search": return search(body)
        case "notifications": return notifications(method, query, body)
        case "attention": return attention(method, body)
        case "devices":
            if method == "DELETE" && path.count == 2 {
                revoked.insert(path[1])
                return Data("{}".utf8)
            }
            return json(DeviceListResponse(items: devices))
        case "entities": return json(EntityList(items: entities.filter { seen($0.spaceId) }))
        case "client-commands": return commands(body)
        default: return nil
        }
    }

    // MARK: Who

    private var me: MeResponse {
        MeResponse(
            user: User(id: DemoIds.user, displayName: "Ines"),
            deviceId: DemoIds.device,
            organizations: [Organization(id: "demo-org", name: "Meridian")],
            spaces: [
                Space(id: DemoIds.personal, name: "Personal", kind: "personal", role: "owner", createdAt: ago(900)),
                Space(id: DemoIds.meridian, name: "Meridian", role: "owner", createdAt: ago(800)),
                Space(id: DemoIds.halcyon, name: "Halcyon", role: "editor", createdAt: ago(700)),
            ]
        )
    }

    // MARK: Notes

    private var notes: [NoteListItem] {
        let fixed = [
            NoteListItem(
                id: DemoIds.voiceNote, spaceId: DemoIds.meridian, kind: "audio", title: "Stand-up with Lucia",
                preview: "Lucia says the Meridian beta moves to the second week of January.",
                capturedAt: ago(1), durationMs: 42_000, missionId: DemoIds.mission,
                claims: NoteClaimCounts(proposed: 2)
            ),
            NoteListItem(
                id: "demo-note-call", spaceId: DemoIds.halcyon, kind: "audio", title: "Call with Mariana", titleIsAuto: true,
                preview: "Mariana prefers the invoices on the first working day.",
                capturedAt: ago(3), ingestState: "parsed", durationMs: 185_000
            ),
            NoteListItem(
                id: DemoIds.writtenNote, spaceId: DemoIds.personal, kind: "text", title: "Porto, in spring",
                preview: "Train on Friday, back on Monday. Ask Ines about the flat.", capturedAt: ago(27)
            ),
            NoteListItem(
                id: "demo-note-pricing", spaceId: DemoIds.meridian, kind: "audio", title: "Pricing thoughts",
                preview: "Keep one plan until there are ten customers.", capturedAt: ago(31), durationMs: 96_000,
                transcriptEditedAt: ago(30), claims: NoteClaimCounts(accepted: 2, inDoubt: 1)
            ),
            NoteListItem(
                id: "demo-note-failed", spaceId: DemoIds.personal, kind: "audio", title: nil,
                capturedAt: ago(52), ingestState: "failed", durationMs: 4_000
            ),
        ]
        return written + fixed
    }

    private func noteList(_ query: [String: String], _ seen: (String) -> Bool) -> NoteList {
        let text = (query["q"] ?? "").lowercased()
        let found = notes.filter { note in
            !deleted.contains(note.id) && seen(note.spaceId)
                && (query["kind"] == nil || note.kind == query["kind"])
                && (text.isEmpty || "\(note.title ?? "") \(note.preview ?? "")".lowercased().contains(text))
        }
        return NoteList(items: found, total: found.count)
    }

    private func noteDetail(_ id: String) -> NoteDetail? {
        guard !deleted.contains(id), let note = notes.first(where: { $0.id == id }) else { return nil }
        let segments: [NoteSegment]
        if let text = writtenTexts[id] {
            segments = [NoteSegment(id: "\(id)-1", ordinal: 1, content: text)]
        } else {
            segments = [
                NoteSegment(id: "\(id)-1", ordinal: 1, content: "Train on Friday, back on Monday.", headingPath: ["Plan"]),
                NoteSegment(id: "\(id)-2", ordinal: 2, content: "Ask Ines about the flat near the river.", headingPath: ["Plan"]),
            ]
        }
        return NoteDetail(
            id: id, spaceId: note.spaceId, title: note.title, capturedAt: note.capturedAt, segments: segments
        )
    }

    private var lines: [TranscriptSegment] {
        [
            TranscriptSegment(id: "demo-line-1", ordinal: 1, content: "Quick stand-up with Lucia about Meridian.", startMs: 0, endMs: 9_000, speaker: "speaker_1"),
            TranscriptSegment(id: "demo-line-2", ordinal: 2, content: "The beta moves to the second week of January.", startMs: 9_000, endMs: 20_000, speaker: "speaker_2"),
            TranscriptSegment(
                id: "demo-line-3", ordinal: 3, content: "Mariana wants the import finished before that.",
                startMs: 20_000, endMs: 31_000, speaker: "speaker_1",
                originalContent: "Mariana wants the report finished before that.", originalSpeaker: "speaker_1", editedAt: ago(1)
            ),
            TranscriptSegment(id: "demo-line-4", ordinal: 4, content: "I will write to Halcyon on Thursday.", startMs: 31_000, endMs: 42_000, speaker: "speaker_1"),
        ]
    }

    private func evidence(_ path: [String]) -> Data? {
        if path.last == "reread-corrected" { return json(RereadCorrectedResult()) }
        if path.count == 2 && path[1] == "audio" {
            let items = notes.filter { $0.kind == "audio" }.map {
                AudioEvidence(
                    id: $0.id, spaceId: $0.spaceId, title: $0.title, ingestState: $0.ingestState,
                    durationMs: $0.durationMs, createdAt: $0.capturedAt
                )
            }
            return json(AudioEvidenceList(items: items))
        }
        guard path.count == 3, !deleted.contains(path[1]), let note = notes.first(where: { $0.id == path[1] })
        else { return nil }
        switch path[2] {
        case "content": return demoWave(seconds: Int((note.durationMs ?? 5_000) / 1000))
        case "missions": return json(noteMissions(note.id))
        case "audio":
            let done = note.ingestState == "available"
            return json(AudioEvidenceDetail(
                id: note.id, spaceId: note.spaceId, title: note.title, titleIsAuto: note.titleIsAuto,
                ingestState: note.ingestState, durationMs: note.durationMs, language: "en",
                transcriptEditedAt: note.transcriptEditedAt, createdAt: note.capturedAt,
                transcript: done ? lines : []
            ))
        default: return nil
        }
    }

    private func noteMissions(_ id: String) -> NoteMissions {
        if id == DemoIds.voiceNote {
            return NoteMissions(evidenceId: id, confirmed: [NoteMission(missionId: DemoIds.mission, title: "Ship the Meridian beta")])
        }
        let suggestion = waiting.first { $0.evidenceId == id }
        return NoteMissions(evidenceId: id, suggested: suggestion?.missions ?? [])
    }

    private var waiting: [WaitingNote] {
        [WaitingNote(
            evidenceId: "demo-note-pricing", spaceId: DemoIds.meridian, title: "Pricing thoughts", kind: "audio",
            createdAt: ago(31), excerpt: "Keep one plan until there are ten customers.",
            missions: [SuggestedMission(
                missionId: DemoIds.mission, title: "Ship the Meridian beta",
                reason: SuggestionReason(kind: "terms", terms: ["beta", "plan"])
            )]
        ), WaitingNote(
            evidenceId: "demo-note-call", spaceId: DemoIds.halcyon, title: "Call with Mariana", kind: "audio",
            createdAt: ago(3), excerpt: "Mariana prefers the invoices on the first working day.",
            missions: [SuggestedMission(
                missionId: "demo-mission-halcyon", title: "Close the Halcyon renewal",
                reason: SuggestionReason(kind: "terms", terms: ["invoices"])
            )]
        )]
    }

    // MARK: Missions

    private var missions: [MissionListItem] {
        [
            MissionListItem(
                id: DemoIds.mission, title: "Ship the Meridian beta", state: "active", spaceId: DemoIds.meridian,
                objective: "Ten people using it every week.", dueAt: ago(-24 * 12), updatedAt: ago(1),
                openLoopCount: 2, claimsInDoubt: 1
            ),
            MissionListItem(
                id: "demo-mission-halcyon", title: "Close the Halcyon renewal", state: "blocked",
                spaceId: DemoIds.halcyon, updatedAt: ago(20), openLoopCount: 1
            ),
            MissionListItem(
                id: "demo-mission-porto", title: "Plan the week in Porto", state: "review",
                spaceId: DemoIds.personal, updatedAt: ago(48)
            ),
            MissionListItem(
                id: "demo-mission-onboarding", title: "Write the Meridian welcome guide", state: "draft",
                spaceId: DemoIds.meridian, objective: "A new person can start without a call.", updatedAt: ago(70),
                openLoopCount: 0
            ),
            MissionListItem(
                id: "demo-mission-flat", title: "Find a flat for the spring", state: "done",
                spaceId: DemoIds.personal, updatedAt: ago(300)
            ),
        ]
    }

    private func snapshot(_ id: String) -> MissionSnapshot? {
        guard let item = missions.first(where: { $0.id == id }) else { return nil }
        let mine = id == DemoIds.mission
        let renewal = id == "demo-mission-halcyon"
        return MissionSnapshot(
            mission: Mission(
                id: id, spaceId: item.spaceId ?? DemoIds.personal, title: item.title, objective: item.objective ?? "",
                definitionOfDone: mine ? "Ten weekly users for a month." : nil, state: item.state,
                stateReason: renewal ? "Waiting for the signed quote." : nil,
                dueAt: item.dueAt, createdAt: ago(400), updatedAt: item.updatedAt
            ),
            version: 3, revision: 3,
            openLoops: loops.filter { $0.missionId == id }.map {
                OpenLoop(
                    id: $0.id, question: $0.question, loopType: $0.loopType, blockedOn: $0.blockedOn, dueAt: $0.dueAt,
                    proposedAnswer: $0.proposal?.answer, proposedAt: $0.proposal?.proposedAt
                )
            },
            recentDecisions: mine
                ? [MissionDecision(id: "demo-decision-1", title: "One plan", statement: "Keep one plan until ten customers.", decidedAt: ago(30))]
                : [],
            verifiedClaims: mine ? [MissionClaim(id: "demo-claim-plan", statement: "Meridian has one plan.")] : [],
            claimsNeedingReview: mine
                ? [MissionClaimInDoubt(id: "demo-claim-date", statement: "The beta is in December.", reason: "A newer note says January.")]
                : [],
            openContradictions: mine
                ? [MissionContradiction(
                    id: "demo-contradiction-1", claimAId: "demo-claim-beta", claimBId: "demo-claim-date",
                    claimAStatement: "The beta starts in January.", claimBStatement: "The beta is in December."
                )]
                : [],
            linkedNotes: mine
                ? [LinkedNote(evidenceId: DemoIds.voiceNote, title: "Stand-up with Lucia", kind: "audio", createdAt: ago(1))]
                : [],
            entities: mine ? [MissionEntity(id: "demo-entity-lucia", name: "Lucia", kind: "person")]
                : renewal ? [MissionEntity(id: "demo-entity-mariana", name: "Mariana", kind: "person")] : []
        )
    }

    private var timeline: [TimelineEntry] {
        [
            TimelineEntry(sequence: 2, eventType: "mission.transitioned", occurredAt: ago(30), payload: .object(["to_state": .string("active")])),
            TimelineEntry(sequence: 1, eventType: "mission.created", occurredAt: ago(400)),
        ]
    }

    private var loops: [OpenLoopListItem] {
        [
            OpenLoopListItem(
                id: "demo-loop-1", spaceId: DemoIds.meridian, missionId: DemoIds.mission,
                missionTitle: "Ship the Meridian beta", question: "Who writes the welcome email?", createdAt: ago(20)
            ),
            OpenLoopListItem(
                id: "demo-loop-2", spaceId: DemoIds.meridian, missionId: DemoIds.mission,
                missionTitle: "Ship the Meridian beta", question: "Is the import ready for large files?",
                proposal: OpenLoopProposal(answer: "Not yet: files over 50 MB fail.", proposedAt: ago(5)), createdAt: ago(40)
            ),
            OpenLoopListItem(
                id: "demo-loop-3", spaceId: DemoIds.halcyon, missionId: "demo-mission-halcyon",
                missionTitle: "Close the Halcyon renewal", question: "Has the signed quote arrived?",
                loopType: "waiting_on", blockedOn: "Mariana", dueAt: ago(24), createdAt: ago(100)
            ),
            OpenLoopListItem(
                id: "demo-loop-4", spaceId: DemoIds.personal, question: "Which day does the train leave?",
                createdAt: ago(27)
            ),
        ]
    }

    // MARK: Claims

    private var review: [ReviewClaim] {
        [
            ReviewClaim(
                id: "demo-claim-voice", spaceId: DemoIds.meridian, missionId: DemoIds.mission,
                statement: "speaker_2 will write to Halcyon on Thursday.", claimType: "fact",
                sourceType: "audio", createdAt: ago(1), supportCount: 1, version: 1, evidenceId: DemoIds.voiceNote
            ),
            ReviewClaim(
                id: "demo-claim-beta", spaceId: DemoIds.meridian, missionId: DemoIds.mission,
                statement: "The Meridian beta starts in the second week of January.", claimType: "fact",
                sourceType: "audio", createdAt: ago(1), supportCount: 1, version: 1
            ),
            ReviewClaim(
                id: "demo-claim-invoice", spaceId: DemoIds.halcyon,
                statement: "Mariana prefers invoices on the first working day.", claimType: "preference",
                sourceType: "audio", createdAt: ago(3), supportCount: 1, version: 1
            ),
            ReviewClaim(
                id: "demo-claim-date", spaceId: DemoIds.meridian, missionId: DemoIds.mission,
                statement: "The beta is in December.", claimType: "fact", reviewState: "accepted",
                needsReviewReason: "A newer note says January.", needsReviewSince: ago(1), createdAt: ago(200),
                supportCount: 1, version: 2
            ),
            ReviewClaim(
                id: "demo-claim-invoice-new", spaceId: DemoIds.halcyon,
                statement: "Halcyon pays invoices within thirty days.", claimType: "fact",
                sourceType: "model", modelId: "demo-model", createdAt: ago(2), supportCount: 1, version: 1,
                correctionOf: ClaimRef(claimId: "demo-claim-terms", statement: "Halcyon pays invoices within sixty days.")
            ),
            ReviewClaim(
                id: "demo-claim-train", spaceId: DemoIds.personal, statement: "The train to Porto leaves on Friday.",
                claimType: "fact", sourceType: "user", createdAt: ago(26), supportCount: 0, version: 1
            ),
            ReviewClaim(
                id: "demo-claim-import", spaceId: DemoIds.meridian, statement: "The report must be finished first.",
                claimType: "fact", reviewState: "accepted", needsReviewReason: "The note it came from was corrected.",
                needsReviewSince: ago(1), createdAt: ago(100), supportCount: 1, version: 2, sourceCorrected: true
            ),
        ]
    }

    private var beliefs: [Belief] {
        [
            Belief(id: "demo-claim-plan", spaceId: DemoIds.meridian, missionId: DemoIds.mission, statement: "Meridian has one plan.", claimType: "fact", acceptedAt: ago(30)),
            Belief(id: "demo-claim-porto", spaceId: DemoIds.personal, statement: "The trip to Porto starts on a Friday.", claimType: "fact", acceptedAt: ago(26)),
            Belief(id: "demo-claim-terms", spaceId: DemoIds.halcyon, statement: "Halcyon pays invoices within sixty days.", claimType: "fact", acceptedAt: ago(90)),
        ]
    }

    private var entities: [EntitySummary] {
        [
            EntitySummary(id: "demo-entity-lucia", spaceId: DemoIds.meridian, name: "Lucia", kind: "person"),
            EntitySummary(id: "demo-entity-meridian", spaceId: DemoIds.meridian, name: "Meridian", kind: "project"),
            EntitySummary(id: "demo-entity-mariana", spaceId: DemoIds.halcyon, name: "Mariana", kind: "person"),
            EntitySummary(id: "demo-entity-halcyon", spaceId: DemoIds.halcyon, name: "Halcyon", kind: "organization"),
            EntitySummary(id: "demo-entity-porto", spaceId: DemoIds.personal, name: "Porto", kind: "place"),
        ]
    }

    private var graph: BeliefGraph {
        var nodes = entities.map { GraphNode(id: $0.id, kind: "entity", label: $0.name, spaceId: $0.spaceId, detail: $0.kind) }
        nodes += [
            GraphNode(id: DemoIds.mission, kind: "mission", label: "Ship the Meridian beta", spaceId: DemoIds.meridian, detail: "active"),
            GraphNode(id: DemoIds.voiceNote, kind: "evidence", label: "Stand-up with Lucia", spaceId: DemoIds.meridian, detail: "audio", at: ago(1)),
            GraphNode(id: DemoIds.writtenNote, kind: "evidence", label: "Porto, in spring", spaceId: DemoIds.personal, detail: "text", at: ago(27)),
            GraphNode(id: "demo-claim-beta", kind: "claim", label: "The beta starts in January.", spaceId: DemoIds.meridian, detail: "fact", reviewState: "proposed"),
            GraphNode(id: "demo-claim-plan", kind: "claim", label: "Meridian has one plan.", spaceId: DemoIds.meridian, detail: "fact", reviewState: "accepted"),
            GraphNode(id: "demo-claim-date", kind: "claim", label: "The beta is in December.", spaceId: DemoIds.meridian, detail: "fact", reviewState: "accepted", needsReview: true),
            GraphNode(id: "demo-claim-porto", kind: "claim", label: "Porto starts on a Friday.", spaceId: DemoIds.personal, detail: "fact", reviewState: "accepted"),
            GraphNode(id: "demo-claim-invoice", kind: "claim", label: "Invoices on the first working day.", spaceId: DemoIds.halcyon, detail: "preference", reviewState: "proposed"),
            GraphNode(id: "demo-claim-train", kind: "claim", label: "The train leaves on Friday.", spaceId: DemoIds.personal, detail: "fact", reviewState: "proposed"),
            GraphNode(id: "demo-claim-terms", kind: "claim", label: "Halcyon pays within sixty days.", spaceId: DemoIds.halcyon, detail: "fact", reviewState: "accepted"),
        ]
        let edges = [
            GraphEdge(source: "demo-claim-train", target: "demo-entity-porto", kind: "mentions"),
            GraphEdge(source: "demo-claim-terms", target: "demo-entity-halcyon", kind: "mentions"),
            GraphEdge(source: "demo-claim-terms", target: "demo-claim-invoice", kind: "contradicts"),
            GraphEdge(source: DemoIds.voiceNote, target: "demo-claim-beta", kind: "supports"),
            GraphEdge(source: DemoIds.writtenNote, target: "demo-claim-porto", kind: "supports"),
            GraphEdge(source: "demo-claim-beta", target: "demo-claim-date", kind: "contradicts"),
            GraphEdge(source: "demo-claim-beta", target: DemoIds.mission, kind: "in_mission"),
            GraphEdge(source: "demo-claim-plan", target: DemoIds.mission, kind: "in_mission"),
            GraphEdge(source: "demo-claim-beta", target: "demo-entity-meridian", kind: "mentions"),
            GraphEdge(source: DemoIds.voiceNote, target: "demo-entity-lucia", kind: "mentions"),
            GraphEdge(source: "demo-claim-invoice", target: "demo-entity-mariana", kind: "mentions"),
            GraphEdge(source: "demo-entity-mariana", target: "demo-entity-halcyon", kind: "depends_on"),
            GraphEdge(source: "demo-claim-porto", target: "demo-entity-porto", kind: "mentions"),
        ]
        // Enough around the beta that some of it starts out of sight.
        let details = (1...16).map { number in
            GraphNode(
                id: "demo-claim-check-\(number)", kind: "claim", label: "Beta checklist item \(number) is done.",
                spaceId: DemoIds.meridian, detail: "fact",
                reviewState: number == 16 ? "retracted" : "accepted"
            )
        }
        let around = details.map { GraphEdge(source: $0.id, target: "demo-entity-meridian", kind: "mentions") }
        return BeliefGraph(nodes: nodes + details, edges: edges + around)
    }

    // MARK: Search, inbox, settings

    private func search(_ body: Data?) -> Data? {
        let fields = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let text = (fields?["query"] as? String ?? "").lowercased()
        let hits = notes.filter { "\($0.title ?? "") \($0.preview ?? "")".lowercased().contains(text) }.map {
            SearchHit(
                evidenceId: $0.id, spaceId: $0.spaceId, title: $0.title, score: 0.8,
                citations: [SearchCitation(segmentId: "\($0.id)-1", evidenceId: $0.id, snippet: $0.preview ?? "")],
                createdAt: $0.capturedAt, sourceType: $0.kind
            )
        }
        return json(SearchResponse(hits: hits))
    }

    private var allNotifications: [BrainNotification] {
        func stamp(_ id: String) -> String? { read.contains(id) ? ago(0) : nil }
        return [
            BrainNotification(
                id: "demo-news-1", spaceId: DemoIds.meridian, kind: "transcript.ready", title: "Transcript ready",
                body: "Stand-up with Lucia", subjectType: "evidence", subjectId: DemoIds.voiceNote,
                interrupt: false, createdAt: ago(1), readAt: stamp("demo-news-1")
            ),
            BrainNotification(
                id: "demo-news-2", spaceId: DemoIds.halcyon, kind: "mission.blocked", title: "A mission is blocked",
                body: "Close the Halcyon renewal", subjectType: "mission", subjectId: "demo-mission-halcyon",
                interrupt: false, createdAt: ago(20), readAt: stamp("demo-news-2")
            ),
            BrainNotification(
                id: "demo-news-3", spaceId: DemoIds.personal, kind: "claim.proposed", priority: "high",
                title: "A claim is waiting for you", body: "The train to Porto leaves on Friday.",
                subjectType: "claim", subjectId: "demo-claim-train",
                interrupt: false, interruptReason: "quiet_hours", createdAt: ago(26), readAt: stamp("demo-news-3")
            ),
        ]
    }

    private func notifications(_ method: String, _ query: [String: String], _ body: Data?) -> Data? {
        if method == "POST" {
            let fields = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let ids = fields?["ids"] as? [String] ?? allNotifications.map(\.id)
            read.formUnion(ids)
            return json(MarkNotificationsReadResult(marked: ids.count, unreadCount: unread))
        }
        let items = query["undelivered"] == nil ? allNotifications : []
        return json(NotificationList(items: items, unreadCount: unread))
    }

    private var unread: Int { allNotifications.filter { $0.readAt == nil }.count }

    private func attention(_ method: String, _ body: Data?) -> Data? {
        if method == "PUT", let body, let next = try? JSONDecoder().decode(AttentionPreferences.self, from: body) {
            preferences = next
        }
        return json(preferences)
    }

    private var devices: [DeviceSummary] {
        func gone(_ id: String) -> String? { revoked.contains(id) ? ago(0) : nil }
        return [
            DeviceSummary(id: DemoIds.device, name: "iPhone of Ines", platform: "mobile", lastSeenAt: ago(0), current: true),
            DeviceSummary(id: "demo-device-old", name: "Old phone", platform: "mobile", lastSeenAt: ago(70), revokedAt: gone("demo-device-old")),
        ]
    }

    // MARK: Writing

    /// Accepts every queued decision; a written note also appears in the list.
    private func commands(_ body: Data?) -> Data? {
        guard let body, let batch = try? JSONDecoder().decode(ClientCommandBatch.self, from: body) else { return nil }
        let results = batch.commands.map { command -> BatchedCommandResult in
            var result: JSONValue?
            if command.commandType == "capture.create" {
                let id = "demo-written-\(written.count + 1)"
                var fields: [String: JSONValue] = [:]
                if case .object(let payload) = command.payload { fields = payload }
                let text = fields["text"]?.content ?? ""
                let title = fields["title"]?.content
                writtenTexts[id] = text
                written.insert(NoteListItem(
                    id: id, spaceId: command.spaceId, kind: "text", title: title ?? String(text.prefix(40)),
                    titleIsAuto: title == nil, preview: String(text.prefix(120)), capturedAt: ago(0)
                ), at: 0)
                result = .object(["evidence_id": .string(id)])
            }
            return BatchedCommandResult(clientCommandId: command.clientCommandId, status: "accepted", result: result)
        }
        return json(ClientCommandBatchResult(results: results, accepted: results.count))
    }
}

/// A quiet tone as a WAV file, so that playback has something to play.
func demoWave(seconds: Int) -> Data {
    let rate = 8_000
    let samples = rate * max(seconds, 1)
    var data = Data()
    func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
    func u32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) } }
    func u16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
    text("RIFF"); u32(36 + samples * 2); text("WAVE")
    text("fmt "); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
    text("data"); u32(samples * 2)
    for i in 0..<samples {
        let value = Int16(600 * sin(Double(i) * 2 * Double.pi * 220 / Double(rate)))
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    return data
}
#endif
