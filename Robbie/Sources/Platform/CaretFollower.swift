import UIKit

/**
 Keeps the line being typed above the keyboard, for every text field in the app. SwiftUI brings
 a focused field into view, but not the cursor inside one that is taller than what is left of
 the screen, nor while it grows.
 */
@MainActor
final class CaretFollower: NSObject {
    static let shared = CaretFollower()

    /// Clear space kept around the cursor's line.
    private let margin: CGFloat = 12
    private weak var editing: UIView?
    /// In screen coordinates; nil while there is no keyboard.
    private var keyboard: CGRect?
    private var pending: Task<Void, Never>?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        for name in [UITextView.textDidBeginEditingNotification, UITextField.textDidBeginEditingNotification] {
            center.addObserver(self, selector: #selector(began(_:)), name: name, object: nil)
        }
        for name in [UITextView.textDidChangeNotification, UITextField.textDidChangeNotification] {
            center.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
        for name in [UIResponder.keyboardDidShowNotification, UIResponder.keyboardDidChangeFrameNotification] {
            center.addObserver(self, selector: #selector(moved(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(hidden), name: UIResponder.keyboardDidHideNotification, object: nil)
    }

    @objc private func began(_ note: Notification) {
        editing = note.object as? UIView
        soon()
    }

    @objc private func changed() { soon() }

    @objc private func moved(_ note: Notification) {
        keyboard = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        soon()
    }

    @objc private func hidden() { keyboard = nil }

    /// After SwiftUI has laid out and done its own scrolling, so that this has the last word.
    private func soon() {
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 120_000_000) } catch { return }
            self?.follow()
        }
    }

    private func follow() {
        guard let view = editing, view.isFirstResponder, let input = view as? UITextInput,
              let window = view.window, let keyboard
        else { return }
        // A field that scrolls within itself first shows the cursor inside its own frame.
        if let text = view as? UITextView, text.isScrollEnabled { text.scrollRangeToVisible(text.selectedRange) }
        guard let end = input.selectedTextRange?.end else { return }
        let caret = input.caretRect(for: end)
        guard !caret.isNull, !caret.isInfinite else { return }
        var above = view.superview
        while let next = above {
            if let scroll = next as? UIScrollView, scroll.isScrollEnabled, !(scroll is UITextView) {
                show(view.convert(caret, to: scroll), in: scroll, keyboard: keyboard, window: window)
                return
            }
            above = next.superview
        }
    }

    private func show(_ caret: CGRect, in scroll: UIScrollView, keyboard: CGRect, window: UIWindow) {
        let inset = scroll.adjustedContentInset
        let keyboardTop = scroll.convert(keyboard, from: window.screen.coordinateSpace).minY
        // Whichever covers more: the insets (which hold any bottom bar) or the keyboard itself.
        let covered = max(inset.bottom, scroll.bounds.maxY - keyboardTop)
        let top = scroll.bounds.minY + inset.top
        let bottom = scroll.bounds.maxY - covered
        var move: CGFloat = 0
        if caret.maxY + margin > bottom {
            move = caret.maxY + margin - bottom
        } else if caret.minY - margin < top {
            move = caret.minY - margin - top
        }
        guard move != 0 else { return }
        let lowest = max(-inset.top, scroll.contentSize.height + covered - scroll.bounds.height)
        let y = min(max(scroll.contentOffset.y + move, -inset.top), lowest)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: true)
    }
}
