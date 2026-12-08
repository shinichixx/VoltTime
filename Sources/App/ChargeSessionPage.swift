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
        if curveRead == nil {
            curveSoc = old.curveSoc; curveKW = old.curveKW; tempAvg = old.tempAvg; tempMax = old.tempMax; curveRead = old.curveRead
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

    /// A public session's power curve and pack temperature from Tessie's states (once; kept for good).
    func readCurve(_ start: Double) async {
        guard let s = saved.sessions.first(where: { $0.start == start }), s.curveRead != true, HomePlace.isHome(s) != true,
              s.end > s.start, s.end < Date().timeIntervalSince1970 - 180,
              let t = TessieClient.configured(), let vin = UserDefaults.standard.string(forKey: TessieClient.vinKey), !vin.isEmpty,
              let rows = try? await t.history(vin, from: Date(timeIntervalSince1970: s.start - 60),
                                              to: Date(timeIntervalSince1970: s.end + 60), interval: 30) else { return }
        func num(_ r: [String: Any], _ k: String) -> Double? { (r[k] as? NSNumber)?.doubleValue ?? (r[k] as? String).flatMap(Double.init) }
        var soc: [Int] = [], kw: [Int] = [], temps: [Double] = [], hottest: Double?
        for r in rows.sorted(by: { (num($0, "timestamp") ?? 0) < (num($1, "timestamp") ?? 0) }) {
            guard let p = num(r, "charger_power"), p > 0.5, let b = num(r, "battery_level") else { continue }
            soc.append(Int((b * 10).rounded())); kw.append(Int((p * 10).rounded()))
            if let lo = num(r, "module_temp_min"), let hi = num(r, "module_temp_max") { temps.append((lo + hi) / 2) }
            if let hi = num(r, "module_temp_max") { hottest = max(hottest ?? hi, hi) }
        }
        var m = s
        m.curveSoc = soc.isEmpty ? nil : soc
        m.curveKW = kw.isEmpty ? nil : kw
        m.tempAvg = temps.isEmpty ? nil : temps.reduce(0, +) / Double(temps.count)
        m.tempMax = hottest
        m.curveRead = true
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
    @ObservedObject private var vehicle = VehicleHistory.shared
    @AppStorage(Tariff.revKey) private var tariffRev = 0
    @State private var showInfo = false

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
            await vehicle.sync()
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
                stat(Self.icon("clock"), "DURATION", "\(s.minutes / 60) hr \(s.minutes % 60) min")
                stat(Self.icon("bolt"), "AVG POWER", avgPower(s, home: home).map { "\(Num.one($0)) kW" } ?? "–")
            }
            .padding(.top, 26)

            if home || s.energyUsed != nil || s.addedKWh != nil { energySection(s, home: home) }
            if !home { powerCurve(s) }
            chargeLevel(s)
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

    @ViewBuilder private func chargeLevel(_ s: ChargeSession) -> some View {
        let a = Date(timeIntervalSince1970: s.start), b = Date(timeIntervalSince1970: max(s.end, s.start + 60))
        let saved = vehicle.soc(from: a.addingTimeInterval(-150), to: b.addingTimeInterval(150))
        let soc: [(Date, Double)] = saved.count >= 2 ? saved
            : [s.startSoc.map { (a, $0) }, s.endSoc.map { (b, $0) }].compactMap { $0 }
        let t0 = s.onAt ?? s.start
        let power = s.power.enumerated().map { (Date(timeIntervalSince1970: t0 + Double($0.offset) * 300 + 150), $0.element) }
        let top = max(8, power.map(\.1).max() ?? 0)
        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.top, 30)
        Text("Charge Level").font(.app(size: 17, weight: .semibold)).padding(.horizontal, 24).padding(.top, 22)
        if soc.isEmpty {
            Text("No battery readings for this session.").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                .padding(.horizontal, 24).padding(.top, 12)
        } else {
            Chart {
                if let limit = s.endSoc {
                    RuleMark(y: .value("Limit", limit)).foregroundStyle(Self.green.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 3))
                }
                ForEach(power, id: \.0) { p in
                    AreaMark(x: .value("Time", p.0), yStart: .value("Lo", 0), yEnd: .value("Power", p.1 / top * 55), series: .value("S", "power"))
                        .foregroundStyle(LinearGradient(colors: [EnergyColor.grid.opacity(0.3), EnergyColor.grid.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.stepCenter)
                    LineMark(x: .value("Time", p.0), y: .value("Power", p.1 / top * 55), series: .value("S", "power"))
                        .foregroundStyle(EnergyColor.grid)
                        .lineStyle(StrokeStyle(lineWidth: 1.3, dash: [3, 3]))
                        .interpolationMethod(.stepCenter)
                }
                ForEach(soc, id: \.0) { p in
                    AreaMark(x: .value("Time", p.0), yStart: .value("Lo", 0), yEnd: .value("SoC", p.1), series: .value("S", "soc"))
                        .foregroundStyle(LinearGradient(colors: [Self.green.opacity(0.45), Self.green.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", p.0), y: .value("SoC", p.1), series: .value("S", "soc"))
                        .foregroundStyle(Self.green)
                        .lineStyle(StrokeStyle(lineWidth: 2.2))
                }
            }
            .chartYScale(domain: 0...100)
            .chartXScale(domain: a...b)
            .chartYAxis {
                AxisMarks(position: .trailing, values: [0, 50, 100]) { v in
                    AxisGridLine().foregroundStyle(Color(white: 0.18))
                    AxisValueLabel { Text("\(Int(v.as(Double.self) ?? 0))%").font(.app(size: 10.5)).foregroundStyle(TeslaDark.rowLabel) }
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
            .frame(height: 180)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            HStack(spacing: 18) {
                HStack(spacing: 5) { Capsule().fill(Self.green).frame(width: 12, height: 3); Text("Charge level") }
                if let first = power.first(where: { $0.1 > 0.2 })?.1, let last = power.last(where: { $0.1 > 0.2 })?.1 {
                    HStack(spacing: 5) {
                        Capsule().fill(EnergyColor.grid).frame(width: 12, height: 2)
                        Text("Wall power (\(Num.one(first)) → \(Num.one(last)) kW)")
                    }
                }
            }
            .font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
            .padding(.horizontal, 24)
            .padding(.top, 10)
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

    private func avgPower(_ s: ChargeSession, home: Bool) -> Double? {
        let from = s.onAt ?? s.start, to = s.offAt ?? s.end
        guard to - from > 60 else { return nil }
        return (home ? s.wallKWh : s.kWh) / ((to - from) / 3600)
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

    // MARK: Power curve (public sessions, from Tessie's states)

    @ViewBuilder private func powerCurve(_ s: ChargeSession) -> some View {
        let soc = (s.curveSoc ?? []).map { Double($0) / 10 }, kw = (s.curveKW ?? []).map { Double($0) / 10 }
        let pts = zip(soc, kw).map { $0 }
        if let peak = kw.max(), pts.count >= 2 {
            let at = pts.first { $0.1 == peak }?.0
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.top, 30)
            Text("Power Curve").font(.app(size: 17, weight: .semibold)).padding(.horizontal, 24).padding(.top, 22)
            grid {
                stat(Self.icon("chart.xyaxis.line"), "AVERAGE", "\(Int((kw.reduce(0, +) / Double(kw.count)).rounded())) kW")
                stat(Self.icon("bolt"), "PEAK" + (at.map { " · \(Int($0))%" } ?? ""), "\(Int(peak.rounded())) kW")
            }
            .padding(.top, 16)
            Chart {
                ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                    AreaMark(x: .value("Battery", p.0), y: .value("kW", p.1))
                        .foregroundStyle(LinearGradient(colors: [EnergyColor.vehicle.opacity(0.35), EnergyColor.vehicle.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Battery", p.0), y: .value("kW", p.1))
                        .foregroundStyle(EnergyColor.vehicle).lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            .chartXScale(domain: (soc.min() ?? 0)...max((soc.max() ?? 100), (soc.min() ?? 0) + 1))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Color(white: 0.18))
                    AxisValueLabel { Text("\(Int(v.as(Double.self) ?? 0)) kW").font(.app(size: 10.5)).foregroundStyle(TeslaDark.rowLabel) }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { v in
                    AxisValueLabel { Text("\(Int(v.as(Double.self) ?? 0))%").font(.app(size: 10.5)).foregroundStyle(TeslaDark.rowLabel) }
                }
            }
            .frame(height: 170)
            .padding(.horizontal, 24)
            .padding(.top, 14)
        }
        if let avg = s.tempAvg {
            Text("Battery Temperature").font(.app(size: 17, weight: .semibold)).padding(.horizontal, 24).padding(.top, 28)
            grid {
                stat(Self.icon("thermometer.medium"), "AVERAGE", "\(Num.one(avg)) °C")
                stat(Self.icon("thermometer.high", Self.orange), "PEAK", s.tempMax.map { "\(Num.one($0)) °C" } ?? "–")
            }
            .padding(.top, 16)
        }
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
