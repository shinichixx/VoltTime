import Foundation

// Runs in CI before the build. Numbers come from screenshots of the two web pages.
var failures = 0
func check(_ name: String, _ got: String, _ want: String) {
    if got == want { print("✓ \(name): \(got)") } else { print("::error::✗ \(name): got \(got), want \(want)"); failures += 1 }
}

var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "Asia/Kuala_Lumpur")!
func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
    cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}

// Home: 25% → 75%, 32A 240V 93% 79kWh, RM0.4981, ready 05:50 → 12:18 AM, 5h 32m, 39.5 kWh, 42.47 kWh, RM 21.16
let h = HomeMath.calculate(HomeInputs(startSoc: 25, endSoc: 75, amps: 32, volts: 240, efficiencyPct: 93, capacityKWh: 79, tariff: 0.4981))
check("home duration", Fmt.longDuration(h.minutes), "5h 32m")
check("home pack", String(format: "%.1f", h.packKWh), "39.5")
check("home wall", String(format: "%.2f", h.wallKWh), "42.47")
check("home cost", Fmt.rm(h.cost), "RM 21.16")
let now = date(2026, 11, 10, 15, 35)
let s = HomeMath.start(now: now, readyMinutes: 5 * 60 + 50, chargeMinutes: h.minutes, bufferMinutes: 0, clamp: true, calendar: cal)
check("home start", Fmt.clock(s, calendar: cal), "12:18 AM")

// Same cases as the Home Assistant template test
let tue = date(2026, 11, 10, 19, 30)
func plan(_ now: Date, _ soc: Double, _ lim: Double) -> String {
    let r = HomeMath.calculate(HomeInputs(startSoc: soc, endSoc: lim, amps: 32, volts: 240, efficiencyPct: 93, capacityKWh: 79, tariff: 0))
    let st = HomeMath.start(now: now, readyMinutes: 345, chargeMinutes: r.minutes, bufferMinutes: 15, clamp: true, calendar: cal)
    return "\(r.minutes) " + Fmt.clock(st, calendar: cal)
}
check("ha 20→73", plan(tue, 20, 73), "352 11:38 PM")
check("ha weekday peak guard", plan(tue, 10, 100), "622 10:00 PM")
check("ha saturday no guard", plan(date(2026, 11, 14, 19, 30), 10, 100), "622 7:32 PM")  // would be 7:08 PM, already past → now + 2 min
check("ha after midnight", plan(date(2026, 11, 11, 2, 0), 40, 73), "219 2:02 AM")

// Simulate: 63% → 100% leaving 7:00 AM → 4h 31m (incl. 25 min top-off), start 2:14 AM (15 min buffer) / 2:29 AM (no buffer)
let sim = HomeMath.calculate(HomeInputs(startSoc: 63, endSoc: 100, amps: 32, volts: 240, efficiencyPct: 93, capacityKWh: 79, tariff: 0.4981))
check("sim duration", Fmt.longDuration(sim.minutes), "4h 31m")
let sim15 = HomeMath.simulatedStart(leaveMinutes: 7 * 60, chargeMinutes: sim.minutes, bufferMinutes: 15)
check("sim start 15", "\(Fmt.clock(minutes: sim15.minutes)) \(sim15.daysBefore)", "2:14 AM 0")
let sim0 = HomeMath.simulatedStart(leaveMinutes: 7 * 60, chargeMinutes: sim.minutes, bufferMinutes: 0)
check("sim start 0", "\(Fmt.clock(minutes: sim0.minutes)) \(sim0.daysBefore)", "2:29 AM 0")
// 12 Nov 2026 real charge: 41% → 100%, ready 7:00, 5 min buffer → 6h 57m, start 11:58 PM the night before
// (old maths said 6h 32m / 12:23 AM and the car actually finished at 7:04)
let nov12 = HomeMath.calculate(HomeInputs(startSoc: 41, endSoc: 100, amps: 32, volts: 240, efficiencyPct: 93, capacityKWh: 79, tariff: 0))
check("nov12 duration", Fmt.longDuration(nov12.minutes), "6h 57m")
let nov12Start = HomeMath.simulatedStart(leaveMinutes: 7 * 60, chargeMinutes: nov12.minutes, bufferMinutes: 5)
check("nov12 start", "\(Fmt.clock(minutes: nov12Start.minutes)) \(nov12Start.daysBefore)", "11:58 PM 1")
check("no top-off below 100", "\(HomeMath.calculate(HomeInputs(startSoc: 20, endSoc: 73, amps: 32, volts: 240, efficiencyPct: 93, capacityKWh: 79, tariff: 0)).taperMinutes)", "0")
let simLong = HomeMath.simulatedStart(leaveMinutes: 7 * 60, chargeMinutes: 597, bufferMinutes: 15)
check("sim previous evening", "\(Fmt.clock(minutes: simLong.minutes)) \(simLong.daysBefore)", "8:48 PM 1")

// Public: 20% → 80%, 250 kW, RM 1.07/kWh → 25 mins, RM 56.35
if case let .ok(minutes, cost, _, _) = PublicMath.estimate(start: 20, end: 80, maxKW: 250, rate: 1.07, perMinute: false) {
    check("public time", Fmt.shortDuration(minutes), "25 mins")
    check("public cost", Fmt.rm(cost), "RM 56.35")
} else { print("::error::public estimate failed"); failures += 1 }
check("public error", "\(PublicMath.estimate(start: 80, end: 20, maxKW: 250, rate: 1, perMinute: false))",
      "\(PublicMath.Outcome.error("Required level must be greater than current level."))")

// Routine has no night charge Thu 7 PM – Fri 7 AM and Fri 7 PM – Sat 7 AM (26 Nov 2026 is a Thursday)
for (d, h, m, want) in [(26, 18, 59, false), (26, 19, 0, true), (27, 6, 59, true), (27, 7, 0, false), (27, 19, 0, true),
                        (28, 6, 59, true), (28, 19, 0, false), (26, 2, 0, false), (25, 22, 0, false)] {
    check("no night charge \(d) \(h):\(m)", "\(HomeMath.isNoChargeNight(date(2026, 11, d, h, m), calendar: cal))", "\(want)")
}


// TNB bill, October 2026 (the real bill): 160 peak, 1108 off-peak, 829 export, AFA 3.61 sen, threshold 800.
let oct = Bill.month(peak: 160, off: 1108, export: 829, afaSen: 3.61, threshold: 800)
check("bill charges", String(format: "%.2f", oct.total + oct.credit), "619.11")
check("bill service tax", String(format: "%.2f", oct.serviceTax), "17.81")
check("bill kwtbb", String(format: "%.2f", oct.kwtbb), "8.59")
check("bill total", String(format: "%.2f", oct.total), "265.79")
let low = Bill.month(peak: 100, off: 400, export: 600, afaSen: 3.61, threshold: 600)
check("bill under threshold", String(format: "%.2f %.2f %.2f %.2f", low.afa, low.retail, low.serviceTax, low.total), "0.00 0.00 0.00 2.45")

// General tariff (before ToU), the real bills: March 2026 656 kWh all offset by export, AFA −2.15 sen → RM 2.44;
// January 2026 608 kWh, AFA −4.99 sen → RM 15.75 credit.
check("general march", String(format: "%.2f", Bill.general(kWh: 656, export: 656, afaSen: -2.15, threshold: 600).total), "2.44")
check("general january", String(format: "%.2f", Bill.general(kWh: 608, export: 608, afaSen: -4.99, threshold: 600).total), "-15.75")


// Trip calculator: example from the formula check (530 km, RM1.99/L, 11 km/L, 79 kWh, RM0.55 home, RM0.99 DC, 92%, arrive 20%)
let tripIn = TripMath.Inputs(distanceKm: 530, petrolPrice: 1.99, petrolKmPerL: 11, batteryKWh: 79, homeRate: 0.55, dcRate: 0.99,
                             homeEff: 0.92, dcEff: 0.92, endSoc: 0.20, samples: [(110, 140), (120, 160)])
if let t = TripMath.calculate(tripIn) {
    check("trip budget", String(format: "%.2f", t.budget), "95.88")
    check("trip home cost", String(format: "%.2f", t.homeCost), "37.78")
    check("trip dc kWh", String(format: "%.1f", t.dcKWh), "54.0")
    check("trip max Wh/km", String(format: "%.0f", t.maxWhPerKm), "221")
    check("trip max speed", String(format: "%.0f", t.maxSpeed ?? -1), "146")
} else { check("trip", "nil", "result") }
check("trip single rate", String(format: "%.0f", TripMath.singleRateWhPerKm(petrolPrice: 1.99, petrolKmPerL: 11, rate: 0.55, eff: 0.92) ?? -1), "303")
var tripShort = tripIn; tripShort.distanceKm = 100
check("trip home only", "\(TripMath.calculate(tripShort)?.homeOnly ?? false)", "true")
check("trip short Wh/km", String(format: "%.0f", TripMath.calculate(tripShort)?.maxWhPerKm ?? -1), "303")
var tripLong = tripIn; tripLong.distanceKm = 1000
check("trip long Wh/km", String(format: "%.0f", TripMath.calculate(tripLong)?.maxWhPerKm ?? -1), "196")
var tripFlat = tripIn; tripFlat.samples = [(110, 140), (120, 140)]
check("trip speed hidden", "\(TripMath.calculate(tripFlat)?.maxSpeed == nil)", "true")
// Six samples on the same curve give the same answer as the two
var tripSix = tripIn; tripSix.samples = [(60, 66.08), (80, 90.43), (90, 105.22), (100, 121.74), (110, 140), (120, 160)]
check("trip fit six", String(format: "%.0f", TripMath.calculate(tripSix)?.maxSpeed ?? -1), "146")

// Charging plan: 530 km at 214 Wh/km, 76.8 kWh usable, leave 100%, never below 20%, charge up to 90%
if let pl = TripMath.plan(distanceKm: 530, whPerKm: 214, usableKWh: 76.8, startSoc: 100, reserve: 20, maxCharge: 90, chargerKW: 250) {
    check("plan stops", "\(pl.stops.count)", "1")
    check("plan stop km", String(format: "%.0f", pl.stops.first?.km ?? -1), "287")
    check("plan charge to", String(format: "%.0f", pl.stops.first?.chargeTo ?? -1), "88")
    check("plan arrive home", String(format: "%.0f", pl.arriveHomeSoc), "20")
} else { check("plan", "nil", "plan") }
if let pe = TripMath.plan(distanceKm: 530, whPerKm: 214, usableKWh: 76.8, startSoc: 100, reserve: 15, maxCharge: 90, chargerKW: 250, endSoc: 20) {
    check("plan arrive home 20", String(format: "%.0f", pe.arriveHomeSoc), "20")
    check("plan stop arrive 15", String(format: "%.0f", pe.stops.first?.arriveSoc ?? -1), "15")
} else { check("plan end", "nil", "plan") }
check("plan two stops at 80%", "\(TripMath.plan(distanceKm: 530, whPerKm: 214, usableKWh: 76.8, startSoc: 100, reserve: 20, maxCharge: 80, chargerKW: 250)?.stops.count ?? -1)", "2")
check("plan no stop", "\(TripMath.plan(distanceKm: 200, whPerKm: 214, usableKWh: 76.8, startSoc: 100, reserve: 20, maxCharge: 90, chargerKW: 250)?.stops.count ?? -1)", "0")
var trip80 = tripIn; trip80.startSoc = 0.8
check("trip leave 80% home cost", String(format: "%.2f", TripMath.calculate(trip80)?.homeCost ?? -1), "28.34")

// Trip cost: 20 km, 140 Wh/km, 90% eff, 8 km/L, RM1.99/L, upkeep RM0.062/km
let tcr = TripCostMath.Rates()
check("trip cost solar rate", String(format: "%.4f", tcr.solar), "0.4183")
check("trip cost grid rate", String(format: "%.4f", tcr.grid), "0.4974")
check("trip cost tesla solar", String(format: "%.2f", TripCostMath.tesla(km: 20, whPerKm: 140, eff: 0.9, rate: tcr.solar, upkeepPerKm: 0.062).total), "2.54")
check("trip cost tesla night", String(format: "%.2f", TripCostMath.tesla(km: 20, whPerKm: 140, eff: 0.9, rate: tcr.grid, upkeepPerKm: 0.062).total), "2.79")
check("trip cost mazda", String(format: "%.2f", TripCostMath.sen(TripCostMath.mazda(km: 20, kmPerL: 8, price: 1.99).total)), "4.98")

if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("All checks passed")
