import RobbieKit
import SwiftUI

/// The last thing on an open note, set apart from what one does with it.
struct DeleteNoteButton: View {
    var action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Button("Delete note", role: .destructive, action: action)
                .font(RobbieFont.labelLarge)
                .foregroundStyle(GraphColors.danger)
                .buttonStyle(.borderless)
                .frame(minHeight: 48)
        }
        .padding(.top, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What goes with the note, said before it goes. A sheet and not an alert: it stays while the
/// server answers, and says why when it refuses.
struct DeleteNoteSheet: View {
    @Environment(RobbieModel.self) var model
    @AccessibilityFocusState var onCancel: Bool

    var body: some View {
        if let asked = model.deletion {
            content(asked)
        }
    }

    private func content(_ asked: PendingDeletion) -> some View {
        FittedSheet {
            VStack(alignment: .leading, spacing: 16) {
                Text("Delete this note?")
                    .font(RobbieFont.headlineSmall)
                    .accessibilityAddTraits(.isHeader)
                words(asked)
                buttons(asked)
            }
            .padding(24)
        }
        .interactiveDismissDisabled(asked.busy)
        .onAppear { onCancel = true }
        .onChange(of: asked.error) { _, error in
            if let error { AccessibilityNotification.Announcement(error).post() }
        }
    }

    private func lines(_ asked: PendingDeletion) -> [String] {
        guard let preview = asked.preview else { return [unsentDeletionBody(kind: asked.kind)] }
        let space = model.spaces.first { $0.id == asked.spaceId }
        return deletionBody(kind: asked.kind, space: space, preview: preview)
    }

    private func words(_ asked: PendingDeletion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lines(asked), id: \.self) { line in
                Text(line).font(RobbieFont.bodyLarge)
            }
            if let error = asked.error {
                Text(error).font(RobbieFont.bodyMedium).foregroundStyle(Theme.error)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buttons(_ asked: PendingDeletion) -> some View {
        HStack(spacing: 24) {
            Spacer()
            Button("Cancel", role: .cancel) { model.cancelDeletion() }
                .keyboardShortcut(.defaultAction)
                .accessibilityFocused($onCancel)
                .disabled(asked.busy)
                .frame(minHeight: 44)
            Button("Delete", role: .destructive) { model.confirmDeletion() }
                .foregroundStyle(asked.busy ? Theme.onSurfaceVariant : GraphColors.danger)
                .disabled(asked.busy || asked.preview?.canDelete == false)
                .frame(minHeight: 44)
        }
        .font(RobbieFont.labelLarge)
        .buttonStyle(.borderless)
    }
}
