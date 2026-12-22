#if DEBUG
import Foundation
import RobbieKit
import UIKit

/**
 Launch arguments for screenshots and for looking at the screens without a server:
 `-robbie-demo` runs on invented data, `-robbie-screen <name>` opens one screen. Once that
 screen has its data, its name is written to `Documents/screen-ready`, for `scripts/screens.sh`.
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

    @MainActor
    static func open(_ services: AppServices) {
        guard let screen else { return }
        // A screen in the middle of sliding in makes a poor picture.
        UIView.setAnimationsEnabled(false)
        let routes: [String: Route] = [
            "all-notes": .allNotes, "note": .note(DemoIds.voiceNote), "written": .note(DemoIds.writtenNote),
            "write": .write, "inbox": .inbox, "settings": .settings, "review": .review, "known": .known,
            "search": .search, "graph": .graph, "missions": .missions, "new-mission": .newMission,
            "mission": .mission(DemoIds.mission), "questions": .questions, "suggestions": .suggestions,
            "delete-note": .note(DemoIds.voiceNote),
        ]
        Task {
            let model = services.model
            // After the first refresh, so that the screen has something to open.
            if screen != "pair" { guard await until({ model.settled }) else { return } }
            if let route = routes[screen] { services.router.path = [route] }
            if screen == "delete-note" {
                guard await until({ model.open != nil }) else { return }
                let id = DemoIds.voiceNote
                model.askDelete(id, kind: noteKindAudio, spaceId: DemoIds.meridian, routeId: id)
            }
            guard await until({ loaded(screen, services) }) else { return }
            // Long enough to be drawn.
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            try? Data(screen.utf8).write(
                to: URL.documentsDirectory.appendingPathComponent("screen-ready"), options: .atomic
            )
        }
    }

    @MainActor
    private static func loaded(_ screen: String, _ services: AppServices) -> Bool {
        let model = services.model
        switch screen {
        case "all-notes": return !model.allNotes.loading && !model.allNotes.page.items.isEmpty
        case "note": return model.open != nil && !services.player.loading
        case "written": return model.written != nil
        case "inbox": return !model.notifications.isEmpty
        case "settings": return model.preferences != nil && !model.devices.isEmpty
        case "review": return model.review != nil && !model.loadingReview
        case "known": return model.known != nil && !model.loadingKnown
        case "graph": return model.graph != nil && !model.loadingGraph
        case "missions": return model.allMissions != nil
        case "mission": return model.mission?.mission.id == DemoIds.mission
        case "questions": return model.openQuestions != nil
        case "suggestions": return model.suggestions != nil
        case "delete-note": return model.deletion != nil
        default: return true
        }
    }

    /// False if it did not come true in twenty seconds.
    @MainActor
    private static func until(_ ready: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if ready() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }
}
#endif
