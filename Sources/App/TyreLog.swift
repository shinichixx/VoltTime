import Foundation

// The last low and very low readings and the last air top-up, found in Tessie's tyre pressure history and kept
// for good (in the "car." settings, so backups carry them).

@MainActor
final class TyreLog: ObservableObject {
    static let shared = TyreLog()
    private static let key = "car.tyre.log"

    struct Reading: Codable, Equatable { var date: Date; var tyre: Int; var bar: Double }
    struct TopUp: Codable, Equatable {
        var date: Date
        var from: Double?
        var to: Double?
        var tyres: [Int]
        var manual: Bool
    }
    /// One reading of all four (FL FR RL RR).
    struct Sample: Equatable { var date: Date; var bars: [Double?]; var temp: Double? = nil }
    struct Stored: Codable, Equatable {
        var low: Reading?
        var veryLow: Reading?
        var topUp: TopUp?
        var scanned: Date?      // history read up to here
        var cold: [Double?]?    // the last cold reading, to compare the next one with
        var coldRead: Sample2?  // Last Cold Pressure: first reading of a cold drive start (see noteCold)
        var coldDrive: Date?    // the last drive looked at for it
        var coldWhy: String?    // why that drive did not count, when it did not
    }
    /// Codable twin of `Sample`.
    struct Sample2: Codable, Equatable { var date: Date; var bars: [Double?]; var temp: Double? = nil }

    @Published private(set) var data = Stored()
    private var lastFetch: Date?
    private var busy = false

    private init() {
        reload()
        // Build 248: the cold-pressure rule changed, so the history is read once more to fill it in.
        if !UserDefaults.standard.bool(forKey: "car.tyre.coldv2") {
            UserDefaults.standard.set(true, forKey: "car.tyre.coldv2")
            rescan()
        }
    }

    func reload() {
        data = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(data) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    /// Reads the history again from the start (Re-download History). A manual top-up stays.
    func rescan() {
        reload()
        data.scanned = nil
        data.cold = nil
        data.coldRead = nil
        data.coldDrive = nil
        data.coldWhy = nil
        lastFetch = nil
        save()
    }

    func setManual(_ date: Date, _ bar: Double) {
        data.topUp = TopUp(date: date, from: nil, to: bar, tyres: [], manual: true)
        save()
    }

    /// Notes the reading on screen, then (at most every 15 minutes) what the history holds since last time.
    func refresh(_ model: CarModel) async {
        if let d = model.car.tyresRead {
            let live = Sample(date: d, bars: model.car.tyres)
            note(live)
            save()
        }
        guard !busy, lastFetch.map({ Date().timeIntervalSince($0) > (model.driving ? 180 : 900) }) ?? true,
              let t = TessieClient.configured(), let vin = model.vin else { return }
        busy = true
        defer { busy = false }
        let now = Date()
        let from = data.scanned ?? now.addingTimeInterval(-180 * 86400)
        guard let rows = try? await t.tyreHistory(vin, from: from, to: now) else { return }
        lastFetch = now
        let samples = rows.compactMap(Self.sample).sorted { $0.date < $1.date }
        let rawDrives = (try? await t.driveRows(vin, query: ["from": "\(Int(from.addingTimeInterval(-86400).timeIntervalSince1970))",
                                                           "to": "\(Int(now.timeIntervalSince1970))"])) ?? []
        let drives: [(start: Date, end: Date)] = rawDrives.compactMap { r in
            guard let s = (r["started_at"] as? NSNumber)?.doubleValue else { return nil }
            let e = (r["ended_at"] as? NSNumber)?.doubleValue ?? s
            return (Date(timeIntervalSince1970: s), Date(timeIntervalSince1970: e))
        }.sorted { $0.start < $1.start }
        var previous = data.scanned
        for s in samples where s.date > (data.scanned ?? .distantPast) {
            note(s)
            noteCold(s, drives: drives, liveTemp: now.timeIntervalSince(s.date) < 3600 ? model.car.outsideC : nil)
            // The first reading after 3 quiet hours is a cold one: the vehicle has just set off.
            if previous.map({ s.date.timeIntervalSince($0) >= 3 * 3600 }) ?? true { compareCold(s) }
            previous = s.date
        }
        if let previous { data.scanned = previous }
        save()
    }

    static let coldEndKey = "car.tyre.coldEnd"
    /// Drives starting from 9 PM until this hour (default 9 AM) can give a cold reading.
    static var coldEndHour: Int { UserDefaults.standard.object(forKey: coldEndKey) as? Int ?? 9 }

    /// Last Cold Pressure: the first tyre report of a drive, within 20 minutes of it starting, once the car has been
    /// parked 3 hours or more, and only when the drive starts between 9 PM and the end hour (default 9 AM).
    /// (The tyre sensors report once the wheels turn, so that first report is the cold pressure.)
    /// A drive after the afternoon sun is never taken as cold. The newest one is kept, and when a drive does not
    /// count, the reason is kept for the Tyres page.
    private func noteCold(_ s: Sample, drives: [(start: Date, end: Date)], liveTemp: Double?) {
        // The drive this report belongs to, and the drive before it.
        guard let k = drives.lastIndex(where: { $0.start <= s.date }), s.bars.contains(where: { $0 != nil }) else { return }
        let d = drives[k]
        guard data.coldDrive != d.start else { return }             // only the first report of each drive
        data.coldDrive = d.start
        let label = Self.dayTime(d.start)
        let end = Self.coldEndHour
        let h = Calendar.current.component(.hour, from: d.start)
        guard s.date.timeIntervalSince(d.start) <= 1200 else {
            data.coldWhy = "Drive \(label): no tyre report in its first 20 minutes"; return
        }
        guard k == 0 || d.start.timeIntervalSince(drives[k - 1].end) >= 3 * 3600 else {
            data.coldWhy = "Drive \(label): parked less than 3 hours before"; return
        }
        guard h >= 21 || h < end else {
            data.coldWhy = "Drive \(label): started outside 9 PM–\(end == 12 ? "12 PM" : "\(end) AM")"; return
        }
        data.coldWhy = nil
        data.coldRead = Sample2(date: s.date, bars: s.bars, temp: s.temp ?? liveTemp)
    }

    private static func sample(_ r: [String: Any]) -> Sample? {
        func d(_ k: String) -> Double? { (r[k] as? Double) ?? (r[k] as? Int).map(Double.init) }
        guard let ts = d("timestamp") else { return nil }
        let bars = ["front_left", "front_right", "rear_left", "rear_right"].map { k in d(k).flatMap { $0 > 0.5 ? $0 : nil } }
        guard bars.contains(where: { $0 != nil }) else { return nil }
        return Sample(date: Date(timeIntervalSince1970: ts), bars: bars,
                      temp: d("outside_temp") ?? d("outside_temperature") ?? d("temperature"))
    }

    private func note(_ s: Sample) {
        for level in [CarModel.TyreLevel.low, .flat] {
            let hits = s.bars.enumerated().compactMap { i, b -> Reading? in
                guard let b, CarModel.tyreLevel(b) == level else { return nil }
                return Reading(date: s.date, tyre: i, bar: b)
            }
            guard let worst = hits.min(by: { $0.bar < $1.bar }) else { continue }
            if level == .low {
                if data.low.map({ worst.date > $0.date }) ?? true { data.low = worst }
            } else if data.veryLow.map({ worst.date > $0.date }) ?? true {
                data.veryLow = worst
            }
        }
    }

    /// A tyre 0.2 bar or more above the previous cold reading means air went in.
    private func compareCold(_ s: Sample) {
        defer { data.cold = (0..<4).map { s.bars[$0] ?? data.cold?[$0] } }
        guard let old = data.cold else { return }
        let rose = (0..<4).filter { i in
            if let a = old[i], let b = s.bars[i] { return b - a >= 0.19 }
            return false
        }
        guard !rose.isEmpty else { return }
        // A manual entry stays until a top-up is seen on a later day.
        if let t = data.topUp {
            if t.manual && Calendar.current.startOfDay(for: s.date) <= Calendar.current.startOfDay(for: t.date) { return }
            if !t.manual && s.date <= t.date { return }
        }
        data.topUp = TopUp(date: s.date, from: rose.compactMap { old[$0] }.min(),
                           to: rose.compactMap { s.bars[$0] }.min(), tyres: rose, manual: false)
    }

    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.dateFormat = f
        return d
    }
    private static let dayFormat = formatter("d MMM yyyy")
    private static let timeFormat = formatter("d MMM yyyy, HH:mm")
    static func day(_ d: Date) -> String { dayFormat.string(from: d) }
    static func dayTime(_ d: Date) -> String { timeFormat.string(from: d) }
}
