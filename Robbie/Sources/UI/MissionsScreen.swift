import SwiftUI

/// Phase 3 fills this in.
struct MissionsScreen: View {
    var body: some View {
        Text("Missions")
            .navigationTitle("Missions")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Phase 3 fills this in.
struct NewMissionScreen: View {
    var body: some View {
        Text("New mission")
            .navigationTitle("New mission")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Phase 3 fills this in.
struct MissionScreen: View {
    var missionId: String

    var body: some View {
        Text("Mission")
            .navigationTitle("Mission")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Phase 3 fills this in.
struct OpenQuestionsScreen: View {
    var body: some View {
        Text("Open questions")
            .navigationTitle("Open questions")
            .navigationBarTitleDisplayMode(.inline)
    }
}
