import RobbieKit
import SwiftUI

/// A note's name at the top of the open note. Where it may be changed, touching it or the pencil
/// beside it opens the dialog.
struct NoteHeading: View {
    var title: String?
    var auto: Bool
    var font: Font
    var lines: Int
    /// Nil where the note cannot be renamed.
    var onRename: (() -> Void)?

    var body: some View {
        if let onRename {
            Button(action: onRename) {
                HStack(alignment: .top, spacing: 8) {
                    name
                    LucideIcon(.penLine, size: 18)
                        .foregroundStyle(Theme.onSurfaceVariant)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rename, \(title ?? untitledNote)\(auto ? ", automatic name" : "")")
        } else {
            name
        }
    }

    private var name: some View {
        NoteTitle(title: title, auto: auto, font: font, lines: lines)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The naming dialog. A sheet and not an alert: it stays while the server answers, and says why
/// when the name was not saved.
struct RenameSheet: View {
    @Environment(RobbieModel.self) var model

    var body: some View {
        if let asked = model.renaming {
            RenameForm(asked: asked).id(asked.id)
        }
    }
}

private struct RenameForm: View {
    @Environment(RobbieModel.self) var model
    var asked: Renaming
    @State var name = ""
    @State var several = false
    @FocusState var typing: Bool

    var body: some View {
        FittedSheet {
            VStack(alignment: .leading, spacing: 12) {
                Text("Name")
                    .font(RobbieFont.headlineSmall)
                    .accessibilityAddTraits(.isHeader)
                field
                hints
                if asked.severalVoices != nil {
                    Toggle("Several people speaking", isOn: $several)
                        .font(RobbieFont.bodyMedium)
                        .frame(minHeight: 44)
                }
                if let problem = asked.problem {
                    Text(problem).font(RobbieFont.bodyMedium).foregroundStyle(Theme.error)
                }
                buttons
            }
            .padding(24)
        }
        .interactiveDismissDisabled(asked.busy)
        .onAppear {
            name = asked.current
            several = asked.severalVoices ?? false
            typing = true
        }
        .onChange(of: asked.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
    }

    private var field: some View {
        TextField("Name", text: $name)
            .focused($typing)
            .submitLabel(.done)
            .onSubmit(save)
            .padding(10)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline, lineWidth: 1))
    }

    private var hints: some View {
        VStack(alignment: .leading, spacing: 4) {
            if asked.auto && !asked.current.isEmpty {
                Text("Robbie named it. A name you save replaces that one.")
            }
            Text("Leave it empty and Robbie names it.")
        }
        .font(RobbieFont.bodySmall)
        .foregroundStyle(Theme.onSurfaceVariant)
    }

    private var buttons: some View {
        HStack(spacing: 24) {
            Spacer()
            Button("Cancel", role: .cancel) { model.cancelRenaming() }
                .disabled(asked.busy)
                .frame(minHeight: 44)
            Button(asked.busy ? "Saving…" : "Save", action: save)
                .disabled(asked.busy)
                .frame(minHeight: 44)
        }
        .font(RobbieFont.labelLarge)
        .buttonStyle(.borderless)
    }

    private func save() { model.saveName(name, severalVoices: several) }
}
