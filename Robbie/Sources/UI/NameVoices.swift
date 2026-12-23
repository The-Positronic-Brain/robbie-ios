import RobbieKit
import SwiftUI

/// Which opening of the sheet this is, and the voice it was opened from, if one.
struct NamingAsk: Identifiable {
    let id = UUID()
    var label: String?
}

/// Above the transcript while somebody in it has no name.
struct NameVoicesCard: View {
    var onName: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Who is speaking?")
                .font(RobbieFont.titleMedium)
                .accessibilityAddTraits(.isHeader)
            Text("Name the voices and Robbie rewrites its proposals.")
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
            Button("Name voices", action: onName)
                .buttonStyle(OutlinedButtonStyle())
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .padding(.bottom, 8)
    }
}

/**
 One field for each voice of the open note. It stays while the correction is saved, and says why
 when it was not.
 */
struct NameVoicesSheet: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    @Environment(\.dismiss) var dismiss
    var evidenceId: String
    var focus: String?

    /// By stored label; a voice not typed into is not here.
    @State var typed: [String: String] = [:]
    @State var busy = false
    @State var problem: String?
    @FocusState var focused: String?

    private var lines: [TranscriptSegment] {
        guard let open = model.open, open.id == evidenceId else { return [] }
        return open.transcript
    }

    private var changes: Bool { !voicePatches(lines, typed).isEmpty }

    var body: some View {
        NavigationStack {
            // Not lazy: the voice it was opened from must be there to take the focus.
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let problem {
                        Text(problem).font(RobbieFont.bodyMedium).foregroundStyle(Theme.error)
                    }
                    ForEach(noteVoices(lines)) { voice in row(voice) }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Name the voices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Saving…" : "Save", action: save)
                        .disabled(busy || model.savingTranscript || !changes)
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .onAppear { focused = focus ?? noteVoices(lines).first { $0.unnamed }?.label }
        .onDisappear { services.player.pause() }
        .onChange(of: problem) { _, words in
            if let words { AccessibilityNotification.Announcement(words).post() }
        }
    }

    private func row(_ voice: NoteVoice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(voice.shown)
                .font(RobbieFont.titleSmall)
                .lineLimit(2)
            HStack(alignment: .center, spacing: 8) {
                Text("“\(voice.longest.content)”")
                    .font(RobbieFont.bodySmall)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let start = voice.longest.startMs, services.player.durationMs > 0 {
                    playButton(voice, start)
                }
            }
            field(voice)
        }
    }

    private func playButton(_ voice: NoteVoice, _ start: Int) -> some View {
        let player = services.player
        let line = voice.longest
        let here = player.playing && player.positionMs >= start && player.positionMs < (line.endMs ?? Int.max)
        return Button {
            if here { player.pause() } else { player.seek(to: start) }
        } label: {
            Image(systemName: here ? "pause.fill" : "play.fill")
                .foregroundStyle(Theme.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(here ? "Pause" : "Play what \(voice.shown) says")
    }

    private func field(_ voice: NoteVoice) -> some View {
        let text = Binding(
            get: { typed[voice.label] ?? (voice.unnamed ? "" : voice.label) },
            set: { typed[voice.label] = $0 }
        )
        return TextField("Name", text: text)
            .focused($focused, equals: voice.label)
            .submitLabel(.done)
            .autocorrectionDisabled()
            .padding(10)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline, lineWidth: 1))
            .accessibilityLabel("Name of \(voice.shown)")
            .disabled(busy)
    }

    private func save() {
        busy = true
        problem = nil
        model.saveVoiceNames(evidenceId, names: typed) { failure in
            busy = false
            if let failure { problem = failure } else { dismiss() }
        }
    }
}
