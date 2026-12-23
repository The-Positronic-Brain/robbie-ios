import Foundation
import Observation

/* The phone's screen state and every action a screen can take: Android's `NotesViewModel`. */

private let resumeRefreshMs: Int64 = 60_000
private let searchDebounceMs: UInt64 = 300
private let verifyOpenedMs: Int64 = 60 * 60_000
private let cannotWriteMission = "You can no longer write to this mission's organization."
private let nowhereToWrite = "You can only read, so there is nowhere to save this."
private let unreachable = "Could not reach the Brain Server."
private let savedChooseWhere = "Saved on this phone. Choose where to save it so it can be sent."
private let savedForLater = "Saved on this phone. It will reach the brain when there is signal."
private let neverOpened = "This note has not been opened on this phone before, so there is nothing to show without a connection."

/// Reading corrected notes again (ADR 0028).
public struct RereadState: Sendable, Equatable {
    public var supported = false
    /// The space being worked on.
    public var running: String?
    public var reportFor: String?
    public var report: String?
}

public struct NoteMissionsView: Sendable, Equatable {
    public var evidenceId: String
    public var answer: NoteMissions?
    public var failed = false
    /// The server predates notes in missions.
    public var unsupported = false
}

/// What the snackbar offers to take back.
public struct Undo: Sendable, Equatable, Identifiable {
    public var id: Int64
    public var message: String
    public var decision: NoteDecision
    public var spaceId: String
    public var link: NoteLink
}

public struct AllNotes: Sendable, Equatable {
    public var text = ""
    public var kind: String?
    public var page = NotesPage()
    public var opened = false
    public var loading = false
    public var loadingMore = false
    public var refreshing = false
    public var moreFailed = false
}

public struct Deletable: Equatable, Sendable {
    public var evidenceId: String
    public var preview: DeletionPreview
}

public struct PendingDeletion: Equatable, Sendable {
    /// The evidence id, or this phone's row id while `preview` is nil.
    public var id: String
    public var kind: String
    public var spaceId: String
    /// Nil for something that has not been sent.
    public var preview: DeletionPreview?
    /// Every id its screen may be open under.
    public var shownAs: Set<String>
    public var busy = false
    public var error: String?
}

/// Filled by a cache write, which cannot return anything.
private final class Missing: @unchecked Sendable {
    var ids: [String] = []
}

@MainActor
@Observable
public final class RobbieModel {

    public private(set) var paired: Bool
    public private(set) var spaces: [Space] = []
    public private(set) var destination: Space?
    public private(set) var viewFilter: String?
    public private(set) var graphSpace: String?
    public private(set) var queued: [OutboxNote] = []
    public private(set) var strays: [Stray] = []
    public private(set) var queuedCommands: [PendingCommand] = []
    public private(set) var notes: [NoteListItem] = []
    public private(set) var noteTotals: [String: Int] = [:]
    public private(set) var notesSource: NotesSource = .server
    public private(set) var local: [LocalNote] = []
    public private(set) var reached = false
    public private(set) var allNotes = AllNotes()
    /// The written note on screen; `open` is the voice one.
    public private(set) var written: NoteDetail?
    public private(set) var writtenClaims: [GraphNode] = []
    public private(set) var reread = RereadState()
    public private(set) var interrupted: String?
    public private(set) var open: AudioEvidenceDetail?
    public private(set) var openingNote = false
    public private(set) var missions: [MissionListItem] = []
    public private(set) var notifications: [BrainNotification] = []
    public private(set) var unreadCount = 0
    public private(set) var preferences: AttentionPreferences?
    public private(set) var devices: [DeviceSummary] = []
    public private(set) var review: [ReviewClaim]?
    public private(set) var loadingReview = false
    public private(set) var known: [Belief]?
    public private(set) var knownTruncated = false
    public private(set) var knownMissesRecent = false
    public private(set) var searchQuery = ""
    public private(set) var searchHits: [SearchHit] = []
    /// What deleting the open note would do, once the server has said.
    public private(set) var deletable: Deletable?
    /// The deletion being confirmed.
    public private(set) var deletion: PendingDeletion?
    /// The ids a note just deleted was shown under: its screen closes.
    public private(set) var deleted: Set<String> = []
    /// The server can rename notes, once it has said so.
    public private(set) var canRename = false
    /// The naming dialog that is open.
    public private(set) var renaming: Renaming?
    /// The open mission, when this person may move it.
    public private(set) var movableMission: String?
    /// The move being confirmed.
    public private(set) var moving: MissionMoving?
    public private(set) var searchDegraded: [String] = []
    public private(set) var searching = false
    public private(set) var searched = false
    public private(set) var loadingKnown = false
    public private(set) var graph: BeliefGraph?
    public private(set) var graphLayout: [String: GraphPoint] = [:]
    public private(set) var loadingGraph = false
    public private(set) var error: String?
    public private(set) var loading = false
    public private(set) var refreshing = false
    public private(set) var settled = false
    public private(set) var allMissions: [MissionListItem]?
    public private(set) var loadingMissions = false
    public private(set) var mission: MissionSnapshot?
    public private(set) var missionTimeline: [TimelineEntry] = []
    public private(set) var loadingMission = false
    public private(set) var openQuestions: [OpenQuestion]?
    public private(set) var loadingQuestions = false
    public private(set) var openQuestionCount: Int?
    public private(set) var message: String?
    public private(set) var savingTranscript = false
    public private(set) var fromCache = false
    public private(set) var suggestions: [WaitingNote]?
    public private(set) var noteMissions: NoteMissionsView?
    public private(set) var entities: EntityChoices?
    public private(set) var pendingView = QueuedView()
    public private(set) var goneNote: String?
    public private(set) var goneMission: String?
    public private(set) var undo: Undo?

    /// A QR code read and not yet confirmed.
    public var scannedPairing: PairingQr?
    /// Height over width of the map, for the layout.
    @ObservationIgnored public var screenAspect: Float = 1.7

    public let capture: CaptureSession
    @ObservationIgnored public let core: AppCore

    @ObservationIgnored private var renamingCount = 0
    private var dismissedRecording: String?
    @ObservationIgnored private var allQueued: [OutboxNote] = []
    @ObservationIgnored private var allCommands: [PendingCommand] = []
    @ObservationIgnored private var sentRecordings: Set<String>?
    @ObservationIgnored private var sentCommands: Set<String>?
    @ObservationIgnored private var answeredClaims: Set<String>?
    @ObservationIgnored private var resumeRefresh = Throttle(resumeRefreshMs)
    @ObservationIgnored private var verifyOpened = Throttle(verifyOpenedMs)
    @ObservationIgnored private var notesRequest = 0
    @ObservationIgnored private var notesDebounce: Task<Void, Never>?
    @ObservationIgnored private let homeLatest = LatestOnly()
    @ObservationIgnored private var undoId: Int64 = 0
    @ObservationIgnored private var missionRequest = 0
    @ObservationIgnored private var noteMissionsRequest = 0
    @ObservationIgnored private var graphRequest = 0
    @ObservationIgnored private var noteRequests = RequestGuard()
    @ObservationIgnored private var suggestionRequests = LatestRequest<[String]>()
    @ObservationIgnored private var entityRequests = LatestRequest<String>()
    @ObservationIgnored private let decisionOrder = AsyncLock()
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var observers: [Task<Void, Never>] = []
    @ObservationIgnored private var sharedText: (title: String, body: String)?

    public init(core: AppCore) {
        self.core = core
        self.paired = core.session != nil
        self.capture = CaptureSession(recordings: core.recordings, onFiled: { core.hooks.scheduleUpload() })
        self.interrupted = core.interruptedNotice
        if !paired { self.error = core.revokedNotice }
        applyBook(core.accounts.book)
    }

    private var pairing: Int64 { core.pairing }
    private var redeeming = false

    private func nowMs() -> Int64 { Int64(ProcessInfo.processInfo.systemUptime * 1000) }

    private func launch(_ body: @escaping @MainActor () async -> Void) {
        tasks.append(Task { @MainActor in await body() })
    }

    /// Returns once everything the last actions set going has finished. For tests.
    public func settle() async {
        repeat {
            while !tasks.isEmpty {
                let task = tasks.removeFirst()
                await task.value
            }
            await reloadQueues()
        } while !tasks.isEmpty
    }

    /// Call once, when the first screen appears.
    public func start() async {
        guard observers.isEmpty else { return }
        core.onRevoked { [weak self] in await self?.revoked() }
        let outbox = core.outbox, commands = core.commands, accounts = core.accounts
        observers = [
            Task { @MainActor [weak self] in
                for await rows in await outbox.changes() { self?.recordingsChanged(rows) }
            },
            Task { @MainActor [weak self] in
                for await rows in await commands.changes() { self?.commandsChanged(rows) }
            },
            Task { @MainActor [weak self] in
                for await book in accounts.changes() {
                    self?.applyBook(book)
                    self?.publishQueues()
                }
            },
        ]
        await reloadQueues()
        await core.recoverRecordings()
        interrupted = core.interruptedNotice
        if paired { await showCached(pairing) }
        _ = resumeRefresh.due(nowMs())
        refresh()
    }

    private func reloadQueues() async {
        recordingsChanged(await core.outbox.all())
        commandsChanged(await core.commands.all())
    }

    private func recordingsChanged(_ rows: [OutboxNote]) {
        allQueued = rows
        publishQueues()
        let sent = sentIds(rows, [])
        let contact = sentRecordings.map { !sent.subtracting($0).isEmpty } ?? false
        sentRecordings = sent
        if contact { serverAccepted() }
    }

    private func commandsChanged(_ rows: [PendingCommand]) {
        allCommands = rows
        publishQueues()
        let sent = sentIds([], rows)
        let contact = sentCommands.map { !sent.subtracting($0).isEmpty } ?? false
        sentCommands = sent
        if contact { serverAccepted() }
        let answers = claimAnswers(rows)
        let answered = answeredClaims.map { !answers.subtracting($0).isEmpty } ?? false
        answeredClaims = answers
        if answered { loadReview(keepError: true) }
    }

    /// The queue just delivered something: the server is there.
    private func serverAccepted() {
        reached = true
        error = nil
        refresh()
        reloadMissionViews()
    }

    private func reloadMissionViews(keepError: Bool = false) {
        if let mission { openMission(mission.mission.id, keepError: keepError) }
        if let view = noteMissions, !view.unsupported { loadNoteMissions(view.evidenceId) }
    }

    /// Call when the app comes to the front.
    public func onResume() {
        interrupted = core.interruptedNotice
        if paired, resumeRefresh.due(nowMs()) { refresh() }
    }

    public func acknowledgeInterrupted() {
        core.acknowledgeInterrupted()
        interrupted = nil
    }

    public var unsentItems: Unsent { unsent(queued, queuedCommands) }

    public var homeSummaryNow: HomeSummary {
        homeSummary(
            notes: notes.filter { $0.kind == noteKindAudio }.map { $0.asVoiceNote() }, queued: queued,
            commands: queuedCommands, review: review, unread: unreadCount, missions: missions,
            openQuestionCount: openQuestionCount
        )
    }

    private func publishQueues() {
        let book = core.accounts.book
        let device = paired ? core.session?.deviceId : nil
        let recordings = allQueued.filter { book.showsRow($0.accountId, deviceId: device) }
        let decisions = allCommands.filter { book.showsRow($0.accountId, deviceId: device) }
        if queued != recordings { queued = recordings }
        if queuedCommands != decisions { queuedCommands = decisions }
        let found = core.accountSync.strays(allQueued, allCommands, deviceId: device)
        if strays != found { strays = found }
        let view = queuedView(decisions)
        if pendingView != view { pendingView = view }
        let shown = localNotes(recordings, decisions).filter { note in
            note.item.spaceId.isEmpty || book.current == nil || book.spaces.contains { $0.id == note.item.spaceId }
        }
        if local != shown { local = shown }
    }

    private func drainLater(_ wanted: Bool = true) {
        if wanted { core.hooks.scheduleUpload() }
    }

    // MARK: Things waiting for a person

    public func claimStray(_ id: String) {
        guard let device = core.session?.deviceId else { return }
        launch { [self] in
            drainLater(await core.accountSync.claimStray(id, deviceId: device))
            await reloadQueues()
        }
    }

    public func discardStray(_ id: String) {
        guard let device = core.session?.deviceId else { return }
        launch { [self] in
            await core.accountSync.discardStray(id, deviceId: device)
            await reloadQueues()
        }
    }

    public func chooseForRecording(_ id: String, spaceId: String) {
        launch { [self] in
            drainLater(await core.accountSync.chooseForRecording(id, spaceId: spaceId))
            await reloadQueues()
        }
    }

    public func chooseForCommand(_ id: String, spaceId: String) {
        launch { [self] in
            drainLater(await core.accountSync.chooseForCommand(id, spaceId: spaceId))
            await reloadQueues()
        }
    }

    /// Deletes a recording this phone still holds.
    public func discard(_ note: OutboxNote) {
        launch { [self] in
            _ = await core.uploader.delete(id: note.id)
            await reloadQueues()
        }
    }

    /// Tries a refused recording once more, from the beginning.
    public func sendAgain(_ id: String) {
        let started = pairing
        launch { [self] in
            await core.outbox.retry(id: id)
            core.hooks.scheduleUpload()
            await sendWhatIsWaiting(started)
        }
    }

    // MARK: Naming a note

    /// Asked until the server has the route; a server without it, or out of reach, offers nothing.
    public func loadRenameRoute() {
        let started = pairing
        guard !canRename, let client = core.client() else { return }
        launch { [self] in
            let found = try? await client.hasRenameRoute()
            if started == pairing && found == true { canRename = true }
        }
    }

    /// Whether a note on the server, of this space, may be renamed.
    public func mayRename(spaceId: String) -> Bool {
        canRename && spaces.writable().contains { $0.id == spaceId }
    }

    public func mayRename(_ note: OutboxNote) -> Bool {
        if note.state == .sent { return note.evidenceId != nil && mayRename(spaceId: note.spaceId) }
        return note.awaitsUpload
    }

    public func askRename(_ evidenceId: String, title: String?, auto: Bool) {
        show(.server(evidenceId), current: title, auto: auto)
    }

    /// For a recording by its row here, sent meanwhile or not.
    public func askRenameRecording(_ rowId: String) {
        let started = pairing
        launch { [self] in
            guard let note = await core.outbox.all().first(where: { $0.id == rowId }), started == pairing
            else { return }
            if note.state == .sent, let evidenceId = note.evidenceId {
                show(.server(evidenceId), current: note.title)
            } else {
                show(.recording(rowId), current: note.title, severalVoices: note.awaitsUpload ? note.diarize : nil)
            }
        }
    }

    /// The same for a written note.
    public func askRenameWritten(_ rowId: String) {
        let started = pairing
        launch { [self] in
            guard let command = await core.commands.all().first(where: { $0.id == rowId }), started == pairing
            else { return }
            let title = command.payload["title"]?.content
            if command.state == .sent, let evidenceId = command.evidenceId {
                show(.server(evidenceId), current: title)
            } else {
                show(.written(rowId), current: title)
            }
        }
    }

    private func show(_ target: Renaming.Target, current: String?, auto: Bool = false, severalVoices: Bool? = nil) {
        renamingCount += 1
        renaming = Renaming(
            id: renamingCount, target: target, current: current ?? "", auto: auto, severalVoices: severalVoices
        )
    }

    public func cancelRenaming() { renaming = nil }

    /// The recording just queued, while its "Recording saved." is still to be shown.
    public var savedRecording: String? {
        capture.filed == dismissedRecording ? nil : capture.filed
    }

    public func dismissSavedRecording() { dismissedRecording = capture.filed }

    public func nameSavedRecording() {
        guard let rowId = savedRecording else { return }
        dismissSavedRecording()
        askRenameRecording(rowId)
    }

    public func saveName(_ typed: String, severalVoices: Bool = false) {
        guard var asked = renaming, !asked.busy else { return }
        let title = noteName(typed)
        if title == noteName(asked.current) && (asked.severalVoices ?? severalVoices) == severalVoices {
            renaming = nil
            return
        }
        asked.busy = true
        asked.problem = nil
        renaming = asked
        let started = pairing
        launch { [self] in
            let outcome: LocalRename
            switch asked.target {
            case .server(let evidenceId):
                await renameOnServer(evidenceId, title, asked, started)
                return
            case .recording(let rowId):
                // Only what the dialog offered to change.
                let voices = asked.severalVoices == nil ? nil : severalVoices
                outcome = await core.uploader.rename(id: rowId, title: title, diarize: voices)
            case .written(let rowId):
                outcome = await core.commandSender.rename(id: rowId, title: title)
            }
            await reloadQueues()
            if started != pairing { return }
            switch outcome {
            case .renamed:
                if renaming?.id == asked.id { renaming = nil }
            case .sent(let evidenceId):
                if let voices = asked.severalVoices, voices != severalVoices {
                    var next = asked
                    next.target = .server(evidenceId)
                    next.severalVoices = nil
                    failed(next, "It has been sent, so who is speaking can no longer change. Save again to keep the name.")
                } else {
                    await renameOnServer(evidenceId, title, asked, started)
                }
            case .started:
                var next = asked
                next.severalVoices = nil
                failed(next, "It is being sent. Its name can be changed once it has arrived.")
            case .gone:
                failed(asked, "This is no longer on this phone.")
            }
        }
    }

    /// The dialog stays open and says why, unless it was closed meanwhile.
    private func failed(_ asked: Renaming, _ why: String) {
        guard renaming?.id == asked.id else { return }
        var next = asked
        next.busy = false
        next.problem = why
        renaming = next
    }

    private func renameOnServer(_ evidenceId: String, _ title: String?, _ asked: Renaming, _ started: Int64) async {
        guard let client = core.client() else {
            failed(asked, renameProblem(URLError(.notConnectedToInternet)))
            return
        }
        do {
            let name = try await client.renameNote(evidenceId, title: title)
            if started != pairing { return }
            if renaming?.id == asked.id { renaming = nil }
            await renamed(evidenceId, name)
        } catch {
            if started == pairing { failed(asked, renameProblem(error)) }
        }
    }

    /// The new name, everywhere the old one is on screen or saved.
    private func renamed(_ id: String, _ name: NoteName) async {
        // A refresh already under way was asked before this and must not bring the old name back.
        await homeLatest.publish(homeLatest.begin()) {}
        func named(_ item: NoteListItem) -> NoteListItem {
            guard item.id == id else { return item }
            var next = item
            next.title = name.title
            next.titleIsAuto = name.titleIsAuto
            return next
        }
        notes = notes.map(named)
        allNotes.page.items = allNotes.page.items.map(named)
        if open?.id == id {
            open?.title = name.title
            open?.titleIsAuto = name.titleIsAuto
        }
        if written?.id == id {
            written?.title = name.title
            written?.titleIsAuto = name.titleIsAuto
        }
        searchHits = searchHits.map { hit in
            guard hit.evidenceId == id else { return hit }
            var next = hit
            next.title = name.title
            next.titleIsAuto = name.titleIsAuto
            return next
        }
        for index in mission?.linkedNotes?.indices ?? 0..<0 where mission?.linkedNotes?[index].evidenceId == id {
            mission?.linkedNotes?[index].title = name.title
        }
        await core.outbox.setName(evidenceId: id, title: name.title)
        await core.commands.setName(evidenceId: id, title: name.title)
        if let account = core.accounts.current {
            await core.cache.rename(account: account, id: id, to: name)
        }
        await reloadQueues()
        refresh()
    }

    // MARK: Moving a mission

    /// A server without the route, or out of reach, offers nothing.
    public func loadMovable(_ missionId: String) {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            let can = (try? await client.missionMove(missionId))?.canMove ?? false
            if started == pairing { movableMission = can ? missionId : nil }
        }
    }

    public func mayMove(_ missionId: String, from spaceId: String) -> Bool {
        movableMission == missionId && !moveTargets(spaces, from: spaceId).isEmpty
    }

    public func askMoveMission(_ missionId: String, from sourceId: String) {
        moving = MissionMoving(missionId: missionId, sourceId: sourceId)
    }

    public func cancelMoveMission() {
        if moving?.busy != true { moving = nil }
    }

    public func chooseMoveTarget(_ spaceId: String) {
        guard var chosen = moving, !chosen.busy else { return }
        let started = pairing
        chosen.targetId = spaceId
        chosen.preview = nil
        chosen.problem = nil
        moving = chosen
        launch { [self] in
            var answer = chosen
            if let client = core.client() {
                do { answer.preview = try await client.missionMove(chosen.missionId, to: spaceId) } catch {
                    answer.problem = moveProblem(error)
                }
            } else {
                answer.problem = "Connect to move this mission."
            }
            // Only if that choice is still the one on screen.
            if started == pairing && moving == chosen { moving = answer }
        }
    }

    public func confirmMoveMission() {
        guard var asked = moving, !asked.busy, asked.preview?.canMove == true,
              let target = spaces.first(where: { $0.id == asked.targetId }) else { return }
        let started = pairing
        asked.busy = true
        asked.problem = nil
        moving = asked
        let missionId = asked.missionId
        let snapshot = mission?.mission.id == missionId ? mission : nil
        let loops = Set((snapshot?.openLoops.map(\.id) ?? [])
            + (openQuestions ?? []).filter { $0.missionId == missionId }.map(\.loop.id))
        launch { [self] in
            // A take being closed no longer says which mission it is for.
            let take = capture.state
            if take.phase == .closing || (take.phase != .idle && take.missionId == missionId) {
                return stayed(asked, "Stop the recording for this mission first.", started)
            }
            // What waits goes first, to the organization it was meant for.
            if await held(missionId, loops) > 0 {
                _ = await core.drainOutbox()
                await reloadQueues()
                let left = await held(missionId, loops)
                if left > 0 { return stayed(asked, heldWords(left), started) }
            }
            if started != pairing { return }
            guard let client = core.client() else { return stayed(asked, "Connect to move this mission.", started) }
            do {
                let moved = try await client.moveMission(missionId, to: target.id, expectedVersion: snapshot?.version)
                if started != pairing { return }
                await movedMission(missionId, moved, target)
            } catch {
                stayed(asked, moveProblem(error), started)
                // What is shown may be what made it fail.
                if started == pairing { openMission(missionId, keepError: true) }
            }
        }
    }

    private func held(_ missionId: String, _ loops: Set<String>) async -> Int {
        heldForMission(
            missionId, openLoopIds: loops, commands: await core.commands.all(),
            recordings: await core.outbox.all(), accountId: core.accounts.current
        )
    }

    /// The dialog stays and says why the mission did not move.
    private func stayed(_ asked: MissionMoving, _ why: String, _ started: Int64) {
        if started != pairing { return }
        var next = asked
        next.busy = false
        next.problem = why
        moving = next
    }

    /// The truth at once, then read again: what stayed behind has left the mission.
    private func movedMission(_ missionId: String, _ moved: MissionMoved, _ target: Space) async {
        // A refresh already under way was asked before this and must not undo it.
        await homeLatest.publish(homeLatest.begin()) {}
        func there(_ item: MissionListItem) -> MissionListItem {
            guard item.id == missionId else { return item }
            var next = item
            next.spaceId = moved.spaceId
            return next
        }
        let graphShown = graph != nil
        moving = nil
        message = "Moved to \(target.label)."
        missions = missions.map(there)
        allMissions = allMissions?.map(there)
        if mission?.mission.id == missionId { mission = mission?.after(moved) }
        openQuestions = openQuestions?.map { question in
            guard question.missionId == missionId else { return question }
            var next = question
            next.spaceId = moved.spaceId
            return next
        }
        suggestions = nil
        entities = nil
        graph = nil
        graphLayout = [:]
        notifications = []
        unreadCount = 0
        undo = nil
        // Any of them may quote what did not travel.
        core.hooks.cancelAllNotifications()
        await core.cache.forgetNotifications()
        await core.cache.forgetMission(missionId)
        openMission(missionId)
        loadMissions()
        loadInbox()
        loadSuggestions()
        loadOpenQuestions()
        loadReview(keepError: true)
        loadKnown()
        if graphShown { loadGraph() }
        refresh()
        if allNotes.opened { reloadNotes() }
    }

    // MARK: Deleting a note

    /// Whether the open note may be deleted. Not knowing, or an older server, offers nothing.
    public func loadDeletion(_ evidenceId: String) {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            guard let preview = try? await client.deletionPreview(evidenceId), started == pairing else { return }
            deletable = Deletable(evidenceId: evidenceId, preview: preview)
        }
    }

    public func mayDelete(_ evidenceId: String) -> Bool {
        deletable?.evidenceId == evidenceId && deletable?.preview.canDelete == true
    }

    public func askDelete(_ evidenceId: String, kind: String, spaceId: String, routeId: String) {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            // Asked again, so the dialog counts what is true now.
            var preview = try? await client.deletionPreview(evidenceId)
            if preview == nil, deletable?.evidenceId == evidenceId { preview = deletable?.preview }
            guard started == pairing, let preview else { return }
            deletable = Deletable(evidenceId: evidenceId, preview: preview)
            deletion = preview.canDelete ? PendingDeletion(
                id: evidenceId, kind: kind, spaceId: spaceId, preview: preview, shownAs: [evidenceId, routeId]
            ) : nil
        }
    }

    /// For something that has not been sent, by its row on this phone.
    public func askDeleteUnsent(_ rowId: String, kind: String, spaceId: String) {
        deletion = PendingDeletion(id: rowId, kind: kind, spaceId: spaceId, preview: nil, shownAs: [rowId])
    }

    public func cancelDeletion() {
        if deletion?.busy != true { deletion = nil }
    }

    public func confirmDeletion() {
        guard var asked = deletion, !asked.busy else { return }
        let started = pairing
        asked.busy = true
        asked.error = nil
        deletion = asked
        launch { [self, asked] in
            do {
                if asked.preview != nil {
                    guard let client = core.client() else { return deletionFailed(started, "Connect to delete this note.", asked) }
                    try await client.deleteNote(asked.id)
                    if started != pairing { return }
                    await leftThePhone(asked.id, account: core.accounts.current)
                    finishDeletion(asked)
                    refresh()
                    if allNotes.opened { reloadNotes() }
                    return
                }
                let removal = asked.kind == noteKindText
                    ? await core.commandSender.delete(id: asked.id)
                    : await core.uploader.delete(id: asked.id)
                if started != pairing { return }
                switch removal {
                case .erased:
                    await reloadQueues()
                    finishDeletion(asked)
                case .unsure:
                    deletionFailed(started, "It may already have reached the server. Connect to delete it.", asked)
                case .sent(let evidenceId):
                    // It did arrive: the server's deletion, and its own words, apply.
                    await reloadQueues()
                    guard let client = core.client() else { return deletionFailed(started, "Connect to delete it.", asked) }
                    let preview = try await client.deletionPreview(evidenceId)
                    var dialog = asked
                    dialog.id = evidenceId
                    dialog.preview = preview
                    dialog.shownAs.insert(evidenceId)
                    deletionFailed(
                        started,
                        preview.canDelete
                            ? "It had already been sent. Deleting it now erases it on the server."
                            : "It had already been sent, and you may not delete it there.",
                        dialog
                    )
                }
            } catch {
                deletionFailed(started, deletionProblem(error), asked)
            }
        }
    }

    private func deletionFailed(_ started: Int64, _ words: String, _ dialog: PendingDeletion) {
        guard started == pairing else { return }
        var shown = dialog
        shown.busy = false
        shown.error = words
        deletion = shown
    }

    private func finishDeletion(_ done: PendingDeletion) {
        closeDetail()
        deletion = nil
        deleted = done.shownAs
        message = "Note deleted"
    }

    /// The screen of the deleted note has closed.
    public func deletionShown() { deleted = [] }

    public func dismissCommand(_ command: PendingCommand) {
        guard command.state == .refused else { return }
        launch { [self] in
            await core.commands.delete(id: command.id)
            await reloadQueues()
        }
    }

    public func dismissMessage() { message = nil }
    public func dismissError() { error = nil }

    // MARK: Spaces

    private func applyBook(_ book: AccountBook) {
        let readable = Set(book.spaces.map(\.id))
        func seen(_ spaceId: String?) -> Bool {
            spaceId.map { book.current == nil || readable.contains($0) } ?? true
        }
        spaces = book.spaces
        destination = book.destination
        viewFilter = book.viewFilter
        graphSpace = graphChoice(book.spaces, stored: book.data.graphSpace)
        notes = notes.filter { seen($0.spaceId) }
        noteTotals = noteTotals.filter { seen($0.key) }
        allNotes.page.items = allNotes.page.items.filter { seen($0.spaceId) }
        if !seen(written?.spaceId) { written = nil }
        suggestions = suggestions?.filter { seen($0.spaceId) }
        if !seen(entities?.spaceId) { entities = nil }
        missions = missions.filter { seen($0.spaceId) }
        allMissions = allMissions?.filter { seen($0.spaceId) }
        review = review?.filter { seen($0.spaceId) }
        known = known?.filter { seen($0.spaceId) }
        graph = graph?.inSpaces { seen($0) }
        openQuestions = openQuestions?.filter { seen($0.spaceId) }
        if let openQuestions { openQuestionCount = openQuestions.count }
        searchHits = searchHits.filter { seen($0.spaceId) }
        notifications = notifications.filter { seen($0.spaceId) }
        if !seen(open?.spaceId) { open = nil }
        if !seen(mission?.mission.spaceId) {
            mission = nil
            missionTimeline = []
        }
    }

    public func chooseDestination(_ spaceId: String) {
        core.accounts.chooseDestination(spaceId)
        applyBook(core.accounts.book)
    }

    public func chooseViewFilter(_ spaceId: String?) {
        core.accounts.chooseViewFilter(spaceId)
        applyBook(core.accounts.book)
        queryChanged()
        if allNotes.opened { reloadNotes() }
    }

    public func chooseGraphSpace(_ spaceId: String?) {
        core.accounts.chooseGraphSpace(spaceId)
        applyBook(core.accounts.book)
        graph = nil
        graphLayout = [:]
        loadGraph()
    }

    private func targetNow() -> CaptureTarget? { core.accounts.captureTarget(core.session?.deviceId) }

    /// Where a capture starting now would go; says why when nowhere.
    public func captureTarget() -> CaptureTarget? {
        let target = targetNow()
        if target == nil { error = nowhereToWrite }
        return target
    }

    public func missionCaptureTarget(_ missionId: String, spaceId: String) -> CaptureTarget? {
        core.accounts.missionTarget(missionId, spaceId: spaceId)
    }

    /// Claims the microphone for a new take and returns its file: then call
    /// `capture.begin(microphone)`. Nil when nothing may be written or a take is open.
    public func requestCapture(mission: (id: String, spaceId: String)? = nil) -> URL? {
        let target: CaptureTarget?
        if let mission {
            target = missionCaptureTarget(mission.id, spaceId: mission.spaceId)
            if target == nil { error = cannotWriteMission }
        } else {
            target = captureTarget()
        }
        guard let target else { return nil }
        let file = core.newRecordingFile()
        return capture.request(file: file, to: target, startedAtEpochMs: epochMillis(Date())) ? file : nil
    }

    // MARK: Refresh

    private struct Scope {
        let ids: [String]
        let version: Int64
    }

    private func syncedSpaces(_ client: BrainClient, _ started: Int64) async throws -> Scope? {
        guard let now = try await core.syncAccount(started, client) else { return nil }
        applyBook(core.accounts.book)
        await reloadQueues()
        return Scope(ids: now.spaceIds, version: now.version)
    }

    private func current(_ started: Int64, _ scope: Scope) -> Bool { core.holds(started, scope.version) }

    private struct HomeNotes {
        var pages: [(space: String, page: NotesPage)]
        var items: [NoteListItem] { newestNotesFirst(pages.flatMap(\.page.items)) }
        var totals: [String: Int] {
            Dictionary(pages.map { ($0.space, $0.page.total) }, uniquingKeysWith: { _, last in last })
        }
        var source: NotesSource { pages.contains { $0.page.source == .oldServer } ? .oldServer : .server }
    }

    private func homeNotes(_ client: BrainClient, _ scope: Scope) async throws -> HomeNotes {
        var pages: [(String, NotesPage)] = []
        for space in scope.ids {
            pages.append((space, try await client.firstPage(NotesQuery(spaceIds: [space]))))
        }
        return HomeNotes(pages: pages)
    }

    private func showHomeNotes(_ client: BrainClient, _ started: Int64, _ scope: Scope, _ home: HomeNotes) async {
        let account = core.accounts.current
        let missing = Missing()
        if let account {
            for (space, page) in home.pages {
                await core.cacheIfCurrent(started, scope.version) { [cache = core.cache] in
                    missing.ids += await cache.putNoteItems(
                        account: account, spaceId: space, page.items,
                        complete: page.nextCursor == nil, authoritative: page.source == .server
                    )
                }
            }
        }
        if !current(started, scope) { return }
        let items = home.items
        notes = items
        noteTotals = home.totals
        notesSource = home.source
        fromCache = false
        reached = true
        await confirmListed(core.outbox, core.commands, items)
        await reloadQueues()
        if let account, home.source == .server, verifyOpened.due(nowMs()) {
            let listed = Set(items.map(\.id))
            launch { [self] in
                let gone = await core.cache.forgetDeleted(account: account, listed: listed) {
                    _ = try await client.note($0)
                }
                for id in gone { await leftThePhone(id, account: account) }
            }
        }
        // Gone from the list: ask before taking its audio and anything queued about it.
        if !missing.ids.isEmpty {
            let ids = missing.ids
            launch { [self] in
                for id in ids {
                    do {
                        _ = try await client.note(id)
                    } catch let failure as BrainError where failure.status == 404 {
                        if current(started, scope) { await leftThePhone(id, account: account) }
                    } catch {}
                }
            }
        }
    }

    private func savedNotes() async -> [NoteListItem] {
        var saved: [NoteListItem] = []
        if let account = core.accounts.current { saved = await core.cache.noteItems(account: account) }
        if saved.isEmpty { saved = await core.cache.notes().map { $0.asNote() } }
        return newestNotesFirst(saved)
    }

    private func showCached(_ started: Int64) async {
        let saved = await savedNotes()
        let cachedMissions = await core.cache.missions()
        let inbox = await core.cache.notifications()
        let unread = await core.cache.unreadCount()
        if started != pairing || (saved.isEmpty && cachedMissions.isEmpty && inbox.isEmpty) { return }
        if !saved.isEmpty {
            notes = saved
            noteTotals = saved.reduce(into: [:]) { $0[$1.spaceId, default: 0] += 1 }
        }
        if !cachedMissions.isEmpty { missions = cachedMissions }
        if !inbox.isEmpty { notifications = inbox }
        unreadCount = unread
        fromCache = true
    }

    public func refresh(userInitiated: Bool = false) {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            if started != pairing { return }
            if userInitiated {
                refreshing = true
                error = nil
            }
            var failureTicket = homeLatest.begin()
            defer {
                if started == pairing {
                    if userInitiated { refreshing = false }
                    settled = true
                }
            }
            do {
                guard let scope = try await syncedSpaces(client, started) else { return }
                let ids = scope.ids
                if ids.isEmpty { return }
                let ticket = homeLatest.begin()
                failureTicket = ticket
                let home = try await homeNotes(client, scope)
                let listed = (try? await client.listMissions(spaceIds: ids).items) ?? missions
                if started != pairing { return }
                if !current(started, scope) {
                    refresh(userInitiated: userInitiated)
                    return
                }
                await homeLatest.publish(ticket) {
                    await core.cacheIfCurrent(started, scope.version) { [cache = core.cache] in
                        await cache.putMissions(listed)
                    }
                    if !current(started, scope) { return }
                    paired = true
                    missions = listed
                    error = nil
                    await showHomeNotes(client, started, scope, home)
                }
                if started != pairing { return }
                loadInbox()
                if let queue = try? await client.reviewQueue(spaceIds: ids).items, current(started, scope) {
                    review = queue
                }
                if let loops = try? await client.allOpenLoops(spaceIds: ids), current(started, scope) {
                    openQuestions = orderOpenQuestions(loops.map { $0.toOpenQuestion() })
                    openQuestionCount = loops.count
                }
                loadSuggestions()
                if userInitiated { await sendWhatIsWaiting(started) }
            } catch {
                if started != pairing { return }
                let words = error.localizedDescription
                await homeLatest.unlessSuperseded(failureTicket) {
                    await showCached(started)
                    if started != pairing { return }
                    reached = false
                    self.error = userInitiated ? words : nil
                }
            }
        }
    }

    private func sendWhatIsWaiting(_ started: Int64) async {
        let result = await core.drainOutbox()
        if started != pairing { return }
        await reloadQueues()
        let sent = result.uploads.sent + result.commands.sent
        let stuck = result.uploads.deferred + result.commands.deferred
        if sent > 0 && stuck == 0 {
            message = "Sent \(sent) to the brain."
        } else if sent > 0 {
            message = "Sent \(sent). \(stuck) still waiting."
        } else if stuck > 0 {
            message = "Could not send \(stuck). It will keep trying."
        }
        drainLater(stuck > 0)
        if sent > 0, let client = core.client(), let scope = try? await syncedSpaces(client, started) {
            let ticket = homeLatest.begin()
            guard let home = try? await homeNotes(client, scope), current(started, scope) else { return }
            await homeLatest.publish(ticket) { await showHomeNotes(client, started, scope, home) }
        }
    }

    // MARK: All notes

    public func openAllNotes() {
        if !allNotes.opened { reloadNotes() }
    }

    public func searchNotes(_ text: String) {
        allNotes.text = text
        queryChanged()
        notesDebounce?.cancel()
        notesDebounce = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: searchDebounceMs * 1_000_000)
            if !Task.isCancelled { self?.reloadNotes() }
        }
    }

    public func filterNotesByKind(_ kind: String?) {
        allNotes.kind = kind
        queryChanged()
        reloadNotes()
    }

    private func queryChanged() {
        notesRequest += 1
        allNotes.page.nextCursor = nil
        allNotes.loadingMore = false
        allNotes.moreFailed = false
    }

    private func notesQuery(_ ids: [String]) -> NotesQuery {
        let filter = core.accounts.book.viewFilter
        return NotesQuery(
            spaceIds: ids.filter { filter == nil || $0 == filter }, kind: allNotes.kind, text: allNotes.text
        )
    }

    public func reloadNotes(pulled: Bool = false) {
        let started = pairing
        notesRequest += 1
        let request = notesRequest
        allNotes.opened = true
        allNotes.loading = !pulled
        allNotes.refreshing = pulled
        allNotes.loadingMore = false
        allNotes.moreFailed = false
        launch { [self] in
            var version: Int64?
            let page: NotesPage
            do {
                guard let client = core.client(), let scope = try await syncedSpaces(client, started) else { return }
                version = scope.version
                let query = notesQuery(scope.ids)
                page = query.spaceIds.isEmpty ? NotesPage() : try await client.firstPage(query)
            } catch {
                var details: [String: NoteDetail] = [:]
                if let account = core.accounts.current { details = await core.cache.noteDetails(account: account) }
                let saved = await savedNotes()
                page = offlinePage(saved, notesQuery(core.accounts.book.spaces.map(\.id))) { note in
                    details[note.id]?.segments.map(\.content).joined(separator: "\n") ?? ""
                }
            }
            if request != notesRequest || !core.holds(started, version) { return }
            allNotes.page = page
            allNotes.loading = false
            allNotes.refreshing = false
            await confirmListed(core.outbox, core.commands, page.items)
            await reloadQueues()
        }
    }

    public func loadMoreNotes() {
        let all = allNotes
        if all.loading || all.loadingMore || all.page.nextCursor == nil { return }
        let started = pairing
        let request = notesRequest
        let version = core.accounts.version
        guard let client = core.client() else { return }
        allNotes.loadingMore = true
        allNotes.moreFailed = false
        launch { [self] in
            let query = notesQuery(core.accounts.book.spaces.map(\.id))
            let next = try? await client.nextPage(query, all.page)
            guard request == notesRequest, core.holds(started, version) else { return }
            allNotes.page = next ?? allNotes.page
            allNotes.loadingMore = false
            allNotes.moreFailed = next == nil
            // After it is on screen: never a moment with the note in neither place.
            if let next { await confirmListed(core.outbox, core.commands, next.items) }
            await reloadQueues()
        }
    }

    // MARK: One note

    private func knownNote(_ id: String) -> NoteListItem? {
        (allNotes.page.items + notes).first { $0.id == id }
            ?? local.first { $0.item.id == id || $0.rowId == id }?.item
    }

    public func isWritten(_ id: String) -> Bool { knownNote(id)?.kind == noteKindText }

    private func noteIsGone(_ id: String, account: String?, request: Int64, shownAs: String? = nil) async {
        if noteRequests.isCurrent(request) {
            goneNote = shownAs ?? id
            open = nil
            written = nil
            writtenClaims = []
            noteMissions = nil
            undo = nil
            openingNote = false
        }
        await leftThePhone(id, account: account)
    }

    /// Off the screens, the queues and the cache. The server no longer has it.
    private func leftThePhone(_ id: String, account: String?) async {
        let spaceId = (notes + allNotes.page.items).first { $0.id == id }?.spaceId
        // A refresh already under way was asked before this and must not put it back.
        await homeLatest.publish(homeLatest.begin()) {}
        if let spaceId, notes.contains(where: { $0.id == id }) { noteTotals[spaceId, default: 1] -= 1 }
        notes = notes.filter { $0.id != id }
        let listed = allNotes.page.items.count
        allNotes.page.items = allNotes.page.items.filter { $0.id != id }
        allNotes.page.total -= listed - allNotes.page.items.count
        suggestions = suggestions?.filter { $0.evidenceId != id }
        searchHits = searchHits.filter { $0.evidenceId != id }
        graph?.nodes.removeAll { $0.id == id }
        graph?.edges.removeAll { $0.source == id || $0.target == id }
        graphLayout[id] = nil
        mission?.linkedNotes?.removeAll { $0.evidenceId == id }
        mission?.suggestedNotes.removeAll { $0.evidenceId == id }
        notifications = []
        unreadCount = 0
        if deletable?.evidenceId == id { deletable = nil }
        core.hooks.deletePlaybackFile(evidenceId: id)
        // Any of them may quote the note.
        core.hooks.cancelAllNotifications()
        await eraseFromPhone(id, outbox: core.outbox, commands: core.commands, cache: core.cache, account: account)
        await reloadQueues()
        loadInbox()
    }

    /// Whether a written note still being processed can be read yet: drive it with `askAgain`.
    public func checkProcessed(_ id: String) async -> Asked {
        let started = pairing
        let version = core.accounts.version
        guard let shown = written, shown.id == id, shown.segments.isEmpty else { return .done }
        guard let client = core.client() else { return .unreached }
        let detail: NoteDetail
        do { detail = try await client.note(id) } catch { return askedWithout(error) }
        if !core.holds(started, version) { return .done }
        if let account = core.accounts.current {
            await core.cacheIfCurrent(started, version) { [cache = core.cache] in
                await cache.putNoteDetail(account: account, detail)
            }
        }
        if !core.holds(started, version) || written?.id != id { return .done }
        written = detail
        if detail.segments.isEmpty { return .notYet }
        let row = (try? await client.firstPage(NotesQuery(spaceIds: [detail.spaceId])))?.items.first { $0.id == id }
        if let row, core.holds(started, version) {
            notes = notes.map { $0.id == id ? row : $0 }
            allNotes.page.items = allNotes.page.items.map { $0.id == id ? row : $0 }
        }
        refresh()
        return .done
    }

    public func open(_ evidenceId: String) {
        let request = noteRequests.next()
        goneNote = nil
        if isWritten(evidenceId) {
            openWritten(evidenceId, request)
            return
        }
        let started = pairing
        written = nil
        launch { [self] in
            let account = core.accounts.current
            var item = knownNote(evidenceId)
            if item == nil, let account {
                item = await core.cache.noteItems(account: account).first { $0.id == evidenceId }
            }
            if started != pairing || !noteRequests.isCurrent(request) { return }
            if item?.kind == noteKindText {
                openWritten(evidenceId, request)
                return
            }
            if !local.contains(where: { $0.rowId == evidenceId && !$0.sent }) {
                loadNoteMissions(evidenceId)
            } else {
                closeNoteMissions()
            }
            let note = item?.asVoiceNote()
            let cached = await core.cache.transcript(evidenceId)
            if started != pairing || !noteRequests.isCurrent(request) { return }
            if let cached, let note {
                open = detail(of: note, cached)
                openingNote = false
                error = nil
            } else {
                open = nil
                openingNote = true
            }
            guard let client = core.client() else {
                openingNote = false
                return
            }
            do {
                var found = try await client.voiceNote(evidenceId)
                found = await withWaiting(found, account: account)
                if started != pairing { return }
                let row = item ?? asNote(found)
                await core.cacheIfCurrent(started) { [cache = core.cache, found] in
                    if let account { await cache.putOpened(account: account, row) }
                    await cache.putTranscript(found)
                }
                if started != pairing || !noteRequests.isCurrent(request) { return }
                open = found
                openingNote = false
                error = nil
            } catch let failure {
                if started != pairing { return }
                if (failure as? BrainError)?.status == 404 {
                    if note == nil {
                        openWritten(evidenceId, request)
                    } else {
                        await noteIsGone(evidenceId, account: account, request: request)
                    }
                    return
                }
                if !noteRequests.isCurrent(request) { return }
                openingNote = false
                if cached == nil { error = neverOpened }
            }
        }
    }

    private func openWritten(_ id: String, _ request: Int64) {
        let started = pairing
        launch { [self] in
            let own = local.first { ($0.item.id == id || $0.rowId == id) && $0.item.kind == noteKindText }
            let account = core.accounts.current
            var saved: NoteDetail?
            if let account { saved = await core.cache.noteDetails(account: account)[id] }
            let shown = saved ?? own?.asDetail()
            if started != pairing || !noteRequests.isCurrent(request) { return }
            written = shown
            writtenClaims = []
            open = nil
            openingNote = shown == nil
            if own == nil || own?.sent == true {
                loadNoteMissions(shown?.id ?? id)
            } else {
                closeNoteMissions()
            }
            let version = core.accounts.version
            guard let client = core.client(), own == nil || own?.sent == true else {
                openingNote = false
                return
            }
            do {
                let found = try await client.note(id)
                if !core.holds(started, version) { return }
                if let account {
                    await core.cacheIfCurrent(started, version) { [cache = core.cache] in
                        await cache.putNoteDetail(account: account, found)
                    }
                }
                if !core.holds(started, version) || !noteRequests.isCurrent(request) { return }
                written = found
                openingNote = false
                error = nil
                let claims = (try? await client.beliefGraph(spaceIds: [found.spaceId], limit: 500))?.claimsOn(found.id)
                if core.holds(started, version) && noteRequests.isCurrent(request) {
                    writtenClaims = claims ?? []
                }
            } catch let failure {
                if started != pairing { return }
                let oldServer = own != nil && notesSource == .oldServer
                if (failure as? BrainError)?.status == 404 && !oldServer {
                    await noteIsGone(shown?.id ?? id, account: account, request: request, shownAs: id)
                    return
                }
                if !noteRequests.isCurrent(request) { return }
                openingNote = false
                if shown == nil { error = neverOpened }
            }
        }
    }

    private func asNote(_ detail: AudioEvidenceDetail) -> NoteListItem {
        NoteListItem(
            id: detail.id, spaceId: detail.spaceId, kind: noteKindAudio, title: detail.title,
            capturedAt: detail.createdAt, createdAt: detail.createdAt, ingestState: detail.ingestState,
            durationMs: detail.durationMs, transcriptEditedAt: detail.transcriptEditedAt
        )
    }

    private func detail(of note: AudioEvidence, _ transcript: [TranscriptSegment]) -> AudioEvidenceDetail {
        AudioEvidenceDetail(
            id: note.id, spaceId: note.spaceId, title: note.title, ingestState: note.ingestState,
            ingestError: note.ingestError, durationMs: note.durationMs, language: note.language,
            speakerCount: note.speakerCount, transcriptConfidence: note.transcriptConfidence,
            transcriptEditedAt: note.transcriptEditedAt, createdAt: note.createdAt, transcript: transcript
        )
    }

    public func closeDetail() {
        _ = noteRequests.next()
        open = nil
        written = nil
        openingNote = false
        closeNoteMissions()
    }

    /// The recording of a voice note, for playback.
    public func recordingContent(_ evidenceId: String) async -> Data? {
        let started = pairing
        guard let client = core.client() else { return nil }
        do {
            let data = try await client.voiceNoteContent(evidenceId)
            return started == pairing ? data : nil
        } catch {
            if started == pairing { self.error = error.localizedDescription }
            return nil
        }
    }

    // MARK: Correcting, citing, writing

    public func saveTranscript(_ evidenceId: String, edits: [String: TranscriptEdit]) {
        guard let shownDetail = open else { return }
        let patches = transcriptPatches(shownDetail.transcript, edits)
        if patches.isEmpty { return }
        correct(shownDetail, evidenceId: evidenceId, patches: patches) { _ in }
    }

    /**
     Names the voices of the open note: `names` goes by stored label. `onResult` gets nil once it
     is saved, here or on the server, and otherwise why it was not.
     */
    public func saveVoiceNames(
        _ evidenceId: String, names: [String: String], onResult: @escaping @MainActor (String?) -> Void
    ) {
        guard let shownDetail = open, shownDetail.id == evidenceId else {
            onResult("This note is no longer open.")
            return
        }
        let patches = voicePatches(shownDetail.transcript, names)
        if patches.isEmpty {
            onResult(nil)
            return
        }
        correct(shownDetail, evidenceId: evidenceId, patches: patches, onResult: onResult)
    }

    /// One queued command for every batch of lines the server takes, applied here at once.
    private func correct(
        _ shownDetail: AudioEvidenceDetail, evidenceId: String, patches: [TranscriptPatch],
        onResult: @escaping @MainActor (String?) -> Void
    ) {
        let started = pairing
        let account = core.accounts.current
        launch { [self] in
            if started != pairing { return }
            savingTranscript = true
            error = nil
            var stored: [String] = []
            var failed: String?
            for batch in correctionBatches(patches) {
                let command = transcriptCorrectionCommand(
                    spaceId: shownDetail.spaceId, evidenceId: evidenceId, patches: batch
                ).owned(by: account)
                do { try await core.commands.insert(command) } catch {
                    failed = "Could not save the note on this phone: \(error.localizedDescription)"
                    break
                }
                stored.append(command.id)
                await core.cacheIfCurrent(started) { [cache = core.cache] in
                    await cache.applyCorrectionLocally(evidenceId, batch)
                }
            }
            if stored.isEmpty {
                savingTranscript = false
                error = failed
                onResult(failed)
                return
            }
            if started != pairing { return }
            let result = await core.commandSender.drain()
            if started != pairing { return }
            drainLater(result.deferred > 0)
            var fresh = try? await core.client()?.voiceNote(evidenceId)
            if started != pairing { return }
            if let found = fresh {
                let overlaid = await withWaiting(found, account: account)
                await core.cacheIfCurrent(started) { [cache = core.cache] in await cache.putTranscript(overlaid) }
                fresh = overlaid
            }
            var shown = fresh
            if shown == nil, let cached = await core.cache.transcript(evidenceId) {
                var local = shownDetail
                local.transcript = cached
                shown = local
            }
            var refused: String?
            if result.refused > 0 {
                for id in stored where refused == nil { refused = await core.commands.refusedReason(id: id) }
            }
            var checksClaims = false
            if refused == nil && result.deferred == 0 { checksClaims = await rereadSupported() }
            if started != pairing { return }
            if open?.id == evidenceId { open = shown ?? open }
            savingTranscript = false
            if let problem = refused ?? failed {
                message = nil
                error = problem
            } else if result.deferred > 0 {
                message = savedForLater
            } else {
                message = checksClaims ? "Corrected. Any proposals made from it are being refreshed." : "Corrected."
            }
            onResult(refused ?? failed)
            await reloadQueues()
            if result.sent > 0 { refresh() }
        }
    }

    private func withWaiting(_ detail: AudioEvidenceDetail, account: String?) async -> AudioEvidenceDetail {
        let waiting = await core.commands.pending().filter { $0.accountId == account }
        var next = detail
        next.transcript = withQueuedCorrections(detail.transcript, waiting, evidenceId: detail.id)
        return next
    }

    public func cite(_ line: TranscriptSegment, statement: String, missionId: String?, claimType: String) {
        guard let detail = open else { return }
        let started = pairing
        let command = claimProposalCommand(
            spaceId: detail.spaceId, statement: statement, claimType: claimType, missionId: missionId,
            evidenceId: detail.id, segmentId: line.id, excerpt: line.content
        ).owned(by: core.accounts.current)
        launch { [self] in
            do { try await core.commands.insert(command) } catch {
                self.error = "Could not save the note on this phone: \(error.localizedDescription)"
                return
            }
            let result = await core.commandSender.drain()
            if started != pairing { return }
            drainLater(result.deferred > 0)
            await reloadQueues()
            if result.sent > 0 {
                message = "Proposed. Accept it in review and it joins the context pack."
                error = nil
            } else if result.refused > 0 {
                message = nil
                error = queuedCommands.first { $0.refusedReason != nil }?.refusedReason ?? "That claim was refused."
            } else {
                message = "Queued on this phone. It will be proposed when there is signal."
                error = nil
            }
        }
    }

    public func writeNote(
        title: String, text: String, mission: (id: String, spaceId: String)? = nil,
        onResult: @escaping @MainActor (String?) -> Void
    ) {
        let target = mission.map { missionCaptureTarget($0.id, spaceId: $0.spaceId) } ?? targetNow()
        let started = pairing
        guard let target else {
            onResult(mission == nil ? nowhereToWrite : cannotWriteMission)
            return
        }
        if text.trimmed.isEmpty {
            onResult("There is nothing to save.")
            return
        }
        launch { [self] in
            do {
                try await core.commands.insert(textCaptureCommand(
                    spaceId: target.spaceId, text: text, title: title, missionId: target.missionId
                ).owned(by: target.accountId))
            } catch {
                onResult("Could not save the note on this phone: \(error.localizedDescription)")
                return
            }
            onResult(nil)
            await reloadQueues()
            if target.spaceId.isEmpty && !isUnresolvedOwner(target.accountId) {
                message = savedChooseWhere
                return
            }
            let result = await core.commandSender.drain()
            if started != pairing { return }
            drainLater(result.deferred > 0)
            await reloadQueues()
            if result.refused > 0 {
                message = nil
                error = "The brain refused that note."
            } else {
                message = result.sent > 0 ? "Saved to the brain." : savedForLater
                error = nil
            }
            if let mission, result.sent > 0 { openMission(mission.id, keepError: true) }
        }
    }

    /// What another app shared, held until the writing screen takes it.
    public func offerSharedDraft(title: String, body: String) { sharedText = (title, body) }

    public func takeSharedDraft() -> (title: String, body: String)? {
        defer { sharedText = nil }
        return sharedText
    }

    // MARK: Review and what is known

    public func loadReview() { loadReview(keepError: false) }

    private func loadReview(keepError: Bool) {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            if started != pairing { return }
            loadingReview = true
            do {
                guard let scope = try await syncedSpaces(client, started) else { return }
                let queue = scope.ids.isEmpty ? [] : try await client.reviewQueue(spaceIds: scope.ids).items
                if started != pairing { return }
                loadingReview = false
                if !current(started, scope) { return }
                review = queue
                if !keepError { error = nil }
            } catch {
                if started != pairing { return }
                loadingReview = false
                self.error = error.localizedDescription
            }
        }
    }

    public func acceptClaim(_ claim: ReviewClaim, replaceOld: Bool = false) {
        let sent: String
        if claim.inDoubt {
            sent = "Marked as still holding."
        } else if claim.correctionOf == nil {
            sent = "Accepted."
        } else if replaceOld {
            sent = "Accepted. It replaced the old one."
        } else {
            sent = "Accepted. Both are kept, and the older one is marked for a second look."
        }
        decide(claim.acceptCommand(replaceOld: replaceOld), sent: sent) { [weak self] in self?.loadReview(keepError: $0) }
    }

    public func withdrawClaim(_ claim: ReviewClaim) {
        decide(
            claimRetractCommand(spaceId: claim.spaceId, claimId: claim.id, reason: "Reviewed and rejected"),
            sent: "Withdrawn. Anything that rested on it is marked for re-reading."
        ) { [weak self] in self?.loadReview(keepError: $0) }
    }

    private func rereadSupported() async -> Bool {
        if reread.supported { return true }
        let started = pairing
        guard let client = core.client() else { return false }
        let supported = (try? await client.supportsRereadCorrected()) ?? false
        if started != pairing { return false }
        if supported { reread.supported = true }
        return supported
    }

    public func loadRereadSupport() {
        launch { [self] in _ = await rereadSupported() }
    }

    public func rereadCorrected(_ spaceId: String) {
        let started = pairing
        guard let client = core.client(), reread.running == nil else { return }
        reread.running = spaceId
        reread.reportFor = nil
        reread.report = nil
        launch { [self] in
            let run = await rereadWhileMore {
                if started != pairing {
                    throw BrainError(ProblemDetails(title: "Not paired", detail: "this phone was paired again"))
                }
                return try await client.rereadCorrected(spaceId: spaceId, clientCommandId: UUID().uuidString.lowercased())
            }
            if started != pairing { return }
            reread.running = nil
            reread.reportFor = spaceId
            reread.report = run.summary()
            refresh()
        }
    }

    public func search(_ query: String) {
        let started = pairing
        let text = query.trimmed
        guard let client = core.client(), !text.isEmpty else { return }
        launch { [self] in
            if started != pairing { return }
            searchQuery = text
            searching = true
            error = nil
            do {
                guard let scope = try await syncedSpaces(client, started) else { return }
                let response = scope.ids.isEmpty ? nil : try await client.search(text, spaceIds: scope.ids)
                if started != pairing || searchQuery != text { return }
                searching = false
                if !current(started, scope) { return }
                searchHits = response?.hits ?? []
                searchDegraded = response?.degraded ?? []
                searched = true
            } catch {
                if started != pairing || searchQuery != text { return }
                searching = false
                self.error = error.localizedDescription
            }
        }
    }

    public func loadKnown() { loadKnown(keepError: false) }

    private func loadKnown(keepError: Bool) {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            if started != pairing { return }
            loadingKnown = true
            do {
                guard let scope = try await syncedSpaces(client, started) else { return }
                let beliefs = scope.ids.isEmpty ? nil : try await client.beliefs(spaceIds: scope.ids)
                if started != pairing { return }
                loadingKnown = false
                if !current(started, scope) { return }
                known = (beliefs?.items ?? []).sorted { ($0.acceptedAt ?? "") > ($1.acceptedAt ?? "") }
                knownTruncated = beliefs?.truncated ?? false
                knownMissesRecent = beliefs.map { !$0.missesOnlyOlder } ?? false
                if !keepError { error = nil }
            } catch {
                if started != pairing { return }
                loadingKnown = false
                self.error = error.localizedDescription
            }
        }
    }

    public func withdrawBelief(_ belief: Belief, reason: String) {
        decide(
            claimRetractCommand(spaceId: belief.spaceId, claimId: belief.id, reason: reason),
            sent: "Withdrawn. Anything that rested on it is marked for re-reading."
        ) { [weak self] in self?.loadKnown(keepError: $0) }
    }

    public func loadGraph() {
        let started = pairing
        guard let client = core.client() else { return }
        graphRequest += 1
        let request = graphRequest
        launch { [self] in
            if started != pairing { return }
            loadingGraph = true
            do {
                guard let scope = try await syncedSpaces(client, started) else { return }
                let book = core.accounts.book
                let chosen = graphChoice(book.spaces, stored: book.data.graphSpace)
                let ids = scope.ids.filter { chosen == nil || $0 == chosen }
                let found = ids.isEmpty ? BeliefGraph() : try await client.beliefGraph(spaceIds: ids)
                let order = book.spaces.inDisplayOrder().map(\.id)
                let aspect = screenAspect
                let layout = await Task.detached {
                    layoutBySpace(found.nodes, found.edges, spaceOrder: order, aspect: aspect)
                }.value
                if started != pairing || request != graphRequest { return }
                loadingGraph = false
                if !current(started, scope) { return }
                graph = found
                graphLayout = layout
                error = nil
            } catch {
                if started != pairing || request != graphRequest { return }
                loadingGraph = false
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: Decisions

    private func decide(_ command: PendingCommand, sent: String?, reload: @escaping @MainActor (Bool) -> Void) {
        let owned = command.owned(by: command.accountId ?? core.accounts.current)
        sendQueued(owned, sent: sent, reload: reload, alreadyQueued: false)
    }

    private func sendQueued(
        _ command: PendingCommand, sent: String?, reload: @escaping @MainActor (Bool) -> Void, alreadyQueued: Bool
    ) {
        let started = pairing
        launch { [self] in
            if !alreadyQueued {
                do { try await core.commands.insert(command) } catch {
                    self.error = "Could not save the note on this phone: \(error.localizedDescription)"
                    return
                }
            }
            let result = await core.commandSender.drain()
            if started != pairing { return }
            drainLater(result.deferred > 0)
            var refused: String?
            if result.refused > 0 {
                refused = await core.commands.refusedReason(id: command.id) ?? "The brain refused that."
            }
            if started != pairing { return }
            await reloadQueues()
            if refused != nil {
                undo = nil
                message = nil
            } else if let sent {
                if result.sent > 0 {
                    message = sent
                } else {
                    message = command.spaceId.isEmpty ? savedChooseWhere : savedForLater
                }
            }
            error = refused
            if result.sent > 0 || result.refused > 0 { reload(true) }
        }
    }

    // MARK: Missions

    private func missionProblem(_ error: any Error) -> String {
        guard let error = error as? BrainError else { return error.localizedDescription }
        switch error.status {
        case 403: return "The brain did not accept this phone as a person for that. \(error.problem.detail ?? "")".trimmed
        case 409: return "The mission changed somewhere else in the meantime. Showing the latest; try again."
        case 404: return "That mission is gone, or in an organization this phone cannot see."
        default: return error.localizedDescription
        }
    }

    public func loadMissions(keepError: Bool = false) {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            if started != pairing { return }
            loadingMissions = true
            do {
                guard let scope = try await syncedSpaces(client, started) else { return }
                let all = scope.ids.isEmpty ? [] : try await client.allMissions(spaceIds: scope.ids).items
                let stillOpen = all.filter { !isTerminalMissionState($0.state) }
                await core.cacheIfCurrent(started, scope.version) { [cache = core.cache] in
                    await cache.putMissions(stillOpen)
                }
                if started != pairing { return }
                loadingMissions = false
                if !current(started, scope) { return }
                allMissions = all
                missions = stillOpen
                if !keepError { error = nil }
            } catch {
                if started != pairing { return }
                loadingMissions = false
                self.error = missionProblem(error)
            }
        }
    }

    public func openMission(_ missionId: String, keepError: Bool = false) {
        let started = pairing
        guard let client = core.client() else { return }
        missionRequest += 1
        let request = missionRequest
        launch { [self] in
            if started != pairing { return }
            let same = mission?.mission.id == missionId
            goneMission = nil
            loadingMission = true
            if !same {
                mission = nil
                missionTimeline = []
            }
            if !keepError { error = nil }
            do {
                guard let scope = try await syncedSpaces(client, started) else { return }
                let snapshot = try await client.mission(missionId, spaceIds: scope.ids)
                let timeline = (try? await client.missionTimeline(missionId, spaceIds: scope.ids).items) ?? []
                if started != pairing || request != missionRequest { return }
                loadingMission = false
                if !current(started, scope) { return }
                mission = snapshot
                missionTimeline = timeline
            } catch let failure {
                if started != pairing || request != missionRequest { return }
                loadingMission = false
                if (failure as? BrainError)?.status == 404 {
                    goneMission = missionId
                    mission = nil
                    missionTimeline = []
                    missions = missions.filter { $0.id != missionId }
                    allMissions = allMissions?.filter { $0.id != missionId }
                    entities = nil
                    undo = nil
                    error = nil
                    await core.cache.forgetMission(missionId)
                    return
                }
                error = missionProblem(failure)
            }
        }
    }

    /// `spaceId` is the form's own choice: it never moves the recording destination.
    public func createMission(
        title: String, objective: String, definitionOfDone: String, start: Bool, spaceId: String? = nil,
        onQueued: @escaping @MainActor () -> Void
    ) {
        guard let target = core.accounts.newMissionTarget(spaceId, deviceId: core.session?.deviceId) else {
            error = nowhereToWrite
            return
        }
        let command = missionCreateCommand(
            spaceId: target.spaceId, title: title, objective: objective,
            definitionOfDone: definitionOfDone, startAfterCreate: start
        ).owned(by: target.accountId)
        error = nil
        launch { [self] in
            do { try await core.commands.insert(command) } catch {
                self.error = "Could not save the note on this phone: \(error.localizedDescription)"
                return
            }
            onQueued()
            let sent = missionCreated(in: spaces.first { $0.id == target.spaceId })
            sendQueued(command, sent: sent, reload: { [weak self] in
                self?.loadMissions(keepError: $0)
            }, alreadyQueued: true)
        }
    }

    public func moveMission(_ missionId: String, toState: String, reason: String?) {
        let snapshot = mission?.mission.id == missionId ? mission : nil
        guard let spaceId = snapshot?.mission.spaceId
            ?? allMissions?.first(where: { $0.id == missionId })?.spaceId
        else {
            error = "Open the mission again, then move it."
            return
        }
        decide(
            missionTransitionCommand(
                spaceId: spaceId, missionId: missionId, toState: toState, reason: reason,
                expectedVersion: snapshot?.version
            ),
            sent: "Moved to \(missionStateName(toState).lowercased())."
        ) { [weak self] keepError in
            self?.openMission(missionId, keepError: keepError)
            self?.loadMissions(keepError: keepError)
        }
    }

    // MARK: Notes in missions

    public func loadSuggestions() {
        let started = pairing
        guard let client = core.client() else { return }
        let version = core.accounts.version
        let ids = core.accounts.book.spaces.writable().map(\.id)
        let request = suggestionRequests.begin(ids)
        launch { [self] in
            let found: [WaitingNote]?
            do { found = try await client.waitingNotes(spaceIds: ids) } catch { return }
            let now = core.accounts.book.spaces.writable().map(\.id)
            if core.holds(started, version) && suggestionRequests.isCurrent(request, now) {
                suggestions = found
            }
        }
    }

    private func closeNoteMissions() {
        noteMissions = nil
        undo = nil
    }

    public func loadNoteMissions(_ evidenceId: String) {
        let started = pairing
        let version = core.accounts.version
        let same = noteMissions?.evidenceId == evidenceId ? noteMissions : nil
        noteMissions = same ?? NoteMissionsView(evidenceId: evidenceId)
        guard let client = core.client() else { return }
        noteMissionsRequest += 1
        let request = noteMissionsRequest
        launch { [self] in
            let view: NoteMissionsView
            do {
                view = NoteMissionsView(evidenceId: evidenceId, answer: try await client.noteMissions(evidenceId))
            } catch let failure {
                if (failure as? BrainError)?.status == 404 {
                    view = NoteMissionsView(evidenceId: evidenceId, unsupported: true)
                } else {
                    view = NoteMissionsView(evidenceId: evidenceId, answer: same?.answer, failed: true)
                }
            }
            if request == noteMissionsRequest && core.holds(started, version) && noteMissions?.evidenceId == evidenceId {
                noteMissions = view
            }
        }
    }

    public func decideNote(
        _ decision: NoteDecision, spaceId: String, missionId: String, evidenceId: String, seen: Int?
    ) {
        let link = NoteLink(missionId: missionId, evidenceId: evidenceId)
        let offered: Undo?
        switch decision {
        case .linkNote:
            undoId += 1
            offered = Undo(id: undoId, message: "Added to the mission.", decision: .unlinkNote, spaceId: spaceId, link: link)
        case .unlinkNote:
            undoId += 1
            offered = Undo(id: undoId, message: "Removed from the mission.", decision: .linkNote, spaceId: spaceId, link: link)
        case .dismissNote:
            offered = nil
        }
        undo = offered
        error = nil
        sendNoteDecision(
            decision, spaceId: spaceId, link: link, seen: seen,
            sent: offered == nil ? "Not suggested again. You can still add it by hand." : nil
        )
    }

    public func undoNoteDecision(_ undone: Undo) {
        undo = nil
        sendNoteDecision(undone.decision, spaceId: undone.spaceId, link: undone.link, seen: nil, sent: "Undone.")
    }

    public func undoShown(_ shown: Undo) {
        if undo?.id == shown.id { undo = nil }
    }

    private func sendNoteDecision(_ decision: NoteDecision, spaceId: String, link: NoteLink, seen: Int?, sent: String?) {
        let account = core.accounts.current
        launch { [self] in
            await decisionOrder.lock()
            let command = try? await queueNoteDecision(
                core.commands, decision, spaceId: spaceId, link: link, seen: seen, accountId: account
            )
            await decisionOrder.unlock()
            guard let command else {
                error = "Could not save the note on this phone: storage error"
                return
            }
            await reloadQueues()
            sendQueued(command, sent: sent, reload: { [weak self] keepError in
                self?.reloadMissionViews(keepError: keepError)
                self?.loadSuggestions()
            }, alreadyQueued: true)
        }
    }

    public func loadEntities(_ spaceId: String) {
        let started = pairing
        guard let client = core.client() else { return }
        let version = core.accounts.version
        entities = nil
        let request = entityRequests.begin(spaceId)
        launch { [self] in
            let found = try? await client.entities(spaceIds: [spaceId]).items
            guard core.holds(started, version), entityRequests.isCurrent(request, spaceId) else { return }
            if let found {
                entities = EntityChoices(spaceId: spaceId, items: found)
            } else {
                error = "The list of names could not be read."
            }
        }
    }

    public func setMissionEntities(spaceId: String, missionId: String, entityIds: [String]) {
        decide(
            missionEntitiesCommand(spaceId: spaceId, missionId: missionId, entityIds: entityIds),
            sent: "Saved what the mission is about."
        ) { [weak self] keepError in
            self?.openMission(missionId, keepError: keepError)
            self?.loadSuggestions()
        }
    }

    // MARK: Open questions

    public func loadOpenQuestions(keepError: Bool = false) {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            if started != pairing { return }
            loadingQuestions = true
            do {
                guard let scope = try await syncedSpaces(client, started) else { return }
                let loops = scope.ids.isEmpty ? [] : try await client.allOpenLoops(spaceIds: scope.ids)
                if started != pairing { return }
                loadingQuestions = false
                if !current(started, scope) { return }
                openQuestions = orderOpenQuestions(loops.map { $0.toOpenQuestion() })
                openQuestionCount = loops.count
                if !keepError { error = nil }
            } catch {
                if started != pairing { return }
                loadingQuestions = false
                self.error = missionProblem(error)
            }
        }
    }

    private func reloadAfterAnswer(_ missionId: String?) -> @MainActor (Bool) -> Void {
        { [weak self] keepError in
            self?.loadOpenQuestions(keepError: keepError)
            if let self, let missionId, self.mission?.mission.id == missionId {
                self.openMission(missionId, keepError: keepError)
            }
        }
    }

    public func answerQuestion(_ question: OpenQuestion, answer: String) {
        decide(
            openLoopAnswerCommand(spaceId: question.spaceId, openLoopId: question.loop.id, answer: answer),
            sent: "Answered.", reload: reloadAfterAnswer(question.missionId)
        )
    }

    public func dismissProposedAnswer(_ question: OpenQuestion) {
        decide(
            openLoopDismissCommand(spaceId: question.spaceId, openLoopId: question.loop.id),
            sent: "Proposal dismissed. The question is still open.", reload: reloadAfterAnswer(question.missionId)
        )
    }

    // MARK: Inbox, settings, devices

    public func loadInbox() {
        let started = pairing
        guard let client = core.client() else { return }
        let version = core.accounts.version
        launch { [self] in
            do {
                let listed = try await client.notifications(all: true)
                if started != pairing { return }
                let readable = Set(core.accounts.book.spaces.map(\.id))
                let items = listed.items.filter { $0.spaceId.map(readable.contains) ?? true }
                await core.cacheIfCurrent(started, version) { [cache = core.cache] in await cache.putNotifications(items) }
                if !core.holds(started, version) { return }
                notifications = items
                unreadCount = listed.unreadCount
            } catch {
                if started != pairing { return }
                let cached = await core.cache.notifications()
                let unread = await core.cache.unreadCount()
                if started != pairing { return }
                notifications = cached
                unreadCount = unread
            }
        }
    }

    /// Nil marks everything. Local first.
    public func markRead(_ ids: [String]? = nil) {
        let started = pairing
        launch { [self] in
            if started != pairing { return }
            await core.cacheIfCurrent(started) { [cache = core.cache] in await cache.markRead(ids) }
            let cached = await core.cache.notifications()
            let unread = await core.cache.unreadCount()
            if started != pairing { return }
            notifications = cached
            unreadCount = unread
            guard let client = core.client() else { return }
            if let answer = try? await client.markNotificationsRead(ids), started == pairing {
                unreadCount = answer.unreadCount
            }
        }
    }

    public func loadPreferences() {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            if let found = try? await client.attentionPreferences(), started == pairing { preferences = found }
        }
    }

    public func savePreferences(_ wanted: AttentionPreferences) {
        let started = pairing
        guard let client = core.client() else { return }
        preferences = wanted
        launch { [self] in
            do {
                let saved = try await client.updateAttentionPreferences(wanted)
                if started == pairing { preferences = saved }
            } catch {
                if started == pairing { self.error = error.localizedDescription }
            }
        }
    }

    public func loadDevices() {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            if let found = try? await client.devices(), started == pairing { devices = found.items }
        }
    }

    public func revokeDevice(_ deviceId: String) {
        let started = pairing
        guard let client = core.client() else { return }
        launch { [self] in
            do {
                try await client.revokeDevice(deviceId)
                if started != pairing { return }
                loadDevices()
                message = "That device can no longer connect."
            } catch {
                if started == pairing { self.error = error.localizedDescription }
            }
        }
    }

    // MARK: Pairing

    /// Redeem a code, typed or scanned.
    public func pair(baseUrl: String, code: String, deviceName: String) {
        // A second code while one is being redeemed would undo it, whichever failed.
        if redeeming { return }
        redeeming = true
        let started = pairing
        // Storing the new pairing ends the old one, which moves the count.
        let mine = Counter()
        mine.set(started)
        launch { [self] in
            defer { redeeming = false }
            if started != pairing { return }
            loading = true
            error = nil
            do {
                try await core.deviceAuth.pair(
                    baseUrl: baseUrl, code: code, deviceName: deviceName.trimmed.isEmpty ? "Phone" : deviceName
                ) { [core] in
                    await core.forgetPreviousPairing()
                    mine.set(core.pairing)
                }
                guard let client = core.client(), try await core.syncAccount(mine.value, client) != nil else { return }
                core.clearRevokedNotice()
                paired = true
                loading = false
                applyBook(core.accounts.book)
                await reloadQueues()
                refresh()
                core.hooks.scheduleInboxPoll()
                core.hooks.scheduleUpload()
            } catch {
                if mine.value != pairing { return }
                let words = error.localizedDescription
                core.invalidatePairing()
                core.deviceAuth.unpair()
                paired = false
                loading = false
                self.error = words
            }
        }
    }

    public func unpair() {
        launch { [self] in
            await core.unpair()
            clearScreen()
            await reloadQueues()
        }
    }

    private func revoked() async {
        clearScreen()
        error = AppCore.revokedNotice
        await reloadQueues()
    }

    /// Everything a screen showed belonged to the pairing that has ended.
    private func clearScreen() {
        notesDebounce?.cancel()
        sharedText = nil
        scannedPairing = nil
        paired = false
        spaces = []
        destination = nil
        viewFilter = nil
        graphSpace = nil
        queued = []
        strays = []
        queuedCommands = []
        notes = []
        noteTotals = [:]
        notesSource = .server
        local = []
        reached = false
        allNotes = AllNotes()
        written = nil
        writtenClaims = []
        reread = RereadState()
        open = nil
        openingNote = false
        missions = []
        notifications = []
        unreadCount = 0
        preferences = nil
        devices = []
        review = nil
        loadingReview = false
        known = nil
        knownTruncated = false
        knownMissesRecent = false
        searchQuery = ""
        searchHits = []
        deletable = nil
        deletion = nil
        deleted = []
        canRename = false
        renaming = nil
        movableMission = nil
        moving = nil
        dismissedRecording = capture.filed
        searchDegraded = []
        searching = false
        searched = false
        loadingKnown = false
        graph = nil
        graphLayout = [:]
        loadingGraph = false
        error = nil
        loading = false
        refreshing = false
        settled = false
        allMissions = nil
        loadingMissions = false
        mission = nil
        missionTimeline = []
        loadingMission = false
        openQuestions = nil
        loadingQuestions = false
        openQuestionCount = nil
        message = nil
        savingTranscript = false
        fromCache = false
        suggestions = nil
        noteMissions = nil
        entities = nil
        pendingView = QueuedView()
        goneNote = nil
        goneMission = nil
        undo = nil
    }
}
