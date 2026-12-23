import RobbieKit
import SwiftUI

/// A written note, read as it was written, with what the brain holds that rests on it.
struct WrittenNoteScreen: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    @Environment(\.scenePhase) var phase
    var note: NoteDetail
    /// Nil where the note cannot be deleted.
    var onDelete: (() -> Void)?
    /// Nil where the note cannot be renamed.
    var onRename: (() -> Void)?

    private var processing: Bool { note.segments.isEmpty }
    private var segments: [NoteSegment] { note.segments.sorted { $0.ordinal < $1.ordinal } }
    private var waiting: Int { note.claims.proposed + note.claims.inDoubt }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                head
                text
                NoteMissionsSection(noteId: note.id, spaceId: note.spaceId)
                claims
                if waiting > 0 {
                    Button("Review \(waiting) waiting") { router.open(.review) }
                        .frame(minHeight: 44)
                }
                if let onDelete { DeleteNoteButton(action: onDelete) }
            }
            .textSelection(.enabled)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Note")
        .robbieSnackbar()
        // Only while the note is open and the app is in front; a few times, then it waits until
        // the network or the person comes back.
        .task(id: CheckKey(processing: processing, returns: services.networkReturns, active: phase == .active)) {
            guard processing, phase == .active else { return }
            let model = model, id = note.id
            await askAgain { await model.checkProcessed(id) }
        }
    }

    private struct CheckKey: Hashable {
        var processing: Bool
        var returns: Int
        var active: Bool
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 6) {
            NoteHeading(
                title: note.title, auto: note.titleIsAuto, font: RobbieFont.headlineSmall, lines: 6,
                onRename: onRename
            )
            Text("\(dayLabel(note.capturedAt)) \(timeLabel(note.capturedAt))")
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
            SpaceTag(spaceId: note.spaceId)
        }
    }

    @ViewBuilder private var text: some View {
        let ordered = segments
        ForEach(Array(ordered.enumerated()), id: \.element.id) { index, segment in
            VStack(alignment: .leading, spacing: 6) {
                if let heading = segment.headingPath?.last,
                   index == 0 || ordered[index - 1].headingPath != segment.headingPath {
                    Text(heading).font(RobbieFont.titleMedium).accessibilityAddTraits(.isHeader)
                }
                Text(segment.content).font(RobbieFont.bodyLarge)
            }
        }
        // Not segmented yet: the text as written, which has not been checked for secrets.
        if processing {
            if let raw = note.unprocessedText { Text(raw).font(RobbieFont.bodyLarge) }
            Text("This note is still being processed.")
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
        }
    }

    @ViewBuilder private var claims: some View {
        if !model.writtenClaims.isEmpty {
            Text("What the brain holds from this")
                .font(RobbieFont.titleMedium)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.writtenClaims, id: \.id) { claim in
                let standing: ClaimStanding = claim.needsReview ? .inDoubt : .held
                HStack(alignment: .top, spacing: 8) {
                    ClaimGlyph(standing: standing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spokenVoices(claim.label)).font(RobbieFont.bodyMedium)
                        Text(standing.label)
                            .font(RobbieFont.labelMedium)
                            .foregroundStyle(Theme.onSurfaceVariant)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
