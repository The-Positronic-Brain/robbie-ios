import RobbieKit
import SwiftUI

/*
 What this person is working toward: the list, a new one, one in full and every open question.
 Only a person moves a mission, and a move made offline says it is still waiting to send.
 */

/// Text and fill of the one primary mission action.
private let missionFill = Color.dynamic(0x8A6508, 0xC99412)

struct MissionsScreen: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router

    /// Offline and never loaded: the open missions this phone remembers, not nothing.
    private var known: [MissionListItem]? {
        let all = model.allMissions ?? (model.missions.isEmpty ? nil : model.missions)
        return all?.filter { inView($0.spaceId, filter: model.viewFilter) }
    }

    private var pending: [PendingMission] {
        model.pendingView.newMissions.filter { inView($0.spaceId, filter: model.viewFilter) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                SpaceFilterChip().padding(.horizontal, 16).padding(.vertical, 4)
                if let error = model.error {
                    ErrorBanner(text: error).padding(.horizontal, 16).padding(.vertical, 8)
                }
                refused
                content
            }
            .padding(.bottom, 96)
        }
        .background(Theme.background)
        .refreshable {
            model.loadMissions()
            await waitWhile { model.loadingMissions }
        }
        .overlay(alignment: .bottomTrailing) { newButton }
        .navigationTitle("Missions")
        .navigationBarTitleDisplayMode(.large)
        .robbieSnackbar()
        .onAppear { model.loadMissions() }
    }

    private var newButton: some View {
        Button { router.open(.newMission) } label: {
            HStack(spacing: 10) {
                LucideIcon(.plus, size: 22)
                Text("New mission").font(RobbieFont.labelLarge.weight(.semibold))
            }
            .foregroundStyle(GraphColors.onNode)
            .padding(.horizontal, 20)
            .frame(minHeight: 56)
            .background(missionFill, in: RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        }
        .buttonStyle(.plain)
        .padding(16)
    }

    /// Above every state: a refusal is read whatever the list beneath it could or could not load.
    @ViewBuilder private var refused: some View {
        let refused = model.pendingView.refusedMissions
        if !refused.isEmpty {
            ListHeading(text: "Needs your attention", trailing: "\(refused.count)")
            ForEach(refused) { mission in
                RefusedMissionCard(mission: mission) { model.dismissCommand(mission.command) }
            }
        }
    }

    @ViewBuilder private var content: some View {
        let known = known
        let pending = pending
        if known == nil && model.loadingMissions {
            MissionsLoading()
        } else if known == nil && pending.isEmpty {
            KindEmptyState(
                shape: .diamond, color: GraphColors.mission, icon: .flag, title: "Missions are not loaded",
                detail: "This phone could not reach the brain. Pull down to try again.",
                action: "Try again", onAction: { model.loadMissions() }
            )
        } else if known?.isEmpty == true && pending.isEmpty {
            KindEmptyState(
                shape: .diamond, color: GraphColors.mission, icon: .flag, title: "No missions yet",
                detail: "A mission is something you are working toward. Notes and claims can be filed under it, "
                    + "and agents pick it up where you left off.",
                outline: .dashed, action: "Start a mission", onAction: { router.open(.newMission) }
            )
        } else {
            waiting(pending, stale: known == nil)
            if let known, !known.isEmpty {
                MissionsSummary(missions: known)
                groups(known)
            }
        }
    }

    @ViewBuilder private func waiting(_ pending: [PendingMission], stale: Bool) -> some View {
        if !pending.isEmpty {
            ListHeading(text: "Waiting to send", trailing: "\(pending.count)")
            ForEach(pending) { PendingMissionCard(mission: $0) }
        }
        if stale { QuietLine(text: "The rest could not be loaded. Pull down to try again.") }
    }

    private func groups(_ known: [MissionListItem]) -> some View {
        ForEach(groupMissions(known), id: \.kind) { group in
            ListHeading(
                text: group.kind.title, trailing: "\(group.missions.count)",
                color: group.kind == .needsYou ? Theme.primary : Theme.onBackground
            )
            ForEach(group.missions) { mission in
                MissionCard(mission: mission, movingTo: model.pendingView.missionMoves[mission.id])
            }
        }
    }
}

/// Two numbers that send somewhere: open questions, and missions only a person can close.
private struct MissionsSummary: View {
    @Environment(Router.self) var router
    var missions: [MissionListItem]

    var body: some View {
        let questions = openQuestionTotal(missions)
        let active = missions.filter { $0.state == MissionStates.active }.count
        HStack(spacing: 10) {
            tile("\(active)", active == 1 ? "active mission" : "active missions", GraphColors.missionText, .flag)
            Button { router.open(.questions) } label: {
                // Unknown is a dash, never a zero.
                tile(
                    questions.map(String.init) ?? "–", questions == 1 ? "open question" : "open questions",
                    Theme.primary, .messageCircleQuestion
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private func tile(_ value: String, _ label: String, _ color: Color, _ icon: Lucide) -> some View {
        HStack(spacing: 10) {
            LucideIcon(icon, size: 22).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(RobbieFont.headlineSmall.weight(.bold)).foregroundStyle(color)
                Text(label).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

private struct MissionCard: View {
    @Environment(Router.self) var router
    var mission: MissionListItem
    var movingTo: String?

    private var closed: Bool { mission.state == MissionStates.done || mission.state == MissionStates.abandoned }

    private var border: Color {
        switch mission.state {
        case MissionStates.review: return Theme.primary
        case MissionStates.blocked: return GraphColors.doubt
        default: return Theme.outlineVariant
        }
    }

    var body: some View {
        Button { router.open(.mission(mission.id)) } label: {
            HStack(alignment: .top, spacing: 10) {
                MissionGlyph(state: mission.state, size: 48)
                words
            }
            .padding(EdgeInsets(top: 12, leading: 10, bottom: 12, trailing: 16))
            .card(border: border)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .accessibilityValue(missionStateName(mission.state))
        .accessibilityHint("Open mission")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(mission.title)
                .font(RobbieFont.titleMedium)
                .foregroundStyle(closed ? Theme.onSurfaceVariant : Theme.onSurface)
                .lineLimit(2)
            SpaceTag(spaceId: mission.spaceId)
            if let objective = mission.objective, !objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(objective)
                    .font(RobbieFont.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .lineLimit(2)
            }
            pills.padding(.top, 4)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stateColor: Color {
        switch mission.state {
        case MissionStates.review: return Theme.primary
        case MissionStates.blocked: return GraphColors.doubt
        case MissionStates.active: return GraphColors.missionText
        default: return Theme.onSurfaceVariant
        }
    }

    private var pills: some View {
        FlowLayout {
            Pill(label: missionStateName(mission.state), color: stateColor)
            if let open = mission.openLoopCount, open > 0 {
                Pill(label: open == 1 ? "1 open question" : "\(open) open questions", color: Theme.primary)
            }
            if let doubts = mission.claimsInDoubt, doubts > 0 {
                Pill(label: doubts == 1 ? "1 claim in doubt" : "\(doubts) claims in doubt", color: GraphColors.doubt)
            }
            if let due = mission.dueAt { Pill(label: dueLabel(due)) }
            // A move made here and not yet confirmed: said, not guessed at.
            if let movingTo {
                Pill(label: "Moving to \(missionStateName(movingTo).lowercased()) · waiting to send", color: Theme.primary)
            }
        }
    }
}

private struct PendingMissionCard: View {
    var mission: PendingMission

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            MissionGlyph(state: MissionStates.draft, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(mission.title).font(RobbieFont.titleMedium).lineLimit(2)
                SpaceTag(spaceId: mission.spaceId)
                if !mission.objective.isEmpty {
                    Text(mission.objective)
                        .font(RobbieFont.bodyMedium)
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .lineLimit(2)
                }
                FlowLayout {
                    Pill(
                        label: mission.spaceId.isEmpty
                            ? "Choose where to save it on the home screen" : "Waiting to send",
                        color: Theme.primary
                    )
                    Pill(label: mission.willBe == MissionStates.active ? "Will start" : "Draft")
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 12, leading: 10, bottom: 12, trailing: 16))
        .card()
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityValue("Waiting to send")
    }
}

/// A creation that did not go as asked: the reason stays here until the person has read it.
private struct RefusedMissionCard: View {
    var mission: RefusedMission
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(mission.title.isEmpty ? "A mission you created" : mission.title)
                .font(RobbieFont.titleMedium)
                .lineLimit(2)
            Text(mission.reason).font(RobbieFont.bodyMedium)
            Button("Got it", action: onDismiss)
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(Theme.onErrorContainer)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.errorContainer, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
    }
}

private struct MissionsLoading: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<3, id: \.self) { row($0) }
        }
        .padding(16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading missions")
    }

    private func row(_ index: Int) -> some View {
        HStack(spacing: 12) {
            Canvas { context, size in
                let path = nodePath(
                    .diamond, center: CGPoint(x: size.width / 2, y: size.height / 2), radius: size.width * 0.34
                )
                context.stroke(path, with: .color(Theme.outlineVariant), style: nodeStroke(1.6, .dotted))
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(Theme.surfaceVariant).frame(width: CGFloat(200 - index * 40), height: 14)
                Capsule().fill(Theme.surfaceVariant).frame(width: 120, height: 10)
            }
        }
        .frame(height: 84)
    }
}

// MARK: - A new mission

struct NewMissionScreen: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    @State var title = ""
    @State var objective = ""
    @State var doneWhen = ""
    @State var start = true
    @State var tried = false
    /// Chosen on this form; nil while it follows the list's filter.
    @State var chosen: String?

    private var space: Space? {
        let id = chosen ?? newMissionSpace(model.spaces, filter: model.viewFilter, destination: model.destination?.id)
        return model.spaces.first { $0.id == id }
    }

    private var problem: String? { missionDraftProblem(title: title, objective: objective) }

    var body: some View {
        // The bar is below the scroll view, not over it, so that nothing typed hides behind it.
        VStack(spacing: 0) {
            page
            bottomBar
        }
        .background(Theme.background)
        .navigationTitle("New mission")
        .navigationBarTitleDisplayMode(.large)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                intro
                if let error = model.error { ErrorBanner(text: error) }
                organization
                fields
                startToggle
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder private var organization: some View {
        if offersDestinationChoice(model.spaces) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Organization")
                    .font(RobbieFont.labelMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                DestinationChip(destination: space, onChoose: { chosen = $0 })
            }
        }
    }

    /// The diamond it will be, in the state it will start in.
    private var intro: some View {
        HStack(spacing: 12) {
            MissionGlyph(state: start ? MissionStates.active : MissionStates.draft, size: 56)
            Text(
                "Something you are working toward. Notes and claims can be filed under it, and only you can close it."
            )
            .font(RobbieFont.bodyMedium)
            .foregroundStyle(Theme.onSurfaceVariant)
        }
    }

    @ViewBuilder private var fields: some View {
        LabelledField(
            label: "Name", placeholder: "Porto office lease", text: $title, lines: 1,
            invalid: tried && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
        .onChange(of: title) { _, value in
            if value.count > 300 { title = String(value.prefix(300)) }
        }
        LabelledField(
            label: "What is it for?", placeholder: "Sign a lease for the Porto office before March",
            text: $objective, lines: 3,
            invalid: tried && objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
        LabelledField(
            label: "Done when… (optional)", placeholder: "The lease is signed and filed", text: $doneWhen, lines: 2,
            support: "What finished looks like, so it can be checked later."
        )
    }

    private var startToggle: some View {
        Toggle(isOn: $start) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Start it now").font(RobbieFont.titleSmall)
                Text(start ? "It begins as active." : "It stays a draft until you start it.")
                    .font(RobbieFont.bodySmall)
                    .foregroundStyle(Theme.onSurfaceVariant)
            }
        }
        .frame(minHeight: 56)
    }

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if tried, let problem {
                Text(problem).font(RobbieFont.bodyMedium).foregroundStyle(Theme.error)
            }
            Button(action: create) {
                HStack(spacing: 8) {
                    LucideIcon(.flag, size: 20)
                    Text(start ? "Create and start" : "Save as draft").font(RobbieFont.labelLarge.weight(.semibold))
                }
                .foregroundStyle(GraphColors.onNode)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(missionFill, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(Theme.background)
    }

    private func create() {
        tried = true
        guard problem == nil else { return }
        let router = router
        model.createMission(
            title: title, objective: objective, definitionOfDone: doneWhen, start: start, spaceId: space?.id
        ) {
            router.close(.newMission)
        }
    }
}

/// A text field with its name above it, growing from `lines` lines.
struct LabelledField: View {
    var label: String
    var placeholder: String
    @Binding var text: String
    var lines = 1
    var support: String?
    var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(RobbieFont.labelMedium)
                .foregroundStyle(invalid ? Theme.error : Theme.onSurfaceVariant)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(lines...max(lines, 6))
                .textInputAutocapitalization(.sentences)
                .padding(12)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(invalid ? Theme.error : Theme.outline, lineWidth: 1))
                .accessibilityLabel(label)
            if let support {
                Text(support).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
            }
        }
    }
}

// MARK: - One mission

struct MissionScreen: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    var missionId: String
    @State var confirming: Move?
    @State var editingAbout = false

    struct Move: Identifiable {
        var action: MissionAction
        var id: String { action.toState }
    }

    private var shown: MissionSnapshot? { model.mission?.mission.id == missionId ? model.mission : nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let error = model.error {
                    ErrorBanner(text: error).padding(.horizontal, 16).padding(.vertical, 8)
                }
                if let shown { content(shown) } else { unavailable }
            }
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .refreshable {
            model.openMission(missionId)
            await waitWhile { model.loadingMission }
        }
        .navigationTitle(shown?.mission.title ?? "Mission")
        .navigationBarTitleDisplayMode(.large)
        .robbieSnackbar()
        .modifier(RecordingAlerts())
        .onAppear { model.openMission(missionId) }
        .task(id: shown?.mission.spaceId) {
            if shown != nil { model.loadMovable(missionId) }
        }
        .sheet(item: $confirming) { move in
            MoveSheet(action: move.action) { reason in
                model.moveMission(missionId, toState: move.action.toState, reason: reason)
            }
        }
        .sheet(isPresented: $editingAbout) {
            if let shown { entitiesSheet(shown) }
        }
    }

    @ViewBuilder private var unavailable: some View {
        if model.goneMission == missionId {
            KindEmptyState(
                shape: .diamond, color: GraphColors.mission, icon: .flag, title: "This mission is no longer here",
                detail: "It was moved or deleted, or it is in an organization you can no longer see."
            )
        } else if model.loadingMission {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(48)
                .accessibilityLabel("Loading the mission")
        } else {
            KindEmptyState(
                shape: .diamond, color: GraphColors.mission, icon: .flag, title: "Could not open this mission",
                detail: "Pull down to try again when there is a connection.",
                action: "Try again", onAction: { model.openMission(missionId) }
            )
        }
    }

    @ViewBuilder private func content(_ snapshot: MissionSnapshot) -> some View {
        let mission = snapshot.mission
        let queuedMove = model.pendingView.missionMoves[missionId]
        MissionHero(snapshot: snapshot)
        if let queuedMove { MovingRow(state: queuedMove) }
        MissionActions(
            state: mission.state, saving: queuedMove != nil, onMoveOrganization: moveAction(mission)
        ) { action in
            if action.needsReason || action.closes {
                confirming = Move(action: action)
            } else {
                model.moveMission(missionId, toState: action.toState, reason: nil)
            }
        }
        // Absent from an older server, and then none of this is offered.
        if let notes = missionNotes(snapshot, decisions: model.pendingView.noteDecisions) {
            capture(mission)
            MissionNoteSections(snapshot: snapshot, notes: notes) {
                model.loadEntities(mission.spaceId)
                editingAbout = true
            }
        }
        questions(snapshot)
        MissionClaims(snapshot: snapshot)
        MissionDecisions(decisions: snapshot.recentDecisions)
        history(mission.title)
    }

    /// Nil where this person may not move it, or there is nowhere to move it.
    private func moveAction(_ mission: Mission) -> (() -> Void)? {
        guard model.mayMove(mission.id, from: mission.spaceId) else { return nil }
        return { model.askMoveMission(mission.id, from: mission.spaceId) }
    }

    @ViewBuilder private func capture(_ mission: Mission) -> some View {
        if canWrite(model.spaces, mission.spaceId) && !isTerminalMissionState(mission.state) {
            MissionCapture(spaceId: mission.spaceId, missionId: mission.id, missionTitle: mission.title)
        }
        let unsent = model.local.filter { !$0.sent && $0.item.missionId == mission.id }.count
        if unsent > 0 {
            QuietLine(
                text: unsent == 1 ? "1 note for this mission is waiting to send."
                    : "\(unsent) notes for this mission are waiting to send."
            )
        }
    }

    @ViewBuilder private func questions(_ snapshot: MissionSnapshot) -> some View {
        let mission = snapshot.mission
        let questions = orderOpenQuestions(snapshot.openLoops.map {
            OpenQuestion(loop: $0, missionId: mission.id, missionTitle: mission.title, spaceId: mission.spaceId)
        })
        ListHeading(text: "Open questions", trailing: "\(questions.count)")
        if questions.isEmpty { QuietLine(text: "Nothing unresolved on this mission.") }
        ForEach(questions) { QuestionCard(question: $0, showMission: false) }
    }

    @ViewBuilder private func history(_ title: String) -> some View {
        let timeline = timelineNewestFirst(model.missionTimeline)
        ListHeading(text: "History", trailing: timeline.isEmpty ? nil : "\(timeline.count)")
        if timeline.isEmpty {
            QuietLine(text: model.loadingMission ? "Reading the history…" : "No history could be read.")
        }
        ForEach(Array(timeline.enumerated()), id: \.offset) { index, entry in
            TimelineRow(entry: entry, last: index == timeline.count - 1, missionTitle: title)
        }
    }

    private func entitiesSheet(_ snapshot: MissionSnapshot) -> some View {
        let spaceId = snapshot.mission.spaceId
        let selected = model.pendingView.entities[missionId] ?? snapshot.entities.map(\.id)
        return EntitiesSheet(entities: model.entities?.of(spaceId), selected: Set(selected)) { ids in
            model.setMissionEntities(spaceId: spaceId, missionId: missionId, entityIds: ids)
        }
    }
}

private struct MissionHero: View {
    var snapshot: MissionSnapshot

    private var mission: Mission { snapshot.mission }

    private var stateColor: Color {
        switch mission.state {
        case MissionStates.review: return Theme.primary
        case MissionStates.blocked: return GraphColors.doubt
        default: return GraphColors.missionText
        }
    }

    private var meta: String {
        [mission.dueAt.map { dueLabel($0) }, mission.updatedAt.map { "Changed \(relativeLabel($0))" }]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SpaceTag(spaceId: mission.spaceId)
            HStack(spacing: 12) {
                MissionGlyph(state: mission.state, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Pill(label: missionStateName(mission.state), color: stateColor)
                    if !meta.isEmpty {
                        Text(meta).font(RobbieFont.labelMedium).foregroundStyle(Theme.onSurfaceVariant)
                    }
                }
            }
            if !mission.objective.isEmpty { Text(mission.objective).font(RobbieFont.bodyLarge) }
            if let why = mission.stateReason, !why.isEmpty {
                Text("Why: \(why)").font(RobbieFont.bodyMedium.italic()).foregroundStyle(Theme.onSurfaceVariant)
            }
            if let done = mission.definitionOfDone, !done.isEmpty { doneWhen(done) }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func doneWhen(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            LucideIcon(.circleCheck, size: 20).foregroundStyle(GraphColors.missionText)
            VStack(alignment: .leading, spacing: 2) {
                Text("Done when").font(RobbieFont.labelMedium).foregroundStyle(GraphColors.missionText)
                Text(text).font(RobbieFont.bodyMedium)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(GraphColors.mission.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

private struct MovingRow: View {
    var state: String

    var body: some View {
        HStack(spacing: 8) {
            LucideIcon(.cloudUpload, size: 18)
            Text("Moving to \(missionStateName(state).lowercased()) is waiting to send.")
                .font(RobbieFont.bodyMedium)
        }
        .foregroundStyle(Theme.onSurfaceVariant)
        .frame(minHeight: 40)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

private struct MissionActions: View {
    var state: String
    var saving: Bool
    var onMoveOrganization: (() -> Void)?
    var onAction: (MissionAction) -> Void

    var body: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(missionActions(state), id: \.toState) { button($0) }
            // A queued change of state goes first: the move names the version seen.
            if let onMoveOrganization {
                Button("Move to another organization", action: onMoveOrganization)
                    .font(RobbieFont.labelLarge)
                    .buttonStyle(.borderless)
                    .frame(minHeight: 48)
            }
        }
        .disabled(saving)
        .opacity(saving ? 0.5 : 1)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func button(_ action: MissionAction) -> some View {
        let color: Color = action.primary ? GraphColors.onNode
            : action.toState == MissionStates.abandoned ? GraphColors.danger : Theme.onSurface
        return Button { onAction(action) } label: {
            Text(action.label)
                .font(RobbieFont.labelLarge.weight(action.primary ? .semibold : .medium))
                .foregroundStyle(color)
                .padding(.horizontal, 20)
                .frame(minHeight: 48)
                .background(action.primary ? missionFill : .clear, in: Capsule())
                .overlay(Capsule().stroke(Theme.outline, lineWidth: action.primary ? 0 : 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The reason a move needs, asked before it is made.
private struct MoveSheet: View {
    @Environment(\.dismiss) var dismiss
    var action: MissionAction
    var onConfirm: (String?) -> Void
    @State var reason = ""

    private var explanation: String {
        switch action.toState {
        case MissionStates.done:
            return "Only a person closes a mission. Say what finished it, so it can be checked later."
        case MissionStates.abandoned: return "The mission and its history are kept. Say why it stops here."
        case MissionStates.blocked: return "Say what it is waiting on."
        default: return "This is recorded on the mission's history."
        }
    }

    private var blank: Bool { reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            FittedSheet {
                VStack(alignment: .leading, spacing: 10) {
                    Text(explanation).font(RobbieFont.bodyMedium)
                    LabelledField(
                        label: action.needsReason ? "Reason" : "Reason (optional)", placeholder: "",
                        text: $reason, lines: 2
                    )
                }
                .padding(20)
            }
            .navigationTitle("\(action.label)?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action.label) {
                        onConfirm(reason)
                        dismiss()
                    }
                    .disabled(action.needsReason && blank)
                }
            }
        }
    }
}

private struct MissionClaims: View {
    @Environment(Router.self) var router
    var snapshot: MissionSnapshot

    var body: some View {
        let doubts = snapshot.claimsNeedingReview
        let contradictions = snapshot.openContradictions
        if !doubts.isEmpty || !contradictions.isEmpty {
            ListHeading(text: "Needs a second look", trailing: "\(doubts.count + contradictions.count)")
            ForEach(doubts) { claim in
                ClaimLine(
                    statement: claim.statement, detail: claim.reason.isEmpty ? nil : claim.reason,
                    standing: .inDoubt, onTap: { router.open(.review) }
                )
            }
            ForEach(contradictions) { pair in
                ClaimLine(
                    statement: pair.claimAStatement, detail: "Contradicts: \(pair.claimBStatement)",
                    standing: .contested
                )
            }
        }
        if !snapshot.verifiedClaims.isEmpty {
            ListHeading(text: "What it rests on", trailing: "\(snapshot.verifiedClaims.count)")
            ForEach(snapshot.verifiedClaims) { ClaimLine(statement: $0.statement, standing: .held) }
        }
    }
}

/// A claim in a mission, drawn with its standing: the same encodings as on the map.
private struct ClaimLine: View {
    var statement: String
    var detail: String?
    var standing: ClaimStanding
    var onTap: (() -> Void)?

    var body: some View {
        if let onTap {
            Button(action: onTap) { row }
                .buttonStyle(.plain)
                .accessibilityValue(standing.label)
                .accessibilityHint("Open review")
        } else {
            row.accessibilityElement(children: .combine).accessibilityValue(standing.label)
        }
    }

    private var detailColor: Color {
        switch standing {
        case .contested: return GraphColors.danger
        case .inDoubt: return GraphColors.doubt
        default: return Theme.onSurfaceVariant
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 10) {
            ClaimGlyph(standing: standing, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(spokenVoices(statement)).font(RobbieFont.bodyLarge)
                if let detail {
                    Text(spokenVoices(detail)).font(RobbieFont.bodySmall).foregroundStyle(detailColor)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 48)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

private struct MissionDecisions: View {
    var decisions: [MissionDecision]

    var body: some View {
        if !decisions.isEmpty {
            ListHeading(text: "Decisions", trailing: "\(decisions.count)")
            ForEach(decisions) { row($0) }
        }
    }

    private func row(_ decision: MissionDecision) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(decision.title).font(RobbieFont.titleSmall)
            if !decision.statement.isEmpty {
                Text(spokenVoices(decision.statement)).font(RobbieFont.bodyMedium).foregroundStyle(Theme.onSurfaceVariant)
            }
            if let at = decision.decidedAt {
                Text(relativeLabel(at)).font(RobbieFont.labelSmall).foregroundStyle(Theme.onSurfaceVariant)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// One event on the history spine: a small dot in the colour of what it was about.
private struct TimelineRow: View {
    var entry: TimelineEntry
    var last: Bool
    var missionTitle: String

    var body: some View {
        let line = describeTimeline(entry)
        HStack(alignment: .top, spacing: 10) {
            Color.clear.frame(width: 24, height: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.text).font(RobbieFont.bodyMedium)
                if let detail = line.detail, detail != missionTitle {
                    Text(detail).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
                }
                Text(relativeLabel(entry.occurredAt))
                    .font(RobbieFont.labelSmall)
                    .foregroundStyle(Theme.onSurfaceVariant)
            }
            .padding(.top, 4)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(alignment: .leading) { spine(line.kind) }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }

    private func color(_ kind: String) -> Color {
        switch kind {
        case "mission": return GraphColors.mission
        case "question": return Theme.primary
        case "claim": return GraphColors.claim
        case "decision": return GraphColors.evidence
        default: return Theme.outline
        }
    }

    private func spine(_ kind: String) -> some View {
        Canvas { context, size in
            let x = size.width / 2
            let y: CGFloat = 14
            var line = Path()
            line.move(to: CGPoint(x: x, y: 0))
            line.addLine(to: CGPoint(x: x, y: last ? y : size.height))
            context.stroke(line, with: .color(Theme.outlineVariant), lineWidth: 2)
            let dot = kind == "mission"
                ? nodePath(.diamond, center: CGPoint(x: x, y: y), radius: 5)
                : nodePath(.circle, center: CGPoint(x: x, y: y), radius: 5)
            context.fill(dot, with: .color(color(kind)))
        }
        .frame(width: 24)
        .accessibilityHidden(true)
    }
}

// MARK: - Open questions

struct OpenQuestionsScreen: View {
    @Environment(RobbieModel.self) var model

    private var questions: [OpenQuestion]? {
        model.openQuestions?.filter { inView($0.spaceId, filter: model.viewFilter) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                SpaceFilterChip().padding(.horizontal, 16).padding(.vertical, 4)
                if let error = model.error {
                    ErrorBanner(text: error).padding(.horizontal, 16).padding(.vertical, 8)
                }
                content
            }
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .refreshable {
            model.loadOpenQuestions()
            await waitWhile { model.loadingQuestions }
        }
        .navigationTitle("Open questions")
        .navigationBarTitleDisplayMode(.large)
        .robbieSnackbar()
        .onAppear { model.loadOpenQuestions() }
    }

    @ViewBuilder private var content: some View {
        let questions = questions
        if questions == nil && model.loadingQuestions {
            ProgressView().frame(maxWidth: .infinity).padding(48).accessibilityLabel("Loading open questions")
        } else if let questions {
            if questions.isEmpty {
                KindEmptyState(
                    shape: .circle, color: GraphColors.evidence, icon: .check, title: "No open questions",
                    detail: "When something is waiting on an answer, a risk or a follow-up, it shows up here, "
                        + "with or without a mission.",
                    outline: .solid
                )
            } else {
                hint(questions.filter { openQuestionState($0.loop) == .proposed }.count)
                ForEach(questions) { QuestionCard(question: $0, showMission: true) }
            }
        } else {
            KindEmptyState(
                shape: .circle, color: Theme.primary, icon: .messageCircleQuestion, title: "Questions are not loaded",
                detail: "This phone could not reach the brain. Pull down to try again.",
                action: "Try again", onAction: { model.loadOpenQuestions() }
            )
        }
    }

    @ViewBuilder private func hint(_ proposals: Int) -> some View {
        if proposals > 0 {
            QuietLine(
                text: proposals == 1
                    ? "An agent suggested an answer to one of these. Accept it, or answer in your own words."
                    : "Agents suggested answers to \(proposals) of these. Accept them, or answer in your own words."
            )
        }
    }
}

struct QuestionCard: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    var question: OpenQuestion
    var showMission: Bool
    @State var answering = false
    @State var answer = ""

    private var loop: OpenLoop { question.loop }
    private var queued: Bool { model.pendingView.answeredLoops.contains(loop.id) }
    private var overdue: Bool { openQuestionState(loop) == .overdue }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SpaceTag(spaceId: question.spaceId)
            if showMission, let title = question.missionTitle, let id = question.missionId { missionRow(title, id) }
            head
            if queued {
                HStack(spacing: 8) {
                    LucideIcon(.cloudUpload, size: 16)
                    Text("Your answer is waiting to send.").font(RobbieFont.labelMedium)
                }
                .foregroundStyle(Theme.primary)
            } else {
                answers
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(border: loop.proposedAnswer != nil ? Theme.primary : Theme.outlineVariant)
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        #if DEBUG
        .onAppear { if DemoLaunch.startsAnswering { answering = true } }
        #endif
    }

    private func missionRow(_ title: String, _ id: String) -> some View {
        Button { router.open(.mission(id)) } label: {
            HStack(spacing: 6) {
                MissionGlyph(state: MissionStates.active, size: 22)
                Text(title).font(RobbieFont.labelLarge).foregroundStyle(GraphColors.missionText)
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Open mission")
    }

    private var head: some View {
        let accent = overdue ? GraphColors.doubt : Theme.primary
        return HStack(alignment: .top, spacing: 10) {
            NodeGlyph(
                shape: .circle, outline: .dashed, color: accent,
                icon: overdue ? .clock : .messageCircleQuestion, size: 36
            )
            VStack(alignment: .leading, spacing: 4) {
                Text(loop.question).font(RobbieFont.titleMedium)
                pills
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var pills: some View {
        FlowLayout {
            if !(loop.loopType == "waiting_on" && loop.blockedOn != nil) {
                Pill(label: loopTypeName(loop.loopType))
            }
            if let on = loop.blockedOn { Pill(label: "Waiting on \(on)") }
            if overdue {
                Pill(label: "Overdue", color: GraphColors.doubt)
            } else if let due = loop.dueAt {
                Pill(label: dueLabel(due))
            }
        }
    }

    @ViewBuilder private var answers: some View {
        if let proposal = loop.proposedAnswer { proposalBox(proposal) }
        if answering {
            answerField
        } else {
            Button { answering = true } label: {
                HStack(spacing: 8) {
                    LucideIcon(.penLine, size: 18)
                    Text(loop.proposedAnswer == nil ? "Answer" : "Answer in my own words")
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
        }
    }

    private func proposalBox(_ proposal: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                LucideIcon(.bot, size: 16)
                Text(loop.proposedAt.map { "An agent suggests, \(relativeLabel($0))" } ?? "An agent suggests")
                    .font(RobbieFont.labelMedium)
            }
            .foregroundStyle(Theme.onSurfaceVariant)
            Text("“\(proposal)”").font(RobbieFont.bodyLarge)
            Text("Not settled until you accept it.")
                .font(RobbieFont.bodySmall)
                .foregroundStyle(Theme.onSurfaceVariant)
            HStack(spacing: 8) {
                Button { model.answerQuestion(question, answer: proposal) } label: {
                    HStack(spacing: 6) {
                        LucideIcon(.check, size: 18)
                        Text("Accept")
                    }
                }
                .buttonStyle(FilledButtonStyle(minHeight: 44))
                .fixedSize()
                Button("Dismiss") { model.dismissProposedAnswer(question) }
                    .buttonStyle(OutlinedButtonStyle(minHeight: 44))
                    .fixedSize()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private var answerField: some View {
        let blank = answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("Your answer", text: $answer, axis: .vertical)
                .lineLimit(1...5)
                .padding(12)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline, lineWidth: 1))
            Button {
                model.answerQuestion(question, answer: answer)
                answer = ""
                answering = false
            } label: {
                LucideIcon(.send, size: 22).frame(minWidth: 44, minHeight: 44)
            }
            .disabled(blank)
            .accessibilityLabel("Send answer")
        }
    }
}
