import RobbieKit
import SwiftUI

/// One naming and one icon for a space, everywhere: a lock for private, people for shared.
private func spaceIcon(_ space: Space) -> Lucide { space.isPersonal ? .lock : .users }

/// Where the next capture goes, always in sight. Nothing while there is only one place for it.
struct DestinationChip: View {
    @Environment(RobbieModel.self) var model
    var destination: Space?
    /// Names a capture already under way, which cannot be redirected.
    var locked = false
    /// For a form with its own choice; nil changes where recordings go.
    var onChoose: ((String) -> Void)?
    @State var choosing = false

    var body: some View {
        if offersDestinationChoice(model.spaces) {
            chip
        }
    }

    private var chip: some View {
        let words = destinationWords(destination, locked: locked)
        return SpaceChip(
            icon: destination.map(spaceIcon), label: words.label, detail: words.detail,
            description: words.description
        ) { choosing = true }
        .disabled(locked)
        .sheet(isPresented: $choosing) {
            SpaceSheet(title: "Save to", options: model.spaces.writable(), selected: destination?.id) { id in
                guard let id else { return }
                if let onChoose { onChoose(id) } else { model.chooseDestination(id) }
            }
        }
    }
}

/// For an item held back because nothing said where it should go.
struct ChooseSpaceButton: View {
    @Environment(RobbieModel.self) var model
    var onChoose: (String) -> Void
    @State var choosing = false

    var body: some View {
        Button("Choose where") { choosing = true }
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
            .sheet(isPresented: $choosing) {
                SpaceSheet(title: "Send this to", options: model.spaces.writable(), selected: nil) { id in
                    if let id { onChoose(id) }
                }
            }
    }
}

/// "All" or one space, for looking. It never changes where a capture goes.
struct SpaceFilterChip: View {
    @Environment(RobbieModel.self) var model
    @State var choosing = false

    var body: some View {
        if showsSpaces(model.spaces) {
            chip
        }
    }

    private var chip: some View {
        let chosen = model.spaces.first { $0.id == model.viewFilter }
        return SpaceChip(
            icon: chosen.map(spaceIcon), label: chosen?.label ?? allOrganizations, detail: nil,
            description: viewFilterDescription(chosen)
        ) { choosing = true }
        .sheet(isPresented: $choosing) {
            SpaceSheet(title: "Show", options: model.spaces, selected: chosen?.id, allLabel: allOrganizations) { id in
                model.chooseViewFilter(id)
            }
        }
    }
}

/// The small label on a row; absent while there is only one space.
struct SpaceTag: View {
    @Environment(RobbieModel.self) var model
    var spaceId: String?

    var body: some View {
        if showsSpaces(model.spaces), let space = model.spaces.first(where: { $0.id == spaceId }) {
            HStack(spacing: 4) {
                LucideIcon(spaceIcon(space), size: 14)
                Text(space.label).font(RobbieFont.labelMedium).lineLimit(1)
            }
            .foregroundStyle(Theme.onSurfaceVariant)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("In \(space.label), \(audience(space))")
        }
    }
}

private struct SpaceChip: View {
    var icon: Lucide?
    var label: String
    var detail: String?
    var description: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { LucideIcon(icon, size: 18) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(label)
                        .font(RobbieFont.labelLarge)
                        .lineLimit(detail == nil ? 1 : 2)
                    if let detail {
                        Text(detail).font(RobbieFont.labelSmall).foregroundStyle(Theme.onSurfaceVariant)
                    }
                }
            }
            .foregroundStyle(Theme.onSurface)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .overlay(Capsule().stroke(Theme.outline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(description)
    }
}

private struct SpaceSheet: View {
    @Environment(\.dismiss) var dismiss
    var title: String
    var options: [Space]
    var selected: String?
    var allLabel: String?
    var onPick: (String?) -> Void

    var body: some View {
        FittedSheet {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(RobbieFont.titleMedium)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .accessibilityAddTraits(.isHeader)
                if let allLabel {
                    row(nil, allLabel, nil, selected == nil) { pick(nil) }
                }
                ForEach(options, id: \.id) { space in
                    row(spaceIcon(space), space.label, audience(space), selected == space.id) { pick(space.id) }
                }
                Text(organizationsAreManagedInTheWeb)
                    .font(RobbieFont.bodySmall)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
            .padding(.top, 16)
        }
        .presentationDragIndicator(.visible)
    }

    private func pick(_ id: String?) {
        onPick(id)
        dismiss()
    }

    private func row(
        _ icon: Lucide?, _ name: String, _ detail: String?, _ isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let icon { LucideIcon(icon, size: 22) } else { Spacer().frame(width: 22) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(RobbieFont.bodyLarge)
                    if let detail {
                        Text(detail).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
                    }
                }
                Spacer(minLength: 0)
                if isSelected {
                    LucideIcon(.check, size: 20).foregroundStyle(Theme.primary)
                }
            }
            .foregroundStyle(Theme.onSurface)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
