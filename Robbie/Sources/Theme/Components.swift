import RobbieKit
import SwiftUI
import UIKit

/// A small outlined label: "Corrected", "2 to review".
struct Pill: View {
    var label: String
    var color: Color = Theme.onSurfaceVariant

    var body: some View {
        Text(label)
            .font(RobbieFont.labelMedium)
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(color.opacity(0.5), lineWidth: 1))
    }
}

/// A person's own title in full weight; a derived one in italics, so it reads as a suggestion.
struct NoteTitle: View {
    var title: String?
    var auto: Bool
    var font: Font = RobbieFont.titleMedium
    var lines = 2

    private var derived: Bool { auto || title == nil }

    var body: some View {
        Text(title ?? untitledNote)
            .font(derived ? font.weight(.regular).italic() : font)
            .foregroundStyle(derived ? Theme.onSurfaceVariant : Theme.onSurface)
            .lineLimit(lines)
            .multilineTextAlignment(.leading)
    }
}

/// A bold heading inside a list, with an optional count beside it.
struct ListHeading: View {
    var text: String
    var trailing: String?
    var color: Color = Theme.onBackground

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text)
                .font(RobbieFont.titleMedium.weight(.bold))
                .foregroundStyle(color)
                .accessibilityAddTraits(.isHeader)
            if let trailing {
                Text(trailing).font(RobbieFont.bodyMedium).foregroundStyle(Theme.onSurfaceVariant)
            }
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 20, leading: 20, bottom: 6, trailing: 20))
    }
}

struct SectionLabel: View {
    var text: String

    var body: some View {
        Text(text.uppercased())
            .font(RobbieFont.labelSmall)
            .foregroundStyle(Theme.onSurfaceVariant)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A designed empty, offline or failed state. Never a blank screen.
struct KindEmptyState: View {
    var shape: NodeShape
    var color: Color
    var icon: Lucide
    var title: String
    var detail: String
    var outline: Outline = .dotted
    var action: String?
    var onAction: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            NodeGlyph(shape: shape, outline: outline, color: color, icon: icon, size: 72)
            Text(title)
                .font(RobbieFont.titleMedium)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
                .multilineTextAlignment(.center)
            if let action, let onAction {
                Button(action, action: onAction).buttonStyle(FilledButtonStyle()).fixedSize()
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }
}

/// A failure, in the server's own words, in a tinted box.
struct ErrorBanner: View {
    var text: String

    var body: some View {
        Text(text)
            .font(RobbieFont.bodyMedium)
            .foregroundStyle(Theme.onErrorContainer)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.errorContainer, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// The message or the undo offer, on whichever screen is showing.
private struct SnackbarModifier: ViewModifier {
    @Environment(RobbieModel.self) var model
    /// Also says failures, for screens where a banner at the top may be far out of sight.
    var errors = false
    @State var visible = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { if visible { bar } }
            .onAppear { visible = true }
            .onDisappear { visible = false }
    }

    @ViewBuilder private var bar: some View {
        if let undo = model.undo {
            SnackbarBar(text: undo.message, action: "Undo") { model.undoNoteDecision(undo) }
                .task(id: undo.id) {
                    do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
                    model.undoShown(undo)
                }
        } else if errors, let problem = model.error {
            SnackbarBar(text: problem, action: "Dismiss") { model.dismissError() }
        } else if let recording = model.savedRecording {
            SnackbarBar(
                text: "Recording saved.", action: "Name it", perform: { model.nameSavedRecording() },
                close: { model.dismissSavedRecording() }
            )
            .task(id: recording) {
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
                // With VoiceOver, finding the button takes longer than any timer.
                if !UIAccessibility.isVoiceOverRunning { model.dismissSavedRecording() }
            }
        } else if let message = model.message {
            SnackbarBar(text: message, action: nil, perform: {})
                .task(id: message) {
                    do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { return }
                    model.dismissMessage()
                }
        }
    }
}

private struct SnackbarBar: View {
    var text: String
    var action: String?
    var perform: () -> Void
    /// For a bar that can also be put away.
    var close: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Text(text)
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.background)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                Button(action, action: perform)
                    .font(RobbieFont.labelLarge.weight(.bold))
                    .foregroundStyle(Color.dynamic(0x16C7D9, 0x0E8C99))
                    .frame(minHeight: 44)
            }
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
                }
                .foregroundStyle(Theme.background)
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.onBackground, in: RoundedRectangle(cornerRadius: 10))
        .padding(12)
        .onAppear { UIAccessibility.post(notification: .announcement, argument: text) }
    }
}

extension View {
    /// Shows the model's message and undo offer over this screen while it is the one in front.
    func robbieSnackbar(errors: Bool = false) -> some View { modifier(SnackbarModifier(errors: errors)) }
}

/// Children side by side, wrapping to the next line when they do not fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let placed = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? placed.width, height: placed.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placed = arrange(subviews, width: bounds.width)
        for (view, frame) in zip(subviews, placed.frames) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], width: CGFloat, height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0 && x + size.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (frames, widest, y + line)
    }
}

/// Holds a pull-to-refresh spinner while the model says it is still loading.
@MainActor
func waitWhile(_ busy: () -> Bool) async {
    repeat {
        do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
    } while busy()
}

/// A quiet line of text inside a list.
struct QuietLine: View {
    var text: String

    var body: some View {
        Text(text)
            .font(RobbieFont.bodyMedium)
            .foregroundStyle(Theme.onSurfaceVariant)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
    }
}

extension View {
    /// The bordered card most lists are made of.
    func card(border: Color = Theme.outlineVariant, width: CGFloat = 1, fill: Color = Theme.surface) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: width))
    }
}

/// The scrolling body of a sheet that is only as tall as what it says. Under a navigation bar
/// the bar's height is added to it.
struct FittedSheet<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @State var height: CGFloat = 0

    var body: some View {
        GeometryReader { outer in
            ScrollView {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(measure)
            }
            .scrollBounceBehavior(.basedOnSize)
            .presentationDetents(height > 0 ? [.height(height + outer.safeAreaInsets.top)] : [.medium])
        }
    }

    private var measure: some View {
        GeometryReader { inner in
            Color.clear
                .onAppear { height = inner.size.height }
                .onChange(of: inner.size.height) { _, next in height = next }
        }
    }
}
