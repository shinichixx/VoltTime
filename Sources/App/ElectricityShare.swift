import Foundation
import CryptoKit

// Build 295: Teslar is where the electricity settings are set up; Fleetly (the other app) reads them from Home Assistant.
// Teslar posts one entity, `sensor.teslar_electricity`, whose attributes hold AFA, TNB bills (calibration), thresholds,
// public holidays, rate parts and the solar instalment. Home Assistant forgets such an entity when it restarts, so it is
// posted again after 12 hours at the latest, and whenever something changed. Nothing here identifies the car or home.

enum ElectricityShare {
    static let entity = "sensor.teslar_electricity"
    private static let hashKey = "share.electricityHash"      // not backed up ("share." is not a backup prefix)
    private static let atKey = "share.electricityAt"
    private static var pending: Task<Void, Never>?
    /// Finished months' meter figures as Teslar worked them out, kept from the last Energy refresh (build 304).
    private static var months: [String: [Double]] = [:]
    private static var costs: [String: [Double]] = [:]

    /// Everything Fleetly needs, as plain JSON values.
    static func payload() -> [String: Any] {
        let d = UserDefaults.standard
        let cal = Calendar(identifier: .gregorian)
        let year = cal.component(.year, from: Date())

        // Public holidays as dates: the five fixed ones for last, this and next year, plus those typed in.
        var days = Set<String>()
        for y in (year - 1)...(year + 1) {
            for h in Holiday.allCases {
                if let date = Tariff.holidayDate(h, y) { days.insert(Tariff.dayKey.string(from: date)) }
            }
        }
        for v in (d.dictionary(forKey: Tariff.holidayKey) as? [String: String] ?? [:]).values { days.insert(v) }

        let parts = Dictionary(uniqueKeysWithValues: Tariff.Part.allCases.map { ($0.rawValue, Tariff.part($0)) })
        let calibration = d.dictionary(forKey: Calibration.key) as? [String: [Double]] ?? [:]
        let amount = d.object(forKey: SolarInstalment.amountKey) as? Double ?? SolarInstalment.defaultAmount
        let last = d.object(forKey: SolarInstalment.lastKey) as? Int ?? SolarInstalment.defaultLast
        let final = d.object(forKey: SolarInstalment.finalKey) as? Double ?? SolarInstalment.defaultFinal
        let first = d.object(forKey: SolarInstalment.firstKey) as? Int ?? SolarInstalment.defaultFirst
        func month(_ i: Int) -> String { String(format: "%04d-%02d", i / 12, i % 12 + 1) }

        return [
            "version": 3,
            "afa": d.dictionary(forKey: Tariff.afaKey) as? [String: Double] ?? [:],
            "thresholds": d.dictionary(forKey: Tariff.thresholdKey) as? [String: Double] ?? [:],
            "standard_threshold": Tariff.standardThreshold,
            "parts": parts,
            "cost": costs,                  // "yyyy-MM": [car's share of the TNB bill, solar instalment share, (home kWh, public RM, public kWh)] = Teslar's charging cost
            "months": months,               // "yyyy-MM": [days, peak, off, exp, carPeak, carOff, homeGrid, carGrid, homeSP, homeSO, carSP, carSO]
            "calibration": calibration,     // "yyyy-MM": [inPeak, inOff, exPeak, exOff, amount, apply 0/1]
            "holidays": days.sorted(),
            "instalment": ["amount": amount, "final": final, "first": month(first), "last": month(last)] as [String: Any]
        ]
    }

    /// Posts to Home Assistant when the figures changed since the last post, or the last post is over 12 hours old.
    @MainActor
    static func publishIfNeeded(_ ha: HAClient, energy: EnergyStore? = nil) async {
        if let energy { months = energy.shareMonths(); costs = energy.shareCosts() }
        let body = payload()
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let d = UserDefaults.standard
        let age = Date().timeIntervalSince1970 - d.double(forKey: atKey)
        if d.string(forKey: hashKey) == hash, age < 12 * 3600 { return }
        var attributes = body
        attributes["updated"] = ISO8601DateFormatter().string(from: Date())
        attributes["friendly_name"] = "Teslar electricity settings"
        do {
            try await ha.setState(entity, state: "ok", attributes: attributes)
            d.set(hash, forKey: hashKey)
            d.set(Date().timeIntervalSince1970, forKey: atKey)
        } catch {
            // Offline or Home Assistant away: tried again on the next refresh.
        }
    }

    // Build 304: the charge sessions themselves, so Fleetly (which no longer reads Tessie or the meter for the Tesla)
    // lists the same energy, place type and cost. `sensor.teslar_sessions`, attribute `sessions`:
    // [start, end, home 1 / away 0 / unknown -1, kWh from the wall, paid RM (-1 unknown)], seconds since 1970, from 15 Aug 2026.
    static let sessionsEntity = "sensor.teslar_sessions"
    private static let sessionsHashKey = "share.sessionsHash"
    private static let sessionsAtKey = "share.sessionsAt"

    @MainActor
    static func publishSessionsIfNeeded(_ ha: HAClient) async {
        let from = Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: TimeZone(identifier: "Asia/Kuala_Lumpur"), year: 2026, month: 8, day: 15))?.timeIntervalSince1970 ?? 0
        var rows: [[Double]] = []
        for s in ChargeLog.shared.saved.sessions.sorted(by: { $0.start < $1.start }) where s.start >= from && s.end > s.start {
            let home: Double = HomePlace.isHome(s).map { $0 ? 1 : 0 } ?? -1
            let paid = (home == 1) ? -1 : (s.paid ?? -1)
            rows.append([s.start.rounded(), s.end.rounded(), home, (s.wallKWh * 1000).rounded() / 1000, (paid * 100).rounded() / 100])
        }
        guard !rows.isEmpty, let data = try? JSONSerialization.data(withJSONObject: rows) else { return }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let d = UserDefaults.standard
        let age = Date().timeIntervalSince1970 - d.double(forKey: sessionsAtKey)
        if d.string(forKey: sessionsHashKey) == hash, age < 12 * 3600 { return }
        let attributes: [String: Any] = ["version": 1, "sessions": rows, "friendly_name": "Teslar charge sessions",
                                         "updated": ISO8601DateFormatter().string(from: Date())]
        do {
            try await ha.setState(sessionsEntity, state: "ok", attributes: attributes)
            d.set(hash, forKey: sessionsHashKey)
            d.set(Date().timeIntervalSince1970, forKey: sessionsAtKey)
        } catch {}
    }

    /// Called when a setting changes: posts a few seconds later, once, however many changes came together.
    @MainActor
    static func settingsChanged() {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let ha = HAClient.configured() else { return }
            await publishIfNeeded(ha)
        }
    }
}

extension EnergyStore {
    /// Every finished month since September 2026: days with data, then the month's BillUse (weekends and holidays already
    /// off-peak) exactly as Utility Bill counts it. Fleetly uses these for closed months, so both apps agree to the sen.
    func shareMonths() -> [String: [Double]] {
        let cal = Calendar.current
        var out: [String: [Double]] = [:]
        for m in Calibration.months {
            guard let iv = cal.dateInterval(of: .month, for: m) else { continue }
            var u = BillUse(), d = iv.start, days = 0.0
            while d < iv.end {
                if let x = billUse(d) { u = u + x; days += 1 }
                guard let n = cal.date(byAdding: .day, value: 1, to: d) else { break }
                d = n
            }
            guard days > 0 else { continue }
            out[Tariff.month(m)] = [days, u.peak, u.off, u.exp, u.carPeak, u.carOff, u.homeGrid, u.carGrid, u.homeSP, u.homeSO, u.carSP, u.carSO]
                .map { ($0 * 1000).rounded() / 1000 }
        }
        return out
    }

    /// Teslar's own home charging cost (Charge Cost page) for every month since Aug 2026 (Teslar has figures from 15 Aug), this month so far included:
    /// the car's share of the TNB bill and the solar instalment share. Fleetly shows exactly these figures.
    func shareCosts() -> [String: [Double]] {
        let cal = Calendar.current
        guard let first = cal.date(from: DateComponents(year: 2026, month: 8, day: 1)),
              let now = cal.dateInterval(of: .month, for: Date())?.start else { return [:] }
        let n = cal.dateComponents([.month], from: first, to: now).month ?? 0
        var out: [String: [Double]] = [:]
        for back in 0...max(n, 0) {
            let r = ChargeLog.month(-back)
            let c = ChargeCost.make(r, energy: self, log: ChargeLog.shared)
            guard c.hasHome else { continue }
            var row = [c.gridBill, c.directRM + c.exportRM]
            if c.publicKnown { row += [c.homeKWh, c.publicRM, c.publicKWh] }     // Charge Cost page: Home kWh, Public RM and kWh
            out[Tariff.month(r.start)] = row.map { ($0 * 10000).rounded() / 10000 }
        }
        return out
    }
}
