import SwiftUI

/// Soft green glow over the roof panels while the roof is generating (like the FusionSolar app).
/// Driven by the solar reading the page already has; no extra polling. Static under Reduce Motion,
/// and the timeline pauses when the page is hidden or the app isn't active.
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
    private static let green = Color(red: 0.30, green: 0.95, blue: 0.45)

    private var generating: Bool { (solarW ?? 0) > 50 && ScenarioPhotos.numbers.contains(photo) }
    /// 0.15 near zero up to 1.0 at 6 kW (the roof's maximum).
    private var strength: Double { 0.15 + 0.85 * min(1, (solarW ?? 0) / 6000) }

    var body: some View {
        ZStack {
            if generating {
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion || !visible || !live || phase != .active)) { tl in
                    let t = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate
                    // Slow breathing, about 4 s a cycle.
                    let pulse = reduceMotion ? 0.8 : 0.65 + 0.35 * (0.5 + 0.5 * sin(t * 2 * .pi / 4))
                    Canvas { ctx, _ in
                        let k = width / Self.photoWidth
                        ctx.addFilter(.blur(radius: 10 * k * 2))
                        for corners in HouseTapAreas.solar {
                            var p = Path()
                            p.addLines(corners.map { CGPoint(x: $0.0 * k, y: $0.1 * k) })
                            p.closeSubpath()
                            ctx.fill(p, with: .color(Self.green.opacity(0.5 * strength * pulse)))
                        }
                    }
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
}
