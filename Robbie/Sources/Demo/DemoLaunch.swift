#if DEBUG
import Foundation
import RobbieKit

/**
 Launch arguments for screenshots and for looking at the screens without a server:
 `-robbie-demo` runs on invented data, `-robbie-screen <name>` opens one screen.
 */
enum DemoLaunch {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }

    private static var screen: String? {
        guard let flag = arguments.firstIndex(of: "-robbie-screen"), flag + 1 < arguments.count else { return nil }
        return arguments[flag + 1]
    }

    static func core() -> DemoCore? {
        guard arguments.contains("-robbie-demo") else { return nil }
        return DemoCore(paired: screen != "pair")
    }

    /// Once the note is up, so that the dialog is over it.
    @MainActor
    private static func askToDelete(_ model: RobbieModel) async {
        for _ in 0..<30 where model.open == nil {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let id = DemoIds.voiceNote
        model.askDelete(id, kind: noteKindAudio, spaceId: DemoIds.meridian, routeId: id)
    }

    @MainActor
    static func open(_ services: AppServices) {
        guard let screen else { return }
        let routes: [String: Route] = [
            "all-notes": .allNotes, "note": .note(DemoIds.voiceNote), "written": .note(DemoIds.writtenNote),
            "write": .write, "inbox": .inbox, "settings": .settings, "review": .review, "known": .known,
            "search": .search, "graph": .graph, "missions": .missions, "new-mission": .newMission,
            "mission": .mission(DemoIds.mission), "questions": .questions, "suggestions": .suggestions,
            "delete-note": .note(DemoIds.voiceNote),
        ]
        guard let route = routes[screen] else { return }
        // After the first refresh, so that the screen has something to open.
        Task {
            for _ in 0..<30 where !services.model.settled {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            services.router.path = [route]
            if screen == "delete-note" { await askToDelete(services.model) }
        }
    }
}
#endif
