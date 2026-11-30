import SwiftUI

// Build 105: the Vehicle energy view's "Used" (below zero) and Charge Level graphs, from Tessie's state history.
// Charging (above zero) still comes from Home Assistant, split solar / grid like the other views.
//
// Per day, per 5-minute slot: battery % and the energy that left the battery, split into driving and standby
// (parked: climate, Sentry, sleep drain). Build 109: kept for good in Application Support (about 1.4 kB a day),
// in backups and snapshots. A finished day is read from Tessie once; only today and the charge limit are read
// each time the app opens.

struct VehicleDay {
    var minutes: Int          // 5 (Day graphs), 15 (fetched for Week / Month bars) or 60 (Year / Lifetime)
    var soc: [Float]          // %, -1 = no reading in that slot
    var drive: [Float]        // kWh used driving
    var idle: [Float]         // kWh used parked
    var complete: Bool        // the day was over when it was read (saved; today never is)

    var count: Int { soc.count }

    init(minutes: Int) {
        self.minutes = minutes
        let n = 1440 / minutes
        soc = Array(repeating: -1, count: n)
        drive = Array(repeating: 0, count: n)
        idle = drive
        complete = false
    }

    var driveTotal: Double { drive.reduce(0) { $0 + Double($1) } }
    var idleTotal: Double { idle.reduce(0) { $0 + Double($1) } }

    /// 1 byte slot length, then per slot: battery % × 2 (255 = none), driving Wh, standby Wh (UInt16 each).
    func packed() -> Data {
        var d = Data([UInt8(minutes)])
        d.reserveCapacity(1 + count * 5)
        for i in 0..<count {
            d.append(soc[i] < 0 ? 255 : UInt8(clamping: Int((Double(soc[i]) * 2).rounded())))
            for v in [drive[i], idle[i]] {
                let wh = UInt16(clamping: Int((Double(v) * 1000).rounded()))
                d.append(UInt8(wh & 0xFF)); d.append(UInt8(wh >> 8))
            }
        }
        return d
    }

    init?(packed d: Data) {
        let b = [UInt8](d)
        guard let m = b.first, m > 0, 1440 % Int(m) == 0 else { return nil }
        let n = 1440 / Int(m)
        guard b.count == 1 + n * 5 else { return nil }
        self.init(minutes: Int(m))
        complete = true
        var i = 1
        for s in 0..<n {
            soc[s] = b[i] == 255 ? -1 : Float(b[i]) / 2
            drive[s] = Float(UInt16(b[i + 1]) | UInt16(b[i + 2]) << 8) / 1000
            idle[s] = Float(UInt16(b[i + 3]) | UInt16(b[i + 4]) << 8) / 1000
            i += 5
        }
    }
}

/// One reading from Tessie's history.
struct VehicleSample {
    let t: Date
    let soc: Double?
    let energy: Double?       // kWh left in the pack
    let odo: Double?          // km
    let charging: Bool
    let moving: Bool

    init?(_ s: [String: Any]) {
        func num(_ k: String) -> Double? {
            if let v = s[k] as? Double { return v }
            if let v = s[k] as? Int { return Double(v) }
            if let v = s[k] as? NSNumber { return v.doubleValue }
            if let v = s[k] as? String { return Double(v) }
            return nil
        }
        guard var ts = num("timestamp") ?? num("id") else { return nil }
        if ts > 1e12 { ts /= 1000 }   // milliseconds
        t = Date(timeIntervalSince1970: ts)
        soc = num("battery_level") ?? num("usable_battery_level")
        energy = num("energy_remaining")
        odo = num("odometer")
        let cs = (s["charging_state"] as? String ?? "").lowercased()
        charging = cs == "charging" || cs == "starting"
        let shift = (s["shift_state"] as? String ?? "").uppercased()
        moving = ["D", "R", "N"].contains(shift) || (num("speed") ?? 0) > 0.5
    }
}

@MainActor
final class VehicleHistory: ObservableObject {
    static let shared = VehicleHistory()

    @Published private(set) var days: [String: VehicleDay] = [:]
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    /// The car's latest charge limit (drawn as the band behind the Charge Level curve).
    @Published private(set) var limit: Double? = UserDefaults.standard.object(forKey: "car.limitLatest") as? Double

    private let cal = Calendar.current
    private var syncedAt: Date?
    private var syncing = false

    nonisolated static var openFile: URL { AppData.support.appendingPathComponent("vehicle-today.plist") }

    nonisolated static var file: URL { AppData.support.appendingPathComponent("vehicle-history.plist") }

    private init() {
        // Builds 105-108 kept it in Caches: move it across so nothing has to be read again.
        let old = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("vehicle-history.plist")
        if !FileManager.default.fileExists(atPath: Self.file.path), FileManager.default.fileExists(atPath: old.path) {
            try? FileManager.default.moveItem(at: old, to: Self.file)
        }
        if let d = try? Data(contentsOf: Self.file), let saved = try? PropertyListDecoder().decode([String: Data].self, from: d) {
            var out: [String: VehicleDay] = [:]
            for (k, v) in saved { if let day = VehicleDay(packed: v) { out[k] = day } }
            days = out
        }
        if let d = try? Data(contentsOf: Self.openFile), let saved = try? PropertyListDecoder().decode([String: Data].self, from: d) {
            for (k, v) in saved where days[k] == nil {
                if var day = VehicleDay(packed: v) { day.complete = false; days[k] = day }
            }
        }
    }

    private func key(_ d: Date) -> String { EnergyStore.keyFormatter.string(from: d) }
    func day(_ d: Date) -> VehicleDay? { days[key(cal.startOfDay(for: d))] }

    private func save() {
        for (file, done) in [(Self.file, true), (Self.openFile, false)] {
            let keep = days.filter { $0.value.complete == done }.mapValues { $0.packed() }
            if let d = try? PropertyListEncoder().encode(keep) { DiskWriter.write(d, to: file) }
        }
    }

    /// Restore from a backup: adds the days this phone doesn't have (or has in less detail). Returns how many.
    func merge(_ data: Data) -> Int {
        guard let saved = try? PropertyListDecoder().decode([String: Data].self, from: data) else { return 0 }
        var n = 0
        for (k, v) in saved {
            guard let day = VehicleDay(packed: v) else { continue }
            if let have = days[k], have.complete, have.minutes <= day.minutes { continue }
            days[k] = day
            n += 1
        }
        if n > 0 { save() }
        return n
    }

    /// Each time the app opens: the latest charge limit, and anything since the last update.
    func refreshToday() async {
        guard let (t, vin) = account() else { return }
        await readLimit(t, vin)
        await sync()
    }

    private func account() -> (TessieClient, String)? {
        guard let t = TessieClient.configured(),
              let vin = UserDefaults.standard.string(forKey: TessieClient.vinKey), !vin.isEmpty else { return nil }
        return (t, vin)
    }

    // MARK: Reading what's saved

    /// Energy used between two times, (driving, standby) kWh; slots cut by the span count in proportion.
    func used(from a: Date, to b: Date) -> (drive: Double, idle: Double) {
        guard b > a else { return (0, 0) }
        var drive = 0.0, idle = 0.0
        var d = cal.startOfDay(for: a)
        while d < b {
            guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
            if let day = days[key(d)] {
                let step = TimeInterval(day.minutes * 60)
                let lo = max(a, d), hi = min(b, next)
                if hi > lo {
                    if lo == d && hi == next {
                        drive += day.driveTotal; idle += day.idleTotal
                    } else {
                        let i0 = max(0, Int(lo.timeIntervalSince(d) / step)), i1 = min(day.count - 1, Int((hi.timeIntervalSince(d) - 0.001) / step))
                        if i0 <= i1 {
                            for i in i0...i1 {
                                let s0 = d.addingTimeInterval(Double(i) * step), s1 = s0.addingTimeInterval(step)
                                let part = max(0, min(hi, s1).timeIntervalSince(max(lo, s0))) / step
                                drive += Double(day.drive[i]) * part
                                idle += Double(day.idle[i]) * part
                            }
                        }
                    }
                }
            }
            d = next
        }
        return (drive, idle)
    }

    /// Battery % over a span, at most `maxPoints` points (a day at 5 minutes is 288).
    func soc(from a: Date, to b: Date, maxPoints: Int = 400) -> [(Date, Double)] {
        var raw: [(Date, Double)] = []
        var d = cal.startOfDay(for: a)
        let end = min(b, Date())
        while d < end {
            guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
            if let day = days[key(d)] {
                let step = TimeInterval(day.minutes * 60)
                for i in 0..<day.count where day.soc[i] >= 0 {
                    let t = d.addingTimeInterval(Double(i) * step + step / 2)
                    if t >= a && t <= end { raw.append((t, Double(day.soc[i]))) }
                }
            }
            d = next
        }
        guard raw.count > maxPoints else { return raw }
        let every = Int(ceil(Double(raw.count) / Double(maxPoints)))
        return stride(from: 0, to: raw.count, by: every).map { raw[$0] }
    }

    /// Days in the span with any reading.
    func covered(from a: Date, to b: Date) -> Bool {
        var d = cal.startOfDay(for: a)
        while d < min(b, Date()) {
            if days[key(d)] != nil { return true }
            guard let n = cal.date(byAdding: .day, value: 1, to: d) else { break }
            d = n
        }
        return false
    }

    // MARK: Fetching from Tessie

    /// The Vehicle view: saved days are shown as they are; only newer readings are fetched.
    func ensure(_ period: ImpactPeriod, _ range: PeriodRange) async {
        guard let (t, vin) = account() else {
            message = "Add your Tessie token in Settings to see the vehicle's use."
            return
        }
        message = nil
        await readLimit(t, vin)
        Task { await sync() }   // not cancelled by swiping to another period
    }

    /// 1) Readings since the last one saved. 2) Older history not yet on the phone, newest first, down to the
    /// first charge or drive Tessie has. Both resume where they stopped.
    func sync(redownload: Bool = false) async {
        guard let (t, vin) = account(), !syncing else { return }
        if !redownload, let s = syncedAt, Date().timeIntervalSince(s) < 60 { return }
        syncing = true
        loading = true
        defer { syncing = false; loading = false }
        let today = cal.startOfDay(for: Date())
        if redownload {
            SyncMark.set("vehicle.oldest", nil)
            UserDefaults.standard.set(true, forKey: "sync.vehicle.redo")
        }
        do {
            // Forward, from the slot of the last reading.
            let mark = SyncMark.get("vehicle")
            var from = today
            if let mark { from = Date(timeIntervalSince1970: (mark.timeIntervalSince1970 / 300).rounded(.down) * 300) }
            let now = Date()
            while from < now {
                let to = min(now, from.addingTimeInterval(Self.chunk))
                if let last = try await read(t, vin, from: from, to: to) { SyncMark.set("vehicle", last) }
                from = to
                save()
            }
            if SyncMark.get("vehicle") == nil { SyncMark.set("vehicle", today) }
            syncedAt = Date()
            message = nil
            // Backward: once.
            await ChargeLog.shared.sync()
            if let first = ChargeLog.shared.firstRecord {
                let start = cal.startOfDay(for: first)
                let redo = UserDefaults.standard.bool(forKey: "sync.vehicle.redo")
                var end = SyncMark.get("vehicle.oldest") ?? today
                while end > start {
                    let begin = max(start, cal.startOfDay(for: end.addingTimeInterval(-Self.chunk + 86_400)))
                    var needed = redo
                    var d = begin
                    while d < end && !needed {
                        if let have = days[key(d)] { needed = !have.complete || have.minutes > 5 } else { needed = true }
                        d = cal.date(byAdding: .day, value: 1, to: d) ?? end
                    }
                    if needed { _ = try await read(t, vin, from: begin, to: end) }
                    end = begin
                    SyncMark.set("vehicle.oldest", end)
                    if needed { save() }
                }
                UserDefaults.standard.removeObject(forKey: "sync.vehicle.redo")
                SyncMark.set("vehicle.ok", Date())
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Up to ~2,500 readings per request.
    private static let chunk: TimeInterval = 5 * 60 * 2500

    /// Reads [from, to) at 5 minutes into the saved days; returns the time of the newest reading.
    private func read(_ t: TessieClient, _ vin: String, from: Date, to: Date) async throws -> Date? {
        // An hour either side, so the first and last slots have a reading to compare with.
        let states = try await t.history(vin, from: from.addingTimeInterval(-3600),
                                         to: min(Date(), to.addingTimeInterval(3600)), interval: 300)
        let samples = states.compactMap(VehicleSample.init).sorted { $0.t < $1.t }
        build(samples, from: from, to: to, minutes: 5)
        return samples.last { $0.t >= from && $0.t < to }?.t
    }

    /// Latest charge limit, from Tessie's cached state (doesn't wake the car); once every 10 minutes.
    private var limitRead: Date?
    private func readLimit(_ t: TessieClient, _ vin: String) async {
        if let r = limitRead, Date().timeIntervalSince(r) < 600 { return }
        guard let s = try? await t.state(vin) else { return }
        limitRead = Date()
        let cs = s["charge_state"] as? [String: Any]
        let v = (cs?["charge_limit_soc"] as? Double) ?? (cs?["charge_limit_soc"] as? Int).map(Double.init)
        if let v { limit = v; UserDefaults.standard.set(v, forKey: "car.limitLatest") }
    }

    /// Turns readings into days of slots. Energy that left the pack between two readings is spread over the time
    /// between them: driving if the car moved, else standby. Nothing is counted while it charges.
    private func build(_ s: [VehicleSample], from: Date, to: Date, minutes: Int) {
        guard !s.isEmpty else { return }
        let step = TimeInterval(minutes * 60)
        var built: [String: VehicleDay] = [:]
        func slot(_ t: Date) -> (String, Date, Int)? {
            guard t >= from, t < to else { return nil }
            let d = cal.startOfDay(for: t)
            return (key(d), d, min(1440 / minutes - 1, Int(t.timeIntervalSince(d) / step)))
        }
        // Battery %: the last reading in each slot.
        for x in s {
            guard let soc = x.soc, let sl = slot(x.t) else { continue }
            if built[sl.0] == nil { built[sl.0] = VehicleDay(minutes: minutes) }
            built[sl.0]!.soc[sl.2] = Float(soc)
        }
        // Capacity for packs that don't report energy_remaining: from any reading that has both.
        let cap = s.first { ($0.energy ?? 0) > 1 && ($0.soc ?? 0) > 5 }.map { $0.energy! / ($0.soc! / 100) } ?? 75
        func energy(_ x: VehicleSample) -> Double? { x.energy ?? x.soc.map { $0 / 100 * cap } }
        for (a, b) in zip(s, s.dropFirst()) {
            guard !a.charging, !b.charging, let ea = energy(a), let eb = energy(b) else { continue }
            let used = ea - eb
            let span = b.t.timeIntervalSince(a.t)
            guard used > 0.005, span > 0, span < 36 * 3600, used < 100 else { continue }
            let drove = a.moving || b.moving || ((b.odo ?? 0) - (a.odo ?? 0)) > 0.2
            // Spread across the slots it covers.
            var t0 = a.t
            while t0 < b.t {
                let d = cal.startOfDay(for: t0)
                let i = Int(t0.timeIntervalSince(d) / step)
                let slotEnd = d.addingTimeInterval(Double(i + 1) * step)
                let t1 = min(b.t, slotEnd)
                if let sl = slot(t0) {
                    if built[sl.0] == nil { built[sl.0] = VehicleDay(minutes: minutes) }
                    let part = Float(used * t1.timeIntervalSince(t0) / span)
                    if drove { built[sl.0]!.drive[sl.2] += part } else { built[sl.0]!.idle[sl.2] += part }
                }
                t0 = t1
            }
        }
        let today = cal.startOfDay(for: Date())
        let newest = s.last?.t ?? from
        var d = cal.startOfDay(for: from)
        while d < to {
            let k = key(d)
            guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
            // Finished: the day is over and either a later reading arrived or it is more than a day old.
            let done = d < today && (newest >= next || to >= next)
            if var day = built[k] {
                if from > d, let have = days[k] {   // read from part-way: keep the earlier slots
                    let n = min(day.count, Int(from.timeIntervalSince(d) / step))
                    for i in 0..<day.count {
                        let j = i * day.minutes / have.minutes
                        let share = Float(day.minutes) / Float(have.minutes)
                        if i < n { day.soc[i] = have.soc[j]; day.drive[i] = have.drive[j] * share; day.idle[i] = have.idle[j] * share }
                    }
                }
                day.complete = done
                // A finished finer day is never replaced by a coarser one.
                if let have = days[k], have.complete, have.minutes < minutes { } else { days[k] = day }
            } else if done, var have = days[k], !have.complete {
                have.complete = true
                days[k] = have
            }
            d = next
        }
    }
}

// MARK: - Charge Level graph (Tesla app: battery % in front of the charge limit, edge to edge)

struct ChargeLevelGraph: View {
    @ObservedObject var vehicle: VehicleHistory
    let period: ImpactPeriod
    var range: PeriodRange
    @Binding var offset: Int
    var stored = ""
    var firstDay: Date? = nil
    var link: PagerLink? = nil
    /// Part-way between two periods: midnight gets its label.
    var between = false
    var onHold: (Bool) -> Void = { _ in }
    /// The time being read, shared with the usage graph above: holding either graph sets it, and both show it.
    @Binding var selection: Date?
    @State private var folded = false
    @State private var holding = false

    private static let back = Color(red: 0.13, green: 0.36, blue: 0.24)        // the limit band
    private static let front = Color(red: 0.19, green: 0.62, blue: 0.39)       // battery % fill
    private static let line = Color(red: 0.29, green: 0.88, blue: 0.56)        // battery % edge

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Charge Level").font(.app(size: 14, weight: .semibold))
                if let t = selection {
                    // While a graph is held: the charge at that time and the latest limit, beside the title.
                    let soc = socAt(readTime(t), pts)
                    HStack(spacing: 6) {
                        Text(soc.map { "\(Int($0.rounded()))%" } ?? "–")
                            .font(.app(size: 14, weight: .semibold).monospacedDigit())
                            .foregroundStyle(soc == nil ? TeslaDark.rowLabel : Self.line)
                        Text("· Limit").font(.app(size: 12.5)).foregroundStyle(TeslaDark.rowLabel)
                        Text(vehicle.limit.map { "\(Int($0.rounded()))%" } ?? "–")
                            .font(.app(size: 14, weight: .semibold).monospacedDigit())
                    }
                    .padding(.leading, 6)
                }
                Spacer()
                Button { withAnimation(.easeInOut(duration: 0.3)) { folded.toggle() } } label: {
                    Image(systemName: "chevron.up").font(.system(size: 14, weight: .medium))
                        .rotationEffect(.degrees(folded ? 180 : 0))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            if !folded {
                PeriodPager(period: period, stored: stored, firstDay: firstDay, offset: $offset,
                            held: holding, link: link) { o, r in
                    page(o, r)
                }
                .frame(height: 142)
                .overlay(alignment: .top) {   // the scale stays put while the periods slide
                    VStack(alignment: .trailing) {
                        Text("100%").chartLabelGlow().padding(.top, 6)
                        Spacer()
                        Text("0").chartLabelGlow().padding(.bottom, 4)
                    }
                    .font(.app(size: 10.5, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .padding(.trailing, 6)
                    .frame(height: 112)
                    .padding(.top, 10)
                    .allowsHitTesting(false)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .clipped()
        .onChange(of: offset) { _, _ in endHold() }
    }

    /// One period's graph and time labels; only the one on screen shows the reading line.
    private func page(_ o: Int, _ r: PeriodRange) -> some View {
        var c = self
        c.range = r
        if o != offset { c._selection = .constant(nil) }
        return VStack(spacing: 0) {
            c.graph
                .frame(height: 112)
                .padding(.top, 10)
            c.labels.padding(.top, 6)
        }
    }

    private func endHold() {
        if holding { holding = false; selection = nil; onHold(false) }
    }

    /// Tap and hold (then move) reads the charge; swipes are left to the pager and the page.
    private func touched(_ x: CGFloat?, width: CGFloat) {
        guard let x else { endHold(); return }
        let f = min(max(x / max(width, 1), 0), 1)
        // Never past now: the line stops at today / the current time, as on the graph above.
        selection = min(range.start.addingTimeInterval(range.end.timeIntervalSince(range.start) * Double(f)),
                        Date().addingTimeInterval(-1))
        if !holding { holding = true; onHold(true) }
    }

    /// Bars (Week, Month, Year) read at the middle of the held day / month; Day at the time itself.
    private func readTime(_ t: Date) -> Date {
        let cal = Calendar.current
        switch period {
        case .day: return min(t, Date())
        case .year, .lifetime:
            let m = cal.dateInterval(of: .month, for: t) ?? DateInterval(start: t, duration: 0)
            return min(m.start.addingTimeInterval(m.duration / 2), Date())
        default: return min(cal.startOfDay(for: t).addingTimeInterval(12 * 3600), Date())
        }
    }

    /// Battery % at a time, as the curve draws it: carried from the first reading to the left edge and from the
    /// last to the right edge (to now on today); nothing past now.
    private func socAt(_ t: Date, _ p: [(Date, Double)]) -> Double? {
        guard let first = p.first, let last = p.last else { return nil }
        if range.end > Date() && t > Date() { return nil }
        if t <= first.0 { return first.1 }
        if t >= last.0 { return last.1 }
        guard let i = p.firstIndex(where: { $0.0 >= t }), i > 0 else { return last.1 }
        let a = p[i - 1], b = p[i]
        let span = b.0.timeIntervalSince(a.0)
        guard span > 0 else { return b.1 }
        return a.1 + (b.1 - a.1) * t.timeIntervalSince(a.0) / span
    }

    /// The reading line and a dot on the battery curve, at the time held on either graph.
    @ViewBuilder private func holdLayer(_ size: CGSize, _ p: [(Date, Double)]) -> some View {
        if let sel = selection {
            let t = readTime(sel)
            let span = max(range.end.timeIntervalSince(range.start), 1)
            let px = size.width * CGFloat(min(max(t.timeIntervalSince(range.start) / span, 0), 1))
            let soc = socAt(t, p)
            let top: CGFloat = 4
            let dotY = soc.map { top + (size.height - top) * (1 - CGFloat(min(max($0, 0), 100)) / 100) }
            ZStack(alignment: .topLeading) {
                Path { l in l.move(to: CGPoint(x: px, y: 0)); l.addLine(to: CGPoint(x: px, y: size.height)) }
                    .stroke(Color.white.opacity(0.85), lineWidth: 1)
                if let dotY {
                    Circle().fill(Self.line).frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .position(x: px, y: dotY)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    private var pts: [(Date, Double)] { vehicle.soc(from: range.start, to: range.end) }

    private var graph: some View {
        let p = pts
        let limit = vehicle.limit
        let t0 = range.start.timeIntervalSince1970
        let span = max(range.end.timeIntervalSince1970 - t0, 1)
        return Canvas { ctx, size in
            let w = size.width, h = size.height
            let top: CGFloat = 4           // room for the 100% line
            let plotH = h - top
            func y(_ pct: Double) -> CGFloat { top + plotH * (1 - CGFloat(min(max(pct, 0), 100)) / 100) }
            func x(_ d: Date) -> CGFloat { w * CGFloat((d.timeIntervalSince1970 - t0) / span) }
            // 100% line, faint.
            var hundred = Path(); hundred.move(to: CGPoint(x: 0, y: y(100))); hundred.addLine(to: CGPoint(x: w, y: y(100)))
            ctx.stroke(hundred, with: .color(Color.white.opacity(0.12)), style: StrokeStyle(lineWidth: 0.6, dash: [1.5, 3]))
            // Back: the charge limit, the whole width.
            if let limit {
                ctx.fill(Path(CGRect(x: 0, y: y(limit), width: w, height: h - y(limit))), with: .color(Self.back.opacity(0.55)))
            }
            // Dotted time lines (Day: 6 AM, 12 PM, 6 PM, and 12 AM, half on each of the two days that meet there).
            if period == .day {
                for hr in [0.0, 6, 12, 18, 24] {
                    let px = x(range.start.addingTimeInterval(hr * 3600))
                    var l = Path(); l.move(to: CGPoint(x: px, y: top)); l.addLine(to: CGPoint(x: px, y: h))
                    ctx.stroke(l, with: .color(Color.white.opacity(0.12)), style: StrokeStyle(lineWidth: 0.6, dash: [1.5, 4]))
                }
            }
            // Front: battery %, carried to the left edge from the first reading (and to the right on a past day).
            guard let first = p.first, let lastPt = p.last else { return }
            var curve: [CGPoint] = [CGPoint(x: 0, y: y(first.1))]
            curve += p.map { CGPoint(x: x($0.0), y: y($0.1)) }
            let endX = range.end <= Date() ? w : min(w, x(Date()))
            curve.append(CGPoint(x: endX, y: y(lastPt.1)))
            var edge = Path()
            edge.move(to: curve[0])
            for q in curve.dropFirst() { edge.addLine(to: q) }
            var fill = edge
            fill.addLine(to: CGPoint(x: endX, y: h)); fill.addLine(to: CGPoint(x: 0, y: h)); fill.closeSubpath()
            ctx.fill(fill, with: .linearGradient(Gradient(colors: [Self.front.opacity(0.85), Color.black.opacity(0)]),
                                                 startPoint: CGPoint(x: 0, y: y(100)), endPoint: CGPoint(x: 0, y: h)))
            ctx.stroke(edge, with: .color(Self.line), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            // Baseline dots: brighter at the labelled times.
            if period == .day {
                for hr in 0...24 {
                    let px = x(range.start.addingTimeInterval(Double(hr) * 3600))
                    let big = hr % 6 == 0
                    let r: CGFloat = big ? 1.6 : 1
                    ctx.fill(Path(ellipseIn: CGRect(x: px - r, y: h - r, width: r * 2, height: r * 2)),
                             with: .color(big ? .white : Color(white: 0.45)))
                }
            }
        }
        .overlay {
            GeometryReader { g in
                ZStack {
                    Color.clear.contentShape(Rectangle())
                        .holdToRead { touched($0, width: g.size.width) }
                    holdLayer(g.size, p)
                }
            }
        }
        .overlay {
            if p.isEmpty {
                Text(vehicle.loading ? "Reading the vehicle's history…" : (vehicle.message ?? "No battery data for this period"))
                    .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            }
        }
    }

    /// Day: 6 AM, 12 PM, 6 PM under their lines; longer periods: the first and last day.
    private var labels: some View {
        GeometryReader { g in
            let span = max(range.end.timeIntervalSince(range.start), 1)
            if period == .day {
                ForEach(between ? [0, 6, 12, 18, 24] : [6, 12, 18], id: \.self) { hr in
                    let d = range.start.addingTimeInterval(Double(hr) * 3600)
                    Text(EnergyChartView.hourLabel(d))
                        .font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
                        .fixedSize()
                        .position(x: g.size.width * CGFloat(d.timeIntervalSince(range.start) / span), y: 7)
                }
            } else {
                HStack {
                    Text(range.start.formatted(.dateTime.day().month(.abbreviated)))
                    Spacer()
                    Text(range.end.addingTimeInterval(-1).formatted(.dateTime.day().month(.abbreviated)))
                }
                .font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
                .padding(.horizontal, 20)
            }
        }
        .frame(height: 14)
        .clipped()   // 12 AM: each day draws its own half
    }
}
