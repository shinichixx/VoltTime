import SwiftUI
import UserNotifications
import Network

// Build 47: battery health and cell balance kept over time.
// Health: one reading a day from Tessie. Cell balance: read in the car from the S3XY Commander's
// "Panda" Wi-Fi (the same feed Scan My Tesla uses), one parked reading a day plus the highest gap on the road.
// Everything lives in Application Support/battery-history.json and goes into backups.

struct CellReading: Codable, Equatable {
    var date: Date
    var maxV: Double
    var minV: Double
    var soc: Double?
    var parked: Bool
    /// Typed in by hand (Cell Balance › Edit): the gap is entered directly, there are no cell voltages.
    var gapMV: Double? = nil
    var manual: Bool? = nil
    var mv: Double { gapMV ?? (maxV - minV) * 1000 }
    var isManual: Bool { manual == true }
}

struct HealthPoint: Codable, Equatable {
    var date: Date
    var percent: Double
    var capacityKWh: Double?
}

/// How a cell gap is judged (parked, above 20 %).
enum CellStatus {
    case excellent, normal, watch, check, notJudged

    init(_ r: CellReading) {
        if !r.parked || (r.soc ?? 50) < 20 { self = .notJudged; return }
        switch r.mv {
        case ..<10: self = .excellent
        case ...20: self = .normal       // up to 20 mV: grey
        case ...50: self = .watch        // 21 – 50 mV: amber
        default: self = .check           // above 50 mV: red
        }
    }

    var word: String {
        switch self {
        case .excellent: return "Excellent"
        case .normal: return "Normal"
        case .watch: return "Worth watching"
        case .check: return "Check over time"
        case .notJudged: return "Not judged"
        }
    }

    var color: Color {
        switch self {
        case .excellent, .normal: return TSurface.green
        case .watch: return CarColors.amber
        case .check: return CarColors.red
        case .notJudged: return Color(white: 0.45)
        }
    }

    /// Colour for the mV on the Battery row: grey unless it needs attention.
    var rowColor: Color? {
        switch self {
        case .watch: return CarColors.amber
        case .check: return CarColors.red
        default: return nil
        }
    }
}

@MainActor
final class BatteryHistory: ObservableObject {
    static let shared = BatteryHistory()

    @Published private(set) var parked: [CellReading] = []
    @Published private(set) var road: CellReading?
    @Published private(set) var health: [HealthPoint] = []

    nonisolated static var file: URL { AppData.support.appendingPathComponent("battery-history.json") }

    private struct Saved: Codable {
        var parked: [CellReading]
        var road: CellReading?
        var health: [HealthPoint]
    }

    private init() { load() }

    var latestParked: CellReading? { parked.last }

    func load() {
        guard let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        parked = s.parked.sorted { $0.date < $1.date }
        road = s.road
        health = s.health.sorted { $0.date < $1.date }
    }

    private func save() {
        let s = Saved(parked: parked, road: road, health: health)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.file, options: .atomic) }
    }

    /// One parked reading a day (the latest of the day wins).
    func addParked(_ r: CellReading) {
        let cal = Calendar.current
        let before = parked.last { !cal.isDate($0.date, inSameDayAs: r.date) && CellStatus($0) != .notJudged }
        if let i = parked.lastIndex(where: { cal.isDate($0.date, inSameDayAs: r.date) }) { parked[i] = r } else { parked.append(r) }
        save()
        BatteryAlerts.cellGap(r, before: before)
    }

    /// A reading typed in by hand: one per day, the newest date is the latest parked reading.
    func addManual(mv: Double, soc: Double?, date: Date) {
        let cal = Calendar.current
        let r = CellReading(date: date, maxV: 0, minV: 0, soc: soc, parked: true, gapMV: mv, manual: true)
        let before = parked.last { !cal.isDate($0.date, inSameDayAs: r.date) && CellStatus($0) != .notJudged }
        parked.removeAll { cal.isDate($0.date, inSameDayAs: r.date) }
        parked.append(r)
        parked.sort { $0.date < $1.date }
        save()
        if parked.last == r { BatteryAlerts.cellGap(r, before: before) }
    }

    /// The highest gap on the current drive (a new drive starts after 30 minutes without readings).
    func addRoad(_ r: CellReading) {
        if let old = road, r.date.timeIntervalSince(old.date) < 1800, old.mv >= r.mv {
            road = CellReading(date: r.date, maxV: old.maxV, minV: old.minV, soc: old.soc, parked: false)
        } else {
            road = r
        }
        save()
    }

    /// One health point a day.
    func addHealth(_ h: BatteryHealth) {
        guard let p = h.healthPercent else { return }
        let point = HealthPoint(date: Date(), percent: p, capacityKWh: h.capacityKWh)
        let cal = Calendar.current
        if let i = health.lastIndex(where: { cal.isDate($0.date, inSameDayAs: point.date) }) { health[i] = point } else { health.append(point) }
        save()
        BatteryAlerts.health(p, maxKm: h.maxRangeKm)
    }

    // MARK: Backup

    /// Adds days from a backup that aren't here yet. Returns how many days were added.
    @discardableResult
    func merge(_ data: Data) -> Int {
        guard let s = try? JSONDecoder().decode(Saved.self, from: data) else { return 0 }
        let cal = Calendar.current
        var added = 0
        for r in s.parked where !parked.contains(where: { cal.isDate($0.date, inSameDayAs: r.date) }) { parked.append(r); added += 1 }
        for h in s.health where !health.contains(where: { cal.isDate($0.date, inSameDayAs: h.date) }) { health.append(h); added += 1 }
        if road == nil { road = s.road }
        parked.sort { $0.date < $1.date }
        health.sort { $0.date < $1.date }
        save()
        return added
    }
}

// MARK: - S3XY Commander (Panda over Wi-Fi)

/// Listens to the S3XY Commander's Panda feed (UDP 192.168.4.1:1338) while Teslar is open,
/// and works out the highest and lowest cell voltage.
@MainActor
final class S3XYLink: ObservableObject {
    static let shared = S3XYLink()
    static let enabledKey = "car.s3xy.enabled"
    static let ssidKey = "car.s3xy.ssid"

    enum State: Equatable { case off, waiting, receiving }

    @Published private(set) var state: State = .off
    @Published private(set) var frames = 0                 // CAN frames seen this session
    @Published private(set) var current: CellReading?      // live reading
    @Published private(set) var lastFrame: Date?
    // Build 48 diagnostics
    @Published private(set) var onWifi = false
    @Published private(set) var link = "not started"      // NWConnection state
    @Published private(set) var sent = 0
    @Published private(set) var cells = 0                  // cell voltages seen in the last 30 s
    @Published private(set) var lastError: String?
    /// Plain-words reason it isn't connected (nil while frames are arriving).
    @Published private(set) var problem: String?
    private var monitor: NWPathMonitor?

    /// Supplied by the app: SoC and whether the car is parked, from Tessie (used when the car's own gear isn't on the feed).
    var context: () -> (soc: Double?, parked: Bool) = { (nil, true) }

    private var conn: NWConnection?
    private var heartbeat: Timer?
    private var started: Date?
    private var useAllMode = true
    private nonisolated let decoder = S3XYDecoder()                     // fed in the background, read once a second
    private var lastSaved: Date?
    private var firstGood: Date?

    var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }

    // Build 253: listens hard (every second) only for a minute after Teslar opens or the Wi-Fi changes, while
    // the Commander answers, or while the Battery page is open; otherwise a quiet try every 15 s.
    private var fastUntil = Date()
    private var quiet = false
    var batteryPageOpen = false { didSet { if batteryPageOpen { wakeUp() } } }

    /// Teslar opened (or the switch turned on): listen hard for a minute.
    func start() {
        guard enabled else { return }
        fastUntil = Date().addingTimeInterval(60)
        begin()
        if quiet { quiet = false; setHeartbeat(1) }
    }

    private func wakeUp() {
        fastUntil = max(fastUntil, Date().addingTimeInterval(60))
        if quiet, conn != nil { quiet = false; setHeartbeat(1) }
    }

    private func setHeartbeat(_ seconds: Double) {
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func begin() {
        guard enabled else { return }
        watchWifi()
        guard conn == nil else { return }
        // Pinned to Wi-Fi: the Commander has no router / internet, so without this iOS can send the packets over 5G
        // (Connectivity Assist). Retried every few seconds, so a link made before joining never stays stuck.
        let params = NWParameters.udp
        params.requiredInterfaceType = .wifi
        params.prohibitedInterfaceTypes = [.cellular]
        let c = NWConnection(host: "192.168.4.1", port: 1338, using: params)
        conn = c
        state = .waiting
        started = Date()
        link = "starting"
        c.stateUpdateHandler = { [weak self] st in
            Task { @MainActor in
                guard let self else { return }
                switch st {
                case .ready: self.link = "ready"; self.hello()
                case .waiting(let e):
                    self.link = "waiting"; self.lastError = e.localizedDescription
                    if "\(e)".contains("PolicyDenied") || "\(e)".lowercased().contains("local network") {
                        self.problem = "Local Network access is off for Teslar (iPhone Settings › Teslar)."
                    }
                case .failed(let e): self.link = "failed"; self.lastError = e.localizedDescription; self.restart()
                case .preparing: self.link = "preparing"
                case .cancelled: self.link = "cancelled"
                default: break
                }
            }
        }
        c.start(queue: .global(qos: .utility))
        receive(on: c)
        hello()
        if heartbeat == nil {
            heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        }
    }

    func stop() {
        heartbeat?.invalidate(); heartbeat = nil
        quiet = false
        monitor?.cancel(); monitor = nil
        conn?.cancel(); conn = nil
        state = .off
        link = "stopped"
        firstGood = nil
    }

    /// "Connect now": a fresh link (and iOS asks for local network access if it hasn't yet).
    func reconnect() {
        lastError = nil
        conn?.cancel(); conn = nil
        start()
    }

    private func restart() { conn?.cancel(); conn = nil; begin() }

    /// Start again whenever the iPhone joins or leaves a Wi-Fi network.
    private func watchWifi() {
        guard monitor == nil else { return }
        // Any network change (the Commander's Wi-Fi has no internet, so iOS may report it as "unsatisfied").
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let wifi = path.availableInterfaces.contains { $0.type == .wifi }
                let sig = wifi ? "wifi" : "none"
                if sig != (self.onWifi ? "wifi" : "none") { self.onWifi = wifi; self.restart(); self.wakeUp() }
            }
        }
        m.start(queue: .global(qos: .utility))
        monitor = m
    }

    private func hello() {
        // "ehllo" asks for every frame; "hello" is the filtered mode some servers expect: alternate until frames arrive.
        let word = useAllMode ? "ehllo" : "hello"
        conn?.send(content: Data(word.utf8), completion: .contentProcessed { [weak self] err in
            Task { @MainActor in
                guard let self else { return }
                if let err { self.lastError = err.localizedDescription } else { self.sent += 1 }
            }
        })
    }

    private func tick() {
        hello()
        let snap = decoder.snapshot()
        if snap.frames != frames { frames = snap.frames; lastFrame = snap.lastFrame; problem = nil }
        if let l = lastFrame, Date().timeIntervalSince(l) < 6 { state = .receiving } else {
            state = .waiting
            firstGood = nil
            if !onWifi { problem = "Not on Wi-Fi. Join \(UserDefaults.standard.string(forKey: Self.ssidKey) ?? "S3XY_OBD") in iPhone Settings." }
            else if problem == nil || !(problem?.hasPrefix("Local") ?? false) {
                problem = "Joined Wi-Fi, no reply from the Commander. Check ScanMyTesla support is on (and Always ON), and that the vehicle is awake."
            }
            // The Commander serves one client, so the link is kept steady: a fresh one only after 20 s of silence
            // (not while quiet: a Wi-Fi change starts a fresh one anyway).
            if !quiet, let s = started, Date().timeIntervalSince(s) > 20, Date().timeIntervalSince(lastFrame ?? .distantPast) > 20 {
                if frames == 0 { useAllMode.toggle() }
                restart()   // restart sets started again
            }
        }
        evaluate()
        // Nothing heard, nobody looking: drop to a quiet try every 15 s (back to every second on a Wi-Fi change).
        let hearing = lastFrame.map { Date().timeIntervalSince($0) < 6 } ?? false
        let shouldQuiet = !hearing && !batteryPageOpen && Date() > fastUntil
        if shouldQuiet != quiet, heartbeat != nil { quiet = shouldQuiet; setHeartbeat(quiet ? 15 : 1) }
    }

    private nonisolated func receive(on c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            if let data, !data.isEmpty { self?.decoder.parse(data) }
            if error == nil { self?.receive(on: c) }
        }
    }

    /// Builds a reading from the freshest data and saves it (parked: once a minute, the latest of the day wins).
    private func evaluate() {
        let now = Date()
        let snap = decoder.snapshot()
        let bricks = snap.bricks, minMax332 = snap.minMax332, canGear = snap.canGear
        var mx: Double?, mn: Double?
        let fresh = bricks.values.filter { now.timeIntervalSince($0.at) < 30 }
        cells = fresh.count
        if fresh.count >= 90 {
            mx = fresh.map(\.v).max(); mn = fresh.map(\.v).min()
        } else if let m = minMax332, now.timeIntervalSince(m.at) < 15 {
            mx = m.max; mn = m.min
        }
        guard let mx, let mn else {
            // Messages arrive but no cell voltages: the vehicle is probably asleep.
            if state == .receiving { problem = "Receiving messages, but no cell voltages yet. Wake the vehicle (open a door or press the brake) and keep Teslar open." }
            return
        }
        let ctx = context()
        let parked = canGear.map { $0 == 1 } ?? ctx.parked
        let r = CellReading(date: now, maxV: mx, minV: mn, soc: ctx.soc, parked: parked)
        current = r
        if firstGood == nil { firstGood = now }
        guard let f = firstGood, now.timeIntervalSince(f) >= 3 else { return }   // let the numbers settle
        if parked {
            if lastSaved == nil || now.timeIntervalSince(lastSaved!) > 60 {
                BatteryHistory.shared.addParked(r)
                lastSaved = now
            }
        } else {
            BatteryHistory.shared.addRoad(r)
        }
    }
}

/// Decodes the CAN frames on the network's own queue, so the screen isn't interrupted for every packet.
final class S3XYDecoder: @unchecked Sendable {
    struct Snapshot {
        var frames = 0
        var lastFrame: Date?
        var bricks: [Int: (v: Double, at: Date)] = [:]
        var minMax332: (max: Double, min: Double, at: Date)?
        var canGear: Int?                                   // 1 P, 2 R, 3 N, 4 D
    }
    private let lock = NSLock()
    private var s = Snapshot()

    func snapshot() -> Snapshot { lock.lock(); defer { lock.unlock() }; return s }

    func parse(_ d: Data) {
        let b = [UInt8](d)
        var i = 0
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        while i + 16 <= b.count {
            let f1 = UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
            let f2 = UInt32(b[i + 4]) | UInt32(b[i + 5]) << 8 | UInt32(b[i + 6]) << 16 | UInt32(b[i + 7]) << 24
            let id = Int(f1 >> 21)
            let len = Int(f2 & 0x0F)
            let p = Array(b[(i + 8)..<(i + 8 + min(len, 8))])
            frame(id, p, now)
            i += 16
        }
        if i > 0 { s.frames += i / 16; s.lastFrame = now }
    }

    private func frame(_ id: Int, _ p: [UInt8], _ now: Date) {
        switch id {
        case 0x332 where p.count >= 4 && p[0] & 0x03 == 1:          // BattBrickMinMax, voltages (2 mV steps)
            let maxRaw = (Int(p[0]) >> 2 | Int(p[1]) << 6) & 0xFFF
            let minRaw = (Int(p[2]) | Int(p[3]) << 8) & 0xFFF
            let mx = Double(maxRaw) * 0.002, mn = Double(minRaw) * 0.002
            if (2.5...4.45).contains(mx), (2.5...4.45).contains(mn), mx >= mn { s.minMax332 = (mx, mn, now) }
        case 0x401 where p.count == 8:                              // BrickVoltages: 3 bricks per frame, 0.1 mV
            let base = Int(p[0]) * 3
            for k in 0..<3 {
                let raw = Int(p[2 + k * 2]) | Int(p[3 + k * 2]) << 8
                let v = Double(raw) * 0.0001
                if (2.5...4.45).contains(v), base + k < 120 { s.bricks[base + k] = (v, now) }
            }
        case 0x118 where p.count >= 3:                              // DI_systemStatus: gear at bit 21
            let g = (Int(p[2]) >> 5) & 0x07
            if (1...4).contains(g) { s.canGear = g }
        default: break
        }
    }
}

// MARK: - Graph with touch-and-hold

/// A line over time, drawn like the Energy graphs: edge to edge, fading fill, faint gridlines, scale inside on the right.
/// Touch and hold, then slide, to see the value and date at that point.
struct HistoryGraph: View {
    struct Point: Identifiable { let id = UUID(); let date: Date; let value: Double }
    let points: [Point]
    let lo: Double
    let hi: Double
    let step: Double
    let color: Color
    let startLabel: String
    let endLabel: String
    let format: (Double) -> String
    let scaleLabel: (Double, Bool) -> String
    /// Dotted limit lines.
    var marks: [(Double, Color)] = []

    @State private var scrub: Int?

    private static let dateFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM yyyy"; return f }()

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                // Placed by calendar day, so every day is the same width whatever time it was read.
                let day: (Date) -> Double = { Calendar.current.startOfDay(for: $0).timeIntervalSince1970 }
                let t0 = points.first.map { day($0.date) } ?? 0
                let span = max((points.last.map { day($0.date) } ?? 1) - t0, 1)
                let yOf: (Double) -> CGFloat = { v in h - h * CGFloat((v - lo) / max(hi - lo, 0.0001)) }
                let xy: (Point) -> CGPoint = { p in
                    CGPoint(x: points.count == 1 ? w : w * (day(p.date) - t0) / span, y: yOf(p.value))
                }
                let line = Path { p in
                    for (i, pt) in points.enumerated() { if i == 0 { p.move(to: xy(pt)) } else { p.addLine(to: xy(pt)) } }
                }
                let peak = (points.map { yOf($0.value) }.min() ?? 0) / max(h, 1)
                let steps = Int(((hi - lo) / step).rounded())
                ZStack(alignment: .topLeading) {
                    Path { p in
                        p.addPath(line)
                        p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: 0, y: h)); p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.62), color.opacity(0)],
                                         startPoint: UnitPoint(x: 0.5, y: peak), endPoint: .bottom))
                    .frame(width: w, height: h)
                    ForEach(0...max(steps, 1), id: \.self) { n in
                        let v = lo + Double(n) * step
                        Path { p in p.move(to: CGPoint(x: 0, y: yOf(v))); p.addLine(to: CGPoint(x: w, y: yOf(v))) }
                            .stroke(Color.white.opacity(0.09), lineWidth: 0.7)
                    }
                    ForEach(marks.indices, id: \.self) { n in
                        let y = yOf(marks[n].0)
                        Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y)) }
                            .stroke(marks[n].1, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    line.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    // The bottom line carries no figure.
                    ForEach(1...max(steps, 1), id: \.self) { n in
                        let v = lo + Double(n) * step
                        Text(scaleLabel(v, n == steps)).font(.app(size: 10.5)).foregroundStyle(TeslaDark.rowLabel)
                            .modifier(DarkGlow(on: true))
                            .frame(width: w - 4, alignment: .trailing)
                            .offset(y: yOf(v) + 2)
                    }
                    if let i = scrub, points.indices.contains(i) {
                        let p = xy(points[i])
                        Path { q in q.move(to: CGPoint(x: p.x, y: 0)); q.addLine(to: CGPoint(x: p.x, y: h)) }
                            .stroke(Color.white.opacity(0.85), lineWidth: 1)
                        Circle().fill(color).frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                            .position(p)
                        let label = format(points[i].value) + " · " + Self.dateFmt.string(from: points[i].date)
                        Text(label).font(.app(size: 11, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color(white: 0.28)))
                            .fixedSize()
                            .position(x: min(max(p.x, 70), w - 70), y: max(p.y - 22, 10))
                    }
                }
                .contentShape(Rectangle())
                .holdToRead { at in
                    guard let at, !points.isEmpty else { scrub = nil; return }
                    let x = min(max(at, 0), w)
                    scrub = points.indices.min { abs(xy(points[$0]).x - x) < abs(xy(points[$1]).x - x) }
                }
            }
            HStack {
                Text(startLabel); Spacer(); Text(endLabel)
            }
            .font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
            .padding(.horizontal, 10)
        }
    }
}

/// 6M / 1Y / All: small pills inside the graph's top left, level with the top scale figure.
struct RangePicker: View {
    let options: [(String, Int?)]        // label, days back (nil = all)
    @Binding var selected: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                Button { selected = i } label: {
                    Text(options[i].0)
                        .font(.app(size: 10.5))
                        .foregroundStyle(Color(white: i == selected ? 0.85 : 0.4))
                        .frame(width: 28, height: 16)
                        .background(Capsule().fill(i == selected ? Color(white: 0.16) : .clear))
                        .frame(width: 35, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 11)
        .offset(y: -6.5)
    }

    static func cutoff(_ days: Int?) -> Date? {
        guard let d = days else { return nil }
        return Calendar.current.date(byAdding: .day, value: -d, to: Date())
    }
}


// MARK: - Alerts (local notifications when the cell gap or battery health turns amber or red)

enum BatteryAlerts {
    static let cellKey = "alerts.cell", healthKey = "alerts.health", backKey = "alerts.backToNormal"
    private static let cellLevelKey = "alerts.cell.level", healthLevelKey = "alerts.health.level"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [cellKey: true, healthKey: true, backKey: false])
    }

    /// 0 grey, 1 amber, 2 red.
    static func cellGap(_ r: CellReading, before: CellReading?) {
        let st = CellStatus(r)
        guard st != .notJudged else { return }
        let level = st == .check ? 2 : (st == .watch ? 1 : 0)
        let mv = Int(r.mv.rounded())
        var body = "\(mv) mV, parked" + (r.soc.map { " at \(Int($0.rounded()))%" } ?? "") + "."
        if let b = before { body += " Was \(Int(b.mv.rounded())) mV on \(b.date.formatted(.dateTime.day().month(.abbreviated)))." }
        step(level, key: cellLevelKey, enabled: cellKey,
             title: level == 2 ? "Cell gap needs checking" : "Cell gap worth watching", body: body,
             normal: ("Cell gap back to normal", "\(mv) mV, parked."))
    }

    static func health(_ pct: Double, maxKm: Double?) {
        let level = pct < 70 ? 2 : (pct < 80 ? 1 : 0)
        let body = String(format: "%.1f%%", pct) + (maxKm.map { " · Max \(Int($0.rounded())) km" } ?? "")
        step(level, key: healthLevelKey, enabled: healthKey,
             title: level == 2 ? "Battery health below 70%" : "Battery health below 80%", body: body,
             normal: ("Battery health back above 80%", body))
    }

    /// Notifies once per change: grey → amber, amber → red (and back to grey, if asked).
    private static func step(_ level: Int, key: String, enabled: String, title: String, body: String, normal: (String, String)) {
        let d = UserDefaults.standard
        let last = d.object(forKey: key) as? Int
        d.set(level, forKey: key)
        guard let last, d.bool(forKey: enabled) else { return }   // first value ever: just remember it
        if level > last { post(title, body) }
        else if level == 0 && last > 0 && d.bool(forKey: backKey) { post(normal.0, normal.1) }
    }

    private static func post(_ title: String, _ body: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body; c.sound = .default
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
    }

    static func askPermission() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }
}
