import RobbieKit
import SwiftUI

/// Where a mission may go and what moving it there would do. It stays while the server answers,
/// and says why when the mission did not move.
struct MoveMissionSheet: View {
    @Environment(RobbieModel.self) var model
    @AccessibilityFocusState var onCancel: Bool

    var body: some View {
        if let asked = model.moving {
            content(asked)
        }
    }

    private func content(_ asked: MissionMoving) -> some View {
        FittedSheet {
            VStack(alignment: .leading, spacing: 12) {
                Text("Move this mission")
                    .font(RobbieFont.headlineSmall)
                    .accessibilityAddTraits(.isHeader)
                targets(asked)
                words(asked)
                buttons(asked)
            }
            .padding(24)
        }
        .interactiveDismissDisabled(asked.busy)
        .onAppear { onCancel = true }
        .onChange(of: asked.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
    }

    private func targets(_ asked: MissionMoving) -> some View {
        VStack(spacing: 0) {
            ForEach(moveTargets(model.spaces, from: asked.sourceId)) { space in
                target(space, chosen: space.id == asked.targetId)
            }
        }
        .disabled(asked.busy)
    }

    private func target(_ space: Space, chosen: Bool) -> some View {
        Button { model.chooseMoveTarget(space.id) } label: {
            HStack(spacing: 12) {
                Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(chosen ? Theme.primary : Theme.onSurfaceVariant)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(space.label).font(RobbieFont.bodyLarge)
                    Text(audience(space)).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.onSurface)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func lines(_ asked: MissionMoving) -> [String] {
        guard let preview = asked.preview,
              let target = model.spaces.first(where: { $0.id == asked.targetId }) else { return [] }
        guard preview.canMove else { return ["You may not move this mission there."] }
        let source = model.spaces.first { $0.id == asked.sourceId }
        return moveWords(from: source, to: target, preview)
    }

    private func words(_ asked: MissionMoving) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lines(asked), id: \.self) { line in
                Text(line).font(RobbieFont.bodyLarge)
            }
            if let problem = asked.problem {
                Text(problem).font(RobbieFont.bodyMedium).foregroundStyle(Theme.error)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buttons(_ asked: MissionMoving) -> some View {
        HStack(spacing: 24) {
            Spacer()
            Button("Cancel", role: .cancel) { model.cancelMoveMission() }
                .keyboardShortcut(.defaultAction)
                .accessibilityFocused($onCancel)
                .disabled(asked.busy)
                .frame(minHeight: 44)
            Button(asked.busy ? "Moving…" : "Move") { model.confirmMoveMission() }
                .disabled(asked.busy || asked.preview?.canMove != true)
                .frame(minHeight: 44)
        }
        .font(RobbieFont.labelLarge)
        .buttonStyle(.borderless)
    }
}
