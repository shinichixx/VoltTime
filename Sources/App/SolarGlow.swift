import SwiftUI

/// Green wave that sweeps across the roof panels, from the top right down to the bottom left (towards the inverter), while the roof is generating (like the FusionSolar app).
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
    private static let green = Color(red: 0.12, green: 0.78, blue: 0.55)
    /// Seconds per cycle: one sweep over the whole roof, then a short dark rest.
    private static let period = 4.5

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
        let panels: [[CGPoint]] = HouseTapAreas.solar.filter { $0.count == 4 }.map { $0.map { CGPoint(x: $0.0 * k, y: $0.1 * k) } }
        guard !panels.isEmpty else { return }
        let all = panels.flatMap { $0 }
        // One wave for the whole roof, travelling from the top right of the roof down to the bottom left, towards the inverter.
        let dir = CGPoint(x: -0.85, y: 0.53)
        let n = hypot(dir.x, dir.y), d = CGPoint(x: dir.x / n, y: dir.y / n)
        let proj = all.map { $0.x * d.x + $0.y * d.y }
        let lo = proj.min()!, hi = proj.max()!
        let mid = (lo + hi) / 2, half = (hi - lo) / 2 * 1.05
        let centre = CGPoint(x: all.map(\.x).reduce(0, +) / CGFloat(all.count), y: all.map(\.y).reduce(0, +) / CGFloat(all.count))
        let cp = centre.x * d.x + centre.y * d.y
        let start = CGPoint(x: centre.x + d.x * (mid - half - cp), y: centre.y + d.y * (mid - half - cp))
        let end = CGPoint(x: centre.x + d.x * (mid + half - cp), y: centre.y + d.y * (mid + half - cp))
        let f = t.truncatingRemainder(dividingBy: 1)
        // Sweep for 80 % of the cycle, then the roof rests dark for a moment.
        let q = -0.4 + 1.8 * min(f / 0.8, 1)
        let stops: [Gradient.Stop] = (0...24).map { i in
            let loc = Double(i) / 24
            let x = abs(loc - q)
            let e = min(max((x - 0.12) / 0.22, 0), 1)
            let a = 1 - e * e * (3 - 2 * e)   // wide lit area with soft edges, like FusionSolar
            return .init(color: Self.green.opacity(0.62 * strength * a), location: loc)
        }
        let shading = GraphicsContext.Shading.linearGradient(Gradient(stops: stops), startPoint: start, endPoint: end)
        for pts in panels {
            var panel = Path()
            panel.addLines(pts)
            panel.closeSubpath()
            if reduceMotion { ctx.fill(panel, with: .color(Self.green.opacity(0.30 * strength))) } else { ctx.fill(panel, with: shading) }
        }
    }
}
