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
    @State private var clock = SweepClock()

    private static let photoWidth: CGFloat = 1179
    private static let photoHeight: CGFloat = 1579
    private static let green = PowerFlowOverlay.green   // same green as the power flowing in the cables
    /// Seconds per cycle (one sweep over the whole roof, then a short dark rest): 6.5 s at a trickle, 2.5 s at 6 kW.
    private var period: Double { 6.5 - 4.0 * fraction }
    /// 0...1 of the roof's 6 kW maximum.
    private var fraction: Double { min(1, max(0, (solarW ?? 0) / 6000)) }

    private var generating: Bool { (solarW ?? 0) > 50 && ScenarioPhotos.numbers.contains(photo) }
    /// Brightness: 0.25 at a trickle up to 1.0 at 6 kW.
    private var strength: Double { 0.25 + 0.75 * fraction }

    var body: some View {
        ZStack {
            if generating {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion || !visible || !live || phase != .active)) { tl in
                    // Phase advances by elapsed time at the current speed, so a change in power never makes the sweep jump.
                    let t = clock.advance(to: tl.date.timeIntervalSinceReferenceDate, cycle: period)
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
        let dir = CGPoint(x: -0.7, y: 0.7)   // true diagonal, not along the panel's length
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
            return .init(color: Self.green.opacity(0.7 * strength * a), location: loc)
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

/// Keeps the sweep's phase (0...1) so its speed can change with power without a jump.
final class SweepClock {
    private var phase = 0.0
    private var last: Double?
    func advance(to now: Double, cycle: Double) -> Double {
        if let l = last { phase = (phase + min(max(now - l, 0), 0.5) / cycle).truncatingRemainder(dividingBy: 1) }
        last = now
        return phase
    }
}
