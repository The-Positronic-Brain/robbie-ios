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

    /// The screens that show typing with the keyboard up.
    static var startsCorrecting: Bool { screen == "correct-last" || screen == "correct-long" }
    static var startsAnswering: Bool { screen == "answer" }
    static var startsCiting: Bool { screen == "cite" }
    static var startsNaming: Bool { screen == "name-voices" }
    static var startsWithdrawing: Bool { screen == "withdraw" }
    private static let typing = [
        "correct-last", "correct-long", "write-long", "write-long-ax", "new-mission-typing", "answer", "cite",
        "withdraw", "pairing-code", "name-voices",
    ]
    private static var unpaired: Bool { screen == "pair" || screen == "pairing-code" }

    static func core() -> DemoCore? {
        guard arguments.contains("-robbie-demo") else { return nil }
        return DemoCore(paired: !unpaired)
    }

    @MainActor
    static func open(_ services: AppServices) {
        guard let screen else { return }
        // A screen in the middle of sliding in makes a poor picture.
        UIView.setAnimationsEnabled(false)
        // What an earlier picture typed is not carried into this one.
        WriteDraft.clear()
        let routes: [String: Route] = [
            "all-notes": .allNotes, "note": .note(DemoIds.voiceNote), "written": .note(DemoIds.writtenNote),
            "write": .write, "inbox": .inbox, "settings": .settings, "review": .review, "known": .known,
            "search": .search, "graph": .graph, "missions": .missions, "new-mission": .newMission,
            "mission": .mission(DemoIds.mission), "questions": .questions, "suggestions": .suggestions,
            "delete-note": .note(DemoIds.voiceNote), "correct-last": .note(DemoIds.voiceNote),
            "correct-long": .note(DemoIds.voiceNote), "write-long": .write, "write-long-ax": .write,
            "new-mission-typing": .newMission, "answer": .questions, "cite": .note(DemoIds.voiceNote),
            "withdraw": .known, "name-voices": .note(DemoIds.voiceNote), "rename": .note(DemoIds.voiceNote),
            "move-mission": .mission(DemoIds.mission), "move-confirm": .mission(DemoIds.mission),
        ]
        Task {
            let model = services.model
            // After the first refresh, so that the screen has something to open.
            if !unpaired { guard await until({ model.settled }) else { return } }
            if let route = routes[screen] { services.router.path = [route] }
            if screen == "delete-note" {
                guard await until({ model.open != nil }) else { return }
                let id = DemoIds.voiceNote
                model.askDelete(id, kind: noteKindAudio, spaceId: DemoIds.meridian, routeId: id)
            }
            if screen == "recording" { services.recording.demo() }
            if screen == "home-several" { services.recording.diarize = true }
            if screen == "rename" {
                guard await until({ model.open != nil && model.canRename }), let note = model.open else { return }
                model.askRename(note.id, title: note.title, auto: note.titleIsAuto)
            }
            if screen == "move-mission" || screen == "move-confirm" {
                guard await until({ model.movableMission == DemoIds.mission && model.mission != nil }),
                      let mission = model.mission?.mission else { return }
                model.askMoveMission(mission.id, from: mission.spaceId)
                if screen == "move-confirm" { model.chooseMoveTarget(DemoIds.halcyon) }
            }
            guard await until({ loaded(screen, services) }) else { return }
            var result = screen
            if typing.contains(screen) {
                // All of the screen's fields, and a sheet's, not only the first one built.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await type(screen)
                // The keyboard up, the text laid out and the cursor brought into view.
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                result += "\n" + CaretFollower.shared.report()
            } else {
                // Long enough to be drawn, with the keyboard where the dialog raises it.
                try? await Task.sleep(nanoseconds: screen == "rename" ? 3_000_000_000 : 1_000_000_000)
            }
            try? Data(result.utf8).write(
                to: URL.documentsDirectory.appendingPathComponent("screen-ready"), options: .atomic
            )
        }
    }

    @MainActor
    private static func loaded(_ screen: String, _ services: AppServices) -> Bool {
        let model = services.model
        switch screen {
        case "all-notes": return !model.allNotes.loading && !model.allNotes.page.items.isEmpty
        case "note", "correct-last", "correct-long", "cite", "name-voices": return model.open != nil && !services.player.loading
        case "written": return model.written != nil
        case "inbox": return !model.notifications.isEmpty
        case "settings": return model.preferences != nil && !model.devices.isEmpty
        case "review": return model.review != nil && !model.loadingReview
        case "known", "withdraw": return model.known != nil && !model.loadingKnown
        case "graph": return model.graph != nil && !model.loadingGraph
        case "missions": return model.allMissions != nil
        case "mission": return model.mission?.mission.id == DemoIds.mission
        case "questions", "answer": return model.openQuestions != nil
        case "suggestions": return model.suggestions != nil
        case "delete-note": return model.deletion != nil
        case "recording": return services.recording.recording
        case "rename": return model.renaming != nil
        case "move-mission": return model.moving != nil
        case "move-confirm": return model.moving?.preview != nil
        default: return true
        }
    }

    /// The fields on screen, top to bottom: the multi-line ones, or the single-line ones.
    @MainActor
    private static func fields(multiline: Bool) -> [UIView] {
        func inside(_ view: UIView) -> [UIView] {
            if multiline, let text = view as? UITextView, text.isEditable { return [text] }
            if !multiline, view is UITextField { return [view] }
            return view.subviews.flatMap(inside)
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.flatMap(inside).sorted {
            $0.convert($0.bounds, to: nil).minY < $1.convert($1.bounds, to: nil).minY
        }
    }

    /// Focuses the field the screen is about, cursor at its end, and types into it.
    @MainActor
    private static func type(_ screen: String) async {
        // The pairing code is the second of the three and a first voice the top one; elsewhere it
        // is the lowest multi-line one.
        @MainActor func target() -> UIView? {
            if screen == "name-voices" { return fields(multiline: false).first }
            // Every question is open here: one further down than the screen may refuse the focus.
            if screen == "answer" {
                return fields(multiline: true).last { view in
                    guard let window = view.window else { return false }
                    return view.convert(view.bounds, to: nil).maxY < window.bounds.height * 0.95
                }
            }
            return screen == "pairing-code" ? fields(multiline: false).dropFirst().first : fields(multiline: true).last
        }
        // A field in a sheet still coming up is not there yet, or will not take the focus.
        guard await until({ target().map { $0.isFirstResponder || $0.becomeFirstResponder() } ?? false }),
              let found = target(), let field = found as? UITextInput & UIKeyInput else { return }
        field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
        let sentence = " Ines will bring the signed lease to Porto on Friday, and Lucia will check it."
        switch screen {
        case "correct-long": field.insertText(String(repeating: sentence, count: 7) + " The end.")
        case "write-long", "write-long-ax":
            field.insertText(String(repeating: sentence + "\n", count: 14) + "The end.")
        case "new-mission-typing": field.insertText("The lease is signed.\nThe keys are with Mariana.\nThe end.")
        case "pairing-code": field.insertText("A1B2C")
        case "name-voices": field.insertText("Ines")
        default: field.insertText(" The end.")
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
