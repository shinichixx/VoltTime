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
    var id: String { "\(name)|\(lat)|\(lon)" }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    /// One way between the route and the charger, by road.
    var branch: Double { off * 1.3 }
}

struct ChargeStop: Identifiable {
    let charger: RouteCharger
    let arrive: Double             // % on arrival
    var leave: Double              // % when leaving
    var minutes: Double = 0        // charging, including the activation time
    var drivenBefore: Double = 0   // seconds of driving before reaching it
    var waitedBefore: Double = 0   // seconds spent at earlier stops
    var id: String { charger.id }
}

struct ChargePlan {
    var stops: [ChargeStop]
    var arrival: Double            // % at the destination
    var driving: Double            // seconds, detours included
    var charging: Double           // seconds
    var km: Double
    var total: Double { driving + charging }
}

enum ChargePlanner {
    static let reserve = 10.0          // % never gone below on the way to a charger
    static let activation = 2.0        // minutes to start the charger
    static let maxOff = 8.0            // km from the route
    private static let usualLimit = 90.0

    /// Same curve as Simulation › Public charging, held to the charger's power.
    static func minutes(from: Double, to: Double, kW: Double) -> Double {
        guard to > from, case let .ok(m, _, _, _) = PublicMath.estimate(start: from, end: to, maxKW: kW, rate: 0, perMinute: false)
        else { return activation }
        return m + activation
    }

    /// nil when no chain of chargers reaches the destination with `target` %.
    static func plan(chargers: [RouteCharger], km: Double, seconds: Double, start: Double, perKm: Double, target: Double) -> ChargePlan? {
        var stops: [ChargeStop] = []
        var pos = 0.0, soc = start, branch = 0.0   // `branch`: still to drive back to the route
        var extraKm = 0.0
        while soc - (km - pos + branch) * perKm < target - 0.05 {
            let reach = (soc - reserve) / perKm - branch
            let inReach = chargers.filter { c in
                c.along > pos + 1 && c.along - pos + c.branch <= reach && !stops.contains { $0.id == c.id }
            }
            guard stops.count < 8, let farthest = inReach.map(\.along).max() else {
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
            let leave = max(arrive, need <= usualLimit ? need.rounded(.up) : 80)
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

    /// DC CCS2 chargers within a few km of the route (one request for the route's whole area).
    static func chargers(along line: MKPolyline, routeKm: Double, key: String) async throws -> [RouteCharger] {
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
        let r = line.boundingMapRect.insetBy(dx: -line.boundingMapRect.width * 0.02 - 90_000, dy: -line.boundingMapRect.height * 0.02 - 90_000)
        let nw = MKMapPoint(x: r.minX, y: r.minY).coordinate, se = MKMapPoint(x: r.maxX, y: r.maxY).coordinate
        var c = URLComponents(string: "https://api.openchargemap.io/v3/poi/")!
        c.queryItems = ["output": "json", "boundingbox": "(\(nw.latitude),\(nw.longitude)),(\(se.latitude),\(se.longitude))",
                        "levelid": "3", "maxresults": "2000", "compact": "false", "verbose": "false"]
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        var req = URLRequest(url: c.url!, timeoutInterval: 30)
        req.setValue(key, forHTTPHeaderField: "X-API-Key")
        req.setValue("Teslar", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw APIError(message: "Open Charge Map rejected the API key") }
        guard status == 200, let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw APIError(message: "Open Charge Map didn't answer (\(status))")
        }
        return list.compactMap { poi -> RouteCharger? in
            func n(_ o: [String: Any], _ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
            // Left out: private sites and anything listed as unavailable or removed.
            if [30, 100, 150, 200, 210].contains(Int(n(poi, "StatusTypeID") ?? 0)) { return nil }
            if [2, 3].contains(Int(n(poi, "UsageTypeID") ?? 0)) { return nil }
            guard let a = poi["AddressInfo"] as? [String: Any], let la = n(a, "Latitude"), let lo = n(a, "Longitude") else { return nil }
            let ccs = (poi["Connections"] as? [[String: Any]] ?? []).filter {
                n($0, "ConnectionTypeID") == 33 && ![30, 100, 150, 200, 210].contains(Int(n($0, "StatusTypeID") ?? 0))
            }
            guard !ccs.isEmpty else { return nil }
            let kw = ccs.compactMap { n($0, "PowerKW") }.max() ?? 0
            let here = MKMapPoint(CLLocationCoordinate2D(latitude: la, longitude: lo))
            var near = (d: Double.greatestFiniteMagnitude, km: 0.0)
            for p in path {
                let d = p.at.distance(to: here) / 1000
                if d < near.d { near = (d, p.km) }
            }
            guard near.d <= maxOff else { return nil }
            return RouteCharger(name: a["Title"] as? String ?? "Charger", kW: kw > 0 ? kw : 50, lat: la, lon: lo,
                                along: near.km * scale, off: near.d)
        }
    }
}
