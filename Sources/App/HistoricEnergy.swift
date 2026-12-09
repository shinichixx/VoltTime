import Foundation

// History from outside Home Assistant, kept as the user's own data in Application Support (so it goes into backups
// and Re-download History never touches it):
//   history-fusionsolar.json     Huawei FusionSolar daily totals, Dec 2025 – Aug 2026 (before Home Assistant)
//   wallconnector-sessions.json  Tesla Wall Connector home sessions (Tesla app export), from 15 Aug 2026
// Build 273 copies the figures below into those files once (missing days / sessions only); the built-in copy goes
// in a later build.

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
        fillFromBuiltIn()
    }

    /// Adds the built-in figures that aren't in the files yet (first launch of build 273, or after a restore).
    func fillFromBuiltIn() {
        var f = FusionFile(), w = SessionsFile()
        for (month, s) in BuiltInHistory.fusion {
            for item in s.split(separator: ";") {
                let p = item.split(separator: " ")
                guard p.count == 4, let pv = Double(p[1]), let i = Double(p[2]), let e = Double(p[3]) else { continue }
                f.days["\(month)-\(p[0])"] = [pv, i, e]
            }
        }
        for item in BuiltInHistory.sessions.split(separator: ";") {
            let p = item.split(separator: " ")
            guard p.count == 3, let m = Double(p[1]), let k = Double(p[2]) else { continue }
            w.sessions.append(WallSession(start: String(p[0]), minutes: m, kWh: k))
        }
        _ = add(f, w)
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

/// Built-in copy of the imported figures (copied into the files once).
enum BuiltInHistory {
    static let fusion: [String: String] = [
        "2025-12": "01 36.11 22.12 33.2;02 28.48 16.93 25.54;03 34.42 26.71 30.26;04 39.88 21.25 35.78;05 39.44 19.88 34.43;06 26.55 18.82 22.48;07 32.85 20.92 22.46;08 32.2 20.13 27.96;09 29.6 15.12 26.57;10 31.15 18.01 28.31;11 39.15 21.1 36.26;12 32.31 14.02 20.93;13 7.65 4.18 4.44;14 18.87 3.84 15.97;15 4 11.35 2.02;16 6.04 18.61 4.2;17 1.96 22.85 0.31;18 8.36 15.27 3.47;19 26.47 15.42 16.93;20 29.76 1.74 28.38;21 38.48 15.61 28.86;22 37.47 18.55 33.55;23 40.15 20.99 36.81;24 37.88 35.66 22.6;25 35.18 26.93 23.05;26 17.35 33.6 5.41;27 13.42 17.71 6.32;28 25.09 24.23 14.53;29 29.13 28.12 13.59;30 31.55 30.19 23.03;31 28.79 42.34 17.35",
        "2026-01": "01 24.96 24.68 15.55;02 22.19 20.85 13.13;03 28.94 20.13 20.19;04 21 18.18 12.72;05 38.16 16.9 30.94;06 7.98 20.38 2.75;07 10.41 21.99 4.74;08 20.09 19.37 14.26;09 17.7 17.25 11.68;10 38.21 16.66 30.3;11 37.49 17.1 27.83;12 33.9 19.62 26.59;13 38.79 20.96 31.08;14 32.78 23.82 26.12;15 29.96 20.48 22.44;16 32.74 22.54 23.58;17 32.36 22.38 19.34;18 38.23 23.68 29.35;19 44.03 24.79 37.23;20 37.1 22.9 31.05;21 27.01 21.81 18.83;22 27.83 14.53 20.5;23 35.94 3.13 32.9;24 41.97 2.92 39.6;25 28.42 4.66 26.17;26 41.49 24.48 29.02;27 33.99 23.68 27.96;28 24.12 21.36 16.48;29 23.2 24.72 16.52;30 24.88 22.53 15.53;31 36.63 22.82 26.85",
        "2026-02": "01 21.51 25.78 9.37;02 42.19 22.45 32.13;03 39.06 19.7 30.75;04 19.98 18.86 12.48;05 34 21.05 26.79;06 36 23.9 27.73;07 42.35 22.47 30.54;08 35.44 21.99 22.92;09 41.98 20.09 33.54;10 42.25 21.63 35.55;11 29.41 20.9 21.96;12 30.66 18.97 23.37;13 29.53 13.45 18.37;14 38.63 10.55 32.36;15 36.1 24.72 25.08;16 22.88 24.1 13.18;17 16.57 16.43 9.53;18 22.14 3.48 19.6;19 35.91 3.13 33.42;20 32.86 3.13 30.29;21 28.92 4.14 26.86;22 43.01 30.12 30.28;23 43.33 29.31 27.18;24 44.96 27.1 33.82;25 37.4 27.7 28.14;26 38.91 28.93 13.62;27 34.76 30.95 12.04;28 37.6 33.66 19.6",
        "2026-03": "01 40.08 24.22 23.57;02 38.79 27.49 31.42;03 42.25 32.56 31.01;04 46.18 28.34 30.42;05 39.97 36.3 31.47;06 33.09 34.54 21.8;07 38.33 25.11 26.1;08 43.48 19.51 32.47;09 46.76 25.44 36.16;10 46.83 27.8 35.92;11 40.47 30.99 30.95;12 34.97 29.33 28.01;13 37.71 18.13 24.91;14 24.75 8.69 15.62;15 39.22 10.13 32.62;16 43.7 35.24 35.64;17 30.16 29.48 19.81;18 45.3 26.91 34.11;19 43.46 17.35 18.95;20 42.69 2.66 40.26;21 43.31 4.26 40.85;22 47.1 16.45 32.85;23 46.14 19.89 34.54;24 45.04 13.17 32.42;25 45.56 2.35 43.29;26 42.92 1.98 41.15;27 44.41 1.75 42.79;28 18.73 18.37 16.44;29 26.14 25.46 14.43;30 44.82 29.96 28.51;31 38.44 27.02 23.57",
        "2026-04": "01 36.94 35.01 27.73;02 35.67 30.74 26.32;03 46.78 25.05 34.65;04 37.51 23.21 27.48;05 35.66 37.45 18.37;06 48.23 31.13 39.11;07 31.84 29.35 21.07;08 47.13 32.36 37.36;09 32.19 33.97 21.68;10 46.92 25.92 37.98;11 47.63 38.15 24.07;12 42.15 39.67 25.24;13 42.62 34.37 33.09;14 37.88 34.54 31.49;15 36.93 31.19 29.89;16 35.31 28.16 23.3;17 36.54 16.3 18.98;18 32.86 1.87 31.17;19 29.24 1.73 27.62;20 36.98 1.56 35.53;21 31.24 1.41 29.8;22 41.28 1.55 39.81;23 46.79 1.38 45.28;24 38.87 1.53 37.38;25 40.48 13.35 38.95;26 46.82 35.06 24.07;27 41.18 32.79 31.18;28 31.27 34.43 22.81;29 29.04 33.64 21.8;30 40.87 30.84 28.9",
        "2026-05": "01 34.34 28.49 19.41;02 42.48 31.4 29.45;03 36.39 31.45 24.84;04 38.14 29.45 29.88;05 37.46 23.66 27.33;06 40.6 30.92 30.44;07 41.46 30.51 31.23;08 27.67 22.78 19.68;09 41.36 29.11 32.07;10 26.46 32.32 13.64;11 36.66 33.59 26.73;12 37.89 30.97 30.79;13 42.77 27.03 28.36;14 35.91 25.69 27.37;15 33.03 22.94 22.9;16 18.3 28.04 8.42;17 36.38 28.24 23.04;18 29.95 23.73 22.64;19 27.21 25.13 21.02;20 38.3 23.5 30.46;21 22.97 19.06 14.65;22 36.36 6.64 29.62;23 20.01 9.59 14.92;24 37.68 32.41 29.44;25 30.07 29.17 22.58;26 36.37 10.77 27.15;27 32.37 1.71 30.81;28 33.93 1.79 32.29;29 29.54 1.61 27.86;30 37.28 4.37 35.66;31 37.38 33.65 19.25",
        "2026-06": "01 39.14 21.83 25.33;02 32.93 30.79 16.09;03 21.78 29.13 15.06;04 21.89 22.64 16.23;05 28.8 23.88 15.98;06 43.67 24.68 34.1;07 35.4 23.9 22.67;08 43.19 20.44 32.98;09 31.07 33.5 25.12;10 39.36 25.94 31.55;11 25.04 24.7 16.06;12 35.56 27.04 24.71;13 45.62 25.26 32.39;14 31.1 28.24 22.52;15 43.71 23.98 34.9;16 36.05 26.53 26.27;17 30.24 17.95 22.9;18 42.52 5.96 36.12;19 36.83 13.69 31.31;20 45.17 30.31 32.8;21 40.17 29.54 23.39;22 38.43 24.13 31.19;23 36.98 31 28.69;24 24.68 29.31 17.91;25 45.73 25.52 32.07;26 40.02 22.65 29.72;27 44.71 33.02 33.48;28 36.75 36.77 22.15;29 29.65 31.58 21.44;30 36.17 29.32 29.46",
        "2026-07": "01 37.03 28.56 27.68;02 35.69 27.73 24.54;03 31.76 27.75 22.03;04 22.73 28.79 12.41;05 41.51 22.89 26.83;06 42.56 23.42 33.71;07 35.41 26.5 29.07;08 41.66 28.04 33.27;09 41.02 30.96 29.81;10 34.9 24.94 25.94;11 28.93 29.64 19.33;12 38.17 30.02 24.71;13 31.88 28.84 22.58;14 32.53 30.48 26.33;15 33.66 31.64 26.01;16 38.5 29.88 32.31;17 24.73 18.56 17;18 29.85 8.81 24.91;19 41.78 7.13 36.78;20 23.3 15.37 16.12;21 39.41 30.07 32.65;22 29.68 31.22 24.23;23 37.6 28.03 30.18;24 33.68 25.39 25.94;25 21.37 32.21 12.1;26 31.04 21.46 20.8;27 37.97 17.5 31.25;28 30.5 23.87 23.48;29 25.36 27.55 19.83;30 22.88 18.24 15.04;31 42.06 5.71 36.27",
        "2026-08": "01 35.1 7.59 30.4;02 38.96 31.37 27.64;03 36.88 30.04 30.13;04 43.12 26.84 36.66;05 37.08 24.16 27.5;06 43.35 29.32 31.82;07 43.02 28.7 34.04;08 32.41 32.96 22.79;09 37.06 21.59 24.75;10 34.11 24.18 26.21;11 26.59 28.52 20;12 31.05 23.36 25.42;13 34.7 27.54 26.5;14 30.37 25.25 23.64;15 45.86 22.5 38.92;16 29.86 49 0.58;17 39.06 22.98 30.77;18 39.84 25.31 33.21;19 41.05 24.29 33.83;20 43.26 24.42 35.59;21 44.26 28 37.33;22 42.23 39.75 4.13;23 43.17 26.4 29.39;24 45.22 27.5 35.25;25 32.21 32.58 15;26 35.9 27.17 19;27 39.21 22.25 15;28 39.47 6.29 34.31;29 46.1 7.41 39.98;30 37.86 6.44 32.88;31 45.44 6.38 40.69",
    ]

    static let sessions: String =
        "2026-08-15T22:33 458.1 37.0;2026-08-16T19:47 60.0 1.1;2026-08-21T22:05 22.4 0.4;2026-08-21T22:44 991.9 39.0;" +
        "2026-08-22T15:39 160.8 7.2;2026-08-22T20:29 95.1 3.4;2026-08-24T22:06 3.0 0.1;2026-08-25T11:37 141.1 3.6;" +
        "2026-08-25T15:42 92.3 2.9;2026-08-25T17:45 342.8 26.8;2026-08-27T15:07 73.3 3.9;2026-08-27T20:05 7.1 0.2;" +
        "2026-09-01T00:01 383.9 36.8;2026-09-01T21:45 355.3 23.5;2026-09-02T22:14 29.4 0.6;2026-09-02T22:45 169.8 3.4;" +
        "2026-09-03T06:32 39.2 1.5;2026-09-05T09:01 134.4 6.2;2026-09-05T12:18 55.1 3.8;2026-09-05T19:57 225.4 4.8;" +
        "2026-09-06T18:53 322.0 37.6;2026-09-07T18:43 388.5 23.5;2026-09-09T00:01 319.1 39.1;2026-09-09T22:42 333.4 42.6;" +
        "2026-09-10T17:10 4.9 0.2;2026-09-11T12:20 246.4 6.9;2026-09-11T19:05 0.2 0;2026-09-12T12:06 385.6 16.4;" +
        "2026-09-13T19:20 263.6 33.2;2026-09-14T21:30 972.6 45.8;2026-09-18T08:16 4.0 0.1;2026-09-18T09:07 139.0 4.2;" +
        "2026-09-18T12:09 67.7 1.6;2026-09-18T15:57 830.6 37.9;2026-09-21T09:06 28.2 1.0;2026-09-21T09:36 16.1 1.0;" +
        "2026-09-21T09:52 102.8 6.9;2026-09-21T13:49 96.5 6.0;2026-09-22T07:12 4.7 0.1;2026-09-22T08:36 5.3 0.2;" +
        "2026-09-22T11:36 2.1 0.1;2026-09-22T12:06 206.2 12.1;2026-09-22T17:19 0.4 0;2026-09-23T07:05 13.9 0.2;" +
        "2026-09-23T19:23 308.9 39.2;2026-09-24T22:02 21.4 0.3;2026-09-25T09:53 251.8 14.1;2026-09-25T14:51 494.4 28.1;" +
        "2026-09-27T18:16 63.6 7.5;2026-09-28T18:44 294.2 37.0;2026-09-30T00:59 189.5 23.0;2026-09-30T18:28 439.1 51.0;" +
        "2026-10-01T09:42 15.7 0.3;2026-10-03T19:52 473.0 28.6;2026-10-05T08:16 50.0 1.3;2026-10-05T14:58 362.9 32.6;" +
        "2026-10-06T19:33 212.7 26.0;2026-10-07T18:25 241.6 29.8;2026-10-09T09:00 0.9 0.1;2026-10-09T09:30 115.2 3.7;" +
        "2026-10-09T12:09 215.4 10.3;2026-10-09T22:12 30.4 0.2;2026-10-10T08:59 15.5 0.5;2026-10-10T09:56 371.2 25.3;" +
        "2026-10-11T18:47 149.8 18.8;2026-10-12T18:54 289.6 36.3;2026-10-13T18:19 284.6 35.4;2026-10-14T20:53 504.2 62.0;" +
        "2026-10-15T15:06 251.3 32.3;2026-10-16T17:36 560.9 41.3;2026-10-18T19:52 156.0 19.0;2026-10-19T09:09 185.7 6.6;" +
        "2026-10-19T14:31 154.2 6.7;2026-10-20T18:31 10.6 0.4;2026-10-21T19:06 408.5 52.3;2026-10-22T18:11 220.8 10.6;" +
        "2026-10-24T00:19 297.8 37.9;2026-10-24T15:01 221.4 23.2;2026-10-26T01:14 164.2 21.1;2026-10-26T19:58 1.7 0;" +
        "2026-10-27T01:14 303.5 38.8;2026-10-28T01:14 198.0 26.1;2026-10-28T16:38 805.4 45.1;2026-11-02T18:55 3.5 0.3;" +
        "2026-11-03T01:14 240.4 30.2;2026-11-03T19:39 16.6 0.5;2026-11-04T08:36 503.9 30.6;2026-11-05T00:15 0.3 0;" +
        "2026-11-05T00:51 13.9 0.3;2026-11-05T08:20 476.0 26.3;2026-11-06T00:14 36.6 1.7;2026-11-06T12:10 222.4 10.7;" +
        "2026-11-07T00:14 21.3 0.5;2026-11-07T11:43 225.3 11.7;2026-11-07T17:26 23.4 0.4;2026-11-08T12:24 220.7 12.8;" +
        "2026-11-10T00:14 212.5 26.9;2026-11-10T22:13 202.7 25.7;2026-11-12T00:26 408.2 51.0;2026-11-12T14:07 302.6 38.6;" +
        "2026-11-13T17:24 344.6 42.9;2026-11-14T11:37 286.8 15.3;2026-11-15T07:04 8.2 0.1;2026-11-15T14:25 86.3 2.5;" +
        "2026-11-17T01:47 260.1 32.7;2026-11-18T02:39 207.1 26.3;2026-11-19T00:16 407.6 50.9;2026-11-19T14:58 188.4 25.1;" +
        "2026-11-21T22:39 444.7 50.2;2026-11-24T03:31 146.6 19.0;2026-11-25T01:07 299.0 38.9;2026-11-26T03:36 157.3 19.5;" +
        "2026-11-26T16:21 109.2 3.2;2026-11-27T08:19 127.6 6.3;2026-11-27T13:00 210.2 8.2;2026-11-28T08:02 8.9 0.2;" +
        "2026-11-28T08:55 523.6 22.7;2026-11-29T13:21 145.5 6.9;2026-12-01T07:05 12.6 0.3;2026-12-02T03:04 191.8 23.5;" +
        "2026-12-03T02:31 226.2 27.5;2026-12-04T07:04 384.7 18.0;2026-12-05T01:43 389.8 46.8;"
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
