import RobbieKit
import SwiftUI

/// Pairing, or the app (Android `MainActivity`), and what the scene's phases mean.
struct MainView: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    @Environment(\.scenePhase) var phase

    var body: some View {
        Group {
            if model.paired {
                RobbieNavHost()
            } else {
                PairScreen()
            }
        }
        .tint(Theme.primary)
        .background(Theme.background.ignoresSafeArea())
        .task { await services.start() }
        .onChange(of: phase) { _, next in
            if next == .active { services.active() }
            if next == .background { services.background() }
        }
        .onChange(of: model.paired) { _, paired in
            if paired {
                Task { await services.askAfterPairing() }
            } else {
                services.forgetScreens()
            }
        }
    }
}
