import SwiftUI
import UIKit

// The Tesla app's turn of the car between My Car and Controls / Climate / Tyres / Security (build 223).
// Frames recorded from the Tesla app play over the whole screen: in, the My Car list fades while the car turns
// to the page's view, then the page is put underneath and the frames fade into its own photo. Back plays them
// in reverse. Tyres and Security glide on from the Controls position to their own.

@MainActor
final class CarTransition: ObservableObject {
    static let shared = CarTransition()

    struct Run {
        let detail: CarDetail
        let forward: Bool
        let start: Date
        let id = UUID()
    }

    @Published private(set) var run: Run?
    private(set) var frames: [UIImage] = []
    private(set) var rects: [CGRect] = []

    static let fps = 57.0        // the recording's frame rate
    static let fadeIn = 0.08     // the old page fades under the frames
    static let fadeOut = 0.18    // the frames fade into the new page's own photo
    static let listFrames = 6.0  // first frames: the My Car list still shows below 400 pt (the car turns behind it)

    static func animates(_ d: CarDetail) -> Bool { [.controls, .climate, .tyres, .security].contains(d) }

    /// The turn in, then `push` (no slide) under the frames.
    func enter(_ d: CarDetail, push: @escaping () -> Void) {
        guard run == nil, Self.animates(d), load(d) else { push(); return }
        let r = Run(detail: d, forward: true, start: .now)
        run = r
        let span = Double(frames.count) / Self.fps
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(0, span - 0.02)))
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { push() }
            try? await Task.sleep(for: .seconds(0.02 + Self.fadeOut + 0.04))
            if self.run?.id == r.id { self.finish() }
        }
    }

    /// The turn back: frames fade in over the page, `pop` (no slide) once they cover it, then play in reverse.
    func leave(_ d: CarDetail, pop: @escaping () -> Void) {
        guard run == nil, Self.animates(d), load(d) else { pop(); return }
        let r = Run(detail: d, forward: false, start: .now)
        run = r
        let span = Double(frames.count) / Self.fps
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.fadeIn))
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { pop() }
            try? await Task.sleep(for: .seconds(max(0, span - Self.fadeIn) + Self.fadeOut + 0.04))
            if self.run?.id == r.id { self.finish() }
        }
    }

    private func finish() {
        run = nil
        frames = []   // a few MB decoded; let them go
    }

    /// Decodes the clip's frames up front (in parallel), so none is decoded while it plays.
    private func load(_ d: CarDetail) -> Bool {
        let climate = d == .climate
        let list = climate ? CarTransitionFrames.climate : CarTransitionFrames.top
        guard let got = Self.decode(prefix: climate ? "ct_k" : "ct_c", count: list.count) else { return false }
        frames = got
        rects = list
        return true
    }

    private final class Box: @unchecked Sendable {
        var items: [UIImage?]
        let lock = NSLock()
        init(_ n: Int) { items = Array(repeating: nil, count: n) }
    }

    nonisolated private static func decode(prefix: String, count: Int) -> [UIImage]? {
        guard count > 1 else { return nil }
        let box = Box(count)
        DispatchQueue.concurrentPerform(iterations: count) { i in
            guard let url = Bundle.main.url(forResource: String(format: "%@%02d", prefix, i), withExtension: "jpg"),
                  let img = UIImage(contentsOfFile: url.path) else { return }
            let ready = img.preparingForDisplay() ?? img
            box.lock.lock(); box.items[i] = ready; box.lock.unlock()
        }
        let got = box.items.compactMap { $0 }
        return got.count == count ? got : nil
    }

    /// Frame, overall opacity and how much of the area below the list line is covered, `t` seconds in.
    func state(_ t: Double, _ r: Run) -> (index: Int, opacity: Double, lower: Double) {
        let n = frames.count
        let span = Double(n) / Self.fps
        let step = min(n - 1, max(0, Int(t * Self.fps)))
        let i = r.forward ? step : n - 1 - step
        var o = 1.0
        if t < Self.fadeIn { o = t / Self.fadeIn }
        if t > span { o = max(0, 1 - (t - span) / Self.fadeOut) }
        let u = min(1, Double(i) / Self.listFrames)
        return (i, o, u * u * (3 - 2 * u))
    }
}

/// Drawn over the whole app while a turn plays; takes the taps meanwhile.
struct CarTransitionOverlay: View {
    @ObservedObject private var tr = CarTransition.shared

    var body: some View {
        if let run = tr.run, !tr.frames.isEmpty {
            GeometryReader { g in
                TimelineView(.animation) { tl in
                    let s = tr.state(tl.date.timeIntervalSince(run.start), run)
                    frame(s, run, g.size)
                }
            }
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {}
            .accessibilityHidden(true)
        }
    }

    private static var safeTop: CGFloat {
        let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let t = w?.safeAreaInsets.top ?? 59
        return t > 0 ? t : 59
    }

    private func frame(_ s: (index: Int, opacity: Double, lower: Double), _ run: CarTransition.Run, _ size: CGSize) -> some View {
        let k = min(size.width / 393, size.height / 852)
        let left = (size.width - 393 * k) / 2
        let n = tr.frames.count
        let r = tr.rects[s.index]
        let p = Double(s.index) / Double(max(1, n - 1))
        let e = CGFloat(p * p * (3 - 2 * p))
        let top = Self.safeTop
        // Start: the My Car photo sits under the safe area (59 pt on the iPhone 15 Pro the frames were made for).
        let startDY = top - 59
        // End: Controls and Climate draw from the top of the screen; Tyres and Security under their bars.
        let endDY: CGFloat
        switch run.detail {
        case .tyres: endDY = top + 49 + 14 + 6 * k - 110 * k
        case .security: endDY = top + 49 + 6 * k - 110 * k
        default: endDY = 0
        }
        let dy = startDY * (1 - e) + endDY * e
        let cut = 380 * k + dy
        return ZStack(alignment: .topLeading) {
            TSurface.page
            Image(uiImage: tr.frames[s.index])
                .resizable()
                .interpolation(.high)
                .frame(width: r.width * k, height: r.height * k)
                .position(x: left + r.midX * k, y: r.midY * k + dy)
        }
        .frame(width: size.width, height: size.height)
        .mask {
            VStack(spacing: 0) {
                Color.black.frame(height: max(0, cut))
                LinearGradient(colors: [.black, .black.opacity(s.lower)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 20 * k)
                Color.black.opacity(s.lower)
            }
        }
        .opacity(s.opacity)
    }
}
