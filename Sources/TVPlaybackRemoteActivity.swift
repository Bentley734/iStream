#if os(tvOS)
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Listen at the window so indirect touches reach the player even when an overlay button has focus.
struct TVPlaybackRemoteActivity: UIViewRepresentable {
    let onActivity: () -> Void

    func makeUIView(context: Context) -> Listener {
        let view = Listener()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Listener, context: Context) {
        view.recognizer.onActivity = onActivity
    }

    static func dismantleUIView(_ view: Listener, coordinator: ()) {
        view.stopListening()
    }

    final class Listener: UIView {
        let recognizer = ActivityRecognizer()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stopListening()
            window?.addGestureRecognizer(recognizer)
        }

        func stopListening() {
            recognizer.view?.removeGestureRecognizer(recognizer)
        }
    }

    final class ActivityRecognizer: UIGestureRecognizer {
        var onActivity: (() -> Void)?

        init() {
            super.init(target: nil, action: nil)
            allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            allowedPressTypes = [UIPress.PressType.upArrow, .downArrow, .leftArrow, .rightArrow, .select, .playPause]
                .map { NSNumber(value: $0.rawValue) }
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        // Observation leaves the focus engine and SwiftUI button actions in charge of the input.
        override func canPrevent(_ prevented: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventing: UIGestureRecognizer) -> Bool { false }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            onActivity?()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            onActivity?()
            state = .failed
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent) { state = .failed }
    }
}
#endif
