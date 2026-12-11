import SwiftUI

/// My Home's sky, light and weather. Picked from Home Assistant: the sun's height (sun.sun), the current
/// weather (Pirate Weather; met.no while it is unavailable) and the solar power.
///   1. Sun below the horizon → night.
///   2. Raining (and solar under 2 kW, so a wrong forecast can't rain on a sunny roof) → falling rain, over the dark
///      rain sky below 0.5 kW, else the overcast sky.
///   3. Sun under 15° → sunrise / sunset, or a cloudy low-sun sky when it's cloudy.
///   4. Sun higher → solar kW (3-minute average, like the Excess Solar automation) sets the sky: ≤2 overcast, ≤3 mostly cloudy, ≤4 partly cloudy, ≤5 mostly sunny, above clear.
/// Each sky has 4 photos (car charging / plugged in / garage shut / home, unplugged). To keep the app small
/// (build 249) only the garage-shut photo is whole (Sources/Photos/home_skyN_3.heic); the other three are the
/// garage part only (home_skyN_1/2/4.heic), laid over it at `patchOrigin`.
enum HomeSky: Int, CaseIterable {
    /// Solar averaging window and the least time a sky stays up, both 3 minutes like the Excess Solar automation.
    static let window: TimeInterval = 180
    static let minimumShow: TimeInterval = 180
    /// Cross-fade when the weather changes while the page is open; opening the page uses the quick 1 s fade.
    static let weatherFade = 3.0
    static let rainFade = 2.0

    /// Time-weighted average of power readings over the last `window` seconds (each reading holds until the next).
    static func average(_ samples: [(Date, Double)], now: Date = Date()) -> Double? {
        let start = now.addingTimeInterval(-window)
        let pts = samples.sorted { $0.0 < $1.0 }
        guard !pts.isEmpty else { return nil }
        var total = 0.0, span = 0.0
        for (i, p) in pts.enumerated() {
            let a = max(p.0, start)
            let b = i + 1 < pts.count ? pts[i + 1].0 : now
            guard b > a else { continue }
            total += p.1 * b.timeIntervalSince(a); span += b.timeIntervalSince(a)
        }
        return span > 0 ? total / span : pts.last?.1
    }

    case night = 0, sunrise, sunset, lowSunCloudy, rain, overcast, mostlyCloudy, partlyCloudy, mostlySunny, clear

    static let rainStates: Set<String> = ["rainy", "pouring", "lightning", "lightning-rainy", "hail", "snowy-rainy"]
    static let cloudyStates: Set<String> = ["cloudy", "fog"]
    /// Sun height (degrees) below which the low-sun skies are used.
    static let lowSun = 15.0
    /// kW band tops for the high-sun skies, and how far past a top the reading must go before the sky changes.
    private static let bandTops: [Double] = [2.05, 3.05, 4.05, 5.05]
    private static let bandSkies: [HomeSky] = [.overcast, .mostlyCloudy, .partlyCloudy, .mostlySunny, .clear]
    private static let kwMargin = 0.15

    struct Reading {
        var elevation: Double?     // sun.sun elevation
        var aboveHorizon: Bool?    // sun.sun state
        var rising: Bool?          // sun.sun rising
        var weather: String?       // weather entity state
        var cloud: Double?         // cloud_coverage %
        var solarW: Double?
        var now = Date()
    }

    /// Whether to draw falling rain (also at night).
    static func raining(_ r: Reading) -> Bool {
        guard let w = r.weather, rainStates.contains(w) else { return false }
        return (r.solarW ?? 0) < 2000
    }

    static func pick(_ r: Reading, previous: HomeSky?) -> HomeSky {
        let hour = Double(Calendar.current.component(.hour, from: r.now)) + Double(Calendar.current.component(.minute, from: r.now)) / 60
        // Sun: from Home Assistant, or a Kuantan-ish clock guess if sun.sun is missing.
        let up: Bool
        let low: Bool
        let morning: Bool
        if let e = r.elevation {
            up = r.aboveHorizon ?? (e > 0)
            let wasLow = previous.map { [HomeSky.sunrise, .sunset, .lowSunCloudy].contains($0) } ?? false
            let limit = wasLow ? lowSun + 1 : lowSun
            low = e < limit
            morning = r.rising ?? (hour < 12.5)
        } else {
            up = hour >= 7 && hour < 19.4
            low = hour < 8.3 || hour >= 18.2
            morning = hour < 12.5
        }
        if !up { return .night }
        // Rain: the dark photo only when solar is very low; brighter days get the overcast sky, with the rain over it.
        if raining(r) {
            let darkBelow = previous == .rain ? 650.0 : 500.0
            return (r.solarW ?? 0) < darkBelow ? .rain : .overcast
        }
        // Cloud cover with a buffer: cloudy from 80 %, clear again only below 65 %.
        let cloudLimit = previous == .lowSunCloudy ? 65.0 : 80.0
        let cloudy = (r.weather.map { cloudyStates.contains($0) } ?? false) || (r.cloud ?? 0) >= cloudLimit
        if low { return cloudy ? .lowSunCloudy : (morning ? .sunrise : .sunset) }

        let kw = max(r.solarW ?? 0, 0) / 1000
        var band = bandTops.firstIndex { kw <= $0 } ?? bandTops.count
        // Stay on the previous band while the reading hovers around its edge.
        if let p = previous, let pb = bandSkies.firstIndex(of: p), abs(pb - band) == 1 {
            let edge = bandTops[min(pb, band)]
            if abs(kw - edge) < kwMargin { band = pb }
        }
        return bandSkies[band]
    }

    /// 1 = car charging, 2 = car plugged in, 3 = garage shut (vehicle away), 4 = vehicle home, unplugged.
    /// The Wall Connector only says plugged or not, so `carAway` (from the vehicle's location) splits unplugged:
    /// home shows the car in the garage with the cable coiled; away (or not known yet) the garage is shut.
    static func carState(scenario: Int, carAway: Bool?) -> Int {
        let k = (1...9).contains(scenario) ? (scenario - 1) % 3 + 1 : 3
        return k == 3 && carAway == false ? 4 : k
    }

    /// Where the garage-part photos sit on the whole one, in photo pixels.
    static let patchOrigin = CGPoint(x: 240, y: 850)

    func photo(carState k: Int) -> UIImage? {
        guard let base = Self.load("home_sky\(rawValue)_3") else { return nil }
        guard k != 3, let patch = Self.load("home_sky\(rawValue)_\(k)") else { return base }
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        return UIGraphicsImageRenderer(size: base.size, format: f).image { _ in
            base.draw(at: .zero)
            patch.draw(at: Self.patchOrigin)
        }
    }

    private static func load(_ name: String) -> UIImage? {
        guard let u = Bundle.main.url(forResource: name, withExtension: "heic"),
              let d = try? Data(contentsOf: u) else { return nil }
        return ScenarioPhotos.decode(d)
    }
}

extension HAState {
    func attribute(_ key: String) -> Double? {
        switch attributes[key] {
        case let n as NSNumber: return n.doubleValue
        case let d as Double: return d
        case let s as String: return Double(s)
        default: return nil
        }
    }
    func flag(_ key: String) -> Bool? {
        switch attributes[key] {
        case let b as Bool: return b
        case let n as NSNumber: return n.boolValue
        default: return nil
        }
    }
}

/// Falling rain over the house and the power flow (the labels and their lines stay above it).
/// Three depths: many thin faint far drops, medium drops, a few long near drops; small splashes on the ground.
struct RainOverlay: View {
    let width: CGFloat
    @Environment(\.scenePhase) private var phase
    @Environment(\.sceneLive) private var live
    @State private var visible = false

    private struct Drop { let x, y0, len, alpha: Double; let speed: Double; let lw: Double }
    private struct Splash { let x, y, phase: Double }
    // Photo pixels (photos are 1179 × 1579).
    private static let top = 87.0, span = 1300.0
    private static let drops: [Drop] = {
        var g = SeededRandom(seed: 3)
        var out: [Drop] = []
        for (count, depth, len, lw, alpha) in [(420, 1.0, 18.0...34.0, 1.0, 0.14...0.29),
                                                 (240, 2.0, 40.0...70.0, 2.0, 0.24...0.45),
                                                 (60, 3.0, 80.0...120.0, 3.0, 0.28...0.47)] {
            for _ in 0..<count {
                out.append(Drop(x: g.next(in: -100...1330), y0: g.next(in: 0...span), len: g.next(in: len),
                                alpha: g.next(in: alpha), speed: depth * span, lw: lw))
            }
        }
        return out
    }()
    private static let splashes: [Splash] = {
        var g = SeededRandom(seed: 11)
        let front = (0..<70).map { _ in Splash(x: g.next(in: 40...1140), y: g.next(in: 1217...1377), phase: g.next(in: 0...1)) }
        // The ground on both sides of the house.
        let sides: [(Double, Double)] = [(34, 1155), (133, 1156), (108, 1110), (173, 1123), (105, 1085), (189, 1146), (64, 1035), (214, 1057), (127, 1191), (166, 1214), (43, 1078), (232, 1094), (181, 1198), (81, 1070), (128, 1124), (68, 1194), (101, 1227), (39, 1060), (1048, 1160), (1049, 1210), (1086, 1202), (1076, 1098), (1056, 1222), (1126, 1249), (1107, 1273), (1104, 1179), (960, 1138), (1040, 1128), (1158, 1289), (1018, 1211), (1128, 1310), (1036, 1249), (991, 1159)]
        return front + sides.map { Splash(x: $0.0, y: $0.1, phase: g.next(in: 0...1)) }
    }()
    private static let colour = Color(red: 205 / 255, green: 220 / 255, blue: 235 / 255)

    var body: some View {
        // Rain stays at 120 fps (fast drops); it rests when the house can't be seen.
        TimelineView(.animation(minimumInterval: nil, paused: !visible || !live || phase != .active)) { tl in
            Canvas { ctx, _ in
                let t = tl.date.timeIntervalSinceReferenceDate
                let k = width / 1179
                for d in Self.drops {
                    let y = Self.top + (d.y0 + d.speed * t).truncatingRemainder(dividingBy: Self.span)
                    let x = d.x - (y - Self.top) * 0.25
                    var a = d.alpha
                    if y > Self.top + Self.span - 100 { a *= max(0, (Self.top + Self.span - y) / 100) }
                    var p = Path()
                    p.move(to: CGPoint(x: x * k, y: y * k))
                    p.addLine(to: CGPoint(x: (x - d.len * 0.25) * k, y: (y + d.len) * k))
                    ctx.stroke(p, with: .color(Self.colour.opacity(a)), lineWidth: d.lw * k)
                }
                for s in Self.splashes {
                    let f = ((t + s.phase).truncatingRemainder(dividingBy: 1)) / 0.4   // 0.4 s per splash, once a second
                    guard f < 1 else { continue }
                    let rx = 6 + 26 * f
                    let r = CGRect(x: (s.x - rx) * k, y: (s.y - rx * 0.25) * k, width: 2 * rx * k, height: 0.5 * rx * k)
                    ctx.stroke(Path(ellipseIn: r), with: .color(Self.colour.opacity(0.43 * (1 - f))), lineWidth: 2 * k)
                }
            }
        }
        .frame(width: width, height: width * 1579 / 1179)
        .allowsHitTesting(false)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

/// The thin lines from each figure down to its part of the house. Drawn above the rain, with the labels.
struct HouseGuideLines: View {
    let width: CGFloat
    // Photo pixels: x, from y, to y (Wall Connector, Solar, Home, Grid).
    private static let lines: [(CGFloat, CGFloat, CGFloat)] = [(342, 344, 966), (596.5, 344, 829), (926, 344, 979), (936.5, 1232, 1412)]

    var body: some View {
        Canvas { ctx, _ in
            let k = width / 1179
            for (x, a, b) in Self.lines {
                var p = Path()
                p.move(to: CGPoint(x: x * k, y: a * k))
                p.addLine(to: CGPoint(x: x * k, y: b * k))
                ctx.stroke(p, with: .linearGradient(Gradient(stops: [.init(color: .white.opacity(0), location: 0),
                                                                       .init(color: .white.opacity(0.25), location: 0.04),
                                                                       .init(color: .white.opacity(0.25), location: 1)]),
                                                    startPoint: CGPoint(x: x * k, y: a * k), endPoint: CGPoint(x: x * k, y: b * k)),
                           lineWidth: 1)
            }
        }
        .frame(width: width, height: width * 1579 / 1179)
        .allowsHitTesting(false)
    }
}

/// Small repeatable random numbers, so the rain looks the same every time.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(state >> 11) / Double(1 << 53)
    }
    mutating func next(in r: ClosedRange<Double>) -> Double { r.lowerBound + (r.upperBound - r.lowerBound) * next() }
}
