import RobbieKit
import SwiftUI

private struct PhoneRow<Content: View>: View {
    var icon: Lucide
    var outline: Outline
    var color: Color
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            NodeGlyph(shape: .hexagon, outline: outline, color: color, icon: icon, size: 36)
            VStack(alignment: .leading, spacing: 4, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Theme.surfaceVariant.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }
}

private struct RowButton: View {
    var title: String
    var danger = false
    var action: () -> Void

    var body: some View {
        Button(title, action: action)
            .font(RobbieFont.labelLarge)
            .tint(danger ? GraphColors.danger : nil)
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
    }
}

private struct Muted: View {
    var text: String

    var body: some View {
        Text(text).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
    }
}

/// Something nobody can be shown to own: when and what kind, nothing of what is in it.
struct StrayRow: View {
    @Environment(RobbieModel.self) var model
    var stray: Stray
    @State var claiming = false
    @State var confirming = false

    private var title: String {
        let kind = strayKind(stray.command)
        return stray.claimable ? "\(kind) from an earlier pairing" : "\(kind) from another account on this phone"
    }

    private var detail: String {
        let at = isoInstant(millis: stray.atEpochMs)
        let tail = stray.claimable
            ? " Nothing is sent unless you say it is yours."
            : " It will be sent if that person pairs this phone again."
        return "\(dayLabel(at)) \(timeLabel(at)). Its content is hidden." + tail
    }

    private var warning: String {
        if claiming { return "It will be shown to you and sent from your account. Only claim what you made." }
        return stray.claimable
            ? "It is deleted from this phone and cannot be recovered. It may be someone else's."
            : "This destroys another person's work. It is deleted from this phone and cannot be recovered."
    }

    var body: some View {
        PhoneRow(icon: .ban, outline: .dotted, color: GraphColors.evidence) {
            Text(title).font(RobbieFont.titleSmall)
            Muted(text: detail)
            HStack(spacing: 8) {
                if stray.claimable {
                    RowButton(title: "This is mine") { ask(claim: true) }
                }
                RowButton(title: "Discard") { ask(claim: false) }
            }
        }
        .alert(claiming ? "Is this yours?" : "Discard this item?", isPresented: $confirming) {
            Button(claiming ? "This is mine" : "Discard", role: claiming ? nil : .destructive) {
                if claiming { model.claimStray(stray.id) } else { model.discardStray(stray.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(warning)
        }
    }

    private func ask(claim: Bool) {
        claiming = claim
        confirming = true
    }
}

struct QueuedRow: View {
    @Environment(RobbieModel.self) var model
    var note: OutboxNote

    private var held: Bool {
        needsChoice(owner: note.accountId, spaceId: note.spaceId, pending: note.state == .pending)
    }
    private var refused: Bool { note.state == .refused }

    private var line: String {
        let what: String
        if held {
            what = "waiting for you to choose where"
        } else {
            let words = describeRecording(note)
            what = words.prefix(1).lowercased() + words.dropFirst()
        }
        // A row recovered from a damaged queue does not know its length yet.
        if note.durationMs == 0 { return what.prefix(1).uppercased() + what.dropFirst() }
        return "\(formatDuration(note.durationMs)), \(what)"
    }

    var body: some View {
        PhoneRow(
            icon: refused ? .ban : .cloudUpload, outline: refused ? .solid : .dotted,
            color: refused ? GraphColors.danger : GraphColors.evidence
        ) {
            Text(note.title ?? untitledNote).font(RobbieFont.titleSmall)
            SpaceTag(spaceId: note.spaceId)
            Muted(text: line)
            if note.state == .sending && note.byteSize > 0 {
                ProgressView(value: min(Double(note.sentBytes) / Double(note.byteSize), 1))
            }
            if let failure = note.lastError {
                Text(failure).font(RobbieFont.bodySmall).foregroundStyle(Theme.error)
            }
            if held {
                ChooseSpaceButton { model.chooseForRecording(note.id, spaceId: $0) }
            }
            actions
        }
    }

    private var actions: some View {
        FlowLayout(spacing: 16) {
            if model.mayRename(note) {
                RowButton(title: "Rename") { model.askRenameRecording(note.id) }
            }
            if refused {
                RowButton(title: "Send again") { model.sendAgain(note.id) }
                RowButton(title: "Discard this recording") { model.discard(note) }
            } else if note.state != .sent {
                RowButton(title: "Delete this recording", danger: true) {
                    model.askDeleteUnsent(note.id, kind: noteKindAudio, spaceId: note.spaceId)
                }
            }
        }
    }
}

/// A decision still on this phone (§17.3).
struct PendingCommandRow: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    var command: PendingCommand

    private var held: Bool {
        needsChoice(owner: command.accountId, spaceId: command.spaceId, pending: command.state == .pending)
    }
    private var refused: Bool { command.state == .refused }

    private var refusal: RefusedAccept? {
        refused && command.commandType == "claim.accept" ? refusedAccept(command, review: model.review) : nil
    }

    private var waitingWords: String {
        if held { return "Waiting for you to choose where" }
        return command.attempts > 0 ? "Not sent yet, tried \(command.attempts) times" : "Waiting for a connection"
    }

    var body: some View {
        let answer = refusal
        PhoneRow(
            icon: refused ? .ban : .quote, outline: refused ? .solid : .dotted,
            color: refused ? GraphColors.danger : GraphColors.claim
        ) {
            Text(answer?.title ?? describeCommand(command.commandType)).font(RobbieFont.titleSmall)
            if answer != nil {
                Text("Not accepted").font(RobbieFont.labelMedium).foregroundStyle(Theme.onSurfaceVariant)
            }
            SpaceTag(spaceId: command.spaceId)
            // A refusal is the server's considered answer and will not change on its own.
            if let reason = answer?.reason ?? command.refusedReason {
                Text(reason).font(RobbieFont.bodySmall).foregroundStyle(Theme.error)
            } else {
                Muted(text: waitingWords)
            }
            if command.refusedReason == nil, let failure = command.lastError {
                Muted(text: failure)
            }
            actions
        }
    }

    @ViewBuilder private var actions: some View {
        if held {
            ChooseSpaceButton { model.chooseForCommand(command.id, spaceId: $0) }
        }
        if command.awaitsSubmission {
            RowButton(title: "Rename") { model.askRenameWritten(command.id) }
        }
        if command.commandType == "capture.create" && command.state == .pending {
            RowButton(title: "Delete note", danger: true) {
                model.askDeleteUnsent(command.id, kind: noteKindText, spaceId: command.spaceId)
            }
        }
        if refused {
            // Offered, never done for the person: they read it again and decide.
            if command.commandType == "claim.accept" {
                RowButton(title: "Review it again") { router.open(.review) }
            }
            RowButton(title: "Dismiss") { model.dismissCommand(command) }
        }
    }
}
