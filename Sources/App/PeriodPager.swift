import SwiftUI
import UIKit

/// Keeps pagers moving together under the finger, and says which periods are on screen.
@MainActor final class PagerLink: ObservableObject {
    /// The offsets at least partly on screen (two while between periods).
    @Published private(set) var visible: ClosedRange<Int> = 0...0
    private var last: ClosedRange<Int> = 0...0
    private var views: [(view: Weak, watch: NSKeyValueObservation)] = []
    private struct Weak { weak var scroll: UIScrollView? }

    /// A finger or its momentum is moving one of the pagers.
    var interacting: Bool {
        views.contains { v in v.view.scroll.map { $0.isTracking || $0.isDragging || $0.isDecelerating } ?? false }
    }

    func attach(_ scroll: UIScrollView, first: Int) {
        views.removeAll { $0.view.scroll == nil || $0.view.scroll === scroll }
        let watch = scroll.observe(\.contentOffset) { [weak self] s, _ in
            MainActor.assumeIsolated { self?.moved(s, first: first) }
        }
        views.append((Weak(scroll: scroll), watch))
    }

    private func moved(_ s: UIScrollView, first: Int) {
        let w = s.bounds.width
        guard w > 0, s.window != nil else { return }
        let others = views.compactMap { $0.view.scroll }.filter { $0 !== s }
        let leads = s.isTracking || ((s.isDragging || s.isDecelerating) && !others.contains { $0.isTracking })
        guard leads || !interacting else { return }
        if leads {
            for o in others where abs(o.bounds.width - w) < 1 && abs(o.contentOffset.x - s.contentOffset.x) > 0.3 {
                o.setContentOffset(CGPoint(x: s.contentOffset.x, y: o.contentOffset.y), animated: false)
            }
        }
        let p = Double(s.contentOffset.x / w)
        let a = min(first + max(Int((p + 0.002).rounded(.down)), 0), 0)
        let b = min(first + max(Int((p - 0.002).rounded(.up)), 0), 0)
        let now = min(a, b)...max(a, b)
        guard now != last else { return }
        last = now
        DispatchQueue.main.async { self.visible = now }
    }
}

/// Finds the UIScrollView a pager is drawn in and hands it to the link.
private struct ScrollProbe: UIViewRepresentable {
    let link: PagerLink
    let first: Int

    final class Probe: UIView {
        var found: ((UIScrollView) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var v = superview
            while let x = v, !(x is UIScrollView) { v = x.superview }
            if let s = v as? UIScrollView { found?(s) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let p = Probe()
        p.isUserInteractionEnabled = false
        p.found = { [link, first] s in link.attach(s, first: first) }
        return p
    }

    func updateUIView(_ uiView: Probe, context: Context) {}
}

/// Previous / next period with iOS paging: the page follows the finger, snaps, and bounces at both ends.
struct PeriodPager<Page: View>: View {
    let period: ImpactPeriod
    var stored = ""
    let firstDay: Date?
    @Binding var offset: Int
    /// A graph is being read: the finger moves the line, not the page.
    var held = false
    /// Pagers given the same link move as one.
    var link: PagerLink? = nil
    @StateObject private var own = PagerLink()
    @ViewBuilder let page: (Int, PeriodRange) -> Page

    /// The offset of the first recorded period (0 = nothing earlier to swipe to).
    private var oldest: Int {
        guard let c = period.component, let firstDay else { return 0 }
        let cal = Calendar.current
        guard let a = cal.dateInterval(of: c, for: firstDay)?.start,
              let b = cal.dateInterval(of: c, for: Date())?.start else { return 0 }
        return -max(cal.dateComponents([c], from: a, to: b).value(for: c) ?? 0, 0)
    }

    var body: some View {
        let first = period.steps ? min(offset, oldest) : offset
        let last = period.steps ? 0 : offset
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(Array(first...last), id: \.self) { o in
                        page(o, PeriodRange.make(period, offset: o, firstDay: firstDay, stored: stored))
                            .containerRelativeFrame(.horizontal)
                            .id(o)
                    }
                }
                .scrollTargetLayout()
                .background(ScrollProbe(link: link ?? own, first: first))
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: Binding(get: { offset }, set: { if let v = $0, v != offset { offset = v } }))
            .defaultScrollAnchor(.trailing)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.always, axes: .horizontal)
            .scrollDisabled(held)
            .onAppear { proxy.scrollTo(offset, anchor: .center) }
            // Changed from elsewhere (the Timescale menu, another graph): go there.
            .onChange(of: offset) { _, o in
                if !(link ?? own).interacting { DispatchQueue.main.async { proxy.scrollTo(o, anchor: .center) } }
            }
        }
        .id("\(period.rawValue)|\(stored)|\(first)")
    }
}
