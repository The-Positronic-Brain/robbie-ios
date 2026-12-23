import RobbieKit
import SwiftUI

/**
 The inbox (spec §5.1). It is always complete: the interruption budget only decides whether
 something also reaches a person out loud, and a withheld one says here why it was held.
 */
struct InboxScreen: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if model.notifications.isEmpty {
                    KindEmptyState(
                        shape: .circle, color: Theme.primary, icon: .bell, title: "Nothing waiting",
                        detail: "When a transcript is ready, or a recording could not be transcribed, "
                            + "it appears here."
                    )
                }
                ForEach(model.notifications) { notification in
                    NotificationRow(notification: notification) { open(notification) }
                    Divider()
                }
            }
            .padding(.bottom, 32)
        }
        .background(Theme.background)
        .refreshable { model.loadInbox() }
        .navigationTitle("Inbox")
        .navigationBarTitleDisplayMode(.large)
        .robbieSnackbar()
        .toolbar {
            if model.unreadCount > 0 {
                ToolbarItem(placement: .primaryAction) {
                    Button("Mark all read") { model.markRead(nil) }
                }
            }
        }
        .onAppear { model.loadInbox() }
    }

    /// Reading it is what makes it read, whether or not there is somewhere to go.
    private func open(_ notification: BrainNotification) {
        if notification.readAt == nil { model.markRead([notification.id]) }
        guard let id = notification.subjectId else { return }
        switch notification.subjectType {
        case "evidence": router.open(.note(id))
        case "mission": router.open(.mission(id))
        case "claim": router.open(.review)
        default: break
        }
    }
}

private struct NotificationRow: View {
    var notification: BrainNotification
    var onTap: () -> Void

    private var unread: Bool { notification.readAt == nil }
    private var urgent: Bool { notification.priority == "high" || notification.priority == "urgent" }

    /// What it is about, in the shared vocabulary.
    private var glyph: (NodeShape, Color, Lucide) {
        switch notification.subjectType {
        case "evidence": return (.hexagon, GraphColors.evidence, .audioLines)
        case "claim": return (.roundedSquare, GraphColors.claim, .quote)
        case "mission": return (.diamond, GraphColors.mission, .flag)
        case "open_loop": return (.circle, Theme.primary, .messageCircleQuestion)
        default: return (.circle, Theme.primary, .bell)
        }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 12) {
                mark
                words
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(unread ? (urgent ? "Unread, urgent" : "Unread") : "")
        .accessibilityHint("Open")
    }

    /// The glyph says what it is about; a dot on it says unread, red when it mattered.
    private var mark: some View {
        let (shape, color, icon) = glyph
        return NodeGlyph(
            shape: shape, color: urgent && unread ? GraphColors.danger : color, icon: icon, size: 40, faded: !unread
        )
        .overlay(alignment: .topTrailing) {
            if unread {
                Circle().fill(urgent ? GraphColors.danger : Theme.primary).frame(width: 10, height: 10)
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(notification.title).font(RobbieFont.titleSmall.weight(unread ? .semibold : .regular))
            if let body = notification.body, !body.isEmpty {
                Text(notification.subjectType == "claim" ? spokenVoices(body) : body).font(RobbieFont.bodyMedium).foregroundStyle(Theme.onSurfaceVariant)
            }
            HStack(spacing: 8) {
                Text(relativeLabel(notification.createdAt))
                if let held = withheldBecause(notification) { Text(held) }
            }
            .font(RobbieFont.labelSmall)
            .foregroundStyle(Theme.onSurfaceVariant)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Why this one did not reach the person out loud (§5.1).
private func withheldBecause(_ notification: BrainNotification) -> String? {
    if notification.interrupt { return nil }
    switch notification.interruptReason {
    case "quiet_hours": return "held during your quiet hours"
    case "budget_exhausted": return "held — you had had enough for one hour"
    default: return "filed quietly"
    }
}
