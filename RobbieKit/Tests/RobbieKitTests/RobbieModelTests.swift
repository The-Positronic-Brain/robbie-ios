import XCTest
@testable import RobbieKit

private let spacesBody = """
    {"user":{"id":"ines","display_name":"Ines"},"device_id":"device-1","organizations":[],
     "spaces":[{"id":"ines-private","name":"Ines","kind":"personal","role":"owner"}]}
    """

private final class Hooks: PlatformHooks, @unchecked Sendable {
    let calls = Box<[String]>([])
    func post(_ notification: NotificationPresentation) async -> Bool { note("post \(notification.id)"); return true }
    func cancelAllNotifications() {}
    func deletePlaybackFiles() {}
    func deletePlaybackFile(evidenceId: String) {}
    func scheduleUpload() { note("upload") }
    func scheduleInboxPoll() { note("poll") }
    func cancelInboxPoll() { note("no poll") }
    private func note(_ text: String) { calls.change { $0.append(text) } }
}

/// The whole of it wired together against a server that answers from a table.
@MainActor
final class RobbieModelTests: XCTestCase {

    private let server = FakeBrain()
    private let hooks = Hooks()
    private let sessions = InMemorySessionStore()
    private var directory: URL!

    override func setUp() async throws {
        directory = temporaryDirectory(self)
        answering()
    }

    /// `revoked` refuses the device; `offline` fails everything but what pairs.
    private func answering(revoked: Bool = false, offline: Bool = false) {
        server.handler.value = { request in
            let session = #"{"device_id":"device-1","organization_id":"org-1","access_token":"t1","expires_in":3600}"#
            switch request.path {
            case "/v1/devices/enroll": return (201, session)
            case "/v1/devices/challenges":
                return revoked ? (401, #"{"title":"Unauthorized","status":401}"#) : (200, #"{"nonce":"n","expires_in":60}"#)
            case "/v1/devices/tokens": return (200, session)
            default: break
            }
            if offline { throw URLError(.notConnectedToInternet) }
            if revoked { return (401, #"{"title":"Unauthorized","status":401}"#) }
            if request.method == "PATCH" { return (404, "{}") }
            if request.path == "/v1/me" { return (200, spacesBody) }
            return (200, #"{"items":[]}"#)
        }
    }

    private func core(key: any SigningKey = InMemorySigningKey()) -> AppCore {
        AppCore(directory: directory, sessions: sessions, key: key, hooks: hooks, transport: server.transport)
    }

    private func paired() async -> RobbieModel {
        let model = RobbieModel(core: core())
        await model.start()
        model.pair(baseUrl: "https://brain.example/", code: "code", deviceName: "")
        await model.settle()
        return model
    }

    func testPairingSignsInAsADeviceAndReadsWhatItMayUse() async throws {
        let model = await paired()
        XCTAssertTrue(model.paired)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.spaces.map(\.id), ["ines-private"])
        let enroll = try XCTUnwrap(server.requests("/v1/devices/enroll").first)
        XCTAssertEqual(try JSONDecoder().decode(EnrollDeviceBody.self, from: enroll.body).name, "Phone")
        let me = try XCTUnwrap(server.requests("/v1/me").first)
        XCTAssertEqual(me.headers.first { $0.key.lowercased() == "authorization" }?.value, "Bearer t1")
        XCTAssertEqual(me.headers.first { $0.key.lowercased() == "x-robbie-organization" }?.value, "org-1")
        XCTAssertTrue(hooks.calls.value.contains("poll"))
    }

    func testAFailedPairingSaysWhyAndStaysOnThePairingScreen() async {
        server.handler.value = { _ in (401, #"{"title":"Unauthorized","status":401,"detail":"That code has expired."}"#) }
        let model = RobbieModel(core: core())
        model.pair(baseUrl: "https://brain.example", code: "old", deviceName: "Phone")
        await model.settle()
        XCTAssertFalse(model.paired)
        XCTAssertNil(sessions.load())
        XCTAssertNotNil(model.error)
    }

    func testAClientNeverSendsAnotherPairingsTokenToItsServer() async throws {
        let core = core()
        sessions.saveToken(CachedToken(value: "first", expiresAtEpochMs: .max))
        sessions.save(PairedSession(baseUrl: "https://one.example", organizationId: "org-1", deviceId: "d1"))
        let client = try XCTUnwrap(core.client())

        // Paired with another server, seen before anyone said the pairing had ended.
        sessions.save(PairedSession(baseUrl: "https://two.example", organizationId: "org-2", deviceId: "d2"))
        sessions.saveToken(CachedToken(value: "second", expiresAtEpochMs: .max))
        do {
            _ = try await client.me()
            XCTFail("the old client still works")
        } catch {}
        XCTAssertTrue(server.seen.value.isEmpty)
    }

    func testForgettingAPreviousPairingEndsIt() async {
        let core = core()
        let before = core.pairing
        await core.forgetPreviousPairing()
        XCTAssertFalse(core.holds(before))
    }

    func testASecondPairingAskedDuringTheFirstIsIgnored() async {
        let model = RobbieModel(core: core())
        model.pair(baseUrl: "https://brain.example", code: "one", deviceName: "Phone")
        model.pair(baseUrl: "https://brain.example", code: "two", deviceName: "Phone")
        await model.settle()
        XCTAssertEqual(server.requests("/v1/devices/enroll").count, 1)
        XCTAssertTrue(model.paired)
        XCTAssertFalse(model.loading)
    }

    func testAnExpiredTokenIsRenewedByChallengeOnce() async {
        _ = await paired()
        sessions.clearToken()
        answering()
        _ = await core().uploadPass()
        XCTAssertEqual(server.requests("/v1/devices/challenges").count, 1)
    }

    func testASecondNamingWhileTheFirstWaitsLosesNeither() async throws {
        let core = core()
        let model = RobbieModel(core: core)
        await model.start()
        model.pair(baseUrl: "https://brain.example/", code: "code", deviceName: "")
        await model.settle()
        let note = #"""
            {"id":"n1","space_id":"ines-private","ingest_state":"available","created_at":"2026-01-01T00:00:00Z",
             "transcript":[{"id":"a","ordinal":1,"content":"one","speaker":"speaker_1"},
                           {"id":"b","ordinal":2,"content":"two","speaker":"speaker_2"}]}
            """#
        server.handler.value = { request in
            if request.path == "/v1/evidence/n1/audio" { return (200, note) }
            if request.path == "/v1/me" { return (200, spacesBody) }
            if request.method == "POST" { throw URLError(.notConnectedToInternet) }
            return (200, #"{"items":[]}"#)
        }
        model.open("n1")
        await model.settle()
        let results = Box<[String?]>([])
        for names in [["speaker_1": "Ines"], ["speaker_2": "Lucia"]] {
            model.saveVoiceNames("n1", names: names) { failure in results.change { $0.append(failure) } }
            await model.settle()
        }
        XCTAssertEqual(results.value, [nil, nil])
        let waiting = await core.commands.pending()
        XCTAssertEqual(waiting.map(\.commandType), ["transcript.correct", "transcript.correct"])
        XCTAssertEqual(model.open?.transcript.map(\.speaker), ["Ines", "Lucia"])

        // Opened again from a server that has neither yet.
        model.closeDetail()
        model.open("n1")
        await model.settle()
        XCTAssertEqual(model.open?.transcript.map(\.speaker), ["Ines", "Lucia"])
    }

    func testANoteWrittenOfflineWaitsAndIsSentLater() async {
        let model = await paired()
        answering(offline: true)
        let result = Box<String?>("unset")
        model.writeNote(title: "Train", text: "Written offline", onResult: { result.value = $0 })
        await model.settle()
        XCTAssertNil(result.value)
        XCTAssertEqual(model.queuedCommands.map(\.spaceId), ["ines-private"])
        XCTAssertEqual(model.unsentItems, Unsent(waiting: 1, refused: 0))
        let pending = await model.core.commands.pending()
        XCTAssertEqual(pending.count, 1)
    }

    func testARevokedPhoneGoesBackToPairingAndKeepsWhatWasNotSent() async throws {
        let model = await paired()
        answering(offline: true)
        model.writeNote(title: "", text: "Not sent yet", onResult: { _ in })
        await model.settle()
        let audio = model.core.newRecordingFile()
        try Data([1, 2, 3]).write(to: audio)
        try await model.core.outbox.insert(OutboxNote(
            id: "n1", fileName: audio.lastPathComponent, mediaType: "audio/mp4", byteSize: 3, contentHash: "h",
            durationMs: 1, spaceId: "ines-private", recordedAtEpochMs: 1, accountId: "ines"
        ))

        answering(revoked: true)
        model.refresh(userInitiated: true)
        await model.settle()

        XCTAssertNil(sessions.load())
        XCTAssertFalse(model.paired)
        XCTAssertEqual(model.error, AppCore.revokedNotice)
        let rows = await model.core.outbox.all()
        XCTAssertEqual(rows.map(\.state), [.pending])
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.path))
        let commands = await model.core.commands.pending()
        XCTAssertEqual(commands.count, 1)
        // The next launch still says why.
        XCTAssertEqual(RobbieModel(core: core()).error, AppCore.revokedNotice)
    }

    func testAFirstRunForgetsAPairingLeftInTheKeychain() {
        let left = InMemorySessionStore(session: PairedSession(baseUrl: "https://a", organizationId: "o", deviceId: "d"))
        _ = AppCore(directory: directory, sessions: left, key: InMemorySigningKey())
        XCTAssertNil(left.load())
    }

    func testTheFirstIosAppsRecordingsSurviveAndAreSentAfterPairing() async throws {
        let recordings = directory.appendingPathComponent("recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: recordings.appendingPathComponent("old.m4a"))
        try Data("""
            [{"id":"old","fileName":"old.m4a","mediaType":"audio/mp4","byteSize":3,"contentHash":"h","durationMs":1,
              "spaceId":"ines-private","diarize":false,"recordedAt":"2026-01-02T03:04:05Z","sentBytes":0,
              "state":"pending","attempts":0}]
            """.utf8).write(to: recordings.appendingPathComponent("outbox.json"))
        let model = await paired()
        let rows = await model.core.outbox.all()
        XCTAssertEqual(rows.map(\.id), ["old"])
        XCTAssertEqual(rows.first?.accountId, "ines")
        XCTAssertEqual(model.queued.map(\.id), ["old"])
    }

    /// A server with the move route, two organizations to write in, and the given answer to a move.
    private func moving(
        _ answer: (Int, String) = (200, #"{"mission_id":"m1","space_id":"porto","version":4}"#)
    ) {
        let spaces = #"{"user":{"id":"ines","display_name":"Ines"},"device_id":"device-1","organizations":[],"#
            + #""spaces":[{"id":"ines-private","name":"Ines","kind":"personal","role":"owner"},"#
            + #"{"id":"porto","name":"Porto","kind":"project","role":"editor"}]}"#
        server.handler.value = { request in
            let session = #"{"device_id":"device-1","organization_id":"org-1","access_token":"t1","expires_in":3600}"#
            switch (request.method, request.path) {
            case (_, "/v1/devices/enroll"), (_, "/v1/devices/tokens"): return (200, session)
            case (_, "/v1/devices/challenges"): return (200, #"{"nonce":"n","expires_in":60}"#)
            case (_, "/v1/me"): return (200, spaces)
            case ("GET", "/v1/missions/m1/move"):
                return (200, request.query.isEmpty ? #"{"can_move":true}"# : #"{"can_move":true,"notes_unlinked":2}"#)
            case ("POST", "/v1/missions/m1/move"): return answer
            case ("POST", "/v1/client-commands/batch"): return (503, "{}")
            default: return (200, #"{"items":[]}"#)
            }
        }
    }

    private func chosen(_ model: RobbieModel) async {
        model.loadMovable("m1")
        await model.settle()
        model.askMoveMission("m1", from: "ines-private")
        model.chooseMoveTarget("porto")
        await model.settle()
    }

    private var moves: [FakeBrain.Seen] { server.requests("/v1/missions/m1/move").filter { $0.method == "POST" } }

    func testAServerWithoutMovingOffersNone() async {
        let model = await paired()
        server.handler.value = { _ in (404, #"{"message":"Route GET:/v1/missions/m1/move not found"}"#) }
        model.loadMovable("m1")
        await model.settle()
        XCTAssertFalse(model.mayMove("m1", from: "ines-private"))
    }

    func testAMissionIsMovedAfterSayingWhatStaysBehind() async throws {
        moving()
        let model = await paired()
        await chosen(model)
        XCTAssertTrue(model.mayMove("m1", from: "ines-private"))
        XCTAssertEqual(model.moving?.preview?.notesUnlinked, 2)
        model.confirmMoveMission()
        await model.settle()
        XCTAssertNil(model.moving)
        XCTAssertEqual(model.message, "Moved to Porto.")
        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(moves.first).body)
        XCTAssertEqual(body["to_space_id"]?.content, "porto")
    }

    func testARefusedMoveStaysAndSaysWhy() async {
        moving((403, #"{"title":"Forbidden","status":403}"#))
        let model = await paired()
        await chosen(model)
        model.confirmMoveMission()
        await model.settle()
        XCTAssertEqual(model.moving?.problem, "You may not move this mission there.")
        XCTAssertEqual(model.moving?.busy, false)
    }

    func testAMoveWaitsForWhatIsStillOnThePhone() async throws {
        moving()
        let core = core()
        let model = RobbieModel(core: core)
        model.pair(baseUrl: "https://brain.example/", code: "code", deviceName: "")
        await model.settle()
        try await core.commands.insert(
            textCaptureCommand(spaceId: "ines-private", text: "Lucia", title: nil, missionId: "m1").owned(by: "ines")
        )
        await chosen(model)
        model.confirmMoveMission()
        await model.settle()
        XCTAssertEqual(model.moving?.problem, heldWords(1))
        XCTAssertTrue(moves.isEmpty)
    }

    /// A server with the rename route, answering it as given.
    private func renaming(_ answer: (Int, String) = (200, #"{"title":"Gate","title_is_auto":false}"#)) {
        let note = #"{"id":"ev-1","space_id":"ines-private","kind":"text","title":"Old","title_is_auto":true,"#
            + #""captured_at":"2026-01-01T10:00:00.000Z","ingest_state":"parsed"}"#
        server.handler.value = { request in
            let session = #"{"device_id":"device-1","organization_id":"org-1","access_token":"t1","expires_in":3600}"#
            switch (request.method, request.path) {
            case (_, "/v1/devices/enroll"), (_, "/v1/devices/tokens"): return (200, session)
            case (_, "/v1/devices/challenges"): return (200, #"{"nonce":"n","expires_in":60}"#)
            case (_, "/v1/me"): return (200, spacesBody)
            case ("PATCH", "/v1/evidence/-"): return (400, #"{"title":"Validation Failed","status":400}"#)
            case ("PATCH", "/v1/evidence/ev-1"): return answer
            case ("GET", "/v1/notes"): return (200, #"{"items":[\#(note)],"total":1}"#)
            default: return (200, #"{"items":[]}"#)
            }
        }
    }

    private func patched() throws -> JSONValue {
        let request = try XCTUnwrap(server.requests("/v1/evidence/ev-1").last { $0.method == "PATCH" })
        return try JSONDecoder().decode(JSONValue.self, from: request.body)
    }

    func testAServerWithoutRenamingOffersNone() async {
        let model = await paired()
        model.loadRenameRoute()
        await model.settle()
        XCTAssertFalse(model.canRename)
        XCTAssertFalse(model.mayRename(spaceId: "ines-private"))
    }

    func testANoteIsRenamedOnTheServerAndOnTheScreen() async throws {
        renaming()
        let model = await paired()
        model.loadRenameRoute()
        await model.settle()
        XCTAssertTrue(model.mayRename(spaceId: "ines-private"))
        XCTAssertFalse(model.mayRename(spaceId: "somebody-elses"))
        model.askRename("ev-1", title: "Old", auto: true)
        XCTAssertEqual(model.renaming?.current, "Old")
        model.saveName("  Gate ")
        await model.settle()
        XCTAssertNil(model.renaming)
        XCTAssertEqual(try patched(), .object(["title": .string("Gate")]))
    }

    func testAnEmptiedNameAsksForTheAutomaticOne() async throws {
        renaming((200, #"{"title":null,"title_is_auto":false}"#))
        let model = await paired()
        model.askRename("ev-1", title: "Gate", auto: false)
        model.saveName("")
        await model.settle()
        XCTAssertEqual(try patched(), .object(["title": .null]))
    }

    func testAnUnchangedNameIsNotSent() async {
        renaming()
        let model = await paired()
        model.askRename("ev-1", title: "Old", auto: true)
        model.saveName("Old")
        await model.settle()
        XCTAssertNil(model.renaming)
        XCTAssertTrue(server.requests("/v1/evidence/ev-1").isEmpty)
    }

    func testAFailedRenameKeepsTheDialogAndSaysWhy() async {
        renaming((403, #"{"title":"Forbidden","status":403}"#))
        let model = await paired()
        model.askRename("ev-1", title: "Old", auto: false)
        model.saveName("Gate")
        await model.settle()
        XCTAssertEqual(model.renaming?.problem, "You may read this note but not rename it.")
        XCTAssertEqual(model.renaming?.busy, false)
        model.cancelRenaming()
        XCTAssertNil(model.renaming)
    }

    func testAWrittenNoteStillOnThePhoneIsRenamedThere() async throws {
        let core = core()
        let model = RobbieModel(core: core)
        model.pair(baseUrl: "https://brain.example/", code: "code", deviceName: "")
        await model.settle()
        answering(offline: true)
        let note = textCaptureCommand(spaceId: "ines-private", text: "The gate is shut.", title: nil)
        try await core.commands.insert(note.owned(by: "ines"))
        model.askRenameWritten(note.id)
        await model.settle()
        XCTAssertEqual(model.renaming?.target, .written(note.id))
        XCTAssertNil(model.renaming?.severalVoices)
        model.saveName("Gate")
        await model.settle()
        XCTAssertNil(model.renaming)
        let row = await core.commands.all().first
        XCTAssertEqual(row?.payload["title"]?.content, "Gate")
    }

    func testARecordingStillOnThePhoneTakesANewNameAndVoices() async throws {
        let core = core()
        let model = RobbieModel(core: core)
        try await core.outbox.insert(OutboxNote(
            id: "n1", fileName: "n1.m4a", mediaType: "audio/mp4", byteSize: 4, contentHash: "h", durationMs: 10,
            spaceId: "ines-private", recordedAtEpochMs: 1
        ))
        model.askRenameRecording("n1")
        await model.settle()
        XCTAssertEqual(model.renaming?.severalVoices, false)
        model.saveName("", severalVoices: true)
        await model.settle()
        XCTAssertNil(model.renaming)
        let row = await core.outbox.all().first
        XCTAssertEqual(row?.diarize, true)
        XCTAssertNil(row?.title)
    }

    /// A written note on the home list, with the given answers about deleting it.
    private func serving(preview: (Int, String), delete: (Int, String) = (200, "{}")) {
        let gone = Box(false)
        server.handler.value = { request in
            let session = #"{"device_id":"device-1","organization_id":"org-1","access_token":"t1","expires_in":3600}"#
            let note = #"{"id":"ev-1","space_id":"ines-private","kind":"text","captured_at":"2026-01-01T00:00:00Z"}"#
            switch (request.method, request.path) {
            case (_, "/v1/devices/enroll"), (_, "/v1/devices/tokens"): return (200, session)
            case (_, "/v1/devices/challenges"): return (200, #"{"nonce":"n","expires_in":60}"#)
            case (_, "/v1/me"): return (200, spacesBody)
            case (_, "/v1/notes"):
                return (200, gone.value ? #"{"items":[],"total":0}"# : #"{"items":[\#(note)],"total":1}"#)
            case ("GET", "/v1/evidence/ev-1/deletion"): return preview
            case ("DELETE", "/v1/evidence/ev-1"):
                if delete.0 < 300 { gone.value = true }
                return delete
            default: return (200, #"{"items":[]}"#)
            }
        }
    }

    func testAServerWithoutDeletionOffersNone() async {
        serving(preview: (404, "{}"))
        let model = await paired()
        model.loadDeletion("ev-1")
        await model.settle()
        XCTAssertFalse(model.mayDelete("ev-1"))
    }

    func testDeletingANoteTakesItOffThePhone() async {
        serving(preview: (200, #"{"can_delete":true,"claims_deleted":2}"#))
        let model = await paired()
        XCTAssertEqual(model.notes.map(\.id), ["ev-1"])
        model.askDelete("ev-1", kind: noteKindText, spaceId: "ines-private", routeId: "ev-1")
        await model.settle()
        XCTAssertEqual(model.deletion?.preview?.claimsDeleted, 2)
        model.confirmDeletion()
        await model.settle()
        XCTAssertNil(model.deletion)
        XCTAssertEqual(model.deleted, ["ev-1"])
        XCTAssertEqual(model.message, "Note deleted")
        XCTAssertTrue(model.notes.isEmpty)
        XCTAssertEqual(server.requests("/v1/evidence/ev-1").map(\.method), ["DELETE"])
    }

    func testARefusedDeletionKeepsTheNoteAndSaysWhy() async {
        serving(preview: (200, #"{"can_delete":true}"#), delete: (403, #"{"title":"Forbidden","status":403}"#))
        let model = await paired()
        model.askDelete("ev-1", kind: noteKindText, spaceId: "ines-private", routeId: "ev-1")
        await model.settle()
        model.confirmDeletion()
        await model.settle()
        XCTAssertEqual(model.deletion?.error, "You may read this note but not delete it.")
        XCTAssertEqual(model.deletion?.busy, false)
        XCTAssertEqual(model.notes.map(\.id), ["ev-1"])
    }


    func testAMissionMadeOnTheFormGoesWhereTheFormSaysAndMovesNothingElse() async throws {
        server.handler.value = { request in
            let session = #"{"device_id":"device-1","organization_id":"org-1","access_token":"t1","expires_in":3600}"#
            let spaces = """
                {"user":{"id":"ines","display_name":"Ines"},"device_id":"device-1","organizations":[],
                 "spaces":[{"id":"ines-private","name":"Ines","kind":"personal","role":"owner"},
                           {"id":"meridian","name":"Meridian","kind":"project","role":"owner"}]}
                """
            switch request.path {
            case "/v1/devices/enroll", "/v1/devices/tokens": return (200, session)
            case "/v1/devices/challenges": return (200, #"{"nonce":"n","expires_in":60}"#)
            case "/v1/me": return (200, spaces)
            case "/v1/client-commands/batch":
                let batch = try JSONDecoder().decode(ClientCommandBatch.self, from: request.body)
                let results = batch.commands
                    .map { #"{"client_command_id":"\#($0.clientCommandId)","status":"accepted"}"# }
                return (200, #"{"results":[\#(results.joined(separator: ","))]}"#)
            default: return (200, #"{"items":[]}"#)
            }
        }
        let model = await paired()
        model.chooseDestination("ines-private")
        model.createMission(
            title: "Lease", objective: "Sign it", definitionOfDone: "", start: false, spaceId: "meridian"
        ) {}
        await model.settle()
        XCTAssertEqual(model.message, "Mission created in Meridian.")
        XCTAssertEqual(model.destination?.id, "ines-private")
        let sent = try XCTUnwrap(server.requests("/v1/client-commands/batch").first)
        let batch = try JSONDecoder().decode(ClientCommandBatch.self, from: sent.body)
        XCTAssertEqual(batch.commands.map(\.spaceId), ["meridian"])

        model.createMission(
            title: "Lease", objective: "Sign it", definitionOfDone: "", start: false, spaceId: "somebody-elses"
        ) { XCTFail("queued for a space that cannot be written to") }
        await model.settle()
        XCTAssertNotNil(model.error)
        XCTAssertEqual(server.requests("/v1/client-commands/batch").count, 1)
    }

}
