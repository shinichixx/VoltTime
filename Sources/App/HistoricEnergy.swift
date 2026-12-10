import Foundation

// History from outside Home Assistant, kept as the user's own data in Application Support (so it goes into backups
// and Re-download History never touches it):
//   history-fusionsolar.json     Huawei FusionSolar daily totals, Dec 2025 – Aug 2026 (before Home Assistant)
//   wallconnector-sessions.json  Tesla Wall Connector home sessions (Tesla app export), from 15 Aug 2026
// The figures are not in the code (removed in build 275): they come from these files or a restored backup.

struct FusionFile: Codable { var days: [String: [Double]] = [:] }   // "yyyy-MM-dd": [solar, import, export] kWh
struct WallSession: Codable, Equatable { var start: String; var minutes: Double; var kWh: Double }   // start "yyyy-MM-dd'T'HH:mm"
struct SessionsFile: Codable { var sessions: [WallSession] = [] }

@MainActor
final class ImportedHistory {
    static let shared = ImportedHistory()
    static var fusionURL: URL { AppData.support.appendingPathComponent("history-fusionsolar.json") }
    static var sessionsURL: URL { AppData.support.appendingPathComponent("wallconnector-sessions.json") }

    private(set) var fusion = FusionFile()
    private(set) var sessions = SessionsFile()
    private(set) var version = 0

    private init() {
        if let d = try? Data(contentsOf: Self.fusionURL), let f = try? JSONDecoder().decode(FusionFile.self, from: d) { fusion = f }
        if let d = try? Data(contentsOf: Self.sessionsURL), let f = try? JSONDecoder().decode(SessionsFile.self, from: d) { sessions = f }
    }

    /// Merges a backup's files: days and sessions not here yet are added, nothing here is replaced.
    @discardableResult
    func merge(fusion fd: Data?, sessions sd: Data?) -> Int {
        let f = fd.flatMap { try? JSONDecoder().decode(FusionFile.self, from: $0) } ?? FusionFile()
        let w = sd.flatMap { try? JSONDecoder().decode(SessionsFile.self, from: $0) } ?? SessionsFile()
        return add(f, w)
    }

    private func add(_ f: FusionFile, _ w: SessionsFile) -> Int {
        var n = 0
        for (k, v) in f.days where fusion.days[k] == nil && v.count == 3 { fusion.days[k] = v; n += 1 }
        let have = Set(sessions.sessions.map(\.start))
        for s in w.sessions where !have.contains(s.start) { sessions.sessions.append(s); n += 1 }
        guard n > 0 else { return 0 }
        sessions.sessions.sort { $0.start < $1.start }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        try? enc.encode(fusion).write(to: Self.fusionURL, options: .atomic)
        try? enc.encode(sessions).write(to: Self.sessionsURL, options: .atomic)
        version += 1
        return n
    }
}

@MainActor
enum HistoricEnergy {
    private static var cache: (v: Int, days: [String: EnergyFlow])?

    /// FusionSolar days as flows, with the Wall Connector's share on them.
    static var days: [String: EnergyFlow] {
        let h = ImportedHistory.shared
        if let c = cache, c.v == h.version { return c.days }
        var out: [String: EnergyFlow] = [:]
        for (k, a) in h.fusion.days where a.count == 3 {
            out[k] = WallConnector.daily(EnergyFlow.step(solar: a[0], imp: a[1], exp: a[2], car: 0), k)
        }
        cache = (h.version, out)
        return out
    }

    static var firstKey: String? { days.keys.min() }
    static var firstDate: Date? { firstKey.flatMap { EnergyStore.keyFormatter.date(from: $0) } }
    /// Days before this one come from FusionSolar (when Home Assistant has nothing for them).
    static let endKey = "2026-09-01"
}

/// Home charging sessions from the Tesla Wall Connector (wallconnector-sessions.json): start, minutes, kWh.
/// They fill the Vehicle share of days with no vehicle energy recorded: the Tuya meter only reached Home Assistant in
/// late September 2026. A day the meter recorded is never touched.
@MainActor
enum WallConnector {
    private static var cache: (v: Int, days: [String: [(from: Double, to: Double, kWh: Double)]])?

    /// Each day's charging as minute spans: (from minute, to minute, kWh), sessions split at midnight.
    static var byDay: [String: [(from: Double, to: Double, kWh: Double)]] {
        let h = ImportedHistory.shared
        if let c = cache, c.v == h.version { return c.days }
        var out: [String: [(from: Double, to: Double, kWh: Double)]] = [:]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Kuala_Lumpur")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let cal = Calendar.current
        for s in h.sessions.sessions {
            guard let start = f.date(from: s.start), s.kWh > 0 else { continue }
            let mins = s.minutes, kWh = s.kWh
            let end = start.addingTimeInterval(max(mins, 1) * 60)
            var d = cal.startOfDay(for: start)
            while d < end {
                guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
                let a = max(start, d), b = min(end, next)
                if b > a {
                    let share = kWh * b.timeIntervalSince(a) / end.timeIntervalSince(start)
                    out[EnergyStore.keyFormatter.string(from: d), default: []]
                        .append((a.timeIntervalSince(d) / 60, b.timeIntervalSince(d) / 60, share))
                }
                d = next
            }
        }
        cache = (h.version, out)
        return out
    }

    /// The day's curve with the sessions spread over the slots they ran in, when the day has no vehicle energy.
    /// Never more than the day's whole use (solar + import − export).
    static func patched(_ c: DayCurve, _ key: String) -> DayCurve {
        guard let parts = byDay[key], c.car.reduce(0, +) < 0.1 else { return c }
        var out = c
        let m = Double(c.minutes)
        for p in parts {
            let perMin = p.kWh / max(p.to - p.from, 1)
            for i in 0..<c.count {
                let ov = min(Double(i + 1) * m, p.to) - max(Double(i) * m, p.from)
                if ov > 0 { out.car[i] += Float(perMin * ov) }
            }
        }
        let use = Double(c.solar.reduce(0, +) + c.imp.reduce(0, +) - c.exp.reduce(0, +))
        let car = Double(out.car.reduce(0, +))
        if car > use, car > 0 {
            let k = Float(max(use, 0) / car)
            out.car = out.car.map { $0 * k }
        }
        return out
    }

    /// A FusionSolar day (totals only): the sessions' kWh as Vehicle; the part between 7 am and 7 pm counts as solar.
    static func daily(_ f: EnergyFlow, _ key: String) -> EnergyFlow {
        guard let parts = byDay[key] else { return f }
        let total = parts.reduce(0.0) { $0 + $1.kWh }
        let day = parts.reduce(0.0) { s, p in
            let ov = min(p.to, 1140) - max(p.from, 420)
            return s + (ov > 0 ? p.kWh * ov / max(p.to - p.from, 1) : 0)
        }
        let use = max(f.solar + f.imp - f.exp, 0)
        let car = min(total, use)
        guard car > 0 else { return f }
        let solarUsed = max(f.solar - f.exp, 0)
        let carSolar = min(total > 0 ? day * car / total : 0, solarUsed)
        let house = max(use - car, 0)
        let homeSolar = min(house, max(solarUsed - carSolar, 0))
        return EnergyFlow(solar: f.solar, imp: f.imp, exp: f.exp, car: car, carSolar: carSolar,
                          homeSolar: homeSolar, homeGrid: max(house - homeSolar, 0))
    }
}
