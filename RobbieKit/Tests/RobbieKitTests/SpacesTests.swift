import XCTest
@testable import RobbieKit

private let inesOwn = Space(id: "ines-private", name: "Ines", kind: "personal", role: "owner")
private let luciaOwn = Space(id: "lucia-private", name: "Lucia", kind: "personal", role: "owner")
private let porto = Space(id: "porto", name: "Porto", role: "editor")
private let portoReadOnly = Space(id: "porto", name: "Porto", role: "reader")
private let meridian = Space(id: "meridian", name: "Meridian", kind: "home", role: "reader")
private let team = Space(id: "halcyon", name: "Halcyon", kind: "team", role: "editor")

private func me(_ user: String, _ spaces: [Space], device: String = "device-1") -> MeResponse {
    MeResponse(user: User(id: user, displayName: user), deviceId: device, spaces: spaces)
}

/// Destinations, lost access and a phone that changes hands.
final class SpacesTests: XCTestCase {

    private let stored = Box<Data?>(nil)
    private var directory: URL!
    private var outbox: OutboxStore!
    private var commands: CommandStore!
    private var cache: NoteCache!

    override func setUp() {
        directory = temporaryDirectory(self)
        outbox = OutboxStore(directory: directory)
        commands = CommandStore(directory: directory)
        cache = NoteCache(file: nil)
    }

    /// `upgradedFrom` is the device id of a pairing older than the account book.
    private func store(upgradedFrom: String? = nil) -> AccountStore {
        let stored = stored
        return AccountStore(read: { stored.value }, write: { stored.value = $0 }, pairedBeforeFirstRun: { upgradedFrom })
    }

    private func sync(_ accounts: AccountStore) -> AccountSync {
        AccountSync(accounts: accounts, outbox: outbox, commands: commands, cache: cache)
    }

    private func recording(_ id: String, _ space: String, _ account: String?, state: OutboxNote.State = .pending) async throws {
        try Data("x".utf8).write(to: directory.appendingPathComponent("\(id).m4a"))
        try await outbox.insert(OutboxNote(
            id: id, fileName: "\(id).m4a", mediaType: "audio/mp4", byteSize: 1, contentHash: "h", durationMs: 1,
            spaceId: space, title: "title of \(id)", recordedAtEpochMs: 1, state: state, accountId: account
        ))
    }

    @discardableResult
    private func typed(_ space: String, _ account: String?) async throws -> String {
        let command = textCaptureCommand(spaceId: space, text: "a thought", title: nil).owned(by: account)
        try await commands.insert(command)
        return command.id
    }

    private func row(_ id: String) async -> OutboxNote? { await outbox.all().first { $0.id == id } }

    // MARK: The destination

    func testThePrivateSpaceIsTheDefaultEvenWhenListedLast() {
        XCTAssertEqual(defaultDestination([porto, inesOwn]), inesOwn)
        XCTAssertEqual(defaultDestination([meridian, porto]), porto)
        XCTAssertNil(defaultDestination([meridian]))
    }

    func testAReadOnlySpaceIsNeverOfferedAndOneWritableNeedsNoPicker() {
        XCTAssertEqual(destinationFor([meridian, porto], chosen: "meridian"), porto)
        XCTAssertFalse(offersDestinationChoice([inesOwn, meridian]))
        XCTAssertTrue(offersDestinationChoice([porto, meridian]))
        XCTAssertTrue(offersDestinationChoice([inesOwn, porto]))
        XCTAssertTrue(showsSpaces([inesOwn, meridian]))
        XCTAssertFalse(showsSpaces([inesOwn]))
    }

    func testTheChoiceIsRememberedPerAccountAcrossRestarts() {
        let first = store()
        first.signIn("ines", [inesOwn, porto])
        first.chooseDestination("porto")
        first.chooseViewFilter("ines-private")
        first.signOut()
        first.signIn("lucia", [luciaOwn, porto])
        XCTAssertEqual(first.book.destination, luciaOwn)
        XCTAssertNil(first.book.viewFilter)
        first.signOut()

        let restarted = store()
        restarted.signIn("ines", [inesOwn, porto])
        XCTAssertEqual(restarted.book.destination, porto)
        XCTAssertEqual(restarted.book.viewFilter, "ines-private")
        XCTAssertEqual(restarted.captureTarget("device-1"), CaptureTarget(accountId: "ines", spaceId: "porto"))
    }

    func testAChoiceThatTurnsReadOnlyFallsBackAndDoesNotComeBack() {
        let accounts = store()
        accounts.signIn("ines", [inesOwn, porto])
        accounts.chooseDestination("porto")
        accounts.signIn("ines", [inesOwn, portoReadOnly])
        XCTAssertEqual(accounts.book.destination, inesOwn)
        accounts.signIn("ines", [inesOwn, porto])
        XCTAssertEqual(accounts.book.destination, inesOwn)
    }

    func testChangingThePickerAfterRecordingStartsDoesNotMoveIt() {
        let accounts = store()
        accounts.signIn("ines", [inesOwn, porto])
        accounts.chooseDestination("porto")
        let atStart = accounts.captureTarget("device-1")
        accounts.chooseDestination("ines-private")
        XCTAssertEqual(atStart, CaptureTarget(accountId: "ines", spaceId: "porto"))
    }

    func testSomethingClaimedIsNeverFiledIntoASharedSpace() {
        let accounts = store()
        accounts.signIn("lucia", [meridian, porto])
        XCTAssertEqual(accounts.captureTarget("device-1"), CaptureTarget(accountId: "lucia", spaceId: "porto"))
        XCTAssertEqual(accounts.claimTarget(), CaptureTarget(accountId: "lucia", spaceId: ""))
    }

    func testAnUpgradedPhoneFilesIntoThePrivateSpaceNotASharedOne() async throws {
        let accounts = store(upgradedFrom: "device-1")
        let target = try XCTUnwrap(accounts.captureTarget("device-1"))
        XCTAssertEqual(target, CaptureTarget(accountId: "device:device-1", spaceId: ""))
        try await recording("offline", target.spaceId, target.accountId)
        try await recording("old", "porto", nil)

        await sync(accounts).apply(me("ines", [porto, inesOwn]))

        let offline = await row("offline"), old = await row("old")
        XCTAssertEqual(offline?.spaceId, "ines-private")
        XCTAssertEqual(offline?.accountId, "ines")
        XCTAssertEqual(old?.spaceId, "porto")
        XCTAssertEqual(old?.accountId, "ines")
    }

    // MARK: Losing access

    func testLosingASpaceRemovesItsContentAndRefusesWhatWasQueuedForIt() async throws {
        let accounts = store()
        await sync(accounts).apply(me("ines", [inesOwn, porto]))
        await cache.putMissions([
            MissionListItem(id: "m1", title: "Porto lease", state: "active", spaceId: "porto"),
            MissionListItem(id: "m2", title: "Mine", state: "active", spaceId: "ines-private"),
        ])
        await cache.putNotifications(["porto", "ines-private", nil].enumerated().map { i, space in
            BrainNotification(id: "n\(i)", spaceId: space, kind: "k", title: "t", createdAt: "2026-09-03T10:00:00Z")
        })
        try await recording("queued", "porto", "ines")
        try await recording("sent", "porto", "ines", state: .sent)
        let queued = try await typed("porto", "ines")
        let done = try await typed("porto", "ines")
        await commands.markSent(id: done)

        let lost = await sync(accounts).apply(me("ines", [inesOwn]))

        XCTAssertEqual(lost, ["porto"])
        let missions = await cache.missions()
        XCTAssertEqual(missions.map(\.id), ["m2"])
        let inbox = await cache.notifications()
        XCTAssertEqual(Set(inbox.map(\.id)), ["n1", "n2"])
        let refused = await row("queued"), sent = await row("sent")
        XCTAssertEqual(refused?.state, .refused)
        XCTAssertEqual(refused?.spaceId, "porto")
        XCTAssertEqual(refused?.lastError, "Not sent: you no longer have access to Porto.")
        XCTAssertNil(sent?.title)
        let rows = await commands.all()
        XCTAssertEqual(rows.map(\.id), [queued])
        XCTAssertEqual(rows.first?.state, .refused)
    }

    func testBecomingAReaderRefusesWhatWasQueuedAndSaysSo() async throws {
        let accounts = store()
        await sync(accounts).apply(me("ines", [inesOwn, porto]))
        try await recording("queued", "porto", "ines")
        await sync(accounts).apply(me("ines", [inesOwn, portoReadOnly]))
        let note = await row("queued")
        XCTAssertEqual(note?.lastError, "Not sent: you can now only read Porto.")
    }

    func testAnotherAccountNeitherSendsNorClaimsThePreviousOnesQueue() async throws {
        let accounts = store(upgradedFrom: "device-1")
        await sync(accounts).apply(me("ines", [inesOwn, porto]))
        try await recording("ines-note", "porto", "ines")
        try await typed("porto", "ines")
        accounts.signOut()
        await sync(accounts).apply(me("lucia", [luciaOwn, porto]))
        let uploads = await Uploader(store: outbox, accountFor: { accounts.current }) { nil }.drain()
        XCTAssertEqual(uploads, .init())
        let note = await row("ines-note")
        XCTAssertEqual(note?.accountId, "ines")
        XCTAssertEqual(note?.state, .pending)
        let rows = await commands.all()
        XCTAssertEqual(rows.first?.state, .pending)
        XCTAssertEqual(rows.first?.accountId, "ines")
    }

    func testRowsWithNoOwnerAreNotHandedToSomeoneWhoPairsAfresh() async throws {
        let accounts = store(upgradedFrom: "device-1")
        accounts.signOut()
        try await recording("orphan", "porto", nil)
        try await recording("orphan-blank", "", nil)
        await sync(accounts).apply(me("lucia", [luciaOwn, porto], device: "lucia-device"))
        let rows = await outbox.all()
        XCTAssertEqual(rows.compactMap(\.accountId), [])
    }

    func testAnAnswerThatArrivesAfterUnpairingChangesNothing() async {
        let accounts = store()
        await cache.putMissions([MissionListItem(id: "m1", title: "Porto lease", state: "active", spaceId: "porto")])
        let lost = await sync(accounts).apply(me("ines", [inesOwn]), stillCurrent: { false })
        XCTAssertNil(lost)
        XCTAssertNil(accounts.current)
        let missions = await cache.missions()
        XCTAssertEqual(missions.count, 1)
    }

    func testWithNoPrivateSpaceAndSeveralSharedOnesNothingIsChosen() async throws {
        let accounts = store()
        await sync(accounts).apply(me("ines", [porto, team]))
        XCTAssertNil(accounts.book.destination)
        let target = try XCTUnwrap(accounts.captureTarget("device-1"))
        XCTAssertEqual(target, CaptureTarget(accountId: "ines", spaceId: ""))
        try await recording("held", target.spaceId, target.accountId)
        let command = try await typed("", "ines")

        await sync(accounts).apply(me("ines", [porto]))
        var held = await row("held")
        XCTAssertEqual(held?.spaceId, "")
        XCTAssertEqual(held?.state, .pending)
        var chosen = await sync(accounts).chooseForRecording("held", spaceId: "porto")
        XCTAssertTrue(chosen)
        held = await row("held")
        XCTAssertEqual(held?.spaceId, "porto")
        chosen = await sync(accounts).chooseForRecording("held", spaceId: "porto")
        XCTAssertFalse(chosen)
        chosen = await sync(accounts).chooseForCommand(command, spaceId: "porto")
        XCTAssertTrue(chosen)
        let rows = await commands.all()
        XCTAssertEqual(rows.first?.spaceId, "porto")
    }

    func testRowsFromBeforeTheUpgradeReturnToTheSamePersonAfterAnUnpair() async throws {
        let accounts = store(upgradedFrom: "old-device")
        try await recording("legacy", "porto", nil)
        try await typed("porto", nil)
        accounts.signOut()
        let lucia = me("lucia", [luciaOwn, porto], device: "lucia-device")
        let needs = await sync(accounts).needsDeviceProof(lucia)
        XCTAssertTrue(needs)
        await sync(accounts).apply(lucia, ownedDevices: ["lucia-device"])
        var legacy = await row("legacy")
        XCTAssertNil(legacy?.accountId)
        XCTAssertFalse(accounts.book.showsRow(nil, deviceId: "lucia-device"))
        XCTAssertTrue(accounts.book.isUnclaimed(nil, deviceId: "lucia-device"))
        accounts.signOut()
        await sync(accounts).apply(
            me("ines", [inesOwn, porto], device: "new-device"), ownedDevices: ["old-device", "new-device"]
        )
        legacy = await row("legacy")
        XCTAssertEqual(legacy?.accountId, "ines")
        XCTAssertEqual(legacy?.spaceId, "porto")
        let rows = await commands.all()
        XCTAssertEqual(rows.first?.accountId, "ines")
    }

    func testAnAnswerToAnOlderRequestCannotRestoreRevokedAccess() async throws {
        let accounts = store()
        await sync(accounts).apply(me("ines", [inesOwn, porto]))
        let older = accounts.beginSync()
        let newer = accounts.beginSync()
        await sync(accounts).apply(me("ines", [inesOwn]), sync: newer)
        let version = accounts.version
        try await recording("queued", "porto", "ines")
        let late = await sync(accounts).apply(me("ines", [inesOwn, porto]), sync: older)
        XCTAssertNil(late)
        XCTAssertEqual(accounts.book.spaces, [inesOwn])
        XCTAssertEqual(accounts.version, version)
        let note = await row("queued")
        XCTAssertEqual(note?.state, .pending)
        await sync(accounts).apply(me("ines", [inesOwn, porto]))
        XCTAssertEqual(accounts.book.spaces, [inesOwn, porto])
    }

    func testRowsNobodyCanBeProvenToOwnAreClaimedOrDiscardedOnlyByHand() async throws {
        let accounts = store(upgradedFrom: "old-device")
        accounts.signOut()
        try await recording("claim-me", "", nil)
        try await recording("delete-me", "porto", nil)
        try await recording("not-mine-to-take", "halcyon", nil)
        let typedId = try await typed("porto", nil)
        let account = sync(accounts)
        await account.apply(me("lucia", [luciaOwn, porto], device: "lucia-device"))

        func strays() async -> [Stray] {
            let notes = await outbox.all()
            let queued = await commands.all()
            return account.strays(notes, queued, deviceId: "lucia-device")
        }
        var found = await strays()
        XCTAssertEqual(found.count, 4)
        XCTAssertFalse("\(found)".contains("title of") || "\(found)".contains("a thought"))
        XCTAssertEqual(found.first { $0.id == "not-mine-to-take" }?.claimable, false)
        var done = await account.claimStray("not-mine-to-take", deviceId: "lucia-device")
        XCTAssertFalse(done)
        done = await account.claimStray("claim-me", deviceId: "lucia-device")
        XCTAssertTrue(done)
        let claimed = await row("claim-me")
        XCTAssertEqual(claimed?.accountId, "lucia")
        XCTAssertEqual(claimed?.spaceId, "lucia-private")
        done = await account.claimStray(typedId, deviceId: "lucia-device")
        XCTAssertTrue(done)
        done = await account.discardStray("delete-me", deviceId: "lucia-device")
        XCTAssertTrue(done)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("delete-me.m4a").path))
        found = await strays()
        XCTAssertEqual(found.map(\.id), ["not-mine-to-take"])
        done = await account.discardStray("claim-me", deviceId: "lucia-device")
        XCTAssertFalse(done)
    }

    // MARK: A changed pairing

    func testContentCachedForAnotherAccountIsNeitherReadNorKept() async {
        let accounts = store()
        await sync(accounts).apply(me("ines", [inesOwn]))
        let owner = Box("ines-device")
        let gated = NoteCache(file: nil, readable: { accounts.book.mayReadCache(owner.value) })
        await gated.putNotes(spaceIds: ["ines-private"], [AudioEvidence(
            id: "n1", spaceId: "ines-private", ingestState: "available", createdAt: "2026-09-03T10:00:00Z"
        )])
        var notes = await gated.notes()
        XCTAssertEqual(notes.count, 1)
        accounts.signOut()
        owner.value = "lucia-device"
        notes = await gated.notes()
        XCTAssertTrue(notes.isEmpty)
        await AccountSync(accounts: accounts, outbox: outbox, commands: commands, cache: gated)
            .apply(me("lucia", [luciaOwn], device: "lucia-device"))
        notes = await gated.notes()
        XCTAssertTrue(notes.isEmpty)
    }

    func testAnAnswerAskedUnderAnOlderMembershipIsNeitherCachedNorCurrent() async {
        let accounts = store()
        let pairing = Box<Int64>(1)
        let fence = CacheFence(pairing: { pairing.value }, membership: { accounts.version })
        await sync(accounts).apply(me("ines", [inesOwn, porto]))
        let asked = accounts.version
        await sync(accounts).apply(me("ines", [inesOwn, porto]))
        XCTAssertTrue(fence.holds(1, asked), "an unchanged list keeps answers valid")
        await sync(accounts).apply(me("ines", [inesOwn]))
        XCTAssertFalse(fence.holds(1, asked))
        await fence.write(1, asked) { XCTFail("must not run") }
        pairing.value = 2
        XCTAssertFalse(fence.holds(1))
    }
}

final class NewMissionSpaceTests: XCTestCase {

    private let spaces = [
        Space(id: "p", name: "Ines", kind: "personal", role: "owner"),
        Space(id: "m", name: "Meridian", kind: "project", role: "owner"),
        Space(id: "r", name: "Halcyon", kind: "project", role: "reader"),
    ]

    func testItStartsInTheOrganizationTheFilterShows() {
        XCTAssertEqual(newMissionSpace(spaces, filter: "m", destination: "p"), "m")
        XCTAssertEqual(newMissionSpace(spaces, filter: nil, destination: "p"), "p")
        XCTAssertEqual(newMissionSpace(spaces, filter: "r", destination: "p"), "p")
        XCTAssertNil(newMissionSpace(spaces, filter: nil, destination: nil))
    }

    func testTheConfirmationNamesIt() {
        XCTAssertEqual(missionCreated(in: spaces[1]), "Mission created in Meridian.")
        XCTAssertEqual(missionCreated(in: spaces[0]), "Mission created in Personal.")
        XCTAssertEqual(missionCreated(in: nil), "Mission created.")
    }
}
