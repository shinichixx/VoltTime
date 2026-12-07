import SwiftUI

/// Power flow on the My Home photo, like the Tesla app: the wires are plain dark conduits, and streaks
/// (bright head, fading tail) run along them in the direction power flows. There are four separate lines,
/// each with its own speed from the power it carries (FlowSpeed): solar panel → inverter → DB, DB → house
/// (two lanes: green = solar share, yellow = grid share), DB ↔ grid, and charger → car (green and yellow
/// streaks take turns when both sources feed it). On every line the next streak starts as the one before
/// reaches the end, and a streak keeps its colour and direction until it has gone.
struct PowerFlowOverlay: View {
    @ObservedObject var model: MyHomeModel
    let width: CGFloat
    @Environment(\.scenePhase) private var phase
    @Environment(\.sceneLive) private var live
    @State private var visible = false
    @State private var flow = FlowStreaks()

    // Wire routes in photo pixels (scenario photos are 1179 px wide), listed in the direction of flow.
    private static let solarWire: [CGPoint] = [.init(x: 630, y: 955), .init(x: 648, y: 990), .init(x: 648, y: 1062)]
    private static let inverterToBox: [CGPoint] = [.init(x: 683.8, y: 1084.6), .init(x: 781.5, y: 1056.7)]
    private static let boxToHouse: [CGPoint] = [.init(x: 816, y: 1048.3), .init(x: 921, y: 1020.4)]
    private static let gridToBox: [CGPoint] = [.init(x: 1012, y: 1239.2), .init(x: 800, y: 1161.5), .init(x: 796, y: 1151.5), .init(x: 796, y: 1095)]
    private static let carCable: [CGPoint] = [
        .init(x: 325, y: 1012), .init(x: 326, y: 1050), .init(x: 330, y: 1072), .init(x: 337, y: 1092),
        .init(x: 346, y: 1102), .init(x: 352, y: 1096), .init(x: 355, y: 1082), .init(x: 358, y: 1070),
    ]
    /// The two lanes into the house, either side of the wire's centre line (photo px).
    private static let laneOffset: CGFloat = 4
    private static let photoWidth: CGFloat = 1179
    private static let photoHeight: CGFloat = 1579
    /// Photos where the charging cable is drawn lit (green); it gets repainted as a plain cable.
    private static let litCable: Set<Int> = [1, 4, 7]

    static let green = Color(red: 0.30, green: 0.95, blue: 0.45)
    static let yellow = Color(red: 1.0, green: 0.84, blue: 0.16)
    private static let pipe = Color(red: 36 / 255, green: 37 / 255, blue: 40 / 255)
    private static let pipeEdge = Color(red: 52 / 255, green: 53 / 255, blue: 57 / 255)
    private static let cable = Color(white: 0.05)   // plain black cable; the flow is drawn green on top

    var body: some View {
        ZStack {
            // The conduits, drawn once over the colours baked into the photo.
            Canvas { ctx, _ in drawConduits(&ctx) }
            TimelineView(.animation(minimumInterval: AnimationRate.normal, paused: !visible || !live || phase != .active)) { tl in
                Canvas { ctx, _ in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    for k in flow.advance(lines, to: t, unit: Double(width / 393)) { draw(k, &ctx) }
                }
            }
        }
        .frame(width: width, height: width * Self.photoHeight / Self.photoWidth)
        .allowsHitTesting(false)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private var k: CGFloat { width / Self.photoWidth }
    private func screen(_ pts: [CGPoint]) -> [CGPoint] { pts.map { CGPoint(x: $0.x * k, y: $0.y * k) } }

    private static func offset(_ pts: [CGPoint], _ o: CGFloat) -> [CGPoint] {
        guard let a = pts.first, let b = pts.last else { return pts }
        let dx = b.x - a.x, dy = b.y - a.y, l = max(hypot(dx, dy), 0.001)
        let nx = -dy / l, ny = dx / l
        return pts.map { CGPoint(x: $0.x + nx * o, y: $0.y + ny * o) }
    }
    private static let solarLane = offset(boxToHouse, -laneOffset)
    private static let gridLane = offset(boxToHouse, laneOffset)

    private func line(_ pts: [CGPoint]) -> Path {
        var p = Path()
        guard let f = pts.first else { return p }
        p.move(to: f)
        for q in pts.dropFirst() { p.addLine(to: q) }
        return p
    }

    private func drawConduits(_ ctx: inout GraphicsContext) {
        let base = StrokeStyle(lineWidth: 0, lineCap: .round, lineJoin: .round)
        func pipe(_ pts: [CGPoint], _ w: CGFloat) {
            let p = line(screen(pts))
            var s = base; s.lineWidth = (w + 3) * k
            ctx.stroke(p, with: .color(Self.pipeEdge), style: s)
            s.lineWidth = w * k
            ctx.stroke(p, with: .color(Self.pipe), style: s)
        }
        pipe(Self.solarWire, 8)
        pipe(Self.inverterToBox, 8)
        pipe(Self.gridToBox, 8)
        // Into the house: a wider conduit holding two lanes.
        var s = base
        s.lineWidth = 16 * k; ctx.stroke(line(screen(Self.boxToHouse)), with: .color(Self.pipeEdge), style: s)
        s.lineWidth = 13 * k; ctx.stroke(line(screen(Self.boxToHouse)), with: .color(Color(red: 30 / 255, green: 31 / 255, blue: 34 / 255)), style: s)
        s.lineWidth = 5 * k
        ctx.stroke(line(screen(Self.solarLane)), with: .color(Self.pipe), style: s)
        ctx.stroke(line(screen(Self.gridLane)), with: .color(Self.pipe), style: s)
        // Hide the lit wire baked into the photo between the conduit end and the window frame.
        s.lineWidth = 11 * k; s.lineCap = .butt
        ctx.stroke(line(screen([.init(x: 927, y: 1018.8), .init(x: 937, y: 1016.1)])),
                   with: .color(Color(red: 26 / 255, green: 22 / 255, blue: 19 / 255)), style: s)
        s.lineCap = .round
        if Self.litCable.contains(model.scenario) {
            s.lineWidth = 7.5 * k
            ctx.stroke(line(screen(Self.carCable)), with: .color(Self.cable), style: s)
        }
    }

    /// The live lines, the same split as the rest of the app: solar serves the house first, then the car,
    /// then the grid. A line with nothing to carry gets no new streak (the one on it still finishes).
    private var lines: [FlowLine] {
        // Offline: the last figures are stale, so nothing flows (streaks already on a line still finish).
        let live = !model.offline
        let s = live ? max(model.solarW ?? 0, 0) : 0
        let g = live ? model.gridW ?? 0 : 0
        let c = live && model.connected ? max(model.carW ?? 0, 0) : 0
        let house = max(s + g - c, 0)
        let houseSolar = min(house, s)
        let houseGrid = max(house - houseSolar, 0)
        let carSolar = min(c, max(s - house, 0))
        let carGrid = max(c - carSolar, 0)
        let th = 50.0
        func line(_ id: String, _ watts: Double, _ colors: [Color], _ pieces: [[CGPoint]], fade: FlowLine.Fade = .none) -> FlowLine {
            FlowLine(id: id, watts: watts, colors: watts > th ? colors : [], pieces: pieces.map { screen($0) }, fade: fade)
        }
        var carColors: [Color] = []
        if carSolar > th { carColors.append(Self.green) }
        if carGrid > th || carColors.isEmpty { carColors.append(Self.yellow) }
        let exporting = g < 0
        return [
            line("solar", s, [Self.green], [Self.solarWire, Self.inverterToBox]),
            line("houseSolar", houseSolar, [Self.green], [Self.solarLane]),
            line("houseGrid", houseGrid, [Self.yellow], [Self.gridLane]),
            line("grid", abs(g), [exporting ? Self.green : Self.yellow],
                 [exporting ? Array(Self.gridToBox.reversed()) : Self.gridToBox], fade: exporting ? .out : .in),
            line("car", c, carColors, [Self.carCable]),
        ]
    }

    private func draw(_ k: FlowStreaks.Streak, _ ctx: inout GraphicsContext) {
        let pts = k.path.points, cum = k.path.lengths, total = k.path.total
        func seg(_ d: Double) -> Int {
            var i = 0
            while i < cum.count - 2, cum[i + 1] <= d { i += 1 }
            return i
        }
        func at(_ d: Double) -> CGPoint {
            let d = min(max(d, 0), total)
            let i = seg(d), l = cum[i + 1] - cum[i], q = l > 0 ? (d - cum[i]) / l : 0
            return CGPoint(x: pts[i].x + (pts[i + 1].x - pts[i].x) * q, y: pts[i].y + (pts[i + 1].y - pts[i].y) * q)
        }
        let unit = Double(width / 393)
        let tail = total * FlowStreaks.tail
        let steps = 48
        // Drawn from the faint end to the head, each step replacing what it overlaps, so no beads show.
        func strokes(_ layer: inout GraphicsContext, _ w: Double, _ opacity: (Double) -> Double) {
            layer.blendMode = .copy
            for j in stride(from: steps - 1, through: 0, by: -1) {
                let d1 = min(k.head - tail * Double(j) / Double(steps), total)
                let d0 = max(k.head - tail * Double(j + 1) / Double(steps), 0)
                if d1 <= d0 { continue }
                // Split at segment ends so a hop (inside the inverter) is skipped cleanly.
                var a = d0
                while a < d1 {
                    let i = seg(a)
                    let b = min(d1, cum[i + 1])
                    if b <= a { break }
                    let f = k.fade.factor((a + b) / 2, total)
                    if k.path.drawn[i], f > 0.001 {
                        var p = Path()
                        p.move(to: at(a)); p.addLine(to: at(b))
                        layer.stroke(p, with: .color(k.color.opacity(f * opacity(1 - Double(j) / Double(steps)))),
                                     style: StrokeStyle(lineWidth: w * unit, lineCap: .round))
                    }
                    a = b + 1e-6
                }
            }
        }
        var glow = ctx
        glow.addFilter(.blur(radius: 1.6 * unit))
        glow.drawLayer { l in strokes(&l, 3.1) { 0.5 * $0 * $0 } }
        ctx.drawLayer { l in strokes(&l, 1.5) { pow($0, 1.6) } }
    }
}

/// One wire the flow runs on: what it carries now, the colours its streaks take in turn, and its route
/// (screen points, listed in the direction of flow).
struct FlowLine {
    let id: String
    let watts: Double
    let colors: [Color]   // empty: no new streak
    let pieces: [[CGPoint]]
    var fade: Fade = .none

    /// Grid line: export fades out towards the far end, import fades in from it.
    enum Fade {
        case none, out, `in`
        func factor(_ d: Double, _ total: Double) -> Double {
            let span = 0.4 * total
            switch self {
            case .none: return 1
            case .out: return min(max((total - d) / span, 0), 1)
            case .in: return min(max(d / span, 0), 1)
            }
        }
    }
}

/// The streaks on every line. They move on by speed × elapsed time, so a new power reading changes the
/// speed without a jump, and each keeps the colour and route it started with.
final class FlowStreaks {
    /// A streak's tail, as a share of its line's length.
    static let tail = 0.55

    /// A route's pieces joined end to end; the hop between pieces is counted but not drawn.
    struct Wire {
        var points: [CGPoint] = []
        var drawn: [Bool] = []       // per segment
        var lengths: [Double] = [0]  // distance to each point
        var total: Double { lengths[lengths.count - 1] }

        init(_ pieces: [[CGPoint]]) {
            for piece in pieces where piece.count > 1 {
                for (n, q) in piece.enumerated() {
                    if let last = points.last {
                        drawn.append(n > 0)
                        lengths.append(total + Double(hypot(q.x - last.x, q.y - last.y)))
                    }
                    points.append(q)
                }
            }
        }
    }

    struct Streak {
        var head: Double
        let color: Color
        let path: Wire
        var fade: FlowLine.Fade = .none
    }

    private struct State {
        var streaks: [Streak] = []
        var speed = 0.0
        var lastColor: Color?
    }

    private var states: [String: State] = [:]
    private var last: Double?

    func advance(_ lines: [FlowLine], to t: Double, unit: Double) -> [Streak] {
        let dt = min(max(t - (last ?? t), 0), 0.1)
        last = t
        var out: [Streak] = []
        for line in lines {
            var s = states[line.id] ?? State()
            if !line.colors.isEmpty { s.speed = FlowSpeed.pointsPerSecond(watts: line.watts) * unit }
            for i in s.streaks.indices { s.streaks[i].head += s.speed * dt }
            let newest = s.streaks.last
            if !line.colors.isEmpty, newest.map({ $0.head >= $0.path.total }) ?? true {
                let path = Wire(line.pieces)
                if path.points.count > 1 {
                    // With two sources the colours take turns.
                    let color = line.colors.first { $0 != s.lastColor } ?? line.colors[0]
                    let over = newest.map { $0.head - $0.path.total } ?? 0
                    s.streaks.append(Streak(head: min(over, path.total * 0.1), color: color, path: path, fade: line.fade))
                    s.lastColor = color
                }
            }
            s.streaks.removeAll { $0.head - $0.path.total * Self.tail >= $0.path.total }
            states[line.id] = s
            out += s.streaks
        }
        return out
    }
}
