import SwiftUI

/// Curved green wave that sweeps across the roof panels, spreading from the top right down to the bottom left (towards the inverter), while the roof is generating (like the FusionSolar app).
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

    /// Where the wave starts, in photo pixels (top right of the roof), and how far it travels before it's gone.
    private static let source = CGPoint(x: 1000, y: 700)
    private static let reach: CGFloat = 720

    private func draw(_ ctx: inout GraphicsContext, t: Double) {
        let k = width / Self.photoWidth
        let panels: [[CGPoint]] = HouseTapAreas.solar.filter { $0.count == 4 }.map { $0.map { CGPoint(x: $0.0 * k, y: $0.1 * k) } }
        // A curved wave: rings spreading from the top right of the roof, so its front bends
        // (up the roof at the right, sweeping across towards the bottom left) as it moves towards the inverter.
        let f = t.truncatingRemainder(dividingBy: 1)
        // Sweep for 80 % of the cycle, then the roof rests dark for a moment.
        let q = -0.3 + 1.6 * min(f / 0.8, 1)
        let stops: [Gradient.Stop] = (0...32).map { i in
            let loc = Double(i) / 32
            let e = min(max((abs(loc - q) - 0.08) / 0.2, 0), 1)
            let a = 1 - e * e * (3 - 2 * e)   // lit ring with soft edges, like FusionSolar
            return .init(color: Self.green.opacity(0.7 * strength * a), location: loc)
        }
        let shading = GraphicsContext.Shading.radialGradient(Gradient(stops: stops),
                                                             center: CGPoint(x: Self.source.x * k, y: Self.source.y * k),
                                                             startRadius: 0, endRadius: Self.reach * k)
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
