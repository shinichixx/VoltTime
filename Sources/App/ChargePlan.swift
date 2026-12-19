import Foundation
import MapKit

// Charging stops on the way, from Open Charge Map, added when the arrival charge would be below the target.

/// A DC fast charger near the route.
struct RouteCharger: Identifiable, Equatable {
    var name: String
    var kW: Double
    var lat: Double
    var lon: Double
    var along: Double = 0      // km driven along the route to the nearest point
    var off: Double = 0        // km from the route (straight line)
    var id: String { "\(name)|\(lat)|\(lon)|\(Int(along))" }   // along: an out-and-back route passes a charger twice
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    /// One way between the route and the charger, by road.
    var branch: Double { off * 1.3 }
}

struct ChargeStop: Identifiable {
    var charger: RouteCharger
    let arrive: Double             // % on arrival
    var leave: Double              // % when leaving
    var minutes: Double = 0        // charging, including the activation time
    var drivenBefore: Double = 0   // seconds of driving before reaching it
    var waitedBefore: Double = 0   // seconds spent at earlier stops
    var id: String { charger.id }
}

/// Charging where you stay (hotel etc.): battery on arrival and when leaving.
struct DestCharge {
    var index: Int         // which map destination (0-based)
    var km: Double
    var arrive: Double
    var leave: Double
    var nearby: RouteCharger? = nil   // build 329: no charger at the destination, so charged at this one close by (time not counted)
}

struct ChargePlan {
    var stops: [ChargeStop]
    var destinations: [DestCharge] = []
    var arrival: Double            // % at the destination
    var driving: Double            // seconds, detours included
    var charging: Double           // seconds
    var km: Double
    var total: Double { driving + charging }

    /// Build 333: every charge numbered in driving order (destination charges and road stops together; a
    /// destination comes before a road stop at the same km). Used by the graph, the route list and the map.
    var numbering: (stops: [Int], destinations: [Int: Int]) {
        var events: [(km: Double, order: Int, stop: Int?, dest: Int?)] = stops.indices.map { (stops[$0].charger.along, 1, $0, nil) }
        events += destinations.filter { $0.leave > $0.arrive + 0.5 }.map { ($0.km, 0, nil, $0.index) }
        events.sort { $0.km != $1.km ? $0.km < $1.km : $0.order < $1.order }
        var st = [Int](repeating: 0, count: stops.count)
        var de: [Int: Int] = [:]
        for (n, e) in events.enumerated() {
            if let i = e.stop { st[i] = n + 1 }
            if let d = e.dest { de[d] = n + 1 }
        }
        return (st, de)
    }
}

enum ChargePlanner {
    static let reserve = 10.0          // % never gone below on the way to a charger
    static let activation = 2.0        // minutes to start the charger
    static let maxOff = 8.0            // km from the route
    private static let usualLimit = 90.0     // Navigate's usual charge-up-to; the Trip Calculator passes its own

    /// Same curve as Simulation › Public charging, held to the charger's power.
    static func minutes(from: Double, to: Double, kW: Double) -> Double {
        guard to > from, case let .ok(m, _, _, _) = PublicMath.estimate(start: from, end: to, maxKW: kW, rate: 0, perMinute: false)
        else { return activation }
        return m + activation
    }

    /// nil when no chain of chargers reaches the destination with `target` %.
    static func plan(chargers: [RouteCharger], km: Double, seconds: Double, start: Double, perKm: Double, target: Double,
                     reserve: Double = ChargePlanner.reserve, usualLimit: Double = ChargePlanner.usualLimit) -> ChargePlan? {
        var stops: [ChargeStop] = []
        var pos = 0.0, soc = start, branch = 0.0   // `branch`: still to drive back to the route
        var extraKm = 0.0
        while soc - (km - pos + branch) * perKm < target - 0.05 {
            let reach = (soc - reserve) / perKm - branch
            let inReach = chargers.filter { c in
                c.along > pos + 1 && c.along - pos + c.branch <= reach && !stops.contains { $0.id == c.id }
            }
            guard stops.count < 20, let farthest = inReach.map(\.along).max() else {
                // Nothing further: charging the last stop past the usual limit may still make it.
                if var last = stops.last {
                    let need = target + (km - pos + branch) * perKm
                    if need <= 100 { last.leave = need.rounded(.up); stops[stops.count - 1] = last; soc = last.leave; break }
                }
                return nil
            }
            // Of the chargers in the farther part of the reach, the fastest (then the farthest).
            let best = inReach.filter { $0.along >= pos + (farthest - pos) * 0.6 }
                .max { (min($0.kW, 250), $0.along - $0.off * 3) < (min($1.kW, 250), $1.along - $1.off * 3) }!
            let arrive = soc - (best.along - pos + branch + best.branch) * perKm
            let need = target + (km - best.along + best.branch) * perKm
            let leave = max(arrive, need <= usualLimit ? need.rounded(.up) : min(80, usualLimit))
            stops.append(ChargeStop(charger: best, arrive: arrive, leave: leave))
            extraKm += 2 * best.branch
            pos = best.along; soc = leave; branch = best.branch
        }
        // Times: driving along the route, 50 km/h for the detours.
        var waited = 0.0, detours = 0.0
        for i in stops.indices {
            let c = stops[i].charger
            stops[i].minutes = minutes(from: stops[i].arrive, to: stops[i].leave, kW: c.kW)
            stops[i].drivenBefore = seconds * c.along / max(km, 0.1) + (detours + c.branch) / 50 * 3600
            stops[i].waitedBefore = waited
            waited += stops[i].minutes.rounded() * 60
            detours += 2 * c.branch
        }
        return ChargePlan(stops: stops, arrival: max(0, soc - (km - pos + branch) * perKm),
                          driving: seconds + extraKm / 50 * 3600, charging: waited, km: km + extraKm)
    }

    /// Build 326: the plan with the two Charging plan options.
    /// `destinations`: kms of the destinations where the car can be charged up to `destLeave` %; the route is
    /// planned leg by leg and the battery restarts from there. `fast`: tries each "charge up to" from 50 % to
    /// `maxCharge` (short charges stay on the fast part of the curve) and keeps the plan with the least total time.
    static func planTrip(chargers: [RouteCharger], km: Double, seconds: Double, start: Double, perKm: Double, target: Double,
                         reserve: Double, maxCharge: Double, destinations: [Double], destHasCharger: [Bool] = [], destLeave: Double?, fast: Bool) -> ChargePlan? {
        let limits: [Double] = fast ? Array(stride(from: 50.0, through: max(50, maxCharge), by: 5)) : [maxCharge]
        var best: ChargePlan?
        for limit in limits {
            guard let p = legs(chargers: chargers, km: km, seconds: seconds, start: start, perKm: perKm, target: target,
                               reserve: reserve, limit: limit, destinations: destinations, destHasCharger: destHasCharger, destLeave: destLeave) else { continue }
            if best == nil || p.total < best!.total - 1 { best = p }
        }
        return best
    }

    private static func legs(chargers: [RouteCharger], km: Double, seconds: Double, start: Double, perKm: Double, target: Double,
                             reserve: Double, limit: Double, destinations: [Double], destHasCharger: [Bool], destLeave: Double?) -> ChargePlan? {
        guard let destLeave else {
            return plan(chargers: chargers, km: km, seconds: seconds, start: start, perKm: perKm, target: target, reserve: reserve, usualLimit: limit)
        }
        let cuts = destinations.enumerated().filter { $0.element > 0.5 && $0.element < km - 0.5 }.sorted { $0.element < $1.element }
        let edges = [0.0] + cuts.map(\.element) + [km]
        var out = ChargePlan(stops: [], arrival: start, driving: 0, charging: 0, km: 0)
        var soc = start
        for i in 0..<(edges.count - 1) {
            let a = edges[i], b = edges[i + 1], last = i == edges.count - 2
            let shifted = chargers.filter { $0.along > a && $0.along < b }.map { c -> RouteCharger in var c = c; c.along -= a; return c }
            guard let p = plan(chargers: shifted, km: b - a, seconds: seconds * (b - a) / max(km, 0.1), start: soc, perKm: perKm,
                               target: last ? target : reserve, reserve: reserve, usualLimit: limit) else { return nil }
            out.stops += p.stops.map { s in var s = s; s.charger.along += a; return s }
            out.driving += p.driving; out.charging += p.charging; out.km += p.km
            soc = p.arrival
            if last { out.arrival = p.arrival }
            else {
                let idx = cuts[i].offset
                if idx < destHasCharger.count, !destHasCharger[idx] {
                    // No charger at the destination: charge at the nearest DC charger within 25 km along the route.
                    // Its time is not part of the trip (it happens during the stay); its energy is paid at the public rate.
                    guard let near = chargers.filter({ abs($0.along - b) <= 25 }).min(by: { abs($0.along - b) < abs($1.along - b) }) else { continue }
                    let leave = max(soc, destLeave)
                    out.destinations.append(DestCharge(index: idx, km: b, arrive: soc, leave: leave, nearby: near))
                    soc = leave
                } else {
                    let leave = max(soc, destLeave)
                    out.destinations.append(DestCharge(index: idx, km: b, arrive: soc, leave: leave))
                    soc = leave
                }
            }
        }
        return out
    }

    private static let section = 150.0     // km of route per request
    @MainActor private static var cache: [String: [RouteCharger]] = [:]

    /// DC CCS2 chargers within a few km of the route, asked for in short sections (a long route in one
    /// request times out). Sections already read are kept, so Retry carries on where it stopped.
    @MainActor static func chargers(along line: MKPolyline, routeKm: Double, routeKey: String, key: String,
                                    progress: (Int, Int) -> Void) async throws -> [RouteCharger] {
        let n = line.pointCount
        guard n > 1 else { return [] }
        let points = line.points()
        var path: [(at: MKMapPoint, km: Double)] = [(points[0], 0)]
        var run = 0.0
        for i in 1..<n {
            run += points[i - 1].distance(to: points[i]) / 1000
            if run - path[path.count - 1].km >= 0.5 || i == n - 1 { path.append((points[i], run)) }
        }
        let scale = run > 0 ? routeKm / run : 1
        let count = max(1, Int((run / section).rounded(.up)))
        var found: [RouteCharger] = []
        var seen = Set<String>()
        for i in 0..<count {
            progress(i + 1, count)
            let part = path.filter { $0.km >= Double(i) * section - 1 && $0.km <= Double(i + 1) * section + 1 }
            if part.isEmpty { continue }
            let id = "\(routeKey)#\(i)"
            var list = cache[id]
            if list == nil {
                let new: [RouteCharger]
                do { new = try await read(part, scale: scale, key: key) }
                catch {
                    try Task.checkCancellation()
                    new = try await read(part, scale: scale, key: key)     // once more
                }
                if cache.count > 100 { cache = [:] }
                cache[id] = new
                list = new
            }
            found += (list ?? []).filter { seen.insert($0.id).inserted }
        }
        return found
    }

    private static func read(_ path: [(at: MKMapPoint, km: Double)], scale: Double, key: String) async throws -> [RouteCharger] {
        let at = path.map(\.at.coordinate)
        let lats = at.map(\.latitude), lons = at.map(\.longitude)
        let pad = 0.1     // degrees, about 11 km
        let list = try await OpenChargeMap.pois(["boundingbox": "(\(lats.max()! + pad),\(lons.min()! - pad)),(\(lats.min()! - pad),\(lons.max()! + pad))",
                                                 "levelid": "3", "maxresults": "500", "compact": "true"], key: key, timeout: 25)
        return list.flatMap { poi -> [RouteCharger] in
            func n(_ o: [String: Any], _ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
            // Left out: private sites and anything listed as unavailable or removed.
            if [30, 100, 150, 200, 210].contains(Int(n(poi, "StatusTypeID") ?? 0)) { return [] }
            if [2, 3].contains(Int(n(poi, "UsageTypeID") ?? 0)) { return [] }
            guard let a = poi["AddressInfo"] as? [String: Any], let la = n(a, "Latitude"), let lo = n(a, "Longitude") else { return [] }
            let ccs = (poi["Connections"] as? [[String: Any]] ?? []).filter {
                n($0, "ConnectionTypeID") == 33 && ![30, 100, 150, 200, 210].contains(Int(n($0, "StatusTypeID") ?? 0))
            }
            guard !ccs.isEmpty else { return [] }
            let kw = ccs.compactMap { n($0, "PowerKW") }.max() ?? 0
            let here = MKMapPoint(CLLocationCoordinate2D(latitude: la, longitude: lo))
            // One entry per pass: a route that goes out and comes back along the same road meets the charger twice.
            var passes: [(d: Double, km: Double)] = []
            var run: (d: Double, km: Double)?
            for p in path {
                let d = p.at.distance(to: here) / 1000
                if d <= maxOff {
                    if let r = run { if d < r.d { run = (d, p.km) } } else { run = (d, p.km) }
                } else if let r = run { passes.append(r); run = nil }
            }
            if let r = run { passes.append(r) }
            guard !passes.isEmpty else { return [] }
            let name = a["Title"] as? String ?? "Charger"
            return passes.map { RouteCharger(name: name, kW: kw > 0 ? kw : 50, lat: la, lon: lo, along: $0.km * scale, off: $0.d) }
        }
    }
}
