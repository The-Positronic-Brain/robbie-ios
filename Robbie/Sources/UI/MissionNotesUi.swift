import SwiftUI

/// Phase 3 fills this in.
struct SuggestionsScreen: View {
    var body: some View {
        Text("Suggestions")
            .navigationTitle("Suggestions")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// The missions of a note, under the note. Phase 3 fills this in.
struct NoteMissionsSection: View {
    var noteId: String
    var spaceId: String

    var body: some View {
        EmptyView()
    }
}
