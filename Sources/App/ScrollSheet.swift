import SwiftUI
import UIKit

/// Heights of the window's resting positions, measured from the bottom of the screen.
enum SheetLevel: Int, CaseIterable { case low, middle, high }

/// A full-width bottom window over a map, moved by Apple's own scroll view: its tracking, momentum
/// and bounce, resting at the given heights, then carrying on into the list. Touches above it reach the map.
struct ScrollSheet<Back: View, Header: View, Content: View, Footer: View>: UIViewControllerRepresentable {
    @Binding var level: SheetLevel
    let heights: [SheetLevel: CGFloat]
    let back: Back          // the map
    let header: Header      // stays at the top of the window
    let content: Content    // scrolls once the window is fully up
    let footer: Footer      // stays at the bottom of the screen

    func makeUIViewController(context: Context) -> ScrollSheetController {
        let c = ScrollSheetController()
        update(c)
        return c
    }

    func updateUIViewController(_ c: ScrollSheetController, context: Context) { update(c) }

    private func update(_ c: ScrollSheetController) {
        c.back.rootView = AnyView(back)
        c.header.rootView = AnyView(header.frame(maxWidth: .infinity))
        c.content.rootView = AnyView(content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        c.footer.rootView = AnyView(footer.frame(maxWidth: .infinity))
        c.onSettle = { if level != $0 { level = $0 } }
        c.apply(heights: heights, level: level)
    }
}

/// The same soft shadow as above the Climate page's window.
private final class ShadeView: UIView {
    static let height: CGFloat = 100.0 / 3
    override class var layerClass: AnyClass { CAGradientLayer.self }
    override init(frame: CGRect) {
        super.init(frame: frame)
        (layer as? CAGradientLayer)?.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.28).cgColor]
    }
    required init?(coder: NSCoder) { nil }
}

private final class SheetScrollView: UIScrollView {
    var sheetTop: CGFloat = 0
    // Above the window, the touch belongs to the map. (`point` is in content coordinates.)
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        point.y >= sheetTop && super.point(inside: point, with: event)
    }
    override func touchesShouldCancel(in view: UIView) -> Bool { true }   // a swipe may start on a button
}

final class ScrollSheetController: UIViewController, UIScrollViewDelegate {
    let back = UIHostingController(rootView: AnyView(EmptyView()))
    let header = UIHostingController(rootView: AnyView(EmptyView()))
    let content = UIHostingController(rootView: AnyView(EmptyView()))
    let footer = UIHostingController(rootView: AnyView(EmptyView()))
    var onSettle: (SheetLevel) -> Void = { _ in }

    private let scroll = SheetScrollView()
    private let fill = UIView()
    private let shade = ShadeView()
    private var heights: [SheetLevel: CGFloat] = [:]
    private var level = SheetLevel.middle
    private var placed = false
    private var top: NSLayoutConstraint!
    private var windowHeight: NSLayoutConstraint!
    private var minContent: NSLayoutConstraint!

    private var lowest: CGFloat { heights.values.min() ?? 0 }
    private var highest: CGFloat { heights.values.max() ?? 0 }
    private var travel: CGFloat { highest - lowest }
    private func offset(_ l: SheetLevel) -> CGFloat { (heights[l] ?? lowest) - lowest }

    override func viewDidLoad() {
        super.viewDidLoad()
        let surface = UIColor(TSurface.page)
        view.backgroundColor = surface

        add(back, to: view)
        back.view.translatesAutoresizingMaskIntoConstraints = false

        shade.isUserInteractionEnabled = false
        view.addSubview(shade)

        scroll.delegate = self
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.keyboardDismissMode = .onDrag
        scroll.delaysContentTouches = false
        scroll.layer.cornerRadius = 20
        scroll.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        scroll.clipsToBounds = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)

        fill.backgroundColor = surface
        fill.layer.cornerRadius = 20
        fill.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        scroll.addSubview(fill)

        for host in [content, header] {
            add(host, to: scroll)
            host.safeAreaRegions = []
            host.sizingOptions = .intrinsicContentSize
            host.view.translatesAutoresizingMaskIntoConstraints = false
        }
        header.view.backgroundColor = surface
        header.view.layer.cornerRadius = 20
        header.view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]

        add(footer, to: view)
        footer.safeAreaRegions = []
        footer.sizingOptions = .intrinsicContentSize
        footer.view.translatesAutoresizingMaskIntoConstraints = false

        let c = scroll.contentLayoutGuide, f = scroll.frameLayoutGuide
        top = header.view.topAnchor.constraint(equalTo: c.topAnchor)
        windowHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
        // Enough content for the window to reach its highest position even with a short list.
        minContent = content.view.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        NSLayoutConstraint.activate([
            back.view.topAnchor.constraint(equalTo: view.topAnchor),
            back.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            back.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            back.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            windowHeight, top,
            header.view.leadingAnchor.constraint(equalTo: f.leadingAnchor),
            header.view.trailingAnchor.constraint(equalTo: f.trailingAnchor),
            content.view.topAnchor.constraint(equalTo: header.view.bottomAnchor),
            content.view.leadingAnchor.constraint(equalTo: f.leadingAnchor),
            content.view.trailingAnchor.constraint(equalTo: f.trailingAnchor),
            content.view.bottomAnchor.constraint(equalTo: c.bottomAnchor),
            c.widthAnchor.constraint(equalTo: f.widthAnchor),
            minContent,
            footer.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            footer.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footer.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    private func add(_ child: UIViewController, to parent: UIView) {
        addChild(child)
        child.view.backgroundColor = .clear
        parent.addSubview(child.view)
        child.didMove(toParent: self)
    }

    func apply(heights new: [SheetLevel: CGFloat], level wanted: SheetLevel) {
        loadViewIfNeeded()
        overrideUserInterfaceStyle = .dark
        let resized = new != heights
        let moved = wanted != level
        heights = new
        level = wanted
        top.constant = travel
        windowHeight.constant = highest
        scroll.sheetTop = travel
        scroll.bounces = heights.count > 2
        if resized { placed = false }
        view.setNeedsLayout()
        if moved && placed && !scroll.isTracking {
            view.layoutIfNeeded()
            scroll.setContentOffset(CGPoint(x: 0, y: offset(level)), animated: true)
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let h = header.sizeThatFits(in: CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)).height
        minContent.constant = max(0, highest - h)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !placed && scroll.contentSize.height >= travel + highest - 1 {
            placed = true
            scroll.contentOffset = CGPoint(x: 0, y: offset(level))
        }
        pin()
    }

    /// Keeps the header at the top once the window is fully up, and the background behind everything.
    private func pin() {
        let y = scroll.contentOffset.y
        let windowTop = view.bounds.height - highest + max(0, travel - y)
        shade.frame = CGRect(x: 0, y: windowTop - ShadeView.height, width: view.bounds.width, height: ShadeView.height)
        header.view.transform = CGAffineTransform(translationX: 0, y: max(0, y - travel))
        fill.frame = CGRect(x: 0, y: max(travel, y), width: scroll.bounds.width, height: scroll.bounds.height + 600)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // A swipe down stops hard at the lowest height, so nothing blank shows behind the window.
        if placed && scrollView.contentOffset.y < 0 { scrollView.contentOffset.y = 0 }
        pin()
    }

    /// A flick rests at one of the heights; past the highest, the list scrolls freely.
    func scrollViewWillEndDragging(_ s: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
        let end = target.pointee.y
        if s.contentOffset.y > travel && end > travel { return }
        // A flick down from inside the list stops at the top position first.
        let aim = s.contentOffset.y > travel ? travel : end
        var near = heights.keys.min { abs(offset($0) - aim) < abs(offset($1) - aim) } ?? .middle
        if abs(velocity.y) > 0.3 && offset(near) == offset(level) && s.contentOffset.y <= travel {
            let order = heights.keys.sorted { offset($0) < offset($1) }
            if let i = order.firstIndex(of: level) {
                near = order[min(max(i + (velocity.y > 0 ? 1 : -1), 0), order.count - 1)]
            }
        }
        target.pointee.y = offset(near)
        level = near
        DispatchQueue.main.async { self.onSettle(near) }
    }
}
