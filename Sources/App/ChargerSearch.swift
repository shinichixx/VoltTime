import SwiftUI
import MapKit
import CoreLocation

/// A destination shown in the sheet.
struct MapPlace: Identifiable, Codable, Equatable {
    var name: String
    var detail: String
    var lat: Double
    var lon: Double
    var when: Double? = nil          // Recents: when the drive ended
    var id: String { "\(name)|\(lat)|\(lon)" }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

// MARK: - Recents (where past drives ended, from Tessie; read once, then only what's new)

@MainActor
final class RecentPlaces: ObservableObject {
    static let shared = RecentPlaces()
    /// `drives`: start time -> [end time, km, kWh], the last 90 days, for the arrival estimate.
    private struct Saved: Codable { var places: [MapPlace] = []; var readTo: Double = 0; var drives: [String: [Double]]? = nil }
    private static let window: Double = 90 * 86400
    @Published private(set) var places: [MapPlace] = []
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    private var saved = Saved()
    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("recents.json")
    }

    private init() {
        if let d = try? Data(contentsOf: Self.url), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            saved = s; places = s.places
        }
    }

    /// Average Wh/km of the last 90 days; trips over 50 km only look at drives over 30 km.
    /// nil with less than 100 km of suitable driving.
    func whPerKm(tripKm: Double) -> Double? {
        let since = Date().timeIntervalSince1970 - Self.window
        let list = (saved.drives ?? [:]).values.filter { $0.count == 3 && $0[0] >= since && (tripKm <= 50 || $0[1] > 30) }
        let km = list.reduce(0) { $0 + $1[1] }
        guard km >= 100 else { return nil }
        return list.reduce(0) { $0 + $1[2] } * 1000 / km
    }

    func sync(redownload: Bool = false) async {
        guard !loading, let t = TessieClient.configured(),
              let vin = UserDefaults.standard.string(forKey: TessieClient.vinKey), !vin.isEmpty else { return }
        loading = true
        defer { loading = false }
        let now = Date().timeIntervalSince1970
        var q = ["distance_format": "km", "timezone": TimeZone.current.identifier]
        if !redownload && saved.readTo > 0 {
            // Once after updating: 90 days back for the energy history; afterwards only what's new.
            let from = saved.drives == nil ? now - Self.window : saved.readTo - 86400
            q["from"] = "\(Int(from))"; q["to"] = "\(Int(now))"
        }
        do {
            let rows = try await t.driveRows(vin, query: q)
            let new: [MapPlace] = rows.compactMap { r in
                func n(_ k: String) -> Double? { (r[k] as? NSNumber)?.doubleValue }
                guard let la = n("ending_latitude"), let lo = n("ending_longitude"), let when = n("ended_at") else { return nil }
                let address = r["ending_location"] as? String ?? ""
                let known = (r["ending_saved_location"] as? String) ?? ""
                let parts = address.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                let name = known.isEmpty ? (parts.first ?? "Dropped pin") : known
                let detail = known.isEmpty ? parts.dropFirst().joined(separator: ", ") : address
                return MapPlace(name: name, detail: detail, lat: la, lon: lo, when: when)
            }
            // One row per spot (about 100 m), newest first.
            var seen = Set<String>()
            let all = (new + (redownload && !new.isEmpty ? [] : saved.places)).sorted { ($0.when ?? 0) > ($1.when ?? 0) }
            saved.places = Array(all.filter { seen.insert(String(format: "%.3f,%.3f", $0.lat, $0.lon)).inserted }.prefix(100))
            var drives = redownload && !rows.isEmpty ? [:] : (saved.drives ?? [:])
            for r in rows {
                func n(_ k: String) -> Double? { (r[k] as? NSNumber)?.doubleValue }
                guard let s = n("started_at"), let e = n("ended_at"), let km = n("odometer_distance"), let kWh = n("energy_used"),
                      km > 0.5, kWh > 0, (60...500).contains(kWh * 1000 / km) else { continue }
                drives["\(Int(s))"] = [e, km, kWh]
            }
            saved.drives = drives.filter { $0.value.first ?? 0 >= now - Self.window }
            saved.readTo = now
            places = saved.places
            message = nil
            if let d = try? JSONEncoder().encode(saved) { try? d.write(to: Self.url, options: .atomic) }
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Chargers (Open Charge Map)

enum ChargerSearch {
    static let keyName = "openChargeMapKey"          // Keychain
    static var key: String? {
        let k = Keychain.get(keyName)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return k.isEmpty ? nil : k
    }

    static let radiusKm = 5.0
    static let maxKm = 50.0

    @MainActor private static var seen: [String: (at: Date, list: [NearbyCharger])] = [:]

    /// A zoomed or moved map's sites, reused for 30 minutes.
    @MainActor static func around(_ co: CLLocationCoordinate2D, radius: Double, key: String) async throws -> [NearbyCharger] {
        let s = "\(spot(co)),\(radius)"
        if let l = seen[s], Date().timeIntervalSince(l.at) < 1800 { return l.list }
        let list = try await fetch(co, radius: radius, max: 200, key: key).sites
        if seen.count >= 12 { seen.removeAll() }
        seen[s] = (Date(), list)
        return list
    }

    /// "Nearby" only changes after moving about 1 km.
    static func spot(_ co: CLLocationCoordinate2D) -> String { String(format: "%.2f,%.2f", co.latitude, co.longitude) }

    @MainActor private static var last: (spot: String, at: Date, list: [NearbyCharger])?

    /// The list shared by the map and the Charging settings row, reused for 30 minutes.
    @MainActor static func cached(_ co: CLLocationCoordinate2D, key: String) async throws -> [NearbyCharger] {
        let s = spot(co)
        if let l = last, l.spot == s, Date().timeIntervalSince(l.at) < 1800 { return l.list }
        let list = try await nearby(co, key: key)
        last = (s, Date(), list)
        return list
    }

    static func nearby(_ co: CLLocationCoordinate2D, key: String) async throws -> [NearbyCharger] {
        try await fetch(co, radius: radiusKm, max: 200, key: key).sites
    }

    /// `covered`: the radius the answer is complete for (smaller than asked when the result limit was reached).
    static func fetch(_ co: CLLocationCoordinate2D, radius: Double, max limit: Int,
                      key: String) async throws -> (sites: [NearbyCharger], covered: Double) {
        let list = try await OpenChargeMap.pois(["latitude": "\(co.latitude)", "longitude": "\(co.longitude)", "distance": "\(radius)",
                                                 "distanceunit": "KM", "maxresults": "\(limit)", "compact": "false"], key: key, timeout: 30)
        let here = CLLocation(latitude: co.latitude, longitude: co.longitude)
        var farthest = 0.0
        let sites = list.compactMap { poi -> NearbyCharger? in
            func n(_ o: [String: Any], _ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
            guard let a = poi["AddressInfo"] as? [String: Any], let la = n(a, "Latitude"), let lo = n(a, "Longitude") else { return nil }
            farthest = Swift.max(farthest, here.distance(from: CLLocation(latitude: la, longitude: lo)) / 1000)
            if [100, 150, 200, 210].contains(Int(n(poi, "StatusTypeID") ?? 0)) { return nil }   // not there (any more)
            let all = poi["Connections"] as? [[String: Any]] ?? []
            let isDC: ([String: Any]) -> Bool = {
                n($0, "CurrentTypeID") == 30 || n($0, "LevelID") == 3
                    || [2, 32, 33].contains(Int(n($0, "ConnectionTypeID") ?? 0))   // CHAdeMO and CCS are always DC
            }
            let dc = group(all.filter(isDC)), ac = group(all.filter { !isDC($0) })
            guard dc != nil || ac != nil else { return nil }
            let name = a["Title"] as? String ?? "Charger"
            let operatorName = (poi["OperatorInfo"] as? [String: Any])?["Title"] as? String ?? ""
            let town = [a["Town"] as? String, a["StateOrProvince"] as? String]
                .compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
            let address = town.isEmpty ? (a["AddressLine1"] as? String ?? "") : town
            return NearbyCharger(place: MapPlace(name: name, detail: address, lat: la, lon: lo),
                                 km: here.distance(from: CLLocation(latitude: la, longitude: lo)) / 1000,
                                 cpo: operatorName.hasPrefix("(") ? "" : operatorName,   // "(Unknown Operator)"
                                 tesla: name.localizedCaseInsensitiveContains("tesla") || operatorName.localizedCaseInsensitiveContains("tesla"),
                                 dc: dc, ac: ac)
        }
        .filter { $0.km <= radius + 0.05 }
        .sorted { $0.km < $1.km }
        return (sites, list.count >= limit ? Swift.min(farthest, radius) : radius)
    }

    /// The plugs of one current type at a site.
    private static func group(_ list: [[String: Any]]) -> NearbyCharger.Group? {
        guard !list.isEmpty else { return nil }
        func n(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
        var types: [String] = []
        for c in list {
            let t: String?
            switch Int(n(c, "ConnectionTypeID") ?? 0) {
            case 33: t = "CCS2"
            case 32: t = "CCS1"
            case 25, 1036: t = "Type 2"
            case 1: t = "Type 1"
            case 2: t = "CHAdeMO"
            case 27, 30: t = "Tesla"
            default: t = nil
            }
            if let t, !types.contains(t) { types.append(t) }
        }
        return NearbyCharger.Group(plugs: list.reduce(0) { $0 + max(1, Int(n($1, "Quantity") ?? 1)) },
                                   kW: list.compactMap { n($0, "PowerKW") }.max() ?? 0,
                                   types: types.joined(separator: " · "))
    }
}

/// A charging site around the phone.
struct NearbyCharger: Identifiable, Equatable {
    struct Group: Equatable { var plugs: Int; var kW: Double; var types: String }
    var place: MapPlace
    var km: Double
    var cpo: String
    var tesla: Bool
    var dc: Group?
    var ac: Group?
    var id: String { place.id }
}

/// Which chargers the two zap buttons show (nil = all).
enum ChargerSpeed { case dc, ac }

/// The AC plug, prongs up.
struct PlugIcon: View {
    let size: CGFloat
    var body: some View {
        Image(systemName: "powerplug.fill").font(.system(size: size, weight: .bold)).rotationEffect(.degrees(-90))
            .frame(width: size * 0.8)             // the upright glyph; rotating keeps the wide layout box
            .padding(.trailing, 2)               // same gap to the count as the zap
    }
}

/// Zap and the DC count, then plug and the AC count.
struct PlugCounts: View {
    let dc: Int?
    let ac: Int?
    var icon: CGFloat = 11
    var text: CGFloat = 11.5
    var body: some View {
        HStack(spacing: 6) {
            if let dc {
                HStack(spacing: 2) {
                    Image(systemName: "bolt.fill").font(.system(size: icon, weight: .bold))
                    Text("\(dc)").font(.app(size: text, weight: .semibold)).fixedSize()
                }
            }
            if let ac {
                HStack(spacing: 2) {
                    PlugIcon(size: icon)
                    Text("\(ac)").font(.app(size: text, weight: .semibold)).fixedSize()
                }
            }
        }
        .padding(.horizontal, 1.5)
        .fixedSize()
    }
}

/// A site's plug counts in a bubble; red for Tesla.
struct ChargerPin: View {
    let dc: Int?
    let ac: Int?
    let tesla: Bool
    var onMap = false           // on the map: dark with a white edge, to stand out
    var picked = false          // the site whose window is open: blue
    var body: some View {
        let red = Color(red: 1.0, green: 0.23, blue: 0.23)
        let blue = Color(red: 62 / 255, green: 106 / 255, blue: 225 / 255)
        let colour = picked ? blue : tesla ? red : (onMap ? TSurface.page : Color(white: 0.51))
        let label = PlugCounts(dc: dc, ac: ac, icon: onMap ? 12 : 11, text: onMap ? 12.5 : 11.5)
            .foregroundStyle(.white)
        Group {
            if onMap {
                label.padding(.horizontal, 7).frame(minWidth: 24, minHeight: 23)
                    .padding(.bottom, 7)
                    .background(ZStack {
                        PinBubble(tail: 7).stroke(.white, style: StrokeStyle(lineWidth: 3.4, lineJoin: .round))
                        PinBubble(tail: 7).fill(colour)
                    }.compositingGroup().shadow(color: .black.opacity(0.75), radius: 3, y: 1))
            } else {
                VStack(spacing: 0) {
                    label.padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                        .background(Capsule().fill(colour))
                    PinTail().fill(colour).frame(width: 14, height: 7).padding(.top, -2)
                }
            }
        }
        .fixedSize()
    }
}

/// The capsule and its pointer as one outline.
private struct PinBubble: Shape {
    let tail: CGFloat
    func path(in r: CGRect) -> Path {
        let body = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - tail)
        let point = PinTail().path(in: CGRect(x: r.midX - 7, y: body.maxY - 2, width: 14, height: tail + 2))
        return Capsule().path(in: body).union(point)
    }
}

private struct PinTail: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// My Car › Charging: how many charger sites are within 5 km, looked up behind the page.
struct ChargerSitesRow: View {
    let car: CarModel
    let action: () -> Void
    @StateObject private var phone = PhonePosition()
    @State private var text = "Looking for charger sites within 5 km…"

    private var here: CLLocationCoordinate2D? {
        if let p = phone.coordinate { return p }
        guard let la = car.car.lat, let lo = car.car.lon else { return nil }
        return CLLocationCoordinate2D(latitude: la, longitude: lo)
    }

    var body: some View {
        SettingsRow(title: "Chargers Location", icon: AnyView(ChargerSiteGlyph()), subtitle: text, action: action)
            .onAppear { phone.start() }
            .onDisappear { phone.stop() }
            .task(id: here.map(ChargerSearch.spot) ?? "") { await load() }
    }

    private func load() async {
        guard let key = ChargerSearch.key else { text = "Add your Open Charge Map key in Connection"; return }
        guard let co = here else { return }
        do {
            let n = try await ChargerSearch.cached(co, key: key).count
            if Task.isCancelled { return }
            text = n == 0 ? "No charger sites within 5 km" : "\(n) charger site\(n == 1 ? "" : "s") within 5 km"
        } catch {
            if !Task.isCancelled { text = "Couldn't load charger sites" }
        }
    }
}

/// A map pin with a zap cut out of it.
private struct ChargerSiteGlyph: View {
    var body: some View {
        ZStack(alignment: .top) {
            Circle().frame(width: 23, height: 23)
            PinTail().frame(width: 19, height: 12).padding(.top, 17)
            Image(systemName: "bolt.fill").font(.system(size: 13, weight: .bold))
                .frame(width: 23, height: 23).blendMode(.destinationOut)
        }
        .foregroundStyle(SettingsRow.grey)
        .compositingGroup()
        .frame(height: 29, alignment: .top)
    }
}

// MARK: - Chargers while driving

/// The count within 5 km of the moving vehicle, worked out on the phone from a saved 25 km area centred
/// 10 km ahead. A new area is read only once the vehicle is 15 km from that centre, or after 24 hours.
@MainActor final class DrivingChargers: ObservableObject {
    static let shared = DrivingChargers()

    private struct Area: Codable {
        struct Point: Codable { var lat: Double; var lon: Double }
        var lat: Double, lon: Double, covered: Double
        var date: Date
        var sites: [Point]
    }

    private static let fetchKm = 25.0, aheadKm = 10.0
    private static var url: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("drivingChargers.json")
    }

    @Published private var area: Area? = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Area.self, from: $0) }
    @Published private var problem: String?
    private var lastTry = Date.distantPast
    private var fetching = false
    private var shown: Int?

    private static func km(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        CLLocation(latitude: a, longitude: b).distance(from: CLLocation(latitude: c, longitude: d)) / 1000
    }

    /// Past the saved area (no signal), the last count stays until a new one arrives.
    func line(lat: Double?, lon: Double?) -> String {
        if let a = area, let la = lat, let lo = lon {
            if Self.km(la, lo, a.lat, a.lon) + ChargerSearch.radiusKm <= a.covered + 0.05 {
                let n = a.sites.filter { Self.km(la, lo, $0.lat, $0.lon) <= ChargerSearch.radiusKm }.count
                shown = n
                return Self.text(n)
            }
            if let n = shown { return Self.text(n) }
        }
        if ChargerSearch.key == nil { return "Add your Open Charge Map key in Connection" }
        return problem ?? "Looking for charger sites within 5 km…"
    }

    private static func text(_ n: Int) -> String {
        n == 0 ? "No charger sites within 5 km" : "\(n) charger site\(n == 1 ? "" : "s") within 5 km"
    }

    /// Cheap to call often: reads from Open Charge Map only when due, at most once a minute.
    func update(lat: Double?, lon: Double?, heading: Double?) async {
        guard let la = lat, let lo = lon, let key = ChargerSearch.key, !fetching,
              Date().timeIntervalSince(lastTry) >= 60 else { return }
        var cramped = false
        if let a = area {
            let away = Self.km(la, lo, a.lat, a.lon)
            cramped = a.covered < Self.fetchKm - 0.5                    // result limit reached: dense area
            let due = Swift.max(1, Swift.min(15, a.covered - 10))
            if away < due, Date().timeIntervalSince(a.date) < 86_400 { return }
        }
        // Centre ahead of the vehicle (on the vehicle in dense areas or with no heading).
        var cLat = la, cLon = lo
        if let h = heading, !cramped {
            let r = h * .pi / 180
            cLat += Self.aheadKm * cos(r) / 111.32
            cLon += Self.aheadKm * sin(r) / (111.32 * Swift.max(0.1, cos(la * .pi / 180)))
        }
        fetching = true; lastTry = Date()
        defer { fetching = false }
        do {
            let r = try await ChargerSearch.fetch(CLLocationCoordinate2D(latitude: cLat, longitude: cLon),
                                                  radius: Self.fetchKm, max: 1000, key: key)
            let new = Area(lat: cLat, lon: cLon, covered: r.covered, date: Date(),
                           sites: r.sites.map { Area.Point(lat: $0.place.lat, lon: $0.place.lon) })
            area = new
            problem = nil
            let file = Self.url
            Task.detached(priority: .utility) { try? JSONEncoder().encode(new).write(to: file, options: .atomic) }
        } catch {
            if !Task.isCancelled { problem = "Couldn't load charger sites" }
        }
    }
}

// MARK: - Elevation (Open-Meteo, one request per new destination)

enum Elevation {
    struct Climb: Codable { var up: Double; var down: Double; var profile: [Double]? = nil }      // metres; profile = heights along the route (build 322)
    private static var url: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("elevation.json")
    }

    /// Extra energy for the hills: 1,900 kg, 65% of the descent recovered.
    static func extraKWh(_ c: Climb) -> Double { 1900 * 9.81 * (c.up - 0.65 * c.down) / 3_600_000 }

    static func climb(_ line: MKPolyline, key: String) async -> Climb? {
        var cache = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Climb].self, from: $0) } ?? [:]
        if let c = cache[key], c.profile != nil { return c }
        let n = line.pointCount
        guard n > 1 else { return nil }
        let count = min(n, 100)
        let points = line.points()
        let at = (0..<count).map { points[$0 * (n - 1) / (count - 1)].coordinate }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/elevation")!
        c.queryItems = [URLQueryItem(name: "latitude", value: at.map { String(format: "%.5f", $0.latitude) }.joined(separator: ",")),
                        URLQueryItem(name: "longitude", value: at.map { String(format: "%.5f", $0.longitude) }.joined(separator: ","))]
        guard let u = c.url, let (data, resp) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 15)),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let heights = (obj["elevation"] as? [NSNumber])?.map(\.doubleValue), heights.count == count else { return nil }
        var out = Climb(up: 0, down: 0, profile: heights)
        for (a, b) in zip(heights, heights.dropFirst()) {
            if b > a { out.up += b - a } else { out.down += a - b }
        }
        if cache.count > 200 { cache = [:] }
        cache[key] = out
        if let d = try? JSONEncoder().encode(cache) { try? d.write(to: url, options: .atomic) }
        return out
    }
}

// MARK: - The phone's position

final class PhonePosition: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var coordinate: CLLocationCoordinate2D?
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters   // not full GPS power (build 253)
        manager.distanceFilter = 10
    }
    func start() {
        manager.requestWhenInUseAuthorization()
        if coordinate == nil { coordinate = manager.location?.coordinate }
        manager.startUpdatingLocation()
    }
    func stop() { manager.stopUpdatingLocation() }
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { coordinate = l.last?.coordinate }
}


/// The one Open Charge Map request, shared by the nearby search and the route planner.
enum OpenChargeMap {
    static func pois(_ query: [String: String], key: String, timeout: TimeInterval) async throws -> [[String: Any]] {
        var c = URLComponents(string: "https://api.openchargemap.io/v3/poi/")!
        c.queryItems = query.merging(["output": "json", "verbose": "false"]) { a, _ in a }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        var req = URLRequest(url: c.url!, timeoutInterval: timeout)
        req.setValue(key, forHTTPHeaderField: "X-API-Key")
        req.setValue("Teslar", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw APIError(message: "Open Charge Map rejected the API key") }
        guard status == 200, let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw APIError(message: "Open Charge Map didn't answer (\(status))")
        }
        return list
    }
}
