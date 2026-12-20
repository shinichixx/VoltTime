import Foundation
import MapKit

/// The Trip Calculator's route (build 321): home -> stops -> (home), picked on the map and saved in
/// Application Support so the page opens ready. Points are thinned to about 400 m; the charger search,
/// the elevation lookup and the charging plan all work from them, like Navigate does from its route.
struct TripRouteData: Codable, Equatable {
    struct Stop: Codable, Equatable {
        var name: String
        var lat: Double
        var lon: Double
        var km: Double          // driven from home along the route, in the order added
        var charger: Bool? = nil   // build 329: a charger at the destination (nil = yes)
    }
    var start: [Double]         // lat, lon of home
    var stops: [Stop]
    var returnHome: Bool
    var km: Double              // whole trip
    var seconds: Double         // Apple Maps driving time, no charging
    var points: [[Double]]      // lat, lon

    /// Same route again (to the nearest ~10 km) keeps its elevation and chargers.
    var key: String {
        String(format: "%.3f,%.3f", start.first ?? 0, start.last ?? 0) + stops.map { String(format: ">%.3f,%.3f", $0.lat, $0.lon) }.joined()
            + (returnHome ? "|home" : "|") + String(format: "|%.0f", km / 10)
    }

    var polyline: MKPolyline {
        let c = points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        return MKPolyline(coordinates: c, count: c.count)
    }

    /// "Seremban › Ipoh › Kangar › Home"
    var chain: String {
        (stops.map { $0.name.isEmpty ? "Dropped pin" : $0.name } + (returnHome ? ["Home"] : [])).joined(separator: " › ")
    }

    static func thin(_ lines: [MKPolyline]) -> [[Double]] {
        var out: [[Double]] = []
        var last: MKMapPoint?
        for l in lines {
            let pts = l.points(), n = l.pointCount
            for i in 0..<n {
                let p = pts[i]
                if let q = last, p.distance(to: q) < 400, i != n - 1 { continue }
                out.append([p.coordinate.latitude, p.coordinate.longitude])
                last = p
            }
        }
        return out
    }

    /// Travel keeps "trip-route.json"; Town (build 343) has its own "town-route.json". Neither is in backups.
    static let townFile = "town-route.json"

    private static func url(_ file: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(file)
    }

    static func load(file: String = "trip-route.json") -> TripRouteData? {
        (try? Data(contentsOf: url(file))).flatMap { try? JSONDecoder().decode(TripRouteData.self, from: $0) }
    }

    static func clear(file: String = "trip-route.json") { try? FileManager.default.removeItem(at: url(file)) }

    func save(file: String = "trip-route.json") {
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.url(file), options: .atomic) }
    }
}
