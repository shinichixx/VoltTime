import SwiftUI

/// Curved green wave that sweeps across the roof panels, spreading from the top right down to the bottom left (towards the inverter), while the roof is generating (like the FusionSolar app).
/// Driven by the solar reading the page already has; no extra polling. Brightness scales with kW (full at 6 kW).
/// Under Reduce Motion it's a static soft tint, and the timeline pauses when the page is hidden or the app isn't active.
struct SolarGlowOverlay: View {
    let solarW: Double?
    let photo: Int
    let width: CGFloat
    /// Home Assistant not answering: a pass already running finishes, no new one starts until it's back.
    var offline = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.sceneLive) private var live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SolarGlowOverlay.enabledKey) private var enabled = true   // Settings › Roof Sweep
    @State private var visible = false
    @State private var clock = SweepClock()
    @State private var parked = false   // offline and the last pass has finished: timeline stops

    /// Backed up with the other `home.` settings.
    static let enabledKey = "home.roofSweep"
    private static let photoWidth: CGFloat = 1179
    private static let photoHeight: CGFloat = 1579
    private static let green = PowerFlowOverlay.green   // same green as the power flowing in the cables
    /// Seconds per cycle (one sweep over the whole roof, then a short dark rest): 6.5 s at a trickle, 2.5 s at 6 kW.
    private var period: Double { 6.5 - 4.0 * fraction }
    /// 0...1 of the roof's 6 kW maximum.
    private var fraction: Double { min(1, max(0, (solarW ?? 0) / 6000)) }

    private var generating: Bool { enabled && (solarW ?? 0) > 50 && ScenarioPhotos.numbers.contains(photo) }
    /// Brightness: 0.25 at a trickle up to 1.0 at 6 kW.
    private var strength: Double { 0.25 + 0.75 * fraction }

    var body: some View {
        ZStack {
            if generating {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion || parked || !visible || !live || phase != .active)) { tl in
                    // Phase advances by elapsed time at the current speed, so a change in power never makes the sweep jump.
                    let t = clock.advance(to: tl.date.timeIntervalSinceReferenceDate, cycle: period, allowNew: !offline)
                    let _ = notePark()
                    Canvas { ctx, _ in draw(&ctx, t: t) }
                        .blendMode(.plusLighter)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 1.0), value: generating)
        .frame(width: width, height: width * Self.photoHeight / Self.photoWidth)
        .allowsHitTesting(false)
        .onChange(of: offline) { _, now in if !now { parked = false; clock.parked = false } }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private func notePark() {
        if clock.parked && !parked { DispatchQueue.main.async { parked = true } }
    }

    /// Where the wave starts, in photo pixels (above the roof's top right), how far it travels before it's gone, and how
    /// much wider than tall the rings are (so the wave mostly moves down the roof, bending across to the left).
    private static let stretch: CGFloat = 2
    private static let source = CGPoint(x: 950, y: 420)
    private static let reach: CGFloat = 600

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
        let sx = Self.source.x * k, sy = Self.source.y * k
        // Rings are drawn in a space stretched sideways, so each panel's corners are mapped into it.
        var layer = ctx
        layer.translateBy(x: sx, y: sy)
        layer.scaleBy(x: Self.stretch, y: 1)
        let shading = GraphicsContext.Shading.radialGradient(Gradient(stops: stops), center: .zero, startRadius: 0, endRadius: Self.reach * k)
        for pts in panels {
            var panel = Path()
            panel.addLines(pts.map { CGPoint(x: ($0.x - sx) / Self.stretch, y: $0.y - sy) })
            panel.closeSubpath()
            if reduceMotion {
                var flat = Path()
                flat.addLines(pts)
                flat.closeSubpath()
                ctx.fill(flat, with: .color(Self.green.opacity(0.30 * strength)))
            } else {
                layer.fill(panel, with: shading)
            }
        }
    }
}

/// Keeps the sweep's phase (0...1) so its speed can change with power without a jump.
final class SweepClock {
    private var phase = 0.0
    private var last: Double?
    /// True while offline once the running pass has finished (phase held at 0, nothing drawn).
    var parked = false
    func advance(to now: Double, cycle: Double, allowNew: Bool = true) -> Double {
        defer { last = now }
        if parked && !allowNew { return 0 }
        guard let l = last else { if !allowNew && phase == 0 { parked = true }; return phase }
        let next = phase + min(max(now - l, 0), 0.5) / cycle
        if !allowNew && (next >= 1 || phase == 0) {
            // Offline: let the pass that was running reach its end, then hold dark; never start another.
            phase = 0; parked = true; return 0
        }
        parked = false
        phase = next.truncatingRemainder(dividingBy: 1)
        return phase
    }
}
