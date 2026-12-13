import SwiftUI

/// Green sheen that sweeps across the roof panels while the roof is generating (like the FusionSolar app).
/// Driven by the solar reading the page already has; no extra polling. Brightness scales with kW (full at 6 kW).
/// Under Reduce Motion it's a static soft tint, and the timeline pauses when the page is hidden or the app isn't active.
struct SolarGlowOverlay: View {
    let solarW: Double?
    let photo: Int
    let width: CGFloat
    @Environment(\.scenePhase) private var phase
    @Environment(\.sceneLive) private var live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    private static let photoWidth: CGFloat = 1179
    private static let photoHeight: CGFloat = 1579
    private static let green = Color(red: 0.20, green: 0.90, blue: 0.50)
    /// Seconds for one sweep across a panel; two sweeps run half a cycle apart.
    private static let period = 3.2

    private var generating: Bool { (solarW ?? 0) > 50 && ScenarioPhotos.numbers.contains(photo) }
    /// 0.15 near zero up to 1.0 at 6 kW (the roof's maximum).
    private var strength: Double { 0.15 + 0.85 * min(1, (solarW ?? 0) / 6000) }

    var body: some View {
        ZStack {
            if generating {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion || !visible || !live || phase != .active)) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate / Self.period
                    Canvas { ctx, _ in draw(&ctx, t: t) }
                        .blendMode(.plusLighter)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 1.0), value: generating)
        .frame(width: width, height: width * Self.photoHeight / Self.photoWidth)
        .allowsHitTesting(false)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private func draw(_ ctx: inout GraphicsContext, t: Double) {
        let k = width / Self.photoWidth
        for c in HouseTapAreas.solar {
            guard c.count == 4 else { continue }
            let pts = c.map { CGPoint(x: $0.0 * k, y: $0.1 * k) }   // top-left, top-right, bottom-right, bottom-left
            var panel = Path()
            panel.addLines(pts)
            panel.closeSubpath()
            var layer = ctx
            layer.clip(to: panel)
            if reduceMotion {
                layer.fill(panel, with: .color(Self.green.opacity(0.30 * strength)))
                continue
            }
            // The sweep runs along the panel's long side: from the middle of its left edge to the middle of its right edge.
            let a = CGPoint(x: (pts[0].x + pts[3].x) / 2, y: (pts[0].y + pts[3].y) / 2)
            let b = CGPoint(x: (pts[1].x + pts[2].x) / 2, y: (pts[1].y + pts[2].y) / 2)
            let dx = b.x - a.x, dy = b.y - a.y
            let start = CGPoint(x: a.x - 0.4 * dx, y: a.y - 0.4 * dy)   // line is longer than the panel so a band enters and leaves it
            let end = CGPoint(x: b.x + 0.4 * dx, y: b.y + 0.4 * dy)
            for offset in [0.0, 0.5] {
                let f = (t + offset).truncatingRemainder(dividingBy: 1)
                let p = 0.15 + 0.7 * f
                let fade = sin(.pi * f)   // soft in and out at the panel's ends
                let peak = 0.65 * strength * fade
                let w = 0.14
                let stops: [Gradient.Stop] = [
                    .init(color: Self.green.opacity(0), location: 0),
                    .init(color: Self.green.opacity(0), location: max(0, p - w)),
                    .init(color: Self.green.opacity(peak), location: p),
                    .init(color: Self.green.opacity(0), location: min(1, p + w)),
                    .init(color: Self.green.opacity(0), location: 1),
                ]
                layer.fill(panel, with: .linearGradient(Gradient(stops: stops), startPoint: start, endPoint: end))
            }
        }
    }
}
