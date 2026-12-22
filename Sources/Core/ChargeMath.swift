import Foundation

// Pure maths shared by the app and Tools/SelfCheck. Ported 1:1 from the two web pages
// (tesla-home-charge-planner and Tesla-M3-Charger-Calculator) and the Home Assistant package.

// MARK: - Home (AC wall charging)

struct HomeInputs {
    var startSoc: Double
    var endSoc: Double
    var amps: Double
    var volts: Double
    var efficiencyPct: Double
    var capacityKWh: Double
    var tariff: Double
}

struct HomeResult {
    let deltaPct: Double
    let grossKW: Double
    let netKW: Double
    let packKWh: Double
    let wallKWh: Double
    let cost: Double
    /// Charging duration rounded to whole minutes, including the slow top-off to 100 %.
    let minutes: Int
    /// Extra minutes for the 99 → 100 % top-off (part of `minutes`).
    let taperMinutes: Int
    /// Seconds per 1 % of battery.
    let secondsPerPct: Int
}

enum HomeMath {
    /// From the car first showing 99 % to charge complete, four 100 % charges took 29, 31, 19 and 33 min
    /// (1 Oct, 15 Oct, 12 Nov night, 12 Nov afternoon) while every other 1 % takes ~6.6 min. Battery temperature
    /// did not explain the spread. Budget the typical ~31 min: 25 extra minutes per % above 99.
    static let topOffExtraMinutesPerPct = 25.0

    /// Thursday 7 pm – Friday 7 am and Friday 7 pm – Saturday 7 am: Routine has no night charge, only solar by day.
    static func isNoChargeNight(_ now: Date, calendar: Calendar) -> Bool {
        let hour = calendar.component(.hour, from: now)
        guard hour >= 19 || hour < 7 else { return false }
        let evening = calendar.date(byAdding: .hour, value: -7, to: now)!   // the day the night began
        return [5, 6].contains(calendar.component(.weekday, from: evening)) // 1 = Sunday … 7 = Saturday
    }

    static func calculate(_ i: HomeInputs) -> HomeResult {
        let amps = max(1, i.amps)
        let volts = max(1, i.volts)
        let eff = min(100, max(1, i.efficiencyPct))
        let cap = max(1, i.capacityKWh)
        let tariff = i.tariff.isFinite ? max(0, i.tariff) : 0
        let delta = max(0, i.endSoc - i.startSoc)

        let gross = volts * amps / 1000
        let net = gross * eff / 100
        let pack = delta / 100 * cap
        let wall = pack / (eff / 100)
        let hours = net > 0 ? pack / net : 0
        let taperPct = max(0, min(i.endSoc, 100) - max(i.startSoc, 99))
        let taper = taperPct * topOffExtraMinutesPerPct
        let minutes = Int((hours * 60 + taper).rounded())
        let pace = delta > 0 ? Int((hours * 3600 / delta).rounded()) : 0
        return HomeResult(deltaPct: delta, grossKW: gross, netKW: net, packKWh: pack, wallKWh: wall,
                          cost: wall * tariff, minutes: minutes, taperMinutes: Int(taper.rounded()), secondsPerPct: pace)
    }

    /// Next ready time (hour:minute) after `now`.
    static func nextReady(now: Date, readyMinutes: Int, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: now)
        let today = calendar.date(byAdding: .minute, value: readyMinutes, to: day)!
        return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today)!
    }

    /// Same rules as the Home Assistant script:
    /// start = ready − duration − buffer; never in the past (now + 2 min);
    /// on Mon–Fri never between 2pm and 10pm (TNB peak) → moved to 10pm.
    static func start(now: Date, readyMinutes: Int, chargeMinutes: Int, bufferMinutes: Int,
                      clamp: Bool, calendar: Calendar) -> Date {
        let ready = nextReady(now: now, readyMinutes: readyMinutes, calendar: calendar)
        var s = ready.addingTimeInterval(-Double(chargeMinutes + bufferMinutes) * 60)
        guard clamp else { return s }
        let earliest = now.addingTimeInterval(120)
        if s < earliest { s = earliest }
        let weekday = calendar.component(.weekday, from: s)      // 1 = Sunday … 7 = Saturday
        let hour = calendar.component(.hour, from: s)
        if (2...6).contains(weekday) && hour >= 14 && hour < 22 {
            s = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: s)!
        }
        let secs = calendar.component(.second, from: s)
        return s.addingTimeInterval(-Double(secs))
    }

    /// Simulation only (nothing is scheduled): the clock time charging has to start so that it ends
    /// `bufferMinutes` before `leaveMinutes`. `daysBefore` is 1 when the start falls on the previous day.
    static func simulatedStart(leaveMinutes: Int, chargeMinutes: Int, bufferMinutes: Int) -> (minutes: Int, daysBefore: Int) {
        let total = leaveMinutes - chargeMinutes - bufferMinutes
        let daysBefore = total >= 0 ? 0 : (-total + 1439) / 1440
        return (((total % 1440) + 1440) % 1440, daysBefore)
    }
}

// MARK: - Public (DC fast charging)

enum PublicMath {
    static let batteryKWh = 79.0
    static let efficiency = 0.90

    /// Model 3 LR RWD charging curve: (SoC %, max kW).
    static let curve: [(soc: Double, kw: Double)] = [
        (0, 250), (10, 250), (20, 250), (30, 195), (40, 150), (50, 120),
        (60, 100), (70, 78), (80, 56), (90, 33), (100, 10)
    ]

    static func maxPower(atSoc soc: Double) -> Double {
        if soc <= curve[0].soc { return curve[0].kw }
        if soc >= curve[curve.count - 1].soc { return curve[curve.count - 1].kw }
        for i in 0..<(curve.count - 1) {
            let p1 = curve[i], p2 = curve[i + 1]
            if soc >= p1.soc && soc <= p2.soc {
                let r = (soc - p1.soc) / (p2.soc - p1.soc)
                return p1.kw + r * (p2.kw - p1.kw)
            }
        }
        return 250
    }

    enum Outcome: Equatable {
        case ok(minutes: Double, cost: Double, deliveredKWh: Double, drawnKWh: Double)
        case incomplete
        case error(String)
    }

    static func estimate(start: Double?, end: Double?, maxKW: Double?, rate: Double?, perMinute: Bool) -> Outcome {
        guard let start, let end, let maxKW, let rate else { return .incomplete }
        if start < 0 || start > 100 || end < 0 || end > 100 { return .error("Battery level must be between 0% and 100%.") }
        if start >= end { return .error("Required level must be greater than current level.") }
        if maxKW <= 0 || rate < 0 { return .error("Please check your speed and rate metrics.") }

        var minutes = 0.0
        var delivered = 0.0
        var soc = start
        let step = 0.1
        while soc < end {
            let next = min(soc + step, end)
            let mid = (soc + next) / 2
            let kw = min(maxKW, maxPower(atSoc: mid))
            let kwh = (next - soc) / 100 * batteryKWh
            delivered += kwh
            minutes += kwh / kw * 60
            soc = next
        }
        let drawn = delivered / efficiency
        let cost = perMinute ? minutes * rate : drawn * rate
        return .ok(minutes: minutes, cost: cost, deliveredKWh: delivered, drawnKWh: drawn)
    }
}

// MARK: - Formatting

enum Fmt {
    /// "25 mins" / "1h 5m" (Public page style).
    static func shortDuration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m) mins"
    }

    /// "5h 32m" / "0h 07m" (Home page style).
    static func longDuration(_ minutes: Int) -> String {
        "\(minutes / 60)h " + String(format: "%02dm", minutes % 60)
    }

    static func rm(_ v: Double) -> String { "RM " + v.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(2))) }

    static func clock(_ d: Date, calendar: Calendar) -> String {
        let h = calendar.component(.hour, from: d), m = calendar.component(.minute, from: d)
        let h12 = h % 12 == 0 ? 12 : h % 12
        return "\(h12):" + String(format: "%02d", m) + (h >= 12 ? " PM" : " AM")
    }

    static func clock(minutes: Int) -> String {
        let h = (minutes / 60) % 24, m = minutes % 60
        let h12 = h % 12 == 0 ? 12 : h % 12
        return "\(h12):" + String(format: "%02d", m) + (h >= 12 ? " PM" : " AM")
    }
}

// MARK: - TNB Domestic ToU bill (NEM 3.0), rounded line by line like the real bill.

struct BillRates {
    var energyPeak = 0.2852, energyOff = 0.2443, capacity = 0.0455, network = 0.1285
    var servicePct = 8.0, kwtbbPct = 1.6
    var energyGeneral = 0.2703   // Domestic General tariff, one rate all day
}

struct Bill {
    var energyPeak = 0.0, energyOff = 0.0, afa = 0.0, capacity = 0.0, network = 0.0
    var retail = 0.0, incentive = 0.0, serviceTax = 0.0, kwtbb = 0.0
    var credit = 0.0      // NEM, a positive figure taken off
    var total = 0.0

    static func + (a: Bill, b: Bill) -> Bill {
        Bill(energyPeak: a.energyPeak + b.energyPeak, energyOff: a.energyOff + b.energyOff, afa: a.afa + b.afa,
             capacity: a.capacity + b.capacity, network: a.network + b.network, retail: a.retail + b.retail,
             incentive: a.incentive + b.incentive, serviceTax: a.serviceTax + b.serviceTax, kwtbb: a.kwtbb + b.kwtbb,
             credit: a.credit + b.credit, total: a.total + b.total)
    }

    private static func sen(_ v: Double) -> Double { (v * 100 + (v < 0 ? -1e-7 : 1e-7)).rounded() / 100 }

    /// Energy efficiency incentive (RM/kWh, negative) by the month's total import.
    static func incentiveRate(_ kWh: Double) -> Double {
        let bands: [(Double, Double)] = [(200, -25), (250, -24.5), (300, -22.5), (350, -21), (400, -17), (450, -14.5), (500, -12),
                                         (550, -10.5), (600, -9), (650, -7.5), (700, -5.5), (750, -4.5), (800, -4), (850, -2.5),
                                         (900, -1), (1000, -0.5)]
        return (bands.first { kWh <= $0.0 }?.1 ?? 0) / 100
    }

    /// One month. At or below `threshold` kWh: no AFA, retail charge or service tax; above it, service tax is on the
    /// part over the threshold only. No credit is carried to the next month.
    static func month(peak: Double, off: Double, export: Double, afaSen: Double, threshold: Double,
                      rates r: BillRates = BillRates(), floor: Bool = true) -> Bill {
        let total = peak + off
        guard total > 0 else { return Bill() }
        let high = total > 1500 ? 0.10 : 0.0
        let rp = r.energyPeak + high, ro = r.energyOff + high, afa = afaSen / 100, inc = incentiveRate(total)
        let a = min(peak, threshold), b = min(off, max(threshold - a, 0))   // the part free of service tax
        let low = a + b, rest = total - low, over = total > threshold
        var out = Bill()
        out.energyPeak = sen(rp * a) + sen(rp * (peak - a))
        out.energyOff = sen(ro * b) + sen(ro * (off - b))
        out.capacity = sen(r.capacity * low) + sen(r.capacity * rest)
        out.network = sen(r.network * low) + sen(r.network * rest)
        out.incentive = sen(inc * low) + sen(inc * rest)
        if over {
            out.afa = sen(afa * low) + sen(afa * rest)
            out.retail = 10
            let taxed = sen(rp * (peak - a)) + sen(ro * (off - b)) + sen(afa * rest) + sen(r.capacity * rest)
                + sen(r.network * rest) + sen(inc * rest) + out.retail
            out.serviceTax = sen(max(taxed, 0) * r.servicePct / 100)
        }
        if total > 300 {
            out.kwtbb = sen(max(out.energyPeak + out.energyOff + out.capacity + out.network + out.incentive, 0) * r.kwtbbPct / 100)
        }
        // NEM: peak import is offset first, then off-peak; never more than was imported.
        let xp = min(export, peak), xo = min(export - xp, off), x = xp + xo
        out.credit = sen(rp * xp) + sen(ro * xo) + sen(r.capacity * x) + sen(r.network * x) - sen(-inc * x)
        let sum = sen(out.energyPeak + out.energyOff + out.afa + out.capacity + out.network + out.retail
                      + out.incentive + out.serviceTax + out.kwtbb - out.credit)
        out.total = floor ? max(0, sum) : sum
        return out
    }

    /// Domestic General tariff (before ToU): one energy rate all day, otherwise the same lines as `month`. The total
    /// can be negative: a NEM credit TNB carries to later months of the same year.
    static func general(kWh: Double, export: Double, afaSen: Double, threshold: Double,
                        rates r: BillRates = BillRates()) -> Bill {
        var g = r
        g.energyOff = r.energyGeneral
        return month(peak: 0, off: kWh, export: export, afaSen: afaSen, threshold: threshold, rates: g, floor: false)
    }
}

// MARK: - Trip calculator (how fast can the Tesla go and still match the petrol car's fuel bill)

enum TripMath {
    struct Inputs {
        var distanceKm: Double        // round trip
        var petrolPrice: Double       // RM/L
        var petrolKmPerL: Double
        var batteryKWh: Double        // usable
        var homeRate: Double          // RM/kWh
        var dcRate: Double            // RM/kWh
        var homeEff: Double           // 0...1, home AC charging
        var dcEff: Double             // 0...1, DC fast charging
        var endSoc: Double            // 0...1 on arrival home (recharged back to startSoc at home afterwards)
        var startSoc: Double = 1      // 0...1 leaving home (build 314: "Leave home with", default 100%)
        var samples: [(speed: Double, whPerKm: Double)] = []
    }

    struct Result {
        var budget: Double            // RM the petrol car would spend
        var litres: Double
        var homeKWh: Double           // into the battery at home
        var homeCost: Double
        var dcKWh: Double             // into the battery from DC
        var dcCost: Double
        var totalKWh: Double
        var maxWhPerKm: Double
        var homeOnly: Bool            // short trip: the whole budget goes to home charging
        var maxSpeed: Double?         // nil when the samples can't give one
    }

    /// nil when a needed input is missing or not sensible.
    static func calculate(_ i: Inputs) -> Result? {
        guard i.distanceKm > 0, i.petrolPrice > 0, i.petrolKmPerL > 0, i.batteryKWh > 0,
              i.homeRate > 0, i.dcRate > 0, i.homeEff > 0, i.homeEff <= 1, i.dcEff > 0, i.dcEff <= 1,
              i.endSoc >= 0, i.startSoc <= 1, i.endSoc < i.startSoc else { return nil }
        let litres = i.distanceKm / i.petrolKmPerL
        let budget = litres * i.petrolPrice
        // Home recharge (SoC_end back to 100%) is paid first. On a short trip it costs more than the petrol,
        // so the budget only buys budget / rate x eff at home (you arrive above SoC_end): max Wh/km is then
        // the home break-even. Whatever is left after a full home recharge buys DC energy.
        let fullHomeKWh = i.batteryKWh * (i.startSoc - i.endSoc)
        let fullHomeCost = fullHomeKWh / i.homeEff * i.homeRate
        let homeOnly = fullHomeCost >= budget
        let homeKWh = homeOnly ? budget / i.homeRate * i.homeEff : fullHomeKWh
        let homeCost = min(fullHomeCost, budget)
        let dcCost = max(0, budget - fullHomeCost)
        let dcKWh = dcCost / i.dcRate * i.dcEff
        let total = homeKWh + dcKWh
        let w = total * 1000 / i.distanceKm
        let speed = fit(i.samples).flatMap { speed(forWhPerKm: w, a: $0.a, b: $0.b) }
        return Result(budget: budget, litres: litres, homeKWh: homeKWh, homeCost: homeCost, dcKWh: dcKWh, dcCost: dcCost,
                      totalKWh: total, maxWhPerKm: w, homeOnly: homeOnly, maxSpeed: speed)
    }

    /// Least-squares fit of w = a + b * v^2 through the samples (needs two different speeds; b must come out > 0).
    static func fit(_ samples: [(speed: Double, whPerKm: Double)]) -> (a: Double, b: Double)? {
        let s = samples.filter { $0.speed > 0 && $0.whPerKm > 0 }
        guard s.count >= 2 else { return nil }
        let x = s.map { $0.speed * $0.speed }, y = s.map { $0.whPerKm }
        let n = Double(s.count)
        let mx = x.reduce(0, +) / n, my = y.reduce(0, +) / n
        let sxx = x.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        guard sxx > 0 else { return nil }
        let sxy = zip(x, y).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let b = sxy / sxx
        guard b > 0 else { return nil }
        return (my - b * mx, b)
    }

    /// Cruising speed at which the curve reaches w. nil when w is not above the curve's base a.
    static func speed(forWhPerKm w: Double, a: Double, b: Double) -> Double? {
        guard b > 0, w > a else { return nil }
        return ((w - a) / b).squareRoot()
    }

    /// Quick break-even at one charging rate, ignoring trip length: battery Wh/km at which the Tesla costs the same per km as petrol.
    static func singleRateWhPerKm(petrolPrice: Double, petrolKmPerL: Double, rate: Double, eff: Double) -> Double? {
        guard petrolPrice > 0, petrolKmPerL > 0, rate > 0, eff > 0, eff <= 1 else { return nil }
        return (petrolPrice / petrolKmPerL) / (rate / 1000) * eff
    }

    // MARK: Charging plan (build 314)

    struct Stop: Equatable {
        var km: Double            // where the battery reaches the reserve
        var arriveSoc: Double     // %
        var chargeTo: Double      // %
        var addedKWh: Double      // into the battery
        var minutes: Double       // on the DC curve (PublicMath), at the charger's max kW
    }

    struct Plan: Equatable {
        var stops: [Stop]
        var arriveHomeSoc: Double // %
    }

    /// Leave at startSoc, never go below reserve; each stop charges only what the rest of the trip needs
    /// (to reach home at endSoc, default the reserve), capped at maxCharge. nil when the trip can't be done that way
    /// (max charge not above the reserve, start at or below the reserve, or more than 30 stops).
    static func plan(distanceKm: Double, whPerKm: Double, usableKWh: Double, startSoc: Double,
                     reserve: Double, maxCharge: Double, chargerKW: Double, endSoc: Double? = nil) -> Plan? {
        guard distanceKm > 0, whPerKm > 0, usableKWh > 0, startSoc > reserve, maxCharge > reserve,
              startSoc <= 100, maxCharge <= 100, reserve >= 0 else { return nil }
        let home = endSoc ?? reserve   // battery wanted on arrival home (Battery page "Arrive home with")
        let kmPerPct = usableKWh / 100 * 1000 / whPerKm
        var soc = startSoc, at = 0.0
        var stops: [Stop] = []
        while true {
            let reach = at + (soc - reserve) * kmPerPct
            if soc - (distanceKm - at) / kmPerPct >= home - 0.001 {
                return Plan(stops: stops, arriveHomeSoc: soc - (distanceKm - at) / kmPerPct)
            }
            guard stops.count < 30 else { return nil }
            let need = (distanceKm - reach) / kmPerPct + home
            let to = min(maxCharge, (need * 10).rounded(.up) / 10)
            var minutes = 0.0
            if case let .ok(m, _, _, _) = PublicMath.estimate(start: reserve, end: to, maxKW: chargerKW, rate: 0, perMinute: false) {
                minutes = m
            }
            stops.append(Stop(km: reach, arriveSoc: reserve, chargeTo: to, addedKWh: (to - reserve) / 100 * usableKWh, minutes: minutes))
            soc = to
            at = reach
        }
    }
}

// MARK: - Trip cost (Tesla vs Mazda, build 336)

/// City-trip cost of the Tesla (solar or night charging) against the wife's Mazda CX-3.
/// Rates are RM/kWh; SST and KWTBB are fractions (0.08, 0.016).
enum TripCostMath {
    struct Rates {
        var energy = 0.2443, capacity = 0.0455, network = 0.1285
        var afa = 0.0361, sst = 0.08, kwtbb = 0.016
        /// Solar kWh: the NEM credit given up (energy + capacity + network).
        var solar: Double { energy + capacity + network }
        /// Night grid kWh: AFA, SST and KWTBB are not offset by NEM.
        var grid: Double { solar + afa + sst * (solar + afa) + kwtbb * solar }
    }

    /// Money to the sen, halves rounded up (20 km / 8 km/L x RM1.99 = 4.975 -> RM4.98, as on paper).
    static func sen(_ v: Double) -> Double { ((v + 1e-9) * 100).rounded() / 100 }

    static func wallKWhPerKm(whPerKm: Double, eff: Double) -> Double { (whPerKm / eff) / 1000 }

    static func tesla(km: Double, whPerKm: Double, eff: Double, rate: Double, upkeepPerKm: Double) -> (total: Double, kWh: Double, electricity: Double, upkeep: Double) {
        let kWh = km * wallKWhPerKm(whPerKm: whPerKm, eff: eff)
        let e = kWh * rate, u = km * upkeepPerKm
        return (e + u, kWh, e, u)
    }

    static func mazda(km: Double, kmPerL: Double, price: Double) -> (total: Double, litres: Double) {
        let l = kmPerL > 0 ? km / kmPerL : 0
        return (l * price, l)
    }
}
