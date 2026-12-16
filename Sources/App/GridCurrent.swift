import SwiftUI

// Build 259: grid current against the main DB's 63 A. My Home's GRID shows the amps from 40 A (MyHomeView).
// Build 277: peak import only. Each day's peak and its exact minute are synced from Home Assistant whenever the
// app opens (GridPeakSync) and kept for good (in backups). HA keeps the raw readings about 10 days.

enum GridLimit {
    static let mainDB = 63.0
    static let warn = 50.0
    static let danger = 60.0
    static let orange = Color(red: 1, green: 159 / 255, blue: 10 / 255)
    static let red = Color(red: 1, green: 69 / 255, blue: 58 / 255)

    static func color(_ a: Double) -> Color { a > danger ? red : a > warn ? orange : .white }
}

struct GridPeak: Codable {
    var a: Double
    var at: Date
    var step: String          // "minute" (exact), else the statistics period the time comes from
    var final: Bool = true    // false: a day still running, read again
}

/// Settings keys ("gridPeaks." prefix), so they go into backups.
enum GridPeakStore {
    static let daysKey = "gridPeaks.days"    // one peak per day, never cleared
    static let key = "gridPeaks.periods"     // finished periods read from statistics (can be read again)

    private static func read(_ k: String) -> [String: GridPeak] {
        guard let d = UserDefaults.standard.data(forKey: k) else { return [:] }
        return (try? JSONDecoder().decode([String: GridPeak].self, from: d)) ?? [:]
    }

    private static func write(_ k: String, _ v: [String: GridPeak]) {
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: k) }
    }

    static func days() -> [String: GridPeak] { read(daysKey) }
    static func saveDays(_ v: [String: GridPeak]) { write(daysKey, v) }
    static func dayKey(_ d: Date) -> String { SharedFormat.date("yyyy-MM-dd").string(from: d) }

    static func get(_ k: String) -> GridPeak? { read(key)[k] }

    static func put(_ k: String, _ p: GridPeak) {
        var a = read(key)
        a[k] = p
        write(key, a)
    }

    static func restoreDays(_ data: Data) {
        guard let old = try? JSONDecoder().decode([String: GridPeak].self, from: data) else { return }
        saveDays(days().merging(old) { mine, theirs in mine.step == "minute" || theirs.step != "minute" ? mine : theirs })
    }

    /// The highest saved day inside the range.
    static func best(from: Date, to: Date) -> GridPeak? {
        days().values.filter { $0.at >= from && $0.at < to }.max { $0.a < $1.a }
    }

    /// Re-download History (Home Energy). The saved days stay: Home Assistant no longer has the older ones.
    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: "gridPeaks.saved")   // builds 260–276
    }
}

/// Saves every day's peak import that Home Assistant can still give to the minute.
@MainActor enum GridPeakSync {
    private static var last = Date.distantPast
    private static var task: Task<Void, Never>?

    static func run() async {
        if let task { return await task.value }
        guard Date().timeIntervalSince(last) >= 60 else { return }
        let t = Task { await sync() }
        task = t
        await t.value
        task = nil
    }

    /// The running period's statistics, read again at most once a minute.
    private static var running: [String: (GridPeak, Date)] = [:]

    /// What the page can show at once: the saved peak of a day, or a statistics result already read.
    static func cached(_ period: ImpactPeriod, _ range: PeriodRange) -> GridPeak? {
        let saved = GridPeakStore.best(from: range.start, to: range.end)
        if period == .day, let s = saved, s.step == "minute" { return s }
        let key = "\(period.rawValue)|\(range.start.timeIntervalSince1970)"
        let finished = range.end < Date().addingTimeInterval(-7200)
        let stats = finished ? GridPeakStore.get(key) : running[key]?.0
        guard let stats else { return nil }
        if let s = saved, s.a >= stats.a - 0.05 { return s }
        return stats
    }

    /// App open: read the peak for today and the current week, month and year, so the Energy page has them ready.
    static func prefetch() async {
        await run()
        for p in [ImpactPeriod.day, .week, .month, .year] {
            _ = await statistics(p, PeriodRange.make(p, offset: 0, firstDay: nil))
        }
    }

    static func statistics(_ period: ImpactPeriod, _ range: PeriodRange) async -> GridPeak? {
        let key = "\(period.rawValue)|\(range.start.timeIntervalSince1970)"
        // Finished once Home Assistant has compiled its statistics (2 h after the period ends): read once, kept.
        let finished = range.end < Date().addingTimeInterval(-7200)
        if finished, let p = GridPeakStore.get(key) { return p }
        if !finished, let c = running[key], Date().timeIntervalSince(c.1) < 60 { return c.0 }
        guard let ha = HAClient.configured(), let ws = try? await HAWebSocket.connect(ha) else { return nil }
        defer { ws.close() }
        let end = min(range.end, Date())
        var steps: [String]
        switch period {
        case .day: steps = ["5minute", "hour"]
        case .week, .custom: steps = ["hour"]
        case .month: steps = ["day"]
        case .year, .lifetime: steps = ["month"]
        }
        for step in steps {
            guard let rows = try? await ws.extremes(Entity.gridCurrent, start: range.start, end: end, period: step),
                  !rows.isEmpty else { continue }
            let top = rows.filter({ ($0.max ?? 0) > 0 }).max(by: { ($0.max ?? 0) < ($1.max ?? 0) })
            let p = GridPeak(a: top?.max ?? 0, at: top?.start ?? range.start, step: step)
            if finished { GridPeakStore.put(key, p) } else { running[key] = (p, Date()) }
            return p
        }
        return nil
    }

    private static func sync() async {
        guard let ha = HAClient.configured() else { return }
        let cal = Calendar.current, now = Date()
        let saved = GridPeakStore.days()
        // Whole days only: the day that is partly purged is left to the hourly statistics.
        let oldest = now.addingTimeInterval(-10 * 86400)
        let missing = (0...10).reversed()
            .compactMap { cal.date(byAdding: .day, value: -$0, to: cal.startOfDay(for: now)) }
            .filter { $0 >= oldest && saved[GridPeakStore.dayKey($0)]?.final != true }
        guard let first = missing.first, let ws = try? await HAWebSocket.connect(ha) else { return }
        defer { ws.close() }
        guard let rows = try? await ws.extremes(Entity.gridCurrent, start: first, end: now, period: "5minute") else { return }
        var days = GridPeakStore.days()
        for day in missing {
            let next = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86400)
            guard let top = rows.filter({ $0.start >= day && $0.start < next && ($0.max ?? 0) > 0 })
                    .max(by: { ($0.max ?? 0) < ($1.max ?? 0) }), let a = top.max else { continue }
            var p = GridPeak(a: a, at: top.start, step: "5minute", final: false)
            // The raw readings of that 5-minute block give the minute.
            let raw = try? await ha.history([Entity.gridCurrent], since: top.start,
                                            until: top.start.addingTimeInterval(300), allChanges: true, timeout: 20)
            if let hit = raw?[Entity.gridCurrent]?.max(by: { $0.1 < $1.1 }), hit.1 > 0 {
                p.at = max(hit.0, top.start)
                p.step = "minute"
                p.final = next < now.addingTimeInterval(-600)
            }
            let k = GridPeakStore.dayKey(day)
            if let old = days[k], old.step == "minute", p.step != "minute", old.a >= p.a - 0.05 { continue }
            days[k] = p
        }
        GridPeakStore.saveDays(days)
        last = now
    }
}

struct GridCurrentSection: View {
    @ObservedObject var store: EnergyStore
    let period: ImpactPeriod
    let range: PeriodRange
    @State private var peak: GridPeak?
    @State private var loaded = false
    @State private var failed = false
    @State private var showInfo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                .padding(.horizontal, -20).padding(.top, 23)
            HStack(spacing: 18) {
                Text("Grid Current").font(.app(size: 14, weight: .semibold))
                Spacer()
                Button { showInfo = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 15, weight: .medium)).frame(width: 26, height: 26)
                }
                .accessibilityLabel("About grid current")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.top, 15)
            if loaded, let p = peak {
                figures(p).padding(.top, 14)
            } else {
                Text(failed ? "Home Assistant couldn't be reached." : "Reading from Home Assistant…")
                    .font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 10)
            }
        }
        .task(id: "\(period.rawValue)|\(range.start.timeIntervalSince1970)") { await load() }
        .infoSheet($showInfo, title: "Grid current",
                   text: "From the Huawei meter on the incoming supply (Grid Current in Home Assistant).\n\nPeak import is the highest current drawn from the grid in this period. The main DB is rated 63 A: the bar turns amber at 50 A and red at 60 A.\n\nEach day's peak and its minute are saved when Teslar opens and kept for good. Home Assistant keeps the readings about 10 days, so open Teslar at least once in that time; a missed day shows the hour only.")
    }

    private func figures(_ p: GridPeak) -> some View {
        let sub = [dateLine(p), chargingNote(p.at, p.step)].compactMap { $0 }.joined(separator: " · ")
        let share = min(max(p.a / GridLimit.mainDB, 0), 1)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(Image(systemName: "arrow.down")) Peak import").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(Int(p.a.rounded()))").font(.app(size: 28, weight: .semibold)).foregroundStyle(.white)
                        Text("A").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    Text(p.step == "day" || p.step == "month" ? "When" : "Time").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Text(timeText(p)).font(.app(size: 28, weight: .semibold)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !sub.isEmpty {
                Text(sub).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 8)
            }
            bar(share).padding(.top, 14)
            HStack {
                Text("\(Int((share * 100).rounded()))% of Main DB fuse limit")
                Spacer()
                Text("\(Int(GridLimit.mainDB)) A")
            }
            .font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 8)
        }
    }

    /// Blue, fading to amber by 50 A and to red by 60 A; the colours stay at their amps.
    private func bar(_ share: Double) -> some View {
        let blue = Color(red: 91 / 255, green: 157 / 255, blue: 1)
        let at: (Double) -> Double = { $0 / GridLimit.mainDB }
        let fade = LinearGradient(stops: [
            .init(color: blue, location: at(45)), .init(color: GridLimit.orange, location: at(GridLimit.warn)),
            .init(color: GridLimit.orange, location: at(57)), .init(color: GridLimit.red, location: at(GridLimit.danger)),
        ], startPoint: .leading, endPoint: .trailing)
        return GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.19))
                Rectangle().fill(fade)
                    .mask(alignment: .leading) { Capsule().frame(width: max(w * share, 6)) }
                ForEach([GridLimit.warn, GridLimit.danger], id: \.self) { v in
                    Rectangle().fill(Color(white: 0.43)).frame(width: 1, height: 12).offset(x: w * at(v))
                }
            }
            .frame(height: 6)
            .frame(maxHeight: .infinity)
        }
        .frame(height: 12)
    }

    // MARK: Figures

    private func timeText(_ p: GridPeak) -> String {
        let f: (String) -> String = { SharedFormat.date($0).string(from: p.at) }
        switch p.step {
        case "minute", "5minute": return f("HH:mm")
        case "hour": return f("HH") + ":00"
        case "day": return f("d MMM")
        default: return f("MMMM")
        }
    }

    private func dateLine(_ p: GridPeak) -> String? {
        guard period != .day, p.step != "day", p.step != "month" else { return nil }
        return SharedFormat.date(period == .year || period == .lifetime ? "d MMM yyyy" : "EEE d MMM").string(from: p.at)
    }

    /// "Vehicle charging" when the saved energy shows the Wall Connector drawing at the peak.
    private func chargingNote(_ t: Date, _ step: String) -> String? {
        guard step != "day", step != "month",
              let c = store.curve(Calendar.current.startOfDay(for: t)), c.minutes > 0 else { return nil }
        let i = Int(t.timeIntervalSince(Calendar.current.startOfDay(for: t)) / 60) / c.minutes
        guard i >= 0, i < c.count else { return nil }
        let kw = Double(c.car[i]) / (Double(c.minutes) / 60)
        return kw > 1 ? "Vehicle charging" : nil
    }

    @MainActor private func load() async {
        failed = false
        if let c = GridPeakSync.cached(period, range) { peak = c; loaded = true } else { loaded = false }   // prefetched at app open: no wait
        await GridPeakSync.run()
        let saved = GridPeakStore.best(from: range.start, to: range.end)
        if period == .day, let s = saved, s.step == "minute" { peak = s; loaded = true; return }
        // Longer periods and older days: statistics, with the saved days giving the exact minute.
        let stats = await GridPeakSync.statistics(period, range)
        if let s = saved, s.a >= (stats?.a ?? 0) - 0.05 { peak = s } else if let stats { peak = stats }
        loaded = peak != nil
        failed = peak == nil
    }
}
