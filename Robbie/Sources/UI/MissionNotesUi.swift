import RobbieKit
import SwiftUI

/*
 Notes in missions (server ADR 0027). A link a person confirmed carries Memory Gold; a
 suggestion is drawn neutral and does nothing until tapped.
 */

/// Whether this person may decide anything in `spaceId`; read-only members only see.
func canWrite(_ spaces: [Space], _ spaceId: String) -> Bool {
    spaces.writable().contains { $0.id == spaceId }
}

private func noteIcon(_ kind: String) -> Lucide { kind == noteKindAudio ? .mic : .fileText }

private func nameOf(_ title: String?) -> String {
    guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "Untitled note" }
    return title
}

private struct Muted: View {
    var text: String

    var body: some View {
        Text(text).font(RobbieFont.bodyMedium).foregroundStyle(Theme.onSurfaceVariant)
    }
}

/// Where a capture made from a mission goes. Said, and not changeable.
private struct MissionDestination: View {
    @Environment(RobbieModel.self) var model
    var spaceId: String
    var missionTitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let space = model.spaces.first(where: { $0.id == spaceId }) {
                Muted(text: "Saving to \(space.label) · \(audience(space))")
            }
            Muted(text: "For \(missionTitle)")
        }
        .accessibilityElement(children: .combine)
    }
}

/// The claims a linked note supports, each with its own standing: linking accepts nothing.
private struct LinkedClaims: View {
    var claims: [LinkedNoteClaim]
    private let shown = 3

    var body: some View {
        ForEach(claims.prefix(shown)) { row($0) }
        if claims.count > shown { Muted(text: "and \(claims.count - shown) more") }
    }

    private func row(_ claim: LinkedNoteClaim) -> some View {
        let standing: ClaimStanding = claim.needsReviewReason != nil ? .inDoubt
            : claim.reviewState == "accepted" ? .held : .proposed
        return HStack(alignment: .top, spacing: 6) {
            ClaimGlyph(standing: standing, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(claim.statement).font(RobbieFont.bodySmall)
                Text(standing.label).font(RobbieFont.labelSmall).foregroundStyle(Theme.onSurfaceVariant)
                if let notice = sourceCorrectedNotice(claim.sourceCorrected, accepted: claim.reviewState == "accepted") {
                    Text(notice).font(RobbieFont.labelSmall).foregroundStyle(GraphColors.doubt)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LinkedNoteCard: View {
    @Environment(Router.self) var router
    var note: MissionNoteRow
    var writable: Bool
    var onRemove: () -> Void

    private var detail: String {
        note.waiting ? "Waiting to send" : note.createdAt.map { dayLabel($0) } ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { router.open(.note(note.evidenceId)) } label: { head }
                .buttonStyle(.plain)
                .accessibilityHint("Open note")
            LinkedClaims(claims: note.claims)
            if writable && !note.waiting {
                Button("Remove", action: onRemove)
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityLabel("Remove \(nameOf(note.title)) from this mission")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .card()
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var head: some View {
        HStack(spacing: 10) {
            LucideIcon(noteIcon(note.kind), size: 22)
                .foregroundStyle(note.waiting ? Theme.onSurfaceVariant : Theme.humanAuthority)
                .accessibilityLabel(note.waiting ? "Waiting to send" : "Added by a person")
            VStack(alignment: .leading, spacing: 2) {
                Text(nameOf(note.title)).font(RobbieFont.titleSmall).multilineTextAlignment(.leading)
                Muted(text: detail)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A suggestion: what it is, why, and the two answers.
private struct SuggestionCard: View {
    var title: String
    var reason: String
    var writable: Bool
    var onOpen: (() -> Void)?
    var onAdd: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let onOpen {
                Button(action: onOpen) { words }
                    .buttonStyle(.plain)
                    .accessibilityHint("Open")
            } else {
                words
            }
            if writable { answers }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 16))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(RobbieFont.titleSmall)
            Muted(text: reason)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var answers: some View {
        FlowLayout {
            Button("Add", action: onAdd)
                .buttonStyle(OutlinedButtonStyle(minHeight: 44))
                .fixedSize()
                .accessibilityLabel("Add: \(title)")
            Button("Not this one", action: onDismiss)
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
                .accessibilityLabel("Not this one: \(title)")
        }
    }
}

/// The mission screen's part: its notes, what may belong, and what it is about.
struct MissionNoteSections: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    var snapshot: MissionSnapshot
    var notes: MissionNotes
    var onEditEntities: () -> Void

    private var spaceId: String { snapshot.mission.spaceId }
    private var writable: Bool { canWrite(model.spaces, spaceId) }

    var body: some View {
        ListHeading(text: "Notes", trailing: "\(notes.linked.count)")
        if notes.linked.isEmpty {
            QuietLine(text: "No notes yet. Add one from the note, or record it from here.")
        }
        ForEach(notes.linked) { note in
            LinkedNoteCard(note: note, writable: writable) {
                decide(.unlinkNote, note.evidenceId, note.decisionVersion)
            }
        }
        suggested
        about
    }

    @ViewBuilder private var suggested: some View {
        if !notes.suggested.isEmpty {
            ListHeading(text: "May belong here", trailing: "\(notes.suggested.count)")
            ForEach(notes.suggested, id: \.evidenceId) { note in
                SuggestionCard(
                    title: nameOf(note.title), reason: reasonText(note.reason), writable: writable,
                    onOpen: { router.open(.note(note.evidenceId)) },
                    onAdd: { decide(.linkNote, note.evidenceId, note.decisionVersion) },
                    onDismiss: { decide(.dismissNote, note.evidenceId, note.decisionVersion) }
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
    }

    private func decide(_ decision: NoteDecision, _ evidenceId: String, _ seen: Int?) {
        model.decideNote(
            decision, spaceId: spaceId, missionId: snapshot.mission.id, evidenceId: evidenceId, seen: seen
        )
    }

    private var names: [String] {
        guard let queued = model.pendingView.entities[snapshot.mission.id] else {
            return snapshot.entities.map(\.name)
        }
        let known = model.entities?.of(spaceId)
        return queued.map { id in
            known?.first { $0.id == id }?.name ?? snapshot.entities.first { $0.id == id }?.name ?? "a new name"
        }
    }

    private var about: some View {
        let names = names
        return VStack(alignment: .leading, spacing: 6) {
            Text("What it is about").font(RobbieFont.titleMedium).accessibilityAddTraits(.isHeader)
            if names.isEmpty {
                Muted(text: "Nobody has said. Naming people, projects or places helps find its notes.")
            } else {
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    ForEach(Array(names.enumerated()), id: \.offset) { Pill(label: $0.element) }
                }
            }
            if model.pendingView.entities[snapshot.mission.id] != nil { Muted(text: "Waiting to send") }
            if writable {
                Button("Change", action: onEditEntities)
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Picks what a mission is about.
struct EntitiesSheet: View {
    @Environment(\.dismiss) var dismiss
    /// Nil while loading.
    var entities: [EntitySummary]?
    var onSave: ([String]) -> Void
    @State var chosen: Set<String>

    init(entities: [EntitySummary]?, selected: Set<String>, onSave: @escaping ([String]) -> Void) {
        self.entities = entities
        self.onSave = onSave
        _chosen = State(initialValue: selected)
    }

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("What is it about?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            onSave(Array(chosen))
                            dismiss()
                        }
                        // The server takes at most 50.
                        .disabled(entities == nil || chosen.count > 50)
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var list: some View {
        if let entities, !entities.isEmpty {
            List(entities) { row($0) }.listStyle(.plain)
        } else {
            Muted(text: entities == nil ? "Reading the names…" : "No people, projects or places are known here yet.")
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func row(_ entity: EntitySummary) -> some View {
        let on = chosen.contains(entity.id)
        return Button {
            if on { chosen.remove(entity.id) } else { chosen.insert(entity.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .foregroundStyle(on ? Theme.primary : Theme.onSurfaceVariant)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entity.name).font(RobbieFont.bodyLarge).foregroundStyle(Theme.onSurface)
                    Muted(text: entity.kind)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The missions of a note, under the note.
struct NoteMissionsSection: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    var noteId: String
    var spaceId: String
    @State var adding = false

    var body: some View {
        if let view = model.noteMissions, view.evidenceId == noteId, !view.unsupported {
            section(view)
        }
    }

    @ViewBuilder private func section(_ view: NoteMissionsView) -> some View {
        let choices = noteMissionChoices(
            evidenceId: noteId, spaceId: spaceId, answer: view.answer, missions: model.missions,
            decisions: model.pendingView.noteDecisions
        )
        let writable = canWrite(model.spaces, spaceId)
        if writable || !choices.linked.isEmpty || !choices.suggested.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Missions").font(RobbieFont.titleMedium).accessibilityAddTraits(.isHeader)
                if view.failed { Muted(text: "Its missions could not be read just now.") }
                ForEach(choices.linked) { linked($0, writable: writable) }
                ForEach(choices.suggested, id: \.missionId) { suggestion($0, writable: writable) }
                if writable { addButton }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheet(isPresented: $adding) {
                AddToMissionSheet(missions: choices.addable) { id in
                    // A version only if the server offered this very mission; otherwise none is known.
                    decide(.linkNote, id, choices.addableVersions[id])
                }
            }
        }
    }

    private var addButton: some View {
        Button { adding = true } label: {
            HStack(spacing: 6) {
                LucideIcon(.plus, size: 18)
                Text("Add to a mission")
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(.borderless)
    }

    private func linked(_ row: NoteMissionRow, writable: Bool) -> some View {
        HStack(spacing: 8) {
            Button { router.open(.mission(row.missionId)) } label: {
                HStack(spacing: 8) {
                    LucideIcon(.flag, size: 20)
                        .foregroundStyle(row.waiting ? Theme.onSurfaceVariant : Theme.humanAuthority)
                        .accessibilityLabel(row.waiting ? "Waiting to send" : "Added by a person")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(RobbieFont.bodyLarge).multilineTextAlignment(.leading)
                        if row.waiting { Muted(text: "Waiting to send") }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Open mission")
            if writable && !row.waiting {
                Button("Remove") { decide(.unlinkNote, row.missionId, row.decisionVersion) }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Remove from \(row.title)")
            }
        }
    }

    private func suggestion(_ suggestion: SuggestedMission, writable: Bool) -> some View {
        SuggestionCard(
            title: suggestion.title, reason: reasonText(suggestion.reason), writable: writable,
            onOpen: { router.open(.mission(suggestion.missionId)) },
            onAdd: { decide(.linkNote, suggestion.missionId, suggestion.decisionVersion) },
            onDismiss: { decide(.dismissNote, suggestion.missionId, suggestion.decisionVersion) }
        )
    }

    private func decide(_ decision: NoteDecision, _ missionId: String, _ seen: Int?) {
        model.decideNote(decision, spaceId: spaceId, missionId: missionId, evidenceId: noteId, seen: seen)
    }
}

private struct AddToMissionSheet: View {
    @Environment(\.dismiss) var dismiss
    var missions: [MissionListItem]
    var onPick: (String) -> Void

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("Add to a mission")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var list: some View {
        if missions.isEmpty {
            Muted(text: "No other open mission where this note is.")
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            List(missions) { mission in
                Button {
                    onPick(mission.id)
                    dismiss()
                } label: {
                    Text(mission.title)
                        .font(RobbieFont.bodyLarge)
                        .foregroundStyle(Theme.onSurface)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
    }
}

/// The mission screen's two ways of adding a note: by voice or in writing.
struct MissionCapture: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    var spaceId: String
    var missionId: String
    var missionTitle: String

    private var busy: Bool {
        let phase = model.capture.state.phase
        return phase == .starting || phase == .recording
    }

    var body: some View {
        let mine = busy && model.capture.state.missionId == missionId
        let elsewhere = busy && !mine
        VStack(alignment: .leading, spacing: 6) {
            FlowLayout {
                Button { services.recording.toggle(missionId: missionId, spaceId: spaceId) } label: {
                    label(.mic, mine ? "Stop · \(formatDuration(services.recording.elapsedMs))" : "Record a note")
                }
                .buttonStyle(FilledButtonStyle())
                .fixedSize()
                .disabled(elsewhere)
                Button { router.open(.missionWrite(missionId: missionId, spaceId: spaceId)) } label: {
                    label(.penLine, "Write a note")
                }
                .buttonStyle(OutlinedButtonStyle())
                .fixedSize()
            }
            if elsewhere { Muted(text: "Already recording another note.") }
            MissionDestination(spaceId: spaceId, missionTitle: missionTitle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }

    private func label(_ icon: Lucide, _ text: String) -> some View {
        HStack(spacing: 6) {
            LucideIcon(icon, size: 18)
            Text(text).monospacedDigit()
        }
    }
}

// MARK: - Every waiting suggestion

struct SuggestionsScreen: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router

    private var notes: [WaitingNote] {
        stillWaiting(model.suggestions ?? [], decided: model.pendingView.noteDecisions)
            .filter { inView($0.spaceId, filter: model.viewFilter) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                let notes = notes
                if notes.isEmpty { Muted(text: "Nothing is waiting for an answer.") }
                ForEach(notes) { note($0) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .refreshable { model.loadSuggestions() }
        .navigationTitle("May belong to a mission")
        .navigationBarTitleDisplayMode(.inline)
        // Said at the bottom, not at the top of the list: the card answered may be far down it.
        .robbieSnackbar(errors: true)
        .onAppear { model.loadSuggestions() }
    }

    private func note(_ note: WaitingNote) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { router.open(.note(note.evidenceId)) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(nameOf(note.title)).font(RobbieFont.titleMedium)
                    if !note.excerpt.isEmpty { Text(note.excerpt).font(RobbieFont.bodySmall).lineLimit(2) }
                    SpaceTag(spaceId: note.spaceId)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Open note")
            ForEach(note.missions, id: \.missionId) { mission in
                SuggestionCard(
                    title: mission.title, reason: reasonText(mission.reason),
                    writable: canWrite(model.spaces, note.spaceId),
                    onAdd: { decide(.linkNote, note, mission) },
                    onDismiss: { decide(.dismissNote, note, mission) }
                )
            }
        }
    }

    private func decide(_ decision: NoteDecision, _ note: WaitingNote, _ mission: SuggestedMission) {
        model.decideNote(
            decision, spaceId: note.spaceId, missionId: mission.missionId, evidenceId: note.evidenceId,
            seen: mission.decisionVersion
        )
    }
}
