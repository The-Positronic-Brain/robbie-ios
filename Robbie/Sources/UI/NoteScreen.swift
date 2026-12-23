import RobbieKit
import SwiftUI

/// One note, spoken or written, or the reason it is not on screen.
struct NoteScreen: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    var evidenceId: String

    private var gone: Bool { model.goneNote == evidenceId }

    /// A row still on this phone is asked for by its own id until the server names it.
    private var written: NoteDetail? {
        guard let note = model.written else { return nil }
        let mine = note.id == evidenceId
            || model.local.contains { $0.rowId == evidenceId && $0.item.id == note.id }
        return mine ? note : nil
    }

    /// A recording or written note of this screen that is still only on this phone.
    private var unsent: LocalNote? { model.local.first { !$0.sent && $0.rowId == evidenceId } }

    /// The id the server knows the shown note by, once something is shown.
    private var shownId: String? {
        if unsent != nil { return nil }
        if let written { return written.id }
        return model.open?.id == evidenceId ? evidenceId : nil
    }

    private func deleteAction(_ kind: String, _ spaceId: String) -> (() -> Void)? {
        if let unsent {
            return { model.askDeleteUnsent(unsent.rowId, kind: kind, spaceId: spaceId) }
        }
        guard let shownId, model.mayDelete(shownId) else { return nil }
        return { model.askDelete(shownId, kind: kind, spaceId: spaceId, routeId: evidenceId) }
    }

    private func renameAction(
        _ spaceId: String, _ title: String?, _ auto: Bool
    ) -> (() -> Void)? {
        if let unsent {
            let row = unsent.rowId
            if model.queuedCommands.contains(where: { $0.id == row && $0.awaitsSubmission }) {
                return { model.askRenameWritten(row) }
            }
            if model.queued.contains(where: { $0.id == row && $0.awaitsUpload }) {
                return { model.askRenameRecording(row) }
            }
            return nil
        }
        guard let shownId, model.mayRename(spaceId: spaceId) else { return nil }
        return { model.askRename(shownId, title: title, auto: auto) }
    }

    var body: some View {
        content
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: evidenceId) { await load() }
            .task(id: shownId) {
                if let shownId { model.loadDeletion(shownId) }
            }
            .onChange(of: gone) { _, isGone in
                // Nothing of a note that is gone goes on playing.
                if isGone { services.player.release() }
            }
            .onDisappear { left() }
    }

    @ViewBuilder private var content: some View {
        if let written {
            WrittenNoteScreen(
                note: written, onDelete: deleteAction(noteKindText, written.spaceId),
                onRename: renameAction(written.spaceId, written.title, written.titleIsAuto)
            )
        } else if let detail = model.open, detail.id == evidenceId {
            TranscriptScreen(
                detail: detail, onDelete: deleteAction(noteKindAudio, detail.spaceId),
                onRename: renameAction(detail.spaceId, detail.title, detail.titleIsAuto)
            )
        } else {
            LoadingNote(gone: gone)
        }
    }

    private func load() async {
        model.loadRenameRoute()
        // Coming back from a screen opened from this note must not fetch it again.
        if model.open?.id == evidenceId {
            await services.player.load(evidenceId, model: model)
            return
        }
        model.open(evidenceId)
        if !model.isWritten(evidenceId) { await services.player.load(evidenceId, model: model) }
    }

    /// Popped, not covered: stop the audio and let the note go.
    private func left() {
        if services.player.evidenceId == evidenceId { services.player.pause() }
        if !services.router.path.contains(.note(evidenceId)) {
            // Left before it came up: not asked any more.
            if services.router.namingNote == evidenceId { services.router.namingNote = nil }
            services.player.release()
            model.closeDetail()
        }
    }
}

/// A note on its way, or one this phone cannot reach.
private struct LoadingNote: View {
    @Environment(RobbieModel.self) var model
    var gone: Bool

    var body: some View {
        VStack {
            if gone {
                KindEmptyState(
                    shape: .hexagon, color: GraphColors.evidence, icon: .fileX,
                    title: "This note is no longer available",
                    detail: "It was deleted, or it is in an organization you can no longer see."
                )
            } else if model.openingNote {
                ProgressView()
            } else {
                KindEmptyState(
                    shape: .hexagon, color: GraphColors.evidence, icon: .fileText,
                    title: "This note is not on this phone",
                    detail: model.error
                        ?? "It has not been opened here before, so there is nothing to show without a connection."
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
