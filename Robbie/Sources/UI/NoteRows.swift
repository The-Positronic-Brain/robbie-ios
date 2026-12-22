import RobbieKit
import SwiftUI

private let spineWidth: CGFloat = 56
private let spineNodeY: CGFloat = 30

struct DayMarker: View {
    var day: String
    var first: Bool

    var body: some View {
        Text(day)
            .font(RobbieFont.titleSmall)
            .foregroundStyle(Theme.onSurfaceVariant)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, spineWidth)
            .overlay(alignment: .leading) { spine }
            .padding(.leading, 16)
            .padding(.trailing, 20)
            .accessibilityAddTraits(.isHeader)
    }

    private var spine: some View {
        Canvas { context, size in
            let x = size.width / 2
            var line = Path()
            line.move(to: CGPoint(x: x, y: first ? size.height / 2 : 0))
            line.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(line, with: .color(Theme.outlineVariant), lineWidth: 2)
            let dot = CGRect(x: x - 4, y: size.height / 2 - 4, width: 8, height: 8)
            context.fill(Path(ellipseIn: dot), with: .color(Theme.outlineVariant))
        }
        .frame(width: spineWidth)
        .accessibilityHidden(true)
    }
}

/**
 One note on the spine: the map's evidence hexagon, with a microphone or a page for how it was
 made. Dotted while it waits, dashed while it is transcribed, solid once it can be read. A ring
 in Memory Gold marks a transcript a person corrected.
 */
struct NoteRow: View {
    var note: NoteListItem
    var last: Bool
    var preview = false
    /// Said in place of the transcription state, for what is still on this phone.
    var status: String?
    var onTap: (() -> Void)?

    private var written: Bool { note.kind == noteKindText }
    private var corrected: Bool { note.transcriptEditedAt != nil }

    private var stage: NoteStage {
        if status != nil { return .waiting }
        if written { return note.ingestState == "failed" ? .failed : .ready }
        return noteStage(note.ingestState)
    }

    private var color: Color {
        switch stage {
        case .ready: return GraphColors.evidence
        case .transcribing: return GraphColors.claim
        case .waiting: return Theme.onSurfaceVariant
        case .failed: return GraphColors.danger
        }
    }

    var body: some View {
        if let onTap {
            Button(action: onTap) { row }
                .buttonStyle(.plain)
                .accessibilityHint("Open note")
        } else {
            row.accessibilityElement(children: .combine)
        }
    }

    private var row: some View {
        content
            .padding(.top, 12)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
            .padding(.leading, spineWidth)
            .overlay(alignment: .leading) { spine }
            .padding(.leading, 16)
            .padding(.trailing, 20)
            .contentShape(Rectangle())
            .accessibilityValue(written ? "Written note" : "Voice note")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                NoteTitle(title: note.title, auto: note.titleIsAuto)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(timeLabel(note.capturedAt))
                    .font(RobbieFont.labelMedium.monospacedDigit())
                    .foregroundStyle(Theme.onSurfaceVariant)
            }
            if preview, let words = note.preview, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(words)
                    .font(RobbieFont.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            facts
            SpaceTag(spaceId: note.spaceId)
        }
    }

    private var facts: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { factItems }
            VStack(alignment: .leading, spacing: 4) { factItems }
        }
    }

    @ViewBuilder private var factItems: some View {
        if !written, let length = note.durationMs, length > 0 {
            Text(formatDuration(length))
                .font(RobbieFont.labelMedium.monospacedDigit())
                .foregroundStyle(Theme.onSurfaceVariant)
        }
        // The solid hexagon already says it can be read; words are for what is news.
        if let news = status ?? (stage == .ready ? nil : stateLabel(note.ingestState)) {
            Text(news)
                .font(RobbieFont.labelMedium)
                .foregroundStyle(stage == .waiting ? Theme.onSurfaceVariant : color)
        }
        if corrected { Pill(label: "Corrected", color: Theme.humanAuthority) }
        if note.claims.proposed > 0 { Pill(label: "\(note.claims.proposed) to review", color: GraphColors.claim) }
        if note.claims.inDoubt > 0 { Pill(label: "\(note.claims.inDoubt) in doubt", color: GraphColors.doubt) }
    }

    private var spine: some View {
        Canvas { context, size in draw(context, size) }
            .frame(width: spineWidth)
            .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let c = CGPoint(x: size.width / 2, y: spineNodeY)
        let r: CGFloat = 15
        var line = Path()
        line.move(to: CGPoint(x: c.x, y: 0))
        line.addLine(to: CGPoint(x: c.x, y: last ? c.y : size.height))
        context.stroke(line, with: .color(Theme.outlineVariant), lineWidth: 2)

        let solid = stage == .ready || stage == .failed
        let hexagon = nodePath(.hexagon, center: c, radius: r)
        // A disc of the background so the spine does not show through a hollow node.
        context.fill(hexagon, with: .color(solid ? color : Theme.background))
        if !solid { context.fill(hexagon, with: .color(color.opacity(0.12))) }
        let outline: Outline = stage == .waiting ? .dotted : stage == .transcribing ? .dashed : .solid
        context.stroke(hexagon, with: .color(color), style: nodeStroke(1.8, outline))
        let icon: Lucide = stage == .failed ? .fileX : written ? .fileText : .mic
        drawIcon(context, icon, center: c, size: r * 1.05, tint: solid ? GraphColors.onNode : color)
        if corrected {
            drawRing(context, .hexagon, center: c, radius: r, gap: 4, color: Theme.humanAuthority, width: 2)
        }
    }
}

/// Asking the server for the first time: placeholder nodes on the spine, not a blank page.
struct NotesLoading: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<3, id: \.self) { index in placeholder(index) }
        }
        .padding(.leading, 16)
        .padding(.trailing, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading your notes")
    }

    private func placeholder(_ index: Int) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Canvas { context, size in
                let c = CGPoint(x: size.width / 2, y: spineNodeY)
                var line = Path()
                line.move(to: CGPoint(x: c.x, y: 0))
                line.addLine(to: CGPoint(x: c.x, y: size.height))
                context.stroke(line, with: .color(Theme.outlineVariant), lineWidth: 2)
                let hexagon = nodePath(.hexagon, center: c, radius: 15)
                context.fill(hexagon, with: .color(Theme.background))
                context.stroke(hexagon, with: .color(Theme.outlineVariant), style: nodeStroke(1.8, .dotted))
            }
            .frame(width: spineWidth, height: 72)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(Theme.surfaceVariant).frame(width: CGFloat(180 - index * 30), height: 14)
                Capsule().fill(Theme.surfaceVariant).frame(width: 90, height: 10)
            }
            .padding(.top, 16)
            Spacer(minLength: 0)
        }
    }
}

/// No notes yet: the spine starts here, and points at the button that adds to it.
struct NotesEmpty: View {
    var offline: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            start
            VStack(alignment: .leading, spacing: 6) {
                Text(offline ? "Nothing to show yet" : "Your first note starts here")
                    .font(RobbieFont.titleMedium)
                Text(offline
                    ? "This phone has not reached the server. Pull down to try again; you can still record now."
                    : "Tap the record button below and say something. It is saved on this phone first, and sent when there is a connection.")
                    .font(RobbieFont.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
            }
            .padding(.top, 18)
            Spacer(minLength: 0)
        }
        .padding(.leading, 16)
        .padding(.trailing, 20)
        .padding(.top, 4)
    }

    private var start: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: spineNodeY)
            let green = GraphColors.evidence
            let hexagon = nodePath(.hexagon, center: c, radius: 15)
            context.fill(hexagon, with: .color(green.opacity(0.12)))
            context.stroke(hexagon, with: .color(green), style: nodeStroke(1.8, .dotted))
            drawIcon(context, .mic, center: c, size: 15, tint: green)
            var line = Path()
            line.move(to: CGPoint(x: c.x, y: c.y + 22))
            line.addLine(to: CGPoint(x: c.x, y: size.height))
            context.stroke(line, with: .color(green.opacity(0.5)), style: nodeStroke(2, .dotted))
        }
        .frame(width: spineWidth, height: 120)
        .accessibilityHidden(true)
    }
}

struct OldServerNotice: View {
    var body: some View {
        Text("Only voice notes are listed. Written notes need a newer server.")
            .font(RobbieFont.bodyMedium)
            .foregroundStyle(Theme.onSurfaceVariant)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
