import SwiftUI
import UIKit

// MARK: - Car picture (built-in studio photos; the background already runs out to the page colour)

enum CarArt {
    static let folder: URL = {
        let u = AppData.support.appendingPathComponent("CarPhoto", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    /// On the road in D / R / N, with the cable when plugged in, otherwise parked.
    static func image(for c: CarSnapshot) -> UIImage? { UIImage(named: name(for: c)) }
    static func name(for c: CarSnapshot) -> String {
        if isDriving(c) { return "car_driving.jpg" }
        return c.cableConnected ? "car_plugged.jpg" : "car_parked.jpg"
    }

    /// The road photo is showing (D / R / N).
    static func isDriving(_ c: CarSnapshot) -> Bool { ["D", "R", "N"].contains(c.gear) }

    /// Parked and asleep: the running light is out. A patch for just the lamp, laid over the photo.
    static func lampOff(for c: CarSnapshot) -> UIImage? {
        guard c.state == "asleep", !isDriving(c) else { return nil }
        return UIImage(named: c.cableConnected ? "car_plugged_lamp_off.png" : "car_parked_lamp_off.png")
    }
    /// Where that patch sits (fractions of the 1179 × 544 photos).
    static let lampRect = CGRect(x: 224.0 / 1179, y: 244.0 / 544, width: 236.0 / 1179, height: 110.0 / 544)

    /// Green energy flow along the cable while charging.
    static func showsFlow(for c: CarSnapshot) -> Bool { c.charging && c.cableConnected }

    // Cable centre line on car_plugged.jpg, from the floor to where it meets the charger handle (retraced in build 44).
    static let cablePath: [CGPoint] = [
        CGPoint(x: 0.7457, y: 1.0000), CGPoint(x: 0.7346, y: 0.9626), CGPoint(x: 0.7145, y: 0.9369), CGPoint(x: 0.6861, y: 0.9103),
        CGPoint(x: 0.6615, y: 0.8877), CGPoint(x: 0.6529, y: 0.8692), CGPoint(x: 0.6581, y: 0.8523), CGPoint(x: 0.6693, y: 0.8410),
        CGPoint(x: 0.6989, y: 0.8164), CGPoint(x: 0.7519, y: 0.7913), CGPoint(x: 0.8108, y: 0.7754), CGPoint(x: 0.8499, y: 0.7656),
        CGPoint(x: 0.8617, y: 0.7528), CGPoint(x: 0.8475, y: 0.7385), CGPoint(x: 0.8267, y: 0.7210), CGPoint(x: 0.8203, y: 0.7000),
        CGPoint(x: 0.8184, y: 0.6667), CGPoint(x: 0.8196, y: 0.6256), CGPoint(x: 0.8239, y: 0.5795), CGPoint(x: 0.8262, y: 0.5333),
        CGPoint(x: 0.8258, y: 0.5026), CGPoint(x: 0.8229, y: 0.4692), CGPoint(x: 0.8182, y: 0.4513), CGPoint(x: 0.8120, y: 0.4405),
        CGPoint(x: 0.8061, y: 0.4359),
    ]
}

/// The car picture for the current state, with the charging flow drawn on the cable.
/// The photos fade into the page on all sides by themselves, so the car is never dimmed.
struct CarScene: View {
    let car: CarSnapshot
    /// The home Wall Connector's reading while the car is at home; nil elsewhere (Tessie's figure is used).
    var meterW: Double? = nil
    /// False while another page is in front: the driving motion rests.
    var moving = true
    var body: some View {
        let img = CarArt.image(for: car)
        let aspect = img.map { $0.size.width / max($0.size.height, 1) } ?? 2.17
        ZStack {
            CrossFadingPhoto(name: CarArt.name(for: car), driving: CarArt.isDriving(car), moving: moving, speed: car.speedKmh,
                              usePhone: car.phoneAway != true)
            if let lamp = CarArt.lampOff(for: car) {
                GeometryReader { g in
                    let r = CarArt.lampRect
                    Image(uiImage: lamp).resizable()
                        .frame(width: r.width * g.size.width, height: r.height * g.size.height)
                        .offset(x: r.minX * g.size.width, y: r.minY * g.size.height)
                }
            }
            if CarArt.showsFlow(for: car) {
                ChargeFlow(watts: meterW ?? (car.chargerPowerKW ?? 7) * 1000, solid: car.fastCharger == true)
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        // A long, soft fade into the page on every side, so the photo has no visible edge.
        .mask {
            LinearGradient(stops: Self.fade(from: 0.043, to: 0.19, and: 0.81, 0.957), startPoint: .leading, endPoint: .trailing)
                .mask { LinearGradient(stops: Self.fade(from: 0, to: 0.32, and: 0.76, 1), startPoint: .top, endPoint: .bottom) }
        }
    }

    /// Clear → solid between `a` and `b`, solid → clear between `c` and `d`, eased (smootherstep) so no band shows.
    private static func fade(from a: Double, to b: Double, and c: Double, _ d: Double) -> [Gradient.Stop] {
        let steps = (0...12).map { Double($0) / 12 }
        func ease(_ t: Double) -> Double { t * t * t * (t * (t * 6 - 15) + 10) }
        return steps.map { Gradient.Stop(color: .black.opacity(ease($0)), location: a + (b - a) * $0) }
            + steps.map { Gradient.Stop(color: .black.opacity(ease(1 - $0)), location: c + (d - c) * $0) }
    }
}

/// The car photo; when the state changes (parked, plugged in, driving) the new photo fades in over the old one,
/// the same way My Home's photo does (1 s, ease in and out), then the old one is dropped.
private struct CrossFadingPhoto: View {
    let name: String
    let driving: Bool
    let moving: Bool
    let speed: Double?
    var usePhone = true
    @State private var shown: String?
    @State private var shownDriving = false
    @State private var previous: String?
    @State private var previousDriving = false
    @State private var opacity = 1.0

    var body: some View {
        ZStack {
            if shown == nil { layer(name, driving: driving) }
            if let previous { layer(previous, driving: previousDriving) }
            if let shown { layer(shown, driving: shownDriving).opacity(opacity) }
        }
        .onAppear { if shown == nil { shown = name; shownDriving = driving } }
        .onChange(of: name) { _, new in
            guard new != shown else { return }
            previous = shown; previousDriving = shownDriving
            shown = new; shownDriving = driving
            opacity = 0
            withAnimation(.easeInOut(duration: MyHomeModel.fadeSeconds)) { opacity = 1 }
            Task {
                try? await Task.sleep(nanoseconds: UInt64((MyHomeModel.fadeSeconds + 0.3) * 1_000_000_000))
                if shown == new { previous = nil }
            }
        }
    }

    @ViewBuilder private func layer(_ n: String, driving: Bool) -> some View {
        if let img = UIImage(named: n) {
            let photo = Image(uiImage: img).resizable().scaledToFit()
            if driving { DrivingMotion(moving: moving, speed: speed, usePhone: usePhone) { photo } } else { photo }
        }
    }
}

/// Spinning wheels, trailing air and a moving road line on the driving photo (Driving.metal), at the phone's speed.
struct DrivingMotion<Photo: View>: View {
    var moving: Bool
    var speed: Double?
    var usePhone = true
    @ViewBuilder var photo: () -> Photo
    @Environment(\.scenePhase) private var phase
    @Environment(\.sceneLive) private var live
    @State private var meter = DriveSpeed()

    private var running: Bool { moving && live && phase == .active }

    var body: some View {
        TimelineView(.animation(minimumInterval: AnimationRate.normal, paused: !running)) { tl in
            let m = meter.advance(to: tl.date.timeIntervalSinceReferenceDate, fallback: speed, usePhone: usePhone)
            let still = Image(uiImage: UIImage(named: "car_stopped.jpg") ?? UIImage())
            photo().visualEffect { content, geo in
                content.layerEffect(ShaderLibrary.drivingMotion(.float(geo.size.width), .float(m.s), .float(m.kmh),
                                                                .float(m.angle), .float(m.glint), .image(still)),
                                    maxSampleOffset: CGSize(width: 90, height: 40))
            }
        }
        .onAppear { if running { meter.start() } }
        .onChange(of: running) { _, on in on ? meter.start() : meter.stop() }
        .onDisappear { meter.stop() }
    }
}

/// Charging flow like the Tesla app: one long green streak at a time runs up the cable into the plug,
/// at the shared flow speed. On a DC fast charger the whole cable is lit instead, with no movement.
struct ChargeFlow: View {
    var watts: Double
    var solid = false
    /// Another picture's cable (fractions of its size); nil is the My Car photo.
    var route: [CGPoint]? = nil
    /// Line weight and speed scale when `route` is given: screen width ÷ 393.
    var scale: CGFloat = 1
    @Environment(\.scenePhase) private var phase
    @Environment(\.sceneLive) private var live
    @State private var clock = FlowClock()

    var body: some View {
        GeometryReader { geo in
            let poly = route.map { r in r.map { CGPoint(x: $0.x * geo.size.width, y: $0.y * geo.size.height) } }
                ?? CableShape.polyline(in: CGRect(origin: .zero, size: geo.size))
            // The My Car photo is 1.095 × the screen wide; the same weight and speed on any other picture.
            let width = route == nil ? geo.size.width : scale * 393 * 1.095
            if solid {
                Canvas { ctx, _ in drawSolid(poly, width, &ctx) }
            } else {
                TimelineView(.animation(minimumInterval: AnimationRate.normal, paused: !live || phase != .active)) { tl in
                    Canvas { ctx, _ in draw(poly, width, tl.date.timeIntervalSinceReferenceDate, &ctx) }
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func drawSolid(_ pts: [CGPoint], _ width: CGFloat, _ ctx: inout GraphicsContext) {
        guard let first = pts.first else { return }
        var p = Path()
        p.move(to: first)
        for q in pts.dropFirst() { p.addLine(to: q) }
        let unit = Double(width / 393)
        var glow = ctx
        glow.addFilter(.blur(radius: 1.0 * unit))
        glow.stroke(p, with: .color(Self.green.opacity(0.45)), style: StrokeStyle(lineWidth: 2.6 * unit, lineCap: .round, lineJoin: .round))
        ctx.stroke(p, with: .color(Self.green), style: StrokeStyle(lineWidth: 1.5 * unit, lineCap: .round, lineJoin: .round))
    }

    private static let green = Color(red: 0.30, green: 0.95, blue: 0.45)

    private func draw(_ pts: [CGPoint], _ width: CGFloat, _ t: Double, _ ctx: inout GraphicsContext) {
        guard pts.count > 1 else { return }
        var cum: [Double] = [0]
        for i in 1..<pts.count { cum.append(cum[i - 1] + Double(hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y))) }
        let total = cum[cum.count - 1]
        guard total > 1 else { return }
        func at(_ d: Double) -> CGPoint {
            let d = min(max(d, 0), total)
            var lo = 0, hi = cum.count - 1
            while hi - lo > 1 { let m = (lo + hi) / 2; if cum[m] <= d { lo = m } else { hi = m } }
            let seg = cum[hi] - cum[lo], r = seg > 0 ? (d - cum[lo]) / seg : 0
            return CGPoint(x: pts[lo].x + (pts[hi].x - pts[lo].x) * r, y: pts[lo].y + (pts[hi].y - pts[lo].y) * r)
        }
        let unit = Double(width / 393)
        let screen = unit / 1.095                                   // the picture is 1.095 × the screen wide
        let speed = FlowSpeed.pointsPerSecond(watts: watts) * screen
        let tail = total * 0.65
        let cycle = total + tail                                   // next streak starts once the last has gone into the plug
        let head = clock.advance("car", to: t) { x, dt in (x + speed * dt).truncatingRemainder(dividingBy: cycle) }
        let steps = 48
        var glow = ctx
        glow.addFilter(.blur(radius: 1.0 * unit))
        for j in 0..<steps {
            let d1 = head - tail * Double(j) / Double(steps)
            let d0 = head - tail * Double(j + 1) / Double(steps)
            if d1 < 0 { break }
            if d0 > total { continue }
            let f = 1 - Double(j) / Double(steps)
            var p = Path()
            p.move(to: at(d0)); p.addLine(to: at(min(d1, total)))
            glow.stroke(p, with: .color(Self.green.opacity(0.45 * f * f)), style: StrokeStyle(lineWidth: 2.6 * unit, lineCap: .round))
            ctx.stroke(p, with: .color(Self.green.opacity(pow(f, 1.6))), style: StrokeStyle(lineWidth: 1.5 * unit, lineCap: .round))
        }
    }
}

struct CableShape: Shape {
    /// The smoothed cable as a list of points (for running the streak along it).
    static func polyline(in r: CGRect) -> [CGPoint] {
        let pts = CarArt.cablePath.map { CGPoint(x: r.minX + $0.x * r.width, y: r.minY + $0.y * r.height) }
        guard var cur = pts.first else { return [] }
        var out = [cur]
        for i in 1..<pts.count {
            let c = pts[i - 1]
            let mid = CGPoint(x: (c.x + pts[i].x) / 2, y: (c.y + pts[i].y) / 2)
            for n in 1...10 {
                let t = CGFloat(n) / 10
                out.append(CGPoint(x: (1 - t) * (1 - t) * cur.x + 2 * (1 - t) * t * c.x + t * t * mid.x,
                                   y: (1 - t) * (1 - t) * cur.y + 2 * (1 - t) * t * c.y + t * t * mid.y))
            }
            cur = mid
        }
        out.append(pts[pts.count - 1])
        return out
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let pts = CarArt.cablePath.map { CGPoint(x: r.minX + $0.x * r.width, y: r.minY + $0.y * r.height) }
        guard let first = pts.first else { return p }
        p.move(to: first)
        // smooth through the points (midpoint quad curves)
        for i in 1..<pts.count {
            let mid = CGPoint(x: (pts[i - 1].x + pts[i].x) / 2, y: (pts[i - 1].y + pts[i].y) / 2)
            p.addQuadCurve(to: mid, control: pts[i - 1])
        }
        p.addLine(to: pts[pts.count - 1])
        return p
    }
}

// MARK: - Drawn icons (Tesla app style)

/// Battery with three heat waves rising out of it: grey when off, red while preconditioning.
struct PreconditionGlyph: View {
    var on: Bool
    var size: CGFloat = 24
    var color: Color = TeslaApp.icon
    var body: some View {
        Canvas { ctx, sz in
            let u = sz.width / 24
            let lw = 1.7 * u
            var shell = Path(roundedRect: CGRect(x: 2.5 * u, y: 12.5 * u, width: 16 * u, height: 9 * u), cornerRadius: 2.2 * u)
            shell.addRoundedRect(in: CGRect(x: 19.6 * u, y: 15.2 * u, width: 1.8 * u, height: 3.6 * u), cornerSize: CGSize(width: 0.8 * u, height: 0.8 * u))
            let c = on ? CarColors.red : color
            ctx.stroke(shell, with: .color(c), lineWidth: lw)
            for x in [7.0, 10.5, 14.0] {
                var w = Path()
                w.move(to: CGPoint(x: x * u, y: 18.5 * u))
                w.addCurve(to: CGPoint(x: x * u, y: 10.5 * u), control1: CGPoint(x: (x - 2.2) * u, y: 16 * u), control2: CGPoint(x: (x + 2.2) * u, y: 13 * u))
                w.addCurve(to: CGPoint(x: x * u, y: 2.5 * u), control1: CGPoint(x: (x - 2.2) * u, y: 8 * u), control2: CGPoint(x: (x + 2.2) * u, y: 5 * u))
                ctx.stroke(w, with: .color(c), style: StrokeStyle(lineWidth: lw, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
    }
}

/// Sentry: grey outer ring, inner dot that turns red when Sentry is on (Tesla app).
struct SentryGlyph: View {
    var on: Bool
    var size: CGFloat = 24
    var color: Color = TeslaApp.icon
    var body: some View {
        ZStack {
            Circle().stroke(color, lineWidth: size * 0.075)
                .frame(width: size * 0.88, height: size * 0.88)
            Circle().fill(on ? Color(red: 232 / 255, green: 52 / 255, blue: 52 / 255) : color)
                .frame(width: size * 0.5, height: size * 0.5)
        }
        .frame(width: size, height: size)
    }
}

/// ☰, a little smaller than the system one (Tesla app top right).
struct MenuGlyph: View {
    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in Capsule().fill(Color(white: 0.88)).frame(width: 13, height: 1.2) }
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}

// MARK: - Quick controls

struct ControlStrip: View {
    @ObservedObject var model: CarModel
    var count = 5

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(model.controls.prefix(count))) { c in
                Button { model.tap(c) } label: {
                    ZStack {
                        if model.busy == c {
                            ProgressView().tint(.white)
                        } else if c == .precondition {
                            PreconditionGlyph(on: model.car.preconditioning, size: 27)
                                .shadow(color: .black.opacity(0.55), radius: 4)
                        } else if c == .sentry {
                            SentryGlyph(on: model.car.sentry, size: 23)
                                .shadow(color: .black.opacity(0.55), radius: 4)
                        } else {
                            Group {
                                if c == .gate && model.gateSent {
                                    GateGlyph(size: 21 * 1.15, color: TSurface.green)   // signal sent: glows green for a moment
                                        .shadow(color: TSurface.green.opacity(0.7), radius: 6)
                                } else if c == .gate, model.kmFromHome != nil {
                                    // Away: dimmed, no distance label.
                                    ControlIcon(control: c, car: model.car, size: 21, color: TeslaApp.icon, weight: .medium)
                                        .opacity(0.4)
                                } else {
                                    ControlIcon(control: c, car: model.car, size: 21,
                                                color: TeslaApp.icon,
                                                weight: .medium)
                                }
                            }
                                .shadow(color: .black.opacity(0.55), radius: 4)   // readable on the car photo
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(c.title)
            }
        }
    }
}


// MARK: - Frunk and window glyphs (drawn like the Tesla app's)

/// Side view of the car's nose; the hood lifts when the frunk is open. Drawn centred in its frame.
struct FrunkShape: Shape {
    var open: Bool
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 270
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + (x - 155) * k, y: rect.midY + (y - 160) * k) }
        var path = Path()
        path.move(to: p(70, 230)); path.addLine(to: p(33, 224)); path.addLine(to: p(27, 152))
        path.addCurve(to: p(205, 120), control1: p(85, 126), control2: p(155, 120))
        path.addLine(to: p(283, 78))
        path.move(to: p(197, 230)); path.addLine(to: p(283, 230))
        if open {
            path.move(to: p(67, 32)); path.addCurve(to: p(205, 120), control1: p(125, 42), control2: p(175, 80))
        }
        let c = p(135, 220)
        path.addEllipse(in: CGRect(x: c.x - 48 * k, y: c.y - 48 * k, width: 96 * k, height: 96 * k))
        return path
    }
}

struct FrunkGlyph: View {
    var open: Bool
    var size: CGFloat = 24
    var color: Color = TeslaApp.icon
    var body: some View {
        FrunkShape(open: open)
            .stroke(color, style: StrokeStyle(lineWidth: size * 24 / 270, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

/// A door: the glass fills the window when closed, drops with a gap at the top when vented.
struct WindowGlyph: View {
    var open: Bool
    var size: CGFloat = 24
    var color: Color = TeslaApp.icon
    var body: some View {
        Canvas { ctx, sz in
            let k = min(sz.width, sz.height) / 250
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            var door = Path()
            door.move(to: p(13, 110)); door.addLine(to: p(93, 17)); door.addLine(to: p(215, 17))
            door.addQuadCurve(to: p(235, 37), control: p(235, 17))
            door.addLine(to: p(235, 223)); door.addQuadCurve(to: p(221, 237), control: p(235, 237))
            door.addLine(to: p(27, 237)); door.addQuadCurve(to: p(13, 223), control: p(13, 237))
            door.closeSubpath()
            door.move(to: p(13, 131)); door.addLine(to: p(235, 131))
            let style = StrokeStyle(lineWidth: 24 * k, lineCap: .round, lineJoin: .round)
            ctx.stroke(door, with: .color(color), style: style)
            var glass = Path()
            if open {
                glass.move(to: p(29, 127)); glass.addLine(to: p(111, 55)); glass.addLine(to: p(221, 55))
                glass.addLine(to: p(221, 131)); glass.addLine(to: p(25, 131)); glass.closeSubpath()
                ctx.fill(glass, with: .color(color))
            } else {
                glass.move(to: p(13, 110)); glass.addLine(to: p(93, 17)); glass.addLine(to: p(215, 17))
                glass.addQuadCurve(to: p(235, 37), control: p(235, 17))
                glass.addLine(to: p(235, 131)); glass.addLine(to: p(13, 131)); glass.closeSubpath()
                ctx.fill(glass, with: .color(color)); ctx.stroke(glass, with: .color(color), style: style)
            }
        }
        .frame(width: size * 0.92, height: size * 0.92)
        .frame(width: size, height: size)
    }
}

/// The icon for any button: Tesla-style drawings for frunk, windows, sentry; SF Symbols for the rest.
struct ControlIcon: View {
    let control: CarControl
    let car: CarSnapshot
    var size: CGFloat = 21
    var color: Color = TeslaApp.icon
    var weight: Font.Weight = .light
    var body: some View {
        switch control {
        case .frunk: FrunkGlyph(open: car.frunkOpen, size: size * 1.4, color: color)
        case .gate: GateGlyph(size: size * 1.15, color: color)
        case .windows: WindowGlyph(open: car.anyWindowOpen, size: size * 1.1, color: color)
        default: Image(systemName: control.icon(car)).font(.system(size: size, weight: weight)).foregroundStyle(color)
        }
    }
}

/// Picket gate (autogate): five pickets, the middle one tallest, two rails.
struct GateGlyph: View {
    var size: CGFloat = 24
    var color: Color = TeslaApp.icon
    var body: some View {
        Canvas { ctx, sz in
            let k = min(sz.width, sz.height) / 74
            let ox = (sz.width - 69 * k) / 2, oy = (sz.height - 70 * k) / 2
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
                ctx.fill(Path(roundedRect: CGRect(x: ox + x * k, y: oy + y * k, width: w * k, height: h * k), cornerRadius: 1.5 * k), with: .color(color))
            }
            for (i, top) in [14.0, 6, 0, 6, 14].enumerated() { r(CGFloat(i) * 15, CGFloat(top), 9, 70 - CGFloat(top)) }
            r(0, 26, 69, 8); r(0, 52, 69, 8)
        }
        .frame(width: size, height: size)
    }
}
