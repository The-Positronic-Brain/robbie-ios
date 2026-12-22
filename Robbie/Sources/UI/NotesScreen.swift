import RobbieKit
import SwiftUI
import UIKit

private let homeNotes = 8
private let phoneSectionId = "phone-section"

/**
 The front page: say something, and see what the brain made of everything said so far. The
 record control is docked where a thumb already is; everything above it answers "does anything
 need me", then "what did I say lately".
 */
struct NotesScreen: View {
    @Environment(RobbieModel.self) var model
    @Environment(AppServices.self) var services

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    HomeHeader()
                    InterruptedNotice()
                    NeedsYou { scroll(proxy) }
                    SuggestionsRow()
                    Shortcuts()
                    SpaceFilterChip().padding(.leading, 16).padding(.top, 12)
                    HomeMissions()
                    PhoneSection().id(phoneSectionId)
                    HomeNotesSection()
                }
                .padding(.bottom, 24)
            }
            .refreshable { await refresh() }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Theme.background)
        // Before the dock, so that a message never covers the record button.
        .robbieSnackbar()
        .safeAreaInset(edge: .bottom, spacing: 0) { CaptureDock() }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: services.networkReturns) { model.loadRenameRoute() }
        .modifier(RecordingAlerts())
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        withAnimation { proxy.scrollTo(phoneSectionId, anchor: .top) }
    }

    private func refresh() async {
        model.refresh(userInitiated: true)
        repeat {
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
        } while model.refreshing
    }
}

/// A refused microphone, or a recording the system ended.
struct RecordingAlerts: ViewModifier {
    @Environment(AppServices.self) var services

    func body(content: Content) -> some View {
        @Bindable var controller = services.recording
        content
            .alert("Microphone not allowed", isPresented: $controller.refused) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Robbie needs the microphone to record a voice note.")
            }
            .alert("Recording", isPresented: noticeShown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(services.recording.notice ?? "")
            }
    }

    private var noticeShown: Binding<Bool> {
        Binding(
            get: { services.recording.notice != nil },
            set: { if !$0 { services.recording.notice = nil } }
        )
    }
}

private struct HomeHeader: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    @ScaledMetric(relativeTo: .title) var brandSize: CGFloat = 30

    private var stale: Bool { model.fromCache && !model.reached && !model.notes.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar
            Text(homeHeadline(model.homeSummaryNow))
                .font(RobbieFont.titleLarge)
                .foregroundStyle(Theme.onBackground)
                .padding(.top, 14)
                .padding(.trailing, 12)
            // §17.3: a list that is out of date and does not say so looks current.
            if stale {
                Text("Showing what this phone remembers. Pull down when you have a connection.")
                    .font(RobbieFont.bodySmall)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .padding(.top, 6)
                    .padding(.trailing, 12)
            }
            if let error = model.error {
                ErrorBanner(text: error)
                    .padding(.top, 10)
                    .padding(.trailing, 12)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 8)
    }

    private var bar: some View {
        HStack(spacing: 10) {
            BrandMark(size: 30)
            Text("Robbie")
                .font(.system(size: brandSize, weight: .black))
                .kerning(-0.8)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            inboxButton
            Button { router.open(.settings) } label: {
                LucideIcon(.settings2).frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Settings")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.onBackground)
    }

    private var inboxButton: some View {
        let unread = model.unreadCount
        return Button { router.open(.inbox) } label: {
            LucideIcon(.bell)
                .frame(minWidth: 44, minHeight: 44)
                .overlay(alignment: .topTrailing) {
                    // Only when there is something: a badge showing "0" nags about nothing.
                    if unread > 0 { badge(min(unread, 99)) }
                }
        }
        .accessibilityLabel(unread > 0 ? "Inbox, \(unread) unread" : "Inbox")
    }

    private func badge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.dynamic(0xB3261E, 0xC62828), in: Capsule())
            .offset(x: 2, y: 2)
    }
}

private struct InterruptedNotice: View {
    @Environment(RobbieModel.self) var model

    var body: some View {
        if let words = model.interrupted {
            VStack(alignment: .leading, spacing: 4) {
                Text(words).font(RobbieFont.bodyMedium)
                Button("OK") { model.acknowledgeInterrupted() }.frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }
}

/// How each kind of attention is drawn: the map's shape for what it is about, and its colour.
private struct AttentionLook {
    var shape: NodeShape
    var outline: Outline
    var icon: Lucide
    var color: Color
    var destination: String
}

private func look(_ kind: AttentionKind) -> AttentionLook {
    switch kind {
    case .inDoubt:
        return AttentionLook(shape: .roundedSquare, outline: .solid, icon: .triangleAlert, color: GraphColors.doubt, destination: "Opens review")
    case .proposals:
        return AttentionLook(shape: .roundedSquare, outline: .dashed, icon: .quote, color: GraphColors.claim, destination: "Opens review")
    case .refused:
        return AttentionLook(shape: .circle, outline: .solid, icon: .ban, color: GraphColors.danger, destination: "Shows what is on this phone")
    case .unread:
        return AttentionLook(shape: .circle, outline: .solid, icon: .bell, color: Theme.secondary, destination: "Opens the inbox")
    case .openQuestions:
        return AttentionLook(shape: .circle, outline: .dashed, icon: .messageCircleQuestion, color: Theme.primary, destination: "Opens open questions")
    case .missionsToClose:
        return AttentionLook(shape: .diamond, outline: .solid, icon: .flag, color: GraphColors.missionText, destination: "Opens missions")
    case .failedNotes:
        return AttentionLook(shape: .hexagon, outline: .solid, icon: .fileX, color: GraphColors.danger, destination: "Opens the note")
    case .waitingToSend:
        return AttentionLook(shape: .hexagon, outline: .dotted, icon: .cloudUpload, color: GraphColors.evidence, destination: "Shows what is on this phone")
    }
}

private struct NeedsYou: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    var showPhone: () -> Void

    var body: some View {
        let summary = model.homeSummaryNow
        VStack(spacing: 0) {
            if !summary.attention.isEmpty {
                ForEach(summary.attention, id: \.kind) { item in attentionRow(item) }
            } else if summary.proposals != nil {
                CalmRow(
                    icon: .check, text: "Nothing waiting for review",
                    detail: "New proposals from your notes will show up here.", onTap: nil
                )
            } else {
                CalmRow(
                    icon: .quote, text: "Review queue",
                    detail: "Not checked yet. Open it to see what is waiting."
                ) { router.open(.review) }
            }
        }
        .padding(.vertical, 6)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.outlineVariant, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 20)
    }

    private func attentionRow(_ item: AttentionItem) -> some View {
        let style = look(item.kind)
        let words = attentionLabel(item).replacingOccurrences(of: "\(item.count) ", with: "", options: .anchored)
        return Button { open(item) } label: {
            HStack(spacing: 0) {
                NodeGlyph(shape: style.shape, outline: style.outline, color: style.color, icon: style.icon)
                Text("\(item.count)")
                    .font(RobbieFont.headlineSmall.weight(.bold))
                    .foregroundStyle(style.color)
                    .frame(minWidth: 28, alignment: .leading)
                    .padding(.leading, 14)
                Text(words)
                    .font(RobbieFont.bodyLarge)
                    .foregroundStyle(Theme.onSurface)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 8)
                LucideIcon(.chevronRight, size: 20).foregroundStyle(Theme.onSurfaceVariant)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attentionLabel(item) + ". " + style.destination)
    }

    private func open(_ item: AttentionItem) {
        switch item.kind {
        case .inDoubt, .proposals: router.open(.review)
        case .unread: router.open(.inbox)
        case .openQuestions: router.open(.questions)
        case .missionsToClose: router.open(.missions)
        case .failedNotes:
            if let failed = model.notes.first(where: { noteStage($0.ingestState) == .failed }) {
                router.open(.note(failed.id))
            }
        case .refused, .waitingToSend: showPhone()
        }
    }
}

private struct CalmRow: View {
    var icon: Lucide
    var text: String
    var detail: String
    var onTap: (() -> Void)?

    var body: some View {
        if let onTap {
            Button(action: onTap) { row }.buttonStyle(.plain)
        } else {
            row.accessibilityElement(children: .combine)
        }
    }

    private var row: some View {
        HStack(spacing: 14) {
            NodeGlyph(
                shape: .circle, outline: onTap == nil ? .solid : .dashed,
                color: onTap == nil ? GraphColors.evidence : GraphColors.claim, icon: icon
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(RobbieFont.titleMedium).foregroundStyle(Theme.onSurface)
                Text(detail).font(RobbieFont.bodyMedium).foregroundStyle(Theme.onSurfaceVariant)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if onTap != nil {
                LucideIcon(.chevronRight, size: 20).foregroundStyle(Theme.onSurfaceVariant)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

private struct SuggestionsRow: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router

    private var count: Int {
        stillWaiting(model.suggestions ?? [], decided: model.pendingView.noteDecisions)
            .filter { inView($0.spaceId, filter: model.viewFilter) }
            .count
    }

    var body: some View {
        if count > 0 {
            Button { router.open(.suggestions) } label: {
                HStack(spacing: 10) {
                    LucideIcon(.flag, size: 18)
                    Text(count == 1 ? "1 note may belong to a mission" : "\(count) notes may belong to a mission")
                        .font(RobbieFont.bodyMedium)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    LucideIcon(.chevronRight, size: 18)
                }
                .foregroundStyle(Theme.onSurfaceVariant)
                .padding(.horizontal, 20)
                .padding(.vertical, 4)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private struct Shortcuts: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    @Environment(\.dynamicTypeSize) var typeSize

    var body: some View {
        // With larger text three columns cannot hold the words, so they stack.
        let layout = typeSize > .xLarge
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        layout { tiles }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 12)
    }

    @ViewBuilder private var tiles: some View {
        let active = model.homeSummaryNow.activeMissions
        tile("What I know", "Accepted claims", .bookOpen, GraphColors.claim, .known)
        tile("Missions", active == 0 ? "Start one" : "\(active) open", .flag, GraphColors.missionText, .missions)
        tile("Belief map", "How it connects", .share2, GraphColors.entity, .graph)
    }

    private func tile(_ label: String, _ detail: String, _ icon: Lucide, _ color: Color, _ route: Route) -> some View {
        Button { router.open(route) } label: {
            VStack(alignment: .leading, spacing: 6) {
                LucideIcon(icon).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(RobbieFont.titleSmall).foregroundStyle(Theme.onSurface)
                    Text(detail).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
                }
                .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct HomeMissions: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router

    private var missions: [MissionListItem] {
        model.missions.filter {
            $0.state != "done" && $0.state != "archived" && inView($0.spaceId, filter: model.viewFilter)
        }
    }

    var body: some View {
        if !missions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .lastTextBaseline) {
                    ListHeading(text: "Missions", trailing: "\(missions.count)")
                    Button("See all") { router.open(.missions) }
                        .frame(minHeight: 44)
                        .padding(.trailing, 20)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(missions, id: \.id) { mission in MissionCard(mission: mission) }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 8)
        }
    }
}

private struct MissionCard: View {
    @Environment(Router.self) var router
    @ScaledMetric var width: CGFloat = 260
    var mission: MissionListItem

    private var accent: Color {
        switch mission.state {
        case "blocked": return GraphColors.doubt
        case "review": return Theme.primary
        default: return Theme.outlineVariant
        }
    }

    private var line: String {
        let questions = mission.openLoopCount ?? 0
        let state = missionStateName(mission.state)
        return questions > 0 ? "\(state) · \(questions) \(questions == 1 ? "question" : "questions")" : state
    }

    var body: some View {
        Button { router.open(.mission(mission.id)) } label: {
            HStack(spacing: 6) {
                MissionGlyph(state: mission.state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mission.title).font(RobbieFont.titleSmall).lineLimit(3)
                    SpaceTag(spaceId: mission.spaceId)
                    Text(line)
                        .font(RobbieFont.labelSmall)
                        .foregroundStyle(mission.state == "blocked" ? GraphColors.doubt : Theme.onSurfaceVariant)
                }
                .multilineTextAlignment(.leading)
            }
            .foregroundStyle(Theme.onSurface)
            .padding(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 14))
            .frame(minHeight: 56)
            .frame(maxWidth: width, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(accent, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Open mission")
    }
}

/// What this phone still holds: recordings and decisions not yet at the server.
private struct PhoneSection: View {
    @Environment(RobbieModel.self) var model

    var body: some View {
        let waiting = model.queued.filter { $0.state != .sent }
        let commands = model.queuedCommands.filter { $0.state != .sent }
        let here = waiting.count + commands.count
        VStack(alignment: .leading, spacing: 0) {
            if here > 0 || !model.strays.isEmpty {
                ListHeading(text: "On this phone", trailing: here > 0 ? "\(here)" : nil)
            }
            ForEach(model.strays) { stray in StrayRow(stray: stray) }
            ForEach(waiting, id: \.id) { note in QueuedRow(note: note) }
            // A different promise from recordings, so shown apart from them.
            ForEach(commands, id: \.id) { command in PendingCommandRow(command: command) }
        }
    }
}

private struct HomeNotesSection: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router

    /// What the server lists, plus what was just sent and it has not listed yet.
    private var listed: NotesPage {
        var ids: [String] = []
        if let filter = model.viewFilter {
            ids = [filter]
        } else {
            for id in model.spaces.map(\.id) + model.notes.map(\.spaceId) where !ids.contains(id) { ids.append(id) }
        }
        let filter = model.viewFilter
        let total = model.noteTotals.filter { inView($0.key, filter: filter) }.values.reduce(0, +)
        let page = NotesPage(items: model.notes.filter { inView($0.spaceId, filter: filter) }, total: total)
        return withSent(page, model.local, NotesQuery(spaceIds: ids))
    }

    var body: some View {
        let page = listed
        let notes = Array(page.items.prefix(homeNotes))
        let transcribing = model.homeSummaryNow.transcribing
        heading(transcribing)
        list(notes)
        if page.total > 0 || !model.notes.isEmpty {
            Button(page.total == 1 ? "See all 1 note" : "See all \(page.total) notes") { router.open(.allNotes) }
                .font(RobbieFont.labelLarge)
                .frame(maxWidth: .infinity, minHeight: 56)
        }
        if model.notesSource == .oldServer { OldServerNotice() }
    }

    private func heading(_ transcribing: Int) -> some View {
        Button { router.open(.allNotes) } label: {
            ListHeading(text: "Notes", trailing: transcribing > 0 ? "\(transcribing) in progress" : nil)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("See all notes")
    }

    @ViewBuilder private func list(_ notes: [NoteListItem]) -> some View {
        let waiting = model.queued.contains { $0.state != .sent }
        if !notes.isEmpty {
            ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                let day = dayLabel(note.capturedAt)
                VStack(spacing: 0) {
                    // Grouped by day on a single spine: that is how people remember when.
                    if index == 0 || dayLabel(notes[index - 1].capturedAt) != day {
                        DayMarker(day: day, first: index == 0)
                    }
                    NoteRow(note: note, last: index == notes.count - 1) { router.open(.note(note.id)) }
                }
            }
        } else if !model.settled && !model.fromCache && !waiting {
            NotesLoading()
        } else if !model.notes.isEmpty {
            Text("No notes here yet.")
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
        } else if !waiting {
            NotesEmpty(offline: !model.reached && (model.fromCache || model.error != nil))
        }
    }
}
