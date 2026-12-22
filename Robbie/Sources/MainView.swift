import RobbieKit
import SwiftUI
import UIKit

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
        .task {
            await services.start()
            // A scene that was already active when this appeared never reports a change of phase,
            // and yesterday's recordings would wait for one.
            if UIApplication.shared.applicationState == .active { services.active() }
        }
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
