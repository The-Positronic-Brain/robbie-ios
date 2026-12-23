import RobbieKit
import SwiftUI

private let noMission = "No mission (not in any context pack)"
private let claimTypes = ["fact", "preference", "constraint", "assumption", "definition", "procedure"]

/**
 One note: hear it, fix what the machine misheard, and turn a line into a claim. Tapping a line
 plays from where it was spoken. Reading and correcting are separate modes, so that a stray
 touch is never a correction.
 */
struct TranscriptScreen: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    @Environment(\.dynamicTypeSize) var typeSize
    var detail: AudioEvidenceDetail
    /// Nil where the note cannot be deleted.
    var onDelete: (() -> Void)?
    /// Nil where the note cannot be renamed.
    var onRename: (() -> Void)?

    @State var editing = false
    @State var drafts: [String: TranscriptEdit] = [:]
    @State var selected: String?
    @State var citing: TranscriptSegment?
    @State var naming: NamingAsk?
    @State var confirmDiscard = false

    private var changed: Int { editing ? transcriptPatches(detail.transcript, drafts).count : 0 }
    private var blanked: Bool { editing && !emptied(detail.transcript, drafts).isEmpty }

    /// The line being spoken, derived from the playhead so that seeking keeps it right.
    private var currentLine: String? {
        let position = services.player.positionMs
        return detail.transcript.last { ($0.startMs ?? 0) <= position }?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            // Out of the way while correcting, when the keyboard needs the room.
            if !editing { heading }
            // Above the words, also while editing: that is when hearing it helps most.
            PlayerBar()
            if detail.transcript.isEmpty {
                untranscribed
            } else {
                if !noticesScroll { notices }
                lines
            }
        }
        .task { await nameIfAsked() }
        #if DEBUG
        .task {
            if DemoLaunch.startsCorrecting && !detail.transcript.isEmpty { startEditing() }
            if DemoLaunch.startsCiting { citing = detail.transcript.last }
            if DemoLaunch.startsNaming { naming = NamingAsk(label: nil) }
        }
        #endif
        .navigationTitle("Note")
        .navigationBarBackButtonHidden(editing)
        .toolbar { toolbar }
        .robbieSnackbar()
        .sheet(item: $citing) { line in
            CiteSheet(line: line)
        }
        .sheet(item: $naming) { asked in
            NameVoicesSheet(evidenceId: detail.id, focus: asked.label)
        }
        .alert("Discard your corrections?", isPresented: $confirmDiscard) {
            Button("Discard", role: .destructive) { editing = false }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text(changed == 1
                ? "One line has been changed and not saved."
                : "\(changed) lines have been changed and not saved.")
        }
    }

    /// Asked for from another screen: the sheet comes up after this one has been pushed, since
    /// one presented during the push may be dropped.
    private func nameIfAsked() async {
        guard router.namingNote == detail.id else { return }
        do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
        router.namingNote = nil
        if !detail.transcript.isEmpty { naming = NamingAsk(label: nil) }
    }

    private var heading: some View {
        NoteHeading(
            title: detail.title, auto: detail.titleIsAuto, font: RobbieFont.titleLarge, lines: 3,
            onRename: onRename
        )
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if editing {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if changed > 0 { confirmDiscard = true } else { editing = false }
                }
                .disabled(model.savingTranscript)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(model.savingTranscript ? "Saving…" : "Save \(changed)") {
                    model.saveTranscript(detail.id, edits: drafts)
                    editing = false
                }
                .disabled(model.savingTranscript || changed == 0 || blanked)
            }
        } else if !detail.transcript.isEmpty {
            ToolbarItem(placement: .confirmationAction) {
                Button("Correct", action: startEditing)
            }
        }
    }

    private func startEditing() {
        var next: [String: TranscriptEdit] = [:]
        for line in detail.transcript {
            next[line.id] = TranscriptEdit(content: line.content, speaker: line.speaker ?? "")
        }
        drafts = next
        editing = true
    }

    private var untranscribed: some View {
        let failed = detail.ingestState == "failed"
        return ScrollView {
            KindEmptyState(
                shape: .hexagon, color: failed ? GraphColors.danger : GraphColors.evidence,
                icon: failed ? .fileX : .audioLines,
                title: failed ? "This one could not be transcribed" : "Not transcribed yet",
                detail: failed
                    ? detail.ingestError ?? "The recording is still saved and can still be played."
                    : "A worker is queued to transcribe this. The recording is already saved and can be played now.",
                outline: failed ? .solid : .dashed
            )
            VStack(alignment: .leading, spacing: 0) {
                NoteMissionsSection(noteId: detail.id, spaceId: detail.spaceId)
                if let onDelete { DeleteNoteButton(action: onDelete) }
            }
            .padding(.horizontal, 16)
        }
    }

    /// With very large text the words above the lines would leave no room over the keyboard.
    private var noticesScroll: Bool { editing && typeSize.isAccessibilitySize }

    @ViewBuilder private var notices: some View {
        if detail.diarizationUnavailable {
            Text("Speaker labels were asked for and could not be produced: this server has no diarizer configured. The words are all here.")
                .font(RobbieFont.bodySmall)
                .foregroundStyle(Theme.onSurfaceVariant)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        if editing {
            VStack(alignment: .leading, spacing: 4) {
                Text("The recording does not change. What the model heard is kept, and you can put it back.")
                    .font(RobbieFont.bodySmall)
                if blanked {
                    Text("A line cannot be emptied — correct the words instead.")
                        .font(RobbieFont.bodySmall)
                        .foregroundStyle(Theme.error)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surfaceVariant)
        }
    }

    private var lines: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if noticesScroll { notices }
                    if !editing && hasUnnamedVoice(detail.transcript) {
                        NameVoicesCard { naming = NamingAsk(label: nil) }
                    }
                    if !editing { NoteMissionsSection(noteId: detail.id, spaceId: detail.spaceId) }
                    ForEach(detail.transcript) { line in row(line).id(line.id) }
                    if !editing, let onDelete { DeleteNoteButton(action: onDelete) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: currentLine) { _, id in
                // Follow the playhead while reading, never under a thumb that is correcting.
                if let id, !editing, services.player.playing {
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    @ViewBuilder private func row(_ line: TranscriptSegment) -> some View {
        if editing {
            EditableLine(
                line: line, draft: draft(line), voices: detail.transcript,
                showSpeaker: detail.transcript.contains { $0.speaker != nil }
            )
        } else {
            ReadableLine(
                line: line, speaking: line.id == currentLine, selected: line.id == selected,
                onTap: { tap(line) }, onCite: { citing = line },
                onName: { naming = NamingAsk(label: line.speaker) }
            )
        }
    }

    private func draft(_ line: TranscriptSegment) -> Binding<TranscriptEdit> {
        Binding(
            get: { drafts[line.id] ?? TranscriptEdit(content: line.content, speaker: line.speaker ?? "") },
            set: { drafts[line.id] = $0 }
        )
    }

    private func tap(_ line: TranscriptSegment) {
        selected = selected == line.id ? nil : line.id
        if let start = line.startMs { services.player.seek(to: start) }
    }
}

private struct PlayerBar: View {
    @Environment(AppServices.self) var services

    var body: some View {
        let player = services.player
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                playButton
                Slider(
                    value: Binding(
                        get: { Double(player.positionMs) },
                        set: { player.seek(to: Int($0), andPlay: player.playing) }
                    ),
                    in: 0...Double(max(player.durationMs, 1))
                )
                .disabled(player.durationMs == 0)
                .accessibilityLabel("Position in the recording")
                .accessibilityValue(formatDuration(Int64(player.positionMs)))
                Text("\(formatDuration(Int64(player.positionMs))) / \(formatDuration(Int64(player.durationMs)))")
                    .font(RobbieFont.labelSmall.monospacedDigit())
                    .foregroundStyle(Theme.onSurfaceVariant)
            }
            if let problem = player.problem {
                Text(problem).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.surface)
    }

    private var playButton: some View {
        let player = services.player
        return Button { player.toggle() } label: {
            ZStack {
                Circle().fill(Theme.primaryContainer)
                if player.loading {
                    ProgressView()
                } else {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .foregroundStyle(Theme.onPrimaryContainer)
                }
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .disabled(player.durationMs == 0)
        .accessibilityLabel(player.playing ? "Pause" : "Play")
    }
}

private struct ReadableLine: View {
    @Environment(\.dynamicTypeSize) var typeSize
    var line: TranscriptSegment
    var speaking: Bool
    var selected: Bool
    var onTap: () -> Void
    var onCite: () -> Void
    var onName: () -> Void

    private var background: Color {
        speaking ? Theme.primaryContainer : selected ? Theme.surfaceVariant : .clear
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Above the words in the order of touch too: its target reaches a little over them.
            head.zIndex(1)
            Button(action: onTap) { words }
                .buttonStyle(.plain)
                .accessibilityLabel(spoken)
            // One tap deeper than reading, so that hearing a line again never opens a form.
            if selected {
                Button("Cite this line", action: onCite)
                    .font(RobbieFont.labelLarge)
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 8))
    }

    /// What VoiceOver reads for the line, the header included.
    private var spoken: String {
        var parts = [formatDuration(Int64(line.startMs ?? 0))]
        if let speaker = line.speaker { parts.append(voiceName(speaker)) }
        if line.corrected { parts.append("corrected") }
        parts.append(line.content)
        return parts.joined(separator: ", ")
    }

    /// The voice is a button of its own; the rest of the row plays the line, as the words do.
    private var head: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(formatDuration(Int64(line.startMs ?? 0)))
                .font(RobbieFont.labelSmall.monospacedDigit())
                .foregroundStyle(Theme.onSurfaceVariant)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)
                .accessibilityHidden(true)
            if let speaker = line.speaker { voice(speaker) }
            if line.corrected {
                // This line is a person's reading, not a machine's (§3.4).
                Text("corrected")
                    .font(RobbieFont.labelSmall)
                    .foregroundStyle(Theme.humanAuthority)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func voice(_ speaker: String) -> some View {
        Button(action: onName) {
            Text(voiceName(speaker))
                .font(RobbieFont.labelSmall.weight(.semibold))
                .foregroundStyle(Theme.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                // A target of a finger's size that takes no more room than the words.
                .padding(.vertical, 14)
                .frame(minWidth: 44, alignment: .leading)
                .contentShape(Rectangle())
                .padding(.vertical, -14)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Name \(voiceName(speaker))")
    }

    private var words: some View {
        Text(line.content)
            .font(RobbieFont.bodyLarge)
            .foregroundStyle(Theme.onSurface)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }
}

private struct EditableLine: View {
    var line: TranscriptSegment
    @Binding var draft: TranscriptEdit
    /// The whole note, for what "Voice 2" typed here stands for.
    var voices: [TranscriptSegment]
    var showSpeaker: Bool

    private var blank: Bool { draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Shown as "Voice N", kept as the label it is.
    private var speaker: Binding<String> {
        Binding(get: { voiceName(draft.speaker) }, set: { draft.speaker = storedSpeaker($0, among: voices) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(formatDuration(Int64(line.startMs ?? 0)))
                .font(RobbieFont.labelSmall)
                .foregroundStyle(Theme.onSurfaceVariant)
            TextField("", text: $draft.content, axis: .vertical)
                .font(RobbieFont.bodyMedium)
                .padding(10)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(blank ? Theme.error : Theme.outline, lineWidth: 1))
                .accessibilityLabel("Line at \(formatDuration(Int64(line.startMs ?? 0)))")
            HStack(spacing: 8) {
                if showSpeaker {
                    TextField("Voice", text: speaker)
                        .font(RobbieFont.bodySmall)
                        .padding(8)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline, lineWidth: 1))
                }
                if line.corrected {
                    // The server sees a line matching the model's output and clears its mark.
                    Button("Restore") {
                        draft = TranscriptEdit(
                            content: line.originalContent ?? draft.content, speaker: line.originalSpeaker ?? ""
                        )
                    }
                    .frame(minHeight: 44)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/**
 Turning a spoken line into a proposed claim. The statement starts as the line and is edited,
 and the line travels as the excerpt, so the words actually spoken stay beside the claim.
 */
private struct CiteSheet: View {
    @Environment(RobbieModel.self) var model
    @Environment(\.dismiss) var dismiss
    var line: TranscriptSegment
    @State var statement = ""
    @State var missionId: String?
    @State var claimType = claimTypes[0]

    var body: some View {
        NavigationStack {
            Form {
                Section("Claim") {
                    TextField("Claim", text: $statement, axis: .vertical)
                }
                Section {
                    Picker("Mission", selection: $missionId) {
                        Text(noMission).tag(String?.none)
                        ForEach(model.missions, id: \.id) { mission in
                            Text(mission.title).tag(String?.some(mission.id))
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Picker("Kind", selection: $claimType) {
                        ForEach(claimTypes, id: \.self) { type in Text(type).tag(type) }
                    }
                } footer: {
                    Text("It lands as proposed. Someone has to accept it before anything believes it.")
                }
            }
            .navigationTitle("Cite this line")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Propose", action: propose)
                        .disabled(statement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            statement = line.content
            missionId = model.missions.first?.id
        }
    }

    private func propose() {
        model.cite(line, statement: statement, missionId: missionId, claimType: claimType)
        dismiss()
    }
}
