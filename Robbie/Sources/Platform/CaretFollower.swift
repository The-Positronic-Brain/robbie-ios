import UIKit

/**
 Keeps the line being typed above the keyboard, for every text field in the app. SwiftUI brings
 a focused field into view, but not the cursor inside one that is taller than what is left of
 the screen, nor while it grows.

 While a field is being edited its geometry is looked at on every frame: the keyboard's
 animation, a shrinking editor and text still being laid out all arrive at their own time.
 */
@MainActor
final class CaretFollower: NSObject {
    static let shared = CaretFollower()

    /// Clear space kept around the cursor's line.
    private let margin: CGFloat = 8
    /// How long after a change the cursor is held in view: SwiftUI's own scrolling may still follow.
    private let settling: CFTimeInterval = 0.7
    private weak var editing: UIView?
    /// In screen coordinates; nil while there is no keyboard.
    private var keyboard: CGRect?
    private var link: CADisplayLink?
    private var seen: Geometry?
    private var holdUntil: CFTimeInterval = 0
    private var started = false

    /// What the cursor's visibility depends on. How far anything is scrolled is left out, so
    /// that a person scrolling away is never pulled back.
    private struct Geometry: Equatable {
        var caret: CGRect
        var field: CGSize
        var origin: CGPoint
        var room: CGSize
        var insets: UIEdgeInsets
        var keyboard: CGRect?
    }

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        for name in [UITextView.textDidBeginEditingNotification, UITextField.textDidBeginEditingNotification] {
            center.addObserver(self, selector: #selector(began(_:)), name: name, object: nil)
        }
        for name in [UITextView.textDidEndEditingNotification, UITextField.textDidEndEditingNotification] {
            center.addObserver(self, selector: #selector(ended(_:)), name: name, object: nil)
        }
        for name in [
            UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification,
            UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification,
        ] {
            center.addObserver(self, selector: #selector(moved(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(hidden), name: UIResponder.keyboardDidHideNotification, object: nil)
    }

    @objc private func began(_ note: Notification) {
        editing = note.object as? UIView
        seen = nil
        link?.invalidate()
        let next = CADisplayLink(target: self, selector: #selector(tick))
        next.add(to: .main, forMode: .common)
        link = next
    }

    @objc private func ended(_ note: Notification) {
        guard (note.object as? UIView) === editing else { return }
        editing = nil
        link?.invalidate()
        link = nil
    }

    @objc private func moved(_ note: Notification) {
        keyboard = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
    }

    @objc private func hidden() { keyboard = nil }

    @objc private func tick() {
        guard let view = editing, view.isFirstResponder, let caret = caret(in: view) else { return }
        let scroll = page(of: view)
        let now = Geometry(
            caret: caret, field: view.bounds.size,
            origin: scroll.map { view.convert(view.bounds.origin, to: $0) } ?? view.convert(view.bounds.origin, to: nil),
            room: scroll?.bounds.size ?? .zero, insets: scroll?.adjustedContentInset ?? .zero, keyboard: keyboard
        )
        if now != seen {
            seen = now
            holdUntil = CACurrentMediaTime() + settling
        }
        guard CACurrentMediaTime() < holdUntil else { return }
        // A field that scrolls within itself first shows the cursor inside its own frame.
        if let text = view as? UITextView, text.isScrollEnabled {
            reveal(caret, in: text, covered: text.adjustedContentInset.bottom)
        }
        if let scroll, let window = scroll.window, let moved = self.caret(in: view) {
            reveal(view.convert(moved, to: scroll), in: scroll, covered: covered(scroll, window))
        }
    }

    /// The cursor's rectangle in the field's own coordinates.
    private func caret(in view: UIView) -> CGRect? {
        guard let input = view as? UITextInput, let end = input.selectedTextRange?.end else { return nil }
        let rect = input.caretRect(for: end)
        return rect.isNull || rect.isInfinite ? nil : rect
    }

    /// The scroll view the field sits in, not counting one that is a field itself.
    private func page(of view: UIView) -> UIScrollView? {
        var above = view.superview
        while let next = above {
            if let scroll = next as? UIScrollView, scroll.isScrollEnabled, !(scroll is UITextView) { return scroll }
            above = next.superview
        }
        return nil
    }

    /// How much of the bottom of `scroll` is hidden, by its insets or by the keyboard itself.
    private func covered(_ scroll: UIScrollView, _ window: UIWindow) -> CGFloat {
        let inset = scroll.adjustedContentInset.bottom
        guard let keyboard else { return inset }
        let top = scroll.convert(keyboard, from: window.screen.coordinateSpace).minY
        return max(inset, scroll.bounds.maxY - top)
    }

    private func reveal(_ rect: CGRect, in scroll: UIScrollView, covered: CGFloat) {
        // Never under a finger.
        if scroll.isTracking || scroll.isDragging || scroll.isDecelerating { return }
        let inset = scroll.adjustedContentInset
        let top = scroll.bounds.minY + inset.top
        let bottom = scroll.bounds.maxY - covered
        var move: CGFloat = 0
        if rect.maxY + margin > bottom {
            move = rect.maxY + margin - bottom
        } else if rect.minY - margin < top {
            move = rect.minY - margin - top
        }
        guard abs(move) > 0.5 else { return }
        let lowest = max(-inset.top, scroll.contentSize.height + covered - scroll.bounds.height)
        let y = min(max(scroll.contentOffset.y + move, -inset.top), lowest)
        if abs(y - scroll.contentOffset.y) > 0.5 {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
        }
    }

    #if DEBUG
    /**
     Where the cursor is and what of the screen is really there for it, in window coordinates,
     for the demo's pictures. `onTop` is whether a touch on the cursor would reach the field.
     */
    func report() -> String {
        guard let view = editing, let window = view.window, let own = caret(in: view) else {
            return "no field is being edited CARET-VISIBLE=no"
        }
        let caret = view.convert(own, to: window)
        var visible = window.bounds
        if let keyboard {
            let top = window.convert(keyboard, from: window.screen.coordinateSpace).minY
            visible.size.height = max(0, min(visible.maxY, top) - visible.minY)
        }
        var above: UIView? = view
        while let next = above {
            if let scroll = next as? UIScrollView {
                visible = visible.intersection(scroll.convert(scroll.bounds.inset(by: scroll.adjustedContentInset), to: window))
            }
            above = next.superview
        }
        // A point of slack for rounding.
        let inside = keyboard != nil && caret.minY >= visible.minY - 1 && caret.maxY <= visible.maxY + 1
        let hit = window.hitTest(CGPoint(x: caret.midX, y: caret.midY), with: nil)
        let onTop = hit?.isDescendant(of: view) == true
        return "caret=\(rounded(caret)) visible=\(rounded(visible)) keyboard=\(keyboard != nil) onTop=\(onTop) "
            + "CARET-VISIBLE=\(inside ? "yes" : "no")"
    }

    private func rounded(_ rect: CGRect) -> String {
        rect.isNull ? "none" : "(\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height)))"
    }
    #endif
}
