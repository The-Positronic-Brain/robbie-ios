import Observation
import RobbieKit
import SwiftUI

/// Every screen reached from the home. Android's `Routes`.
enum Route: Hashable {
    case allNotes
    case note(String)
    case inbox
    case settings
    case review
    case write
    case missionWrite(missionId: String, spaceId: String)
    case known
    case search
    case graph
    case missions
    case newMission
    case mission(String)
    case questions
    case suggestions

    var isNote: Bool {
        if case .note = self { return true }
        return false
    }
}

@MainActor
@Observable
final class Router {
    var path: [Route] = []

    func open(_ route: Route) { path.append(route) }

    /// Back, only if `route` is still the screen showing: a late answer must not close another.
    func close(_ route: Route) {
        if path.last == route { path.removeLast() }
    }
}

struct RobbieNavHost: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            NotesScreen()
                .navigationDestination(for: Route.self) { route in RouteView(route: route) }
        }
        .onChange(of: services.pendingNotification, initial: true) { _, id in
            guard let id else { return }
            model.markRead([id])
            services.pendingNotification = nil
        }
        .onChange(of: services.pendingNote, initial: true) { _, id in
            guard let id else { return }
            router.open(.note(id))
            services.pendingNote = nil
        }
    }
}

private struct RouteView: View {
    var route: Route

    var body: some View {
        switch route {
        case .allNotes: AllNotesScreen()
        case .note(let id): NoteScreen(evidenceId: id)
        case .inbox: InboxScreen()
        case .settings: SettingsScreen()
        case .review: ReviewScreen()
        case .write: WriteScreen()
        case .missionWrite(let missionId, let spaceId): WriteScreen(missionId: missionId, spaceId: spaceId)
        case .known: KnownScreen()
        case .search: SearchScreen()
        case .graph: GraphScreen()
        case .missions: MissionsScreen()
        case .newMission: NewMissionScreen()
        case .mission(let id): MissionScreen(missionId: id)
        case .questions: OpenQuestionsScreen()
        case .suggestions: SuggestionsScreen()
        }
    }
}
