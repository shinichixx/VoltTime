import SwiftUI
import Charts

// Build 254: one charge session, opened from Charge History.
// Home sessions: Used = what the Wall Connector's Tuya meter measured between the exact power-on and power-off
// (so preconditioning before or after the charge is left out); Added = battery % gained × usable capacity
// (Tessie's capacity, which includes the 4.5% buffer, × 95.5%); Efficiency = Added ÷ Used.
// Worked out once per session and kept for good in charges-history.json (and backups).

extension ChargeSession {
    /// Model 3 / Y: the car keeps 4.5% of the pack as a buffer.
    static let usableShare = 0.955
    var usableKWh: Double? { capacityKWh.map { $0 * Self.usableShare } }
    var socGain: Double? {
        guard let a = startSoc, let b = endSoc else { return nil }
        return b - a
    }
    var addedKWh: Double? {
        guard let g = socGain, g > 0, let u = usableKWh else { return nil }
        return g / 100 * u
    }
    /// Energy that went in at the plug: the Tuya meter at home, the Supercharger meter (Tesla), else Tessie's figure.
    var energyUsed: Double? { usedKWh ?? teslaKWh ?? tessieUsedKWh }
    var usedSource: String? {
        usedKWh != nil ? "Tuya meter" : teslaKWh != nil ? "Supercharger meter" : tessieUsedKWh != nil ? "Tessie" : nil
    }
    /// What was paid: Tesla's bill when read, else Tessie's cost.
    var paid: Double? { teslaCost ?? cost }
    /// Only for charges big enough that whole battery % steps don't swamp it.
    var efficiency: Double? {
        guard let a = addedKWh, let u = energyUsed, u >= 2, (socGain ?? 0) >= 5 else { return nil }
        return a / u
    }
    /// Energy from the wall: the Tuya meter where measured, else Tessie's figure.
    var wallKWh: Double { usedKWh ?? kWh }
    /// 5-minute average power, kW.
    var power: [Double] { powerCW.map { $0.map { Double($0) / 100 } } ?? (powerKW ?? []).map { Double($0) } }

    /// Keeps what was worked out before, unless the session has changed (it was still running).
    mutating func keep(_ old: ChargeSession) {
        if startSoc == nil { startSoc = old.startSoc }
        if endSoc == nil { endSoc = old.endSoc }
        if tessieUsedKWh == nil { tessieUsedKWh = old.tessieUsedKWh }
        if teslaKWh == nil && teslaCost == nil {
            teslaKWh = old.teslaKWh; teslaCost = old.teslaCost; teslaCurrency = old.teslaCurrency; teslaMinutes = old.teslaMinutes
        }
        guard abs(old.end - end) < 1 else { return }
        if usedKWh == nil {
            usedKWh = old.usedKWh; usedExact = old.usedExact
            onAt = old.onAt; offAt = old.offAt; powerKW = old.powerKW; powerCW = old.powerCW
        }
        if noReadings == nil { noReadings = old.noReadings }
        if curveVersion == nil {
            curveT = old.curveT; curveSoc = old.curveSoc; curveKW = old.curveKW; curveA = old.curveA
            curveTemp = old.curveTemp; tempMax = old.tempMax; curveVersion = old.curveVersion
        }
        if capacityKWh == nil { capacityKWh = old.capacityKWh }
    }
}

// MARK: - Measuring

extension ChargeLog {
    private static var measuring = false
    private static let step = 300.0          // power graph: 5-minute averages
    private static let haKeeps = 9.5 * 86400 // Home Assistant keeps 10 days of readings

    private struct Measured {
        var used: Double
        var exact: Bool
        var on: Double
        var off: Double
        var power: [Int]
    }

    /// Home sessions not worked out yet, and Tessie's capacity readings (once a day, only what's new).
    func measure(energy: EnergyStore, capacityNow: Double?) async {
        guard !Self.measuring else { return }
        Self.measuring = true
        defer { Self.measuring = false }
        let now = Date().timeIntervalSince1970
        var capacity = saved.capacity ?? [:]
        let before = capacity

        if !(SyncMark.get("capacity").map(Calendar.current.isDateInToday) ?? false),
           let t = TessieClient.configured(),
           let vin = UserDefaults.standard.string(forKey: TessieClient.vinKey), !vin.isEmpty {
            let from = SyncMark.get("capacity")?.addingTimeInterval(-2 * 86400)
                ?? (firstRecord ?? Date()).addingTimeInterval(-30 * 86400)
            if let list = try? await t.capacityHistory(vin, from: from, to: Date()) {
                for (ts, c) in list { capacity[String(Int(ts))] = c }
                SyncMark.set("capacity", Date())
            }
        }
        let readings = capacity.compactMap { k, v in Double(k).map { ($0, v) } }
        func nearest(_ t: Double) -> Double? { readings.min { abs($0.0 - t) < abs($1.0 - t) }?.1 }

        var ha = HAClient.configured()   // nil once it fails: the rest wait for the next visit, not a timeout each
        var changed = await superchargerBills()
        let billed = Dictionary(changed.map { ($0.start, $0) }, uniquingKeysWith: { _, b in b })
        let todo = saved.sessions.map { billed[$0.start] ?? $0 }.filter { s in
            let home = HomePlace.isHome(s) == true
            return s.end > s.start && s.end < now - 180
                && (s.capacityKWh == nil || (home && ((s.usedKWh == nil && s.noReadings != true) || s.powerKW != nil)))
        }
        for var s in todo {
            var dirty = billed[s.start] != nil
            if s.capacityKWh == nil, let c = nearest(s.end) ?? capacityNow { s.capacityKWh = c; dirty = true }
            guard HomePlace.isHome(s) == true else {
                if dirty { changed.removeAll { $0.start == s.start }; changed.append(s) }
                continue
            }
            if let old = s.powerKW {   // build 254's power graph: to 10 W steps
                s.powerCW = old.map { Int((Double($0) * 100).rounded()) }
                s.powerKW = nil
                dirty = true
            }
            if s.usedKWh == nil && s.noReadings != true {
                var m: Measured?
                if now - s.start < Self.haKeeps, let client = ha {
                    do {
                        m = try await Self.fromPower(client, s)
                        if m == nil, now - s.start < 8 * 86400 { s.noReadings = true; dirty = true }
                    } catch {
                        ha = nil
                    }
                }
                if m == nil, now - s.start > 8 * 86400 { m = Self.fromEnergy(energy, s) }
                if let m {
                    s.usedKWh = m.used; s.usedExact = m.exact
                    s.onAt = m.on; s.offAt = m.off; s.powerCW = m.power
                    s.noReadings = nil
                    dirty = true
                }
            }
            if dirty { changed.removeAll { $0.start == s.start }; changed.append(s) }
        }
        if !changed.isEmpty || capacity != before { store(changed, capacity: capacity) }
    }

    /// Tesla's Supercharger records (Fleet API, when signed in), matched to Tessie's sessions by start time.
    /// Read from the last successful read (all of Tessie's history the first time), at most once an hour.
    private func superchargerBills() async -> [ChargeSession] {
        guard TeslaFleet.signedIn, let vin = UserDefaults.standard.string(forKey: TessieClient.vinKey), !vin.isEmpty else { return [] }
        let open = saved.sessions.filter { $0.supercharger && $0.teslaKWh == nil && $0.teslaCost == nil }
        guard !open.isEmpty, !(SyncMark.get("fleet").map { Date().timeIntervalSince($0) < 3600 } ?? false) else { return [] }
        let from = SyncMark.get("fleet")?.addingTimeInterval(-3 * 86400)
            ?? Date(timeIntervalSince1970: (open.map(\.start).min() ?? Date().timeIntervalSince1970) - 86400)
        guard let list = try? await TeslaFleetAuth.shared.history(vin: vin, from: from, to: Date()) else { return [] }
        SyncMark.set("fleet", Date())
        var out: [ChargeSession] = []
        for var s in open {
            guard let f = list.min(by: { abs($0.start.timeIntervalSince1970 - s.start) < abs($1.start.timeIntervalSince1970 - s.start) }),
                  abs(f.start.timeIntervalSince1970 - s.start) < 20 * 60 else { continue }
            s.teslaKWh = f.kWh; s.teslaCost = f.cost; s.teslaCurrency = f.currency; s.teslaMinutes = f.minutes
            out.append(s)
        }
        return out
    }

    /// A session's charge curve from Tessie's states every 30 s: battery %, charger power, current and the
    /// hottest module (once per session; kept for good).
    func readCurve(_ start: Double) async {
        guard let s = saved.sessions.first(where: { $0.start == start }), (s.curveVersion ?? 0) < 2,
              s.end > s.start, s.end < Date().timeIntervalSince1970 - 180,
              let t = TessieClient.configured(), let vin = UserDefaults.standard.string(forKey: TessieClient.vinKey), !vin.isEmpty,
              let rows = try? await t.history(vin, from: Date(timeIntervalSince1970: s.start - 60),
                                              to: Date(timeIntervalSince1970: s.end + 60), interval: 30) else { return }
        func num(_ r: [String: Any], _ k: String) -> Double? { (r[k] as? NSNumber)?.doubleValue ?? (r[k] as? String).flatMap(Double.init) }
        var ts: [Int] = [], soc: [Int] = [], kw: [Int] = [], amps: [Int] = [], temp: [Int] = []
        for r in rows {
            guard var at = num(r, "timestamp") else { continue }
            if at > 1e12 { at /= 1000 }
            guard at >= s.start - 30, at <= s.end + 30, let b = num(r, "battery_level") else { continue }
            ts.append(Int((at - s.start).rounded()))
            soc.append(Int((b * 10).rounded()))
            kw.append(Int(((num(r, "charger_power") ?? 0) * 10).rounded()))
            amps.append(Int((num(r, "charger_actual_current") ?? 0).rounded()))
            temp.append(num(r, "module_temp_max").map { Int(($0 * 10).rounded()) } ?? Int.min)
        }
        let order = ts.indices.sorted { ts[$0] < ts[$1] }
        var m = s
        m.curveT = order.map { ts[$0] }
        m.curveSoc = order.map { soc[$0] }
        m.curveKW = order.map { kw[$0] }
        m.curveA = order.map { amps[$0] }
        let known = order.map { temp[$0] }
        m.curveTemp = known.contains(Int.min) && known.allSatisfy({ $0 == Int.min }) ? nil : known.map { $0 == Int.min ? -9999 : $0 }
        m.tempMax = known.filter { $0 != Int.min }.max().map { Double($0) / 10 }
        m.curveVersion = 2
        if ts.isEmpty { m.curveT = nil; m.curveSoc = nil; m.curveKW = nil; m.curveA = nil; m.curveTemp = nil }
        store([m], capacity: nil)
    }

    /// The Tuya meter's power readings: each holds until the next. Power-on is the rise nearest Tessie's start,
    /// power-off the fall nearest its end (within 3 minutes; Tessie's times otherwise).
    private static func fromPower(_ ha: HAClient, _ s: ChargeSession) async throws -> Measured? {
        let a = Date(timeIntervalSince1970: s.start - 300), b = Date(timeIntervalSince1970: s.end + 300)
        let h = try await ha.history([Entity.carPower], since: a, until: b, allChanges: true, timeout: 15)
        var pts = (h[Entity.carPower] ?? []).map { ($0.0.timeIntervalSince1970, max($0.1, 0)) }.sorted { $0.0 < $1.0 }
        guard pts.count >= 2 else { return nil }
        if (pts.map(\.1).max() ?? 0) > 100 { pts = pts.map { ($0.0, $0.1 / 1000) } }   // W -> kW
        let drawing = 0.2   // kW
        var rises: [Double] = [], falls: [Double] = []
        for i in 1..<pts.count {
            let was = pts[i - 1].1 > drawing, now = pts[i].1 > drawing
            if !was && now { rises.append(pts[i].0) }
            if was && !now { falls.append(pts[i].0) }
        }
        func closest(_ list: [Double], to t: Double) -> Double? {
            list.filter { abs($0 - t) <= 180 }.min { abs($0 - t) < abs($1 - t) }
        }
        let t0 = closest(rises, to: s.start) ?? s.start
        let t1 = closest(falls, to: s.end) ?? s.end
        guard t1 > t0 else { return nil }
        var bins = [Double](repeating: 0, count: max(1, Int(ceil((t1 - t0) / step))))
        var kwh = 0.0
        for i in pts.indices {
            let from = max(pts[i].0, t0)
            let to = min(i + 1 < pts.count ? pts[i + 1].0 : b.timeIntervalSince1970, t1)
            guard to > from else { continue }
            kwh += pts[i].1 * (to - from) / 3600
            add(&bins, t0, from, to, kw: pts[i].1)
        }
        guard kwh > 0.1 || s.kWh < 0.5 else { return nil }   // no readings while it charged
        return Measured(used: kwh, exact: true, on: t0, off: t1, power: average(bins, t0, t1))
    }

    /// Older than Home Assistant keeps: the saved 5-minute (or hourly) car energy, slots cut by the session
    /// counted in proportion.
    private static func fromEnergy(_ energy: EnergyStore, _ s: ChargeSession) -> Measured? {
        let cal = Calendar.current
        var bins = [Double](repeating: 0, count: max(1, Int(ceil((s.end - s.start) / step))))
        var kwh = 0.0
        var d = cal.startOfDay(for: Date(timeIntervalSince1970: s.start))
        while d.timeIntervalSince1970 < s.end {
            guard let next = cal.date(byAdding: .day, value: 1, to: d), let c = energy.curve(d) else { return nil }
            let len = Double(c.minutes * 60)
            for i in 0..<c.count {
                let s0 = d.timeIntervalSince1970 + Double(i) * len
                let from = max(s.start, s0), to = min(s.end, s0 + len)
                guard to > from else { continue }
                let kw = Double(c.car[i]) / (len / 3600)
                kwh += kw * (to - from) / 3600
                add(&bins, s.start, from, to, kw: kw)
            }
            d = next
        }
        guard kwh > 0.1 else { return nil }
        return Measured(used: kwh, exact: false, on: s.start, off: s.end, power: average(bins, s.start, s.end))
    }

    /// Adds `kw` held from `from` to `to` into 5-minute bins (kWh) starting at `t0`.
    private static func add(_ bins: inout [Double], _ t0: Double, _ from: Double, _ to: Double, kw: Double) {
        var x = from
        while x < to {
            let i = min(max(Int((x - t0) / step), 0), bins.count - 1)
            let edge = i == bins.count - 1 ? to : min(to, t0 + Double(i + 1) * step)
            guard edge > x else { break }
            bins[i] += kw * (edge - x) / 3600
            x = edge
        }
    }

    /// Average power per bin, in 10 W steps (kW × 100).
    private static func average(_ bins: [Double], _ t0: Double, _ t1: Double) -> [Int] {
        bins.enumerated().map { i, e in
            let len = min(step, t1 - (t0 + Double(i) * step))
            return len > 1 ? Int((e / (len / 3600) * 100).rounded()) : 0
        }
    }
}

// MARK: - Page

struct ChargeSessionPage: View {
    let start: Double
    @ObservedObject var energy: EnergyStore
    @ObservedObject var car: CarModel
    @ObservedObject private var log = ChargeLog.shared
    @AppStorage(Tariff.revKey) private var tariffRev = 0
    @State private var showInfo = false
    @State private var hold: Date?

    private static let green = TeslaApp.green
    private static let orange = Color(red: 1, green: 159 / 255, blue: 10 / 255)
    private static let tile = Color(white: 0.15)

    var body: some View {
        let _ = tariffRev
        let s = log.saved.sessions.first { $0.start == start }
        ScrollView {
            if let s { content(s) } else {
                Text("This session is no longer in the history.").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 40)
            }
        }
        .teslaPage(s.map(HomePlace.name) ?? "Charge", subtitle: s.map(subtitle), tesla: true)
        .task {
            await log.readCurve(start)
            await log.measure(energy: energy, capacityNow: car.health.capacityKWh)
        }
        .infoSheet($showInfo, title: "How energy is measured", text: s.map(explanation) ?? "")
    }

    // MARK: Pieces

    @ViewBuilder private func content(_ s: ChargeSession) -> some View {
        let home = HomePlace.isHome(s) == true
        let cost = sessionCost(s, home: home)
        let kWh = home ? s.wallKWh : s.teslaKWh ?? s.kWh
        let what = home ? "from the wall" : s.teslaKWh != nil ? "delivered" : "added"
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 6) {
                Text(cost.map(Self.rm) ?? (s.supercharger ? "Free" : "–")).font(.app(size: 34, weight: .semibold))
                Text("\(Num.one(kWh)) kWh \(what)" + (cost.map { kWh > 0.05 ? " · \(Self.rm($0 / kWh))/kWh" : "" } ?? ""))
                    .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 18)

            grid {
                stat(Self.battery(s.startSoc, green: true), "START · \(Self.clock(s.start))", s.startSoc.map { "\(Int($0))%" } ?? "–")
                stat(Self.battery(s.endSoc, green: true), "END · \(Self.clock(s.end))", s.endSoc.map { "\(Int($0))%" } ?? "–")
                stat(Self.icon("clock"), s.supercharger ? "CHARGING" : "DURATION", "\(s.minutes / 60) hr \(s.minutes % 60) min")
                if s.supercharger {
                    stat(Self.icon("powerplug"), "SESSION", s.teslaMinutes.map { "\($0) min" } ?? "–")
                }
            }
            .padding(.top, 26)

            if home || s.energyUsed != nil || s.addedKWh != nil { energySection(s, home: home) }
            chargeCurve(s)
        }
        .padding(.bottom, 34)
    }

    @ViewBuilder private func energySection(_ s: ChargeSession, home: Bool) -> some View {
        HStack(spacing: 8) {
            Text("Energy").font(.app(size: 17, weight: .semibold))
            Button { showInfo = true } label: {
                Image(systemName: "info.circle").font(.system(size: 15)).foregroundStyle(TeslaDark.rowLabel)
                    .contentShape(Rectangle().inset(by: -12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("How energy is measured")
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        let loss = s.addedKWh.flatMap { a in s.energyUsed.map { max($0 - a, 0) } }
        grid {
            stat(Self.icon("ev.charger"), "USED" + (s.usedSource.map { " · " + Self.short($0) } ?? ""),
                 s.energyUsed.map { "\(Num.one($0)) kWh" } ?? (!home ? "–" : s.noReadings == true ? "No meter data" : "Measuring…"))
            stat(Self.battery(60, green: false), "ADDED", s.addedKWh.map { "\(Num.one($0)) kWh" } ?? "–")
            stat(Self.icon("leaf", Self.green), "EFFICIENCY", s.efficiency.map { "\(Int(($0 * 100).rounded()))%" } ?? "–",
                 color: s.efficiency == nil ? .white : Self.green)
            stat(Self.icon("drop", Self.orange), "LOSS", s.efficiency != nil ? loss.map { "\(Num.one($0)) kWh" } ?? "–" : "–")
        }
        .padding(.top, 16)
        if let e = s.efficiency, let a = s.addedKWh, let l = loss {
            VStack(spacing: 7) {
                GeometryReader { g in
                    HStack(spacing: 0) {
                        Self.green.frame(width: g.size.width * min(max(e, 0), 1))
                        Self.orange
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 6)
                HStack {
                    Text("Into battery \(Num.one(a)) kWh")
                    Spacer()
                    Text("Loss \(Num.one(l)) kWh")
                }
                .font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
        }
    }

    private func grid<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 18) { c() }
            .padding(.horizontal, 24)
    }

    private func stat(_ icon: AnyView, _ label: String, _ value: String, color: Color = .white) -> some View {
        HStack(spacing: 12) {
            Circle().fill(Self.tile).frame(width: 46, height: 46).overlay(icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.app(size: 10.5, weight: .medium)).kerning(0.8).foregroundStyle(TeslaDark.rowLabel)
                Text(value).font(.app(size: 15.5, weight: .semibold)).foregroundStyle(color)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    // MARK: Figures

    private func sessionCost(_ s: ChargeSession, home: Bool) -> Double? {
        if home {
            let r = PeriodRange.make(.month, offset: monthOffset(s.date), firstDay: nil)
            return ChargeCost.make(r, energy: energy, log: log).homeCost(s)
        }
        if let v = s.paid, v > 0 { return v }
        return nil
    }

    private func monthOffset(_ d: Date) -> Int {
        let c = Calendar.current
        let a = c.dateComponents([.year, .month], from: d), b = c.dateComponents([.year, .month], from: Date())
        return ((a.year ?? 0) - (b.year ?? 0)) * 12 + (a.month ?? 0) - (b.month ?? 0)
    }

    private func subtitle(_ s: ChargeSession) -> String {
        let day = s.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
        if HomePlace.isHome(s) == true { return day + " · Wall Connector" }
        if s.supercharger { return day + " · Supercharger" }
        return day
    }

    private func explanation(_ s: ChargeSession) -> String {
        var used = "USED\nFrom the Tuya meter at the Wall Connector"
        if HomePlace.isHome(s) != true {
            if s.teslaKWh != nil {
                used = "USED\nThe Supercharger's own meter: Energy Delivered in the Tesla app, read from Tesla (Fleet API)."
            } else {
                used = "USED\nTessie's figure, worked out from the power the vehicle reported while it charged (not a meter)."
                if s.supercharger { used += " Sign in under Menu › Connection › Tesla for the Supercharger meter's figure." }
            }
        } else if s.usedExact == false {
            used += ", from its 5-minute / hourly energy between \(Self.clock(s.start)) and \(Self.clock(s.end)) (Home Assistant no longer had the second-by-second readings)."
        } else if let on = s.onAt, let off = s.offAt {
            used += ", counted only between \(Self.clock(on, seconds: true)) and \(Self.clock(off, seconds: true)), when it switched on and off, so preconditioning outside the charge is left out."
        } else {
            used += ", counted only while the vehicle charged."
        }
        var added = "ADDED\n"
        if let g = s.socGain, let u = s.usableKWh, let c = s.capacityKWh {
            added += "\(Int(g))% × \(Num.one(u)) kWh usable. Usable = Tessie capacity \(String(format: "%.2f", c)) kWh × 95.5% (the vehicle keeps 4.5% as a buffer)."
        } else {
            added += "Battery % gained × usable capacity (Tessie capacity × 95.5%)."
        }
        var eff = "EFFICIENCY\nAdded ÷ Used. The rest is lost as heat in the charger and battery."
        if s.efficiency == nil { eff += " Shown for charges of at least 5% and 2 kWh: smaller ones are too coarse in whole battery %." }
        return [used, added, eff].joined(separator: "\n\n")
    }

    // MARK: Charge Curve (Tessie's states): battery %, kW (DC) or A (home and AC), hottest module

    private struct CurvePoint {
        let t: Date
        let soc: Double
        let main: Double      // kW on DC, A otherwise
        let temp: Double?
    }

    /// DC: a Supercharger, or power above what AC can give.
    private func isDC(_ s: ChargeSession) -> Bool { s.supercharger || (s.curveKW?.max() ?? 0) > 220 }

    private func points(_ s: ChargeSession) -> [CurvePoint] {
        guard let t = s.curveT, let soc = s.curveSoc, soc.count == t.count else { return [] }
        let dc = isDC(s)
        let main = (dc ? s.curveKW?.map { Double($0) / 10 } : s.curveA?.map(Double.init)) ?? []
        let temp = s.curveTemp ?? []
        return t.indices.map { i in
            CurvePoint(t: Date(timeIntervalSince1970: s.start + Double(t[i])), soc: Double(soc[i]) / 10,
                       main: i < main.count ? main[i] : 0,
                       temp: i < temp.count && temp[i] > -9000 ? Double(temp[i]) / 10 : nil)
        }
    }

    @ViewBuilder private func chargeCurve(_ s: ChargeSession) -> some View {
        let pts = points(s)
        let dc = isDC(s), unit = dc ? "kW" : "A"
        let peak = pts.max { $0.main < $1.main }
        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.top, 30)
        Text("Charge Curve").font(.app(size: 17, weight: .semibold)).padding(.horizontal, 24).padding(.top, 22)
        if pts.count < 2 {
            Text(s.curveVersion == 2 ? "No readings from Tessie for this session." : "Reading from Tessie…")
                .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).padding(.horizontal, 24).padding(.top, 12)
        } else {
            grid {
                stat(Self.icon("bolt", EnergyColor.vehicle), dc ? "PEAK POWER" + (peak.map { " · \(Int($0.soc))%" } ?? "") : "PEAK AMPS",
                     peak.map { "\(Int($0.main.rounded())) \(unit)" } ?? "–")
                stat(Self.icon("thermometer.high", Self.orange), "PEAK TEMP", s.tempMax.map { "\(Num.one($0)) °C" } ?? "–")
            }
            .padding(.top, 16)
            curveChart(s, pts, dc: dc)
        }
    }

    @ViewBuilder private func curveChart(_ s: ChargeSession, _ pts: [CurvePoint], dc: Bool) -> some View {
        let unit = dc ? "kW" : "A"
        let top = Self.niceTop(pts.map(\.main).max() ?? 0, dc: dc)
        let temps = pts.compactMap(\.temp)
        let lo = ((temps.min() ?? 20) - 5).rounded(.down), hi = ((temps.max() ?? 40) + 5).rounded(.up)
        let y: (Double) -> Double = { $0 / top * 100 }
        let yt: (Double) -> Double = { ($0 - lo) / max(hi - lo, 1) * 100 }
        let a = pts.first!.t, b = pts.last!.t
        let near = hold.flatMap { h in pts.min { abs($0.t.timeIntervalSince(h)) < abs($1.t.timeIntervalSince(h)) } }
        // Charge level and temperature come in whole steps (1 %, 1 °C): drawn as a smooth ramp through the middle
        // of each step. Amps at home are set in real steps, so they stay stepped; DC kW is averaged and smoothed.
        let socLine = Self.levels(pts.map { ($0.t, $0.soc) })
        let tempLine = Self.levels(pts.compactMap { p in p.temp.map { (p.t, $0) } })
        let mainLine: [(Date, Double)] = dc ? Self.average(pts.map { ($0.t, $0.main) }) : pts.map { ($0.t, $0.main) }
        HStack {
            if let n = near {
                Text(Self.clock(n.t.timeIntervalSince1970)).foregroundStyle(TeslaDark.rowLabel)
                Spacer()
                Text("\(Int(n.soc))% · \(Int(n.main.rounded())) \(unit)" + (n.temp.map { " · \(Num.one($0)) °C" } ?? ""))
            }
        }
        .font(.app(size: 12.5, weight: .semibold))
        .frame(height: 18)
        .padding(.horizontal, 24)
        .padding(.top, 20)
        Chart {
            ForEach(Array(socLine.enumerated()), id: \.offset) { _, p in
                AreaMark(x: .value("Time", p.0), yStart: .value("Lo", 0), yEnd: .value("SoC", p.1), series: .value("S", "soc"))
                    .foregroundStyle(LinearGradient(colors: [Self.green.opacity(0.35), Self.green.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", p.0), y: .value("SoC", p.1), series: .value("S", "soc"))
                    .foregroundStyle(Self.green).lineStyle(StrokeStyle(lineWidth: 2.2))
                    .interpolationMethod(.monotone)
            }
            ForEach(Array(mainLine.enumerated()), id: \.offset) { _, p in
                AreaMark(x: .value("Time", p.0), yStart: .value("Lo", 0), yEnd: .value("Main", y(p.1)), series: .value("S", "main"))
                    .foregroundStyle(LinearGradient(colors: [EnergyColor.vehicle.opacity(0.28), EnergyColor.vehicle.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(dc ? .monotone : .stepEnd)
                LineMark(x: .value("Time", p.0), y: .value("Main", y(p.1)), series: .value("S", "main"))
                    .foregroundStyle(EnergyColor.vehicle).lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(dc ? .monotone : .stepEnd)
            }
            ForEach(Array(tempLine.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Time", p.0), y: .value("Temp", yt(p.1)), series: .value("S", "temp"))
                    .foregroundStyle(Self.orange).lineStyle(StrokeStyle(lineWidth: 1.8, dash: [4, 3]))
                    .interpolationMethod(.monotone)
            }
            if let n = near {
                RuleMark(x: .value("Hold", n.t)).foregroundStyle(.white).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Hold", n.t), y: .value("SoC", n.soc)).foregroundStyle(Self.green).symbolSize(45)
                PointMark(x: .value("Hold", n.t), y: .value("Main", y(n.main))).foregroundStyle(EnergyColor.vehicle).symbolSize(45)
                if let t = n.temp {
                    PointMark(x: .value("Hold", n.t), y: .value("Temp", yt(t))).foregroundStyle(Self.orange).symbolSize(45)
                }
            }
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: a...max(b, a.addingTimeInterval(60)))
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 50, 100]) { v in
                AxisGridLine().foregroundStyle(Color(white: 0.18))
                AxisValueLabel {
                    Text("\(Int((v.as(Double.self) ?? 0) / 100 * top)) \(unit)").font(.app(size: 10.5)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: [a, b]) { v in
                AxisValueLabel(anchor: v.index == 0 ? .topLeading : .topTrailing) {
                    Text(v.as(Date.self).map { Self.clock($0.timeIntervalSince1970) } ?? "")
                        .font(.app(size: 10.5)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { g in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(LongPressGesture(minimumDuration: 0.2).sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { v in
                            guard case .second(true, let drag?) = v, let frame = proxy.plotFrame else { return }
                            let x = drag.location.x - g[frame].origin.x
                            if let d: Date = proxy.value(atX: x) { hold = min(max(d, a), b) }
                        }
                        .onEnded { _ in hold = nil })
            }
        }
        .frame(height: 190)
        .padding(.horizontal, 24)
        .padding(.top, 4)
        let socs = pts.map(\.soc)
        HStack(spacing: 14) {
            legend(Self.green, "Charge level \(Int(socs.first ?? 0)) → \(Int(socs.max() ?? 0))%")
            legend(EnergyColor.vehicle, dc ? "Power" : "Amps")
        }
        .padding(.horizontal, 24).padding(.top, 10)
        if let tlo = temps.min(), let thi = temps.max() {
            legend(Self.orange, "Max temp \(Int(tlo.rounded())) → \(Int(thi.rounded())) °C", dashed: true)
                .padding(.horizontal, 24).padding(.top, 6)
        }
    }

    private func legend(_ c: Color, _ text: String, dashed: Bool = false) -> some View {
        HStack(spacing: 5) {
            if dashed {
                HStack(spacing: 2) { ForEach(0..<2, id: \.self) { _ in Capsule().fill(c).frame(width: 5, height: 3) } }
            } else {
                Capsule().fill(c).frame(width: 12, height: 3)
            }
            Text(text)
        }
        .font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
    }

    /// A whole-number reading as a ramp: one point in the middle of each level, plus the first and last reading.
    private static func levels(_ v: [(Date, Double)]) -> [(Date, Double)] {
        guard v.count > 2 else { return v }
        var out = [v[0]]
        var i = 0
        while i < v.count {
            var j = i
            while j + 1 < v.count && v[j + 1].1 == v[i].1 { j += 1 }
            if i > 0 && j < v.count - 1 {
                out.append((v[i].0.addingTimeInterval(v[j].0.timeIntervalSince(v[i].0) / 2), v[i].1))
            }
            i = j + 1
        }
        out.append(v[v.count - 1])
        return out
    }

    /// Centred moving average over `window` readings (7 × 30 s ≈ 3 minutes).
    private static func average(_ v: [(Date, Double)], window: Int = 7) -> [(Date, Double)] {
        let h = window / 2
        return v.indices.map { i in
            let part = v[max(0, i - h)...min(v.count - 1, i + h)]
            return (v[i].0, part.reduce(0) { $0 + $1.1 } / Double(part.count))
        }
    }

    /// Axis top: kW in steps of 50 (at least 100), A in steps of 10 (at least 40).
    private static func niceTop(_ v: Double, dc: Bool) -> Double {
        let step = dc ? 50.0 : 10.0
        return max(dc ? 100 : 40, (v / step).rounded(.up) * step + (v.truncatingRemainder(dividingBy: step) == 0 ? step : 0))
    }

    private static func short(_ source: String) -> String {
        switch source {
        case "Tuya meter": return "TUYA"
        case "Supercharger meter": return "TESLA"
        default: return source.uppercased()
        }
    }

    // MARK: Formatting

    private static func rm(_ v: Double) -> String { "RM " + v.formatted(.number.locale(Num.en).precision(.fractionLength(2))) }

    private static func clock(_ t: Double, seconds: Bool = false) -> String {
        SharedFormat.date(seconds ? "HH:mm:ss" : "HH:mm", locale: "en_US_POSIX").string(from: Date(timeIntervalSince1970: t))
    }

    private static func icon(_ name: String, _ color: Color = .white) -> AnyView {
        AnyView(Image(systemName: name).font(.system(size: 19, weight: .regular)).foregroundStyle(color))
    }

    private static func battery(_ soc: Double?, green: Bool) -> AnyView {
        let level = soc ?? 50
        let name = level >= 88 ? "battery.100" : level >= 63 ? "battery.75" : level >= 38 ? "battery.50" : level >= 13 ? "battery.25" : "battery.0"
        return icon(name, green ? Self.green : .white)
    }
}
