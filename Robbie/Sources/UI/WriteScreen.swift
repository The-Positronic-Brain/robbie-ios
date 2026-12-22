import RobbieKit
import SwiftUI

/// What was typed and not yet saved, kept so that leaving the screen or the app does not lose it.
enum WriteDraft {
    static let titleKey = "robbie.draft.title"
    static let textKey = "robbie.draft.text"

    static func clear() {
        UserDefaults.standard.removeObject(forKey: titleKey)
        UserDefaults.standard.removeObject(forKey: textKey)
    }
}

/// Writing a note, for anywhere speaking is not an option. Markdown is welcome and not required.
struct WriteScreen: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    var missionId: String?
    var spaceId: String?

    // The home screen's editor keeps a draft across restarts; a mission's starts empty.
    @AppStorage(WriteDraft.titleKey) var keptTitle = ""
    @AppStorage(WriteDraft.textKey) var keptText = ""
    @State var missionTitle = ""
    @State var missionText = ""
    @State var saving = false
    @State var failure: String?

    init(missionId: String? = nil, spaceId: String? = nil) {
        self.missionId = missionId
        self.spaceId = spaceId
    }

    private var forMission: Bool { missionId != nil }
    private var title: Binding<String> { forMission ? $missionTitle : $keptTitle }
    private var text: Binding<String> { forMission ? $missionText : $keptText }
    private var length: Int { text.wrappedValue.utf16.count }
    private var tooLong: Bool { length > maxNoteChars }
    private var empty: Bool {
        text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        // The editor takes what is left of the screen, keyboard up or not, and the page scrolls
        // when large text leaves too little.
        GeometryReader { room in
            ScrollView { page(editorHeight: max(160, room.size.height - 230)) }
                .scrollDismissesKeyboard(.interactively)
        }
        .background(Theme.background)
        .navigationTitle("Write a note")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Saving…" : "Save", action: save)
                    .disabled(empty || saving || tooLong)
            }
        }
        .robbieSnackbar()
    }

    private func page(editorHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            destination
            TextField("Title (optional)", text: title)
                .padding(.horizontal, 13)
                .frame(minHeight: 52)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline, lineWidth: 1))
            editor.frame(height: editorHeight)
            notes
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder private var destination: some View {
        if let spaceId {
            let mission = model.mission?.mission.id == missionId ? model.mission?.mission.title
                : model.missions.first { $0.id == missionId }?.title
            VStack(alignment: .leading, spacing: 4) {
                if let mission { Text(mission).font(RobbieFont.titleSmall) }
                SpaceTag(spaceId: spaceId)
            }
        } else {
            DestinationChip(destination: model.destination)
        }
    }

    private var editor: some View {
        TextEditor(text: text)
            .font(RobbieFont.bodyLarge)
            .scrollContentBackground(.hidden)
            .padding(8)
            .overlay(alignment: .topLeading) { placeholder }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline, lineWidth: 1))
            .accessibilityLabel("What do you want to remember?")
    }

    @ViewBuilder private var placeholder: some View {
        if text.wrappedValue.isEmpty {
            Text("What do you want to remember?")
                .font(RobbieFont.bodyLarge)
                .foregroundStyle(Theme.onSurfaceVariant)
                .padding(.horizontal, 13)
                .padding(.vertical, 16)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if tooLong {
                Text("Too long for one note: \(length) characters, the limit is \(maxNoteChars). Split it, or import it as a file from a computer.")
                    .font(RobbieFont.bodySmall)
                    .foregroundStyle(Theme.error)
            }
            if let failure {
                Text(failure).font(RobbieFont.bodySmall).foregroundStyle(Theme.error)
            }
            Text("Saved on this phone first, and sent when there is a connection. Markdown works.")
                .font(RobbieFont.bodySmall)
                .foregroundStyle(Theme.onSurfaceVariant)
                .padding(.bottom, 12)
        }
    }

    private func save() {
        saving = true
        failure = nil
        var mission: (id: String, spaceId: String)?
        if let missionId, let spaceId { mission = (id: missionId, spaceId: spaceId) }
        // Only this editor closes, and only if it is still the screen showing.
        let route = router.path.last
        model.writeNote(title: title.wrappedValue, text: text.wrappedValue, mission: mission) { error in
            saving = false
            failure = error
            guard error == nil else { return }
            text.wrappedValue = ""
            title.wrappedValue = ""
            if let route { router.close(route) }
        }
    }
}
