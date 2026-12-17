import SwiftUI
import UIKit

extension View {
    /// Touch and hold, then slide: calls `read` with the finger's x, and nil on release. A finger that moves
    /// before the hold takes effect scrolls the page as usual.
    @ViewBuilder func holdToRead(after seconds: Double = 0.25, _ read: @escaping (CGFloat?) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            gesture(HoldRead(seconds: seconds, read: read))
        } else {
            simultaneousGesture(LongPressGesture(minimumDuration: seconds, maximumDistance: 10)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { v in if case .second(true, let d?) = v { read(d.location.x) } }
                .onEnded { _ in read(nil) })
        }
    }
}

private let holdReadName = "holdToRead"

@available(iOS 18.0, *)
private struct HoldRead: UIGestureRecognizerRepresentable {
    var seconds = 0.25
    let read: (CGFloat?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = seconds
        g.allowableMovement = 10
        g.name = holdReadName
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        switch g.state {
        case .began, .changed: read(context.converter.localLocation.x)
        case .ended, .cancelled, .failed: read(nil)
        default: break
        }
    }
}
