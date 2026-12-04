import SwiftUI
import MapKit
import CoreLocation

// My Car › Location, laid out as in the Tesla app: full-screen map, buttons on top, pull-up sheet.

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
        var c = URLComponents(string: "https://api.openchargemap.io/v3/poi/")!
        c.queryItems = ["output": "json", "latitude": "\(co.latitude)", "longitude": "\(co.longitude)", "distance": "\(radius)",
                        "distanceunit": "KM", "maxresults": "\(limit)", "compact": "false", "verbose": "false"]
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
    struct Climb: Codable { var up: Double; var down: Double }      // metres
    private static var url: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("elevation.json")
    }

    /// Extra energy for the hills: 1,900 kg, 65% of the descent recovered.
    static func extraKWh(_ c: Climb) -> Double { 1900 * 9.81 * (c.up - 0.65 * c.down) / 3_600_000 }

    static func climb(_ line: MKPolyline, key: String) async -> Climb? {
        var cache = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Climb].self, from: $0) } ?? [:]
        if let c = cache[key] { return c }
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
        var out = Climb(up: 0, down: 0)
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
    override init() { super.init(); manager.delegate = self }
    func start() {
        manager.requestWhenInUseAuthorization()
        if coordinate == nil { coordinate = manager.location?.coordinate }
        manager.startUpdatingLocation()
    }
    func stop() { manager.stopUpdatingLocation() }
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { coordinate = l.last?.coordinate }
}

// MARK: - Page

struct CarLocationPage: View {
    @ObservedObject var model: CarModel
    @ObservedObject private var recents = RecentPlaces.shared
    @StateObject private var phone = PhonePosition()
    @Environment(\.dismiss) private var dismiss
    @State private var aim: MapAim?
    @State private var centred: CLLocationCoordinate2D?   // nil once the map is dragged
    @State private var satellite = true
    @State private var onPhone = false
    @State private var tab: Tab
    @State private var level = SheetLevel.middle
    @State private var query = ""
    @State private var results: [MapPlace] = []
    @State private var searching = false
    @State private var chargers: [NearbyCharger] = []
    @State private var speed: ChargerSpeed?
    @State private var progress = ""
    @State private var planFailed = false
    @State private var attempt = 0
    @State private var chargersFor = ""
    @State private var area: CLLocationCoordinate2D?     // where the map was moved to; nil = around you
    @State private var areaKm = ChargerSearch.radiusKm   // search radius there, following the zoom
    @State private var chargerNote: String?
    @State private var asking: MapPlace?
    @State private var typing = false
    // A charger picked from the list or the map: its window, and the drive to it from the vehicle.
    @State private var picked: NearbyCharger?
    @State private var drive: (id: String, text: String)?
    // Trip page (a Recent or search result was picked, or Navigate on a charger)
    @State private var trip: MapPlace?
    @State private var route: MKRoute?
    @State private var routeNote: String?
    @State private var climb: Elevation.Climb?
    @State private var when: Date?            // nil = leave now
    @State private var byArrival = false      // `when` is the arrival time
    @State private var departSoc: Double?     // nil = the car's charge now
    @State private var scheduling = false
    @State private var settingEnergy = false
    @State private var settingArrival = false
    @State private var arriveTarget = 10.0
    @State private var onRoute: [RouteCharger]?
    @State private var onRouteKey = ""
    @State private var planNote: String?
    @Environment(\.openURL) private var openURL
    private var c: CarSnapshot { model.car }

    private enum Tab { case recents, charging }

    init(model: CarModel, showChargers: Bool = false) {
        self.model = model
        _tab = State(initialValue: showChargers ? .charging : .recents)
    }


    private var coord: CLLocationCoordinate2D? {
        guard let la = c.lat, let lo = c.lon else { return nil }
        return CLLocationCoordinate2D(latitude: la, longitude: lo)
    }

    var body: some View {
        GeometryReader { g in
            let bottom = g.safeAreaInsets.bottom
            let full = g.size.height + bottom
            let heights: [SheetLevel: CGFloat] = picked != nil && trip == nil
                ? [.middle: 378]
                : trip == nil
                ? [.low: 217, .middle: 327, .high: full - 1]
                : [.middle: plan?.stops.isEmpty == false ? 460 : 390, .high: full + 5]
            // The map fills the screen, so a bounce never shows a blank; its centre stays above
            // wherever the window rests, so a centred pin stays in view. The buttons sit under the window.
            let resting = heights[level == .low ? .low : .middle] ?? 327
            let behind = ZStack(alignment: .top) {
                CarMapView(aim: aim, satellite: satellite, bottom: max(0, resting - 20), pins: pins,
                           route: route?.polyline, userMoved: { centred = nil },
                           settled: { co, km in
                               if tab == .charging && trip == nil && picked == nil {
                                   areaKm = [5.0, 10, 20, 35].first { $0 >= km } ?? ChargerSearch.maxKm
                                   area = co
                               }
                           })
                    .ignoresSafeArea()
                topButtons
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            ZStack(alignment: .top) {
                // One window for every state, so the map is never rebuilt and its moves animate.
                ScrollSheet(level: $level, heights: heights, back: behind,
                            header: windowHeader, content: windowContent, footer: windowFooter)
                    .ignoresSafeArea()
                if settingEnergy {
                    SetEnergyPanel(what: "departure", initial: departSoc ?? c.soc ?? 0, live: c.soc, shown: $settingEnergy) { v in
                        departSoc = c.soc.map { $0.rounded() } == v ? nil : v
                    }
                    .ignoresSafeArea()
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if settingArrival {
                    SetEnergyPanel(what: "arrival", initial: arriveTarget, live: nil, shown: $settingArrival) { arriveTarget = $0 }
                        .ignoresSafeArea()
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(.easeOut(duration: 0.25), value: settingEnergy)
            .animation(.easeOut(duration: 0.25), value: settingArrival)
        }
        .background(TSurface.page.ignoresSafeArea())
        .ignoresSafeArea(.keyboard)
        .onAppear {
            phone.start()
            if aim != nil { return }
            if tab == .charging, let co = here { look(co, metres: 10_000) }
            else if let co = coord { look(co) }
        }
        .onDisappear { phone.stop() }
        .onChange(of: "\(c.lat ?? 0),\(c.lon ?? 0)") { _, _ in
            if trip == nil && tab == .recents && !onPhone, let co = coord { look(co) }
        }
        .task { await recents.sync() }
        .task(id: tab == .charging ? (area ?? here).map { "\(ChargerSearch.spot($0)),\(searchKm)" } ?? "" : "") { await loadChargers() }
        .task(id: picked?.id) { await loadDrive() }
        .onChange(of: tab) { _, t in
            picked = nil; area = nil
            guard trip == nil else { return }
            if t == .charging, let co = here {
                look(co, metres: 10_000)
            } else if let co = coord {
                look(co)
            }
        }
        .task(id: query) { await search() }
        .task(id: "\(trip?.id ?? "")|\(when?.timeIntervalSince1970 ?? 0)|\(byArrival)") { await loadRoute() }
        .onChange(of: typing) { _, on in if on { level = .high } }
        .onChange(of: level) { _, l in if l == .low { typing = false } }
        .task(id: climbKey) { await loadClimb() }
        .task(id: "\(chargerKey)|\(attempt)") { await loadRouteChargers() }
        .fullScreenCover(isPresented: $scheduling) {
            SchedulePage(when: $when, byArrival: $byArrival, travel: route?.expectedTravelTime ?? 0)
                .preferredColorScheme(.dark)
        }
        .alert("Send to \(ProductNames.car(c.name))?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
               presenting: asking) { p in
            Button("Send") { send(p) }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text(p.name)
        }
    }


    // MARK: Window

    @ViewBuilder private var windowHeader: some View {
        if trip != nil { tripTop } else if let picked { pickedWindow(picked) } else { searchHeader }
    }

    @ViewBuilder private var windowContent: some View {
        if let trip { tripSheet(trip) } else if picked == nil { places }
    }

    @ViewBuilder private var windowFooter: some View {
        if let trip { tripButtons(trip).background(TSurface.page) }
        else if let picked { pickedButtons(picked).background(TSurface.page) }
    }

    // MARK: Map

    private func look(_ co: CLLocationCoordinate2D, metres: Double = 350) {
        centred = co
        aim = MapAim(centre: co, metres: metres)
    }

    private var pins: [SitePin] {
        var out: [SitePin] = []
        if let co = coord {
            out.append(SitePin(id: "car", title: "", coordinate: co, kind: .car(heading: c.heading ?? 0),   // points the way the car faces
                              tap: { copyPosition(co) }))
        }
        if tab == .charging && trip == nil {
            for s in shownChargers {
                out.append(SitePin(id: "site\(s.id)", title: s.place.name, coordinate: s.place.coordinate,
                                  kind: .charger(dc: dcCount(s), ac: acCount(s), tesla: s.tesla, picked: picked?.id == s.id),
                                  tap: { pick(s) }))
            }
        }
        if trip != nil, let plan {
            for s in plan.stops {
                out.append(SitePin(id: "stop\(s.id)", title: s.charger.name, coordinate: s.charger.coordinate, kind: .stop))
            }
        }
        if let p = trip { out.append(SitePin(id: "to\(p.id)", title: p.name, coordinate: p.coordinate, kind: .destination)) }
        return out
    }

    // MARK: Top buttons

    private var topButtons: some View {
        HStack(alignment: .top, spacing: 0) {
            square("chevron.left", "Back") { if trip != nil { closeTrip() } else if picked != nil { unpick() } else { dismiss() } }
            Spacer(minLength: 8)
            if trip != nil || picked != nil {
                Text(street).font(.app(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    .padding(.horizontal, 14).frame(minWidth: 161, minHeight: 40)
                    .background(RoundedRectangle(cornerRadius: 6).fill(TSurface.page))
                Spacer(minLength: 8)
            } else {
            Button { Task { await model.refresh() } } label: {
                HStack(spacing: 10) {
                    if model.refreshing { ProgressView().tint(.white).scaleEffect(0.8) }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(white: 0.55)) }
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        Text(ago).font(.app(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    }
                }
                .padding(.horizontal, 14).frame(minWidth: 168, minHeight: 40)
                .background(RoundedRectangle(cornerRadius: 6).fill(TSurface.page))
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            }
            if trip != nil {
                Color.clear.frame(width: 40, height: 40)
            } else {
            VStack(spacing: 10) {
                square("arrowshape.turn.up.right.circle.fill", "Navigate to the vehicle in Waze", tint: Color(white: 0.55)) { openWaze() }
                    .disabled(coord == nil)
                square(onPhone ? "location.fill" : "location.north.fill", "Centre the map") { recentre() }
                square("globe.asia.australia.fill", "Map style") { satellite.toggle() }
                square("bolt.circle.fill", "Chargers", tint: tab == .charging ? .white : Color(white: 0.55)) {
                    typing = false; query = ""
                    if tab == .charging && area != nil {          // back to the sites around you
                        area = nil; picked = nil; level = .middle
                        if let co = here { look(co, metres: 10_000) }
                        return
                    }
                    tab = tab == .charging ? .recents : .charging
                    level = .middle
                }
            }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 1)
    }

    private func square(_ symbol: String, _ label: String, tint: Color = .white, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { squareFace(symbol, tint) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func squareFace(_ symbol: String, _ tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 6).fill(TSurface.page))
            .contentShape(Rectangle())
    }

    /// Centres on the car; a second tap goes to the phone.
    private func recentre() {
        if !onPhone, let co = coord, centred?.latitude == co.latitude, let me = phone.coordinate {
            onPhone = true
            look(me)
        } else if let co = coord {
            onPhone = false
            look(co)
        }
    }

    private var ago: String {
        guard let u = c.located ?? c.updated else { return "Not updated" }
        if Date().timeIntervalSince(u) < 60 { return "Just now" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "en_GB"); f.unitsStyle = .full
        return f.localizedString(for: u, relativeTo: Date())
    }

    private func openWaze() {
        guard let co = coord, let url = URL(string: String(format: "https://waze.com/ul?ll=%.6f,%.6f&navigate=yes", co.latitude, co.longitude)) else { return }
        openURL(url)
    }

    private func copyPosition(_ co: CLLocationCoordinate2D) {
        let text = String(format: "%.5f, %.5f", co.latitude, co.longitude)
        UIPasteboard.general.string = text
        model.show(Banner(title: "Coordinates copied", detail: text, icon: "doc.on.doc", tint: TSurface.green))
    }

    /// The car's street for the trip page's top box: "24, Lorong IM 2/79, …" → "24 Lorong IM 2/79".
    private var street: String {
        let parts = (c.address ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first else { return model.placeWord }
        if parts.count > 1 && first.count <= 6 && first.contains(where: \.isNumber) { return first + " " + parts[1] }
        return first
    }

    // MARK: Trip page

    private func openTrip(_ p: MapPlace) {
        typing = false; query = ""
        route = nil; climb = nil; settingEnergy = false; settingArrival = false; arriveTarget = 10; onRoute = nil; onRouteKey = ""; planNote = nil; planFailed = false; routeNote = nil; when = nil; byArrival = false; departSoc = nil
        picked = nil
        trip = p; level = .middle
        look(p.coordinate)
    }

    private func closeTrip() {
        trip = nil; route = nil; climb = nil; settingEnergy = false; settingArrival = false; onRoute = nil; onRouteKey = ""; planNote = nil; planFailed = false; level = .middle
        if let co = coord { look(co) }
    }

    // MARK: Picked charger

    private func pick(_ s: NearbyCharger) {
        typing = false; query = ""
        picked = s; level = .middle
        look(s.place.coordinate, metres: 1_000)
    }

    /// Back to the 5 km view it came from, and the list.
    private func unpick() {
        picked = nil; level = .middle
        if let co = area ?? here { look(co, metres: searchKm * 2000) }
    }

    /// Time and distance by road from the vehicle.
    private func loadDrive() async {
        guard let s = picked, let co = coord else { return }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: co))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: s.place.coordinate))
        req.transportType = .automobile
        guard let r = try? await MKDirections(request: req).calculate().routes.first, !Task.isCancelled else { return }
        let km = r.distance / 1000
        drive = (s.id, "\(Self.shortTime(r.expectedTravelTime).replacingOccurrences(of: "m", with: " min")) · "
                 + String(format: km < 10 ? "%.1f km" : "%.0f km", km))
    }

    private func pickedWindow(_ s: NearbyCharger) -> some View {
        let g = group(s)
        let grey = Color(white: 0.55)
        return VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(Color(white: 0.24)).frame(width: 100, height: 4).padding(.top, 10)
                .frame(maxWidth: .infinity)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    if !s.cpo.isEmpty {
                        Text(s.cpo).font(.app(size: 12.5, weight: .medium)).foregroundStyle(grey).lineLimit(1)
                    }
                    Text(s.place.name).font(.app(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                    if !s.place.detail.isEmpty {
                        Text(s.place.detail).font(.app(size: 12.5, weight: .medium)).foregroundStyle(grey).lineLimit(2)
                    }
                }
                Spacer(minLength: 12)
                Button { unpick() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.top, 18)
            if let g {
                HStack(spacing: 6) {
                    PlugCounts(dc: dcCount(s), ac: acCount(s), icon: 12, text: 12.5)
                    Text("· " + String(format: s.km < 10 ? "%.1f km" : "%.0f km", s.km)).font(.app(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(.white).padding(.top, 20)
                if g.kW > 0 {
                    Text("\(Int(g.kW.rounded())) kW max").font(.app(size: 12.5, weight: .medium)).foregroundStyle(grey).padding(.top, 5)
                }
            }
        }
        .padding(.horizontal, 28)
    }

    private func pickedButtons(_ s: NearbyCharger) -> some View {
        let edge = Color(white: 0.18)
        return VStack(spacing: 10) {
            Button { openTrip(s.place) } label: {
                Text("Navigate").font(.app(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 45)
                    .background(RoundedRectangle(cornerRadius: 5).fill(edge))
            }
            Button { send(s.place); unpick() } label: {
                (Text("Send to Car")
                 + Text(drive.flatMap { $0.id == s.id ? " · " + $0.text : nil } ?? "").foregroundColor(Color(white: 0.55)))
                    .font(.app(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity).frame(height: 43)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(edge, lineWidth: 2))
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 28).padding(.bottom, 40)
    }

    private func loadRoute() async {
        guard let p = trip else { return }
        guard let co = coord else { routeNote = "No vehicle position yet"; return }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: co))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        req.transportType = .automobile
        if let when, when > Date() {
            if byArrival { req.arrivalDate = when } else { req.departureDate = when }
        }
        do {
            let found = try await MKDirections(request: req).calculate().routes.first
            if Task.isCancelled || trip != p { return }
            route = found; routeNote = nil
            if let r = found?.polyline.boundingMapRect {
                centred = nil
                aim = MapAim(rect: r.insetBy(dx: -max(r.width * 0.2, 500), dy: -max(r.height * 0.25, 500)))
            }
        } catch {
            if !Task.isCancelled { routeNote = "No driving route found" }
        }
    }

    private var startSoc: Double? { departSoc ?? c.soc }

    /// Which route the elevation belongs to: destination and starting point (about 1 km).
    private var climbKey: String {
        guard let p = trip, let route, let co = coord else { return "" }
        return String(format: "%.2f,%.2f>%.4f,%.4f|%.0f", co.latitude, co.longitude, p.lat, p.lon, route.distance / 5000)
    }

    private func loadClimb() async {
        climb = nil
        let key = climbKey
        guard !key.isEmpty, let line = route?.polyline else { return }
        let found = await Elevation.climb(line, key: key)
        if !Task.isCancelled && key == climbKey { climb = found }
    }

    /// Battery % used per km: the car's real Wh/km from past drives (its rated range until there's enough
    /// history), with the hills spread over the route once the elevation is in.
    private var percentPerKm: Double? {
        guard let route else { return nil }
        let km = route.distance / 1000
        guard km > 0 else { return nil }
        let capacity = (model.health.capacityKWh ?? model.health.originalCapacityKWh).flatMap { $0 > 0 ? $0 : nil }
        let hills = climb.map(Elevation.extraKWh) ?? 0
        var used: Double
        if let capacity, let wh = recents.whPerKm(tripKm: km) {
            used = (km * wh / 1000 + hills) / capacity * 100
        } else if let soc = c.soc, soc > 0, let range = c.rangeKm, range > 0 {
            used = km / (range / soc) + (capacity.map { hills / $0 * 100 } ?? 0)
        } else {
            return nil
        }
        return max(used, 0.01) / km
    }

    /// Charge left on arrival without stopping.
    private var directArrival: Double? {
        guard let route, let start = startSoc, let per = percentPerKm else { return nil }
        return min(100, max(0, start - route.distance / 1000 * per))
    }

    private var needsStops: Bool {
        guard let route, let start = startSoc, let per = percentPerKm else { return false }
        return start - route.distance / 1000 * per < arriveTarget - 0.05
    }

    /// The trip with its charging stops; nil while there are none to show.
    private var plan: ChargePlan? {
        guard needsStops, onRouteKey == chargerKey, let onRoute, let route, let start = startSoc, let per = percentPerKm else { return nil }
        return ChargePlanner.plan(chargers: onRoute, km: route.distance / 1000, seconds: route.expectedTravelTime,
                                  start: start, perKm: per, target: arriveTarget)
    }

    /// Chargers are only looked up when a stop is needed.
    private var chargerKey: String { needsStops ? climbKey : "" }

    private func loadRouteChargers() async {
        planNote = nil; planFailed = false; progress = ""
        let key = chargerKey
        guard !key.isEmpty, key != onRouteKey, let route else { return }
        guard let apiKey = ChargerSearch.key else { planNote = "Add your Open Charge Map key in Menu › Connection to plan charging stops"; return }
        do {
            let found = try await ChargePlanner.chargers(along: route.polyline, routeKm: route.distance / 1000, routeKey: key, key: apiKey) { i, n in
                if !Task.isCancelled { progress = n > 1 ? " \(i) of \(n)" : "" }
            }
            if Task.isCancelled || key != chargerKey { return }
            onRoute = found; onRouteKey = key
        } catch {
            if !Task.isCancelled { planFailed = true; planNote = (error as? APIError)?.message }
        }
    }

    private var tripSeconds: Double? { plan?.total ?? route?.expectedTravelTime }

    private var sendTitle: String {
        guard let route, let tripSeconds else { return "Send to Car" }
        let title = plan?.stops.isEmpty == false ? "Send Charger to Car" : "Send to Car"
        return "\(title) · \(Self.shortTime(tripSeconds)) · " + String(format: "%.1f km", plan?.km ?? route.distance / 1000)
    }

    /// "2h 39m", as in the Tesla app.
    private static func shortTime(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    /// "21:45", or "21:45 on 01 Dec" when it isn't today.
    private static func dayTime(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "HH:mm 'on' dd MMM"
        return f.string(from: d)
    }

    private var scheduleTitle: String {
        guard let when else { return "Leave Now" }
        return (byArrival ? "Arrive by " : "Leave at ") + Self.dayTime(when)
    }

    /// When to set off, worked back from the arrival time.
    private var leaveBy: Date? {
        guard byArrival, let when, let route else { return nil }
        return when.addingTimeInterval(-(plan?.total ?? route.expectedTravelTime))
    }

    private var arrivalTime: Date? {
        if byArrival, let when { return when }
        return tripSeconds.map { (when ?? Date()).addingTimeInterval($0) }
    }

    private var tripTop: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color(white: 0.24)).frame(width: 100, height: 4).padding(.top, 10)
            HStack {
                Button { scheduling = true } label: {
                    HStack(spacing: 8) {
                        Text(scheduleTitle)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    }
                    .font(.app(size: 12.5, weight: .semibold)).foregroundStyle(Color(white: 0.6))
                    .padding(.horizontal, 10).frame(minWidth: 100, minHeight: 27)
                    .background(RoundedRectangle(cornerRadius: 6).fill(TSurface.field))
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 30).padding(.top, 16).padding(.bottom, 18)
        }
    }

    private func tripSheet(_ p: MapPlace) -> some View {
        let blue = Color(red: 0.36, green: 0.52, blue: 0.93)
        let stops = plan?.stops ?? []
        return VStack(spacing: 0) {
            VStack(spacing: stops.isEmpty ? 12 : 0) {
                tripCard {
                    ZStack {
                        Circle().fill(Color(red: 0.13, green: 0.18, blue: 0.31)).frame(width: 28, height: 28)
                        Circle().fill(Theme.blue).frame(width: 15, height: 15).overlay(Circle().stroke(.white, lineWidth: 3))
                    }
                } note: { leaveBy.map { "Leave at " + Self.dayTime($0) } } title: { "Car location" } line: {
                    battery(startSoc)
                    Text("·").foregroundStyle(blue)
                    Button("Set Departure Energy") { settingEnergy = true }.buttonStyle(.plain).foregroundStyle(blue)
                }
                ForEach(stops) { s in
                    tripDots
                    stopRow(s)
                }
                if !stops.isEmpty { tripDots }
                tripCard {
                    Image(systemName: "mappin").font(.system(size: 22, weight: .bold)).foregroundStyle(Color(white: 0.5))
                } title: { p.name } line: {
                    battery(plan?.arrival ?? directArrival)
                    Text("·").foregroundStyle(blue)
                    Button("Set Arrival Energy") { settingArrival = true }.buttonStyle(.plain).foregroundStyle(blue)
                    if let t = arrivalTime {
                        Text("·").foregroundStyle(Color(white: 0.6))
                        Text(Self.dayTime(t).prefix(5)).foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 30).padding(.top, 12)
            if let routeNote { note(routeNote) }
            if needsStops {
                if planFailed {
                    HStack(spacing: 4) {
                        Text((planNote ?? "Couldn't load chargers") + " ·").foregroundStyle(TeslaDark.rowLabel)
                        Button("Retry") { attempt += 1 }.buttonStyle(.plain).foregroundStyle(blue)
                    }
                    .font(.app(size: 12)).multilineTextAlignment(.center).padding(.horizontal, 30).padding(.top, 24)
                }
                else if let planNote { note(planNote) }
                else if onRouteKey != chargerKey { note("Finding chargers on the way…" + progress) }
                else if plan == nil { note("No suitable charger found on the way") }
            }
        }
        .padding(.bottom, 160)   // clear of the buttons
    }

    private var tripDots: some View {
        VStack(spacing: 8) {
            Capsule().fill(Color(white: 0.28)).frame(width: 2, height: 5)
            Capsule().fill(Color(white: 0.28)).frame(width: 2, height: 5)
        }
        .frame(width: 30, height: 24)
        .padding(.leading, 0)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stopRow(_ s: ChargeStop) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Image(systemName: "drop.fill").font(.system(size: 25)).rotationEffect(.degrees(180)).foregroundStyle(.red)
                Image(systemName: "bolt.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).offset(y: -3)
            }
            .frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(s.charger.name) · DC \(Int(s.charger.kW.rounded())) kW")
                    .font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                HStack(spacing: 6) {
                    battery(s.arrive)
                    Text("·").foregroundStyle(Color(white: 0.6))
                    Image(systemName: "bolt.fill").foregroundStyle(Color(white: 0.6))
                    Text("\(Int(s.minutes.rounded())) min").foregroundStyle(Color(white: 0.6))
                    if let t = stopTime(s) {
                        Text("·").foregroundStyle(Color(white: 0.6))
                        Text(Self.dayTime(t).prefix(5)).foregroundStyle(.white)
                    }
                }
                .font(.app(size: 11, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        }
    }

    /// When the car reaches a stop.
    private func stopTime(_ s: ChargeStop) -> Date? {
        let set = byArrival ? leaveBy : (when ?? Date())
        return set?.addingTimeInterval(s.drivenBefore + s.waitedBefore)
    }

    private func tripButtons(_ p: MapPlace) -> some View {
        VStack(spacing: 0) {
            Button {
                if let first = plan?.stops.first?.charger {
                    send(MapPlace(name: first.name, detail: "", lat: first.lat, lon: first.lon))
                } else {
                    send(p)
                }
                closeTrip()
            } label: {
                Text(sendTitle).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity).frame(height: 45)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(red: 0.20, green: 0.41, blue: 1.0)))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 30)
            Button { closeTrip() } label: {
                Text("Cancel").font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 14).padding(.bottom, 46)
        }
    }

    private func tripCard<Icon: View, Line: View>(@ViewBuilder _ icon: () -> Icon, note: () -> String? = { nil }, title: () -> String,
                                                  @ViewBuilder line: () -> Line) -> some View {
        HStack(spacing: 10) {
            icon().frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                if let n = note() { Text(n).font(.app(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.55)) }
                Text(title()).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                HStack(spacing: 6) { line() }.font(.app(size: 11, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.17)))
        }
    }

    @ViewBuilder private func battery(_ pct: Double?) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.28))
            RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.6)).frame(width: 24 * CGFloat(min(max(pct ?? 0, 0), 100)) / 100)
        }
        .frame(width: 24, height: 10)
        Text(pct.map { "\(Int($0.rounded()))%" } ?? "—").foregroundStyle(Color(white: 0.6))
    }

    // MARK: Sheet

    @ViewBuilder private var searchHeader: some View {
        if tab == .charging { chargerHeader } else { navigateHeader }
    }

    private var chargerHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(Color(white: 0.28)).frame(width: 100, height: 4).frame(maxWidth: .infinity).padding(.top, 10)
            HStack {
                Text("Nearby Chargers").font(.app(size: 16, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Button { speed = nil; tab = .recents; level = .middle } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Close")
                .padding(.trailing, -15)
            }
            .padding(.top, 13)
            HStack(spacing: 15) {
                zaps(3, .dc, width: 78)
                zaps(1, .ac, width: 57)
            }
            .padding(.top, 21).padding(.bottom, 18)
        }
        .padding(.horizontal, 30)
    }

    private func zaps(_ count: Int, _ value: ChargerSpeed, width: CGFloat) -> some View {
        let on = speed == value
        return Button { speed = on ? nil : value } label: {
            HStack(spacing: 1) {
                ForEach(0..<count, id: \.self) { _ in Image(systemName: "bolt.fill") }
            }
            .font(.system(size: 12, weight: .bold)).foregroundStyle(on ? .white : Color(white: 0.55))
            .frame(width: width, height: 30)
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color(white: 0.18) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(white: 0.18), lineWidth: on ? 0 : 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value == .dc ? "DC chargers" : "AC chargers")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var shownChargers: [NearbyCharger] {
        chargers.filter { speed == nil || (speed == .dc ? $0.dc != nil : $0.ac != nil) }
    }

    /// The plugs a row and pin describe: AC when filtering AC, otherwise DC if the site has any.
    private func group(_ s: NearbyCharger) -> NearbyCharger.Group? {
        speed == .ac ? s.ac : (s.dc ?? s.ac)
    }

    /// The counts shown for a site: only the filtered kind when filtering.
    private func dcCount(_ s: NearbyCharger) -> Int? { speed == .ac ? nil : s.dc?.plugs }
    private func acCount(_ s: NearbyCharger) -> Int? { speed == .dc ? nil : s.ac?.plugs }

    @ViewBuilder private func chargerRow(_ s: NearbyCharger) -> some View {
        if let g = group(s) {
            let dc = speed != .ac && s.dc != nil
            let grey = Color(white: 0.55)
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    Button { pick(s) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.place.name).font(.app(size: 13, weight: .semibold)).foregroundStyle(.white)
                            if !s.place.detail.isEmpty { Text(s.place.detail) }
                            Text(s.tesla ? (dc ? "Tesla Supercharger" : "Destination Charger") : g.types)
                        }
                        .font(.app(size: 12, weight: .medium)).foregroundStyle(grey).lineLimit(1)
                        .padding(.top, 17)
                        .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    VStack(alignment: .trailing, spacing: 5) {
                        Button { asking = s.place } label: {
                            VStack(spacing: 3) {
                                ChargerPin(dc: dcCount(s), ac: acCount(s), tesla: s.tesla)
                                Text(String(format: s.km < 10 ? "%.1f km" : "%.0f km", s.km))
                                    .font(.app(size: 10.5, weight: .semibold)).foregroundStyle(.white)
                            }
                            .padding(.horizontal, 6)
                            .frame(minWidth: 50, minHeight: 50)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.18)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Send \(s.place.name) to the vehicle")
                        if g.kW > 0 {
                            Text("\(Int(g.kW.rounded())) kW max").font(.app(size: 12, weight: .medium)).foregroundStyle(grey).fixedSize()
                        }
                    }
                    .padding(.top, 15)
                }
                Rectangle().fill(Color(white: 0.17)).frame(height: 1)
            }
            .padding(.horizontal, 30)
        }
    }

    private var navigateHeader: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color(white: 0.28)).frame(width: 100, height: 4).padding(.top, 10)
            NavigateField(query: $query, typing: $typing)
                .padding(.horizontal, 25).padding(.top, 24).padding(.bottom, 16)
            if query.isEmpty {
                HStack(spacing: 0) {
                    tabButton("Recents", .recents)
                    Rectangle().fill(TSurface.line).frame(width: 1, height: 20)
                    tabButton("Charging", .charging)
                }
                .padding(.bottom, 8)
            }
        }
    }

    private var places: some View {
        VStack(spacing: 0) { list }
            .padding(.bottom, typing || !query.isEmpty ? 360 : 40)   // room above the keyboard
    }

    private func tabButton(_ title: String, _ t: Tab) -> some View {
        Button { tab = t } label: {
            Text(title).font(.app(size: 13.5, weight: .semibold))
                .foregroundStyle(tab == t ? .white : Color(white: 0.30))
                .frame(maxWidth: .infinity).frame(height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var list: some View {
        if !query.isEmpty && tab == .recents {
            if results.isEmpty { note(searching ? "Searching…" : "No places found") }
            ForEach(results) { row($0) }
        } else if tab == .recents {
            if recents.places.isEmpty {
                note(recents.loading ? "Reading drives from Tessie…" : (recents.message ?? "No recent destinations yet"))
            }
            ForEach(Array(recents.places.enumerated()), id: \.element.id) { i, p in
                let h = age(p.when)
                if i == 0 || age(recents.places[i - 1].when) != h { header(h) }
                row(p)
            }
        } else {
            if let chargerNote { note(chargerNote) }
            else if !chargers.isEmpty && shownChargers.isEmpty { note(speed == .dc ? "No DC chargers within \(Int(searchKm)) km" : "No AC chargers within \(Int(searchKm)) km") }
            ForEach(shownChargers) { chargerRow($0) }
        }
    }

    private func note(_ t: String) -> some View {
        Text(t).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            .multilineTextAlignment(.center).padding(.horizontal, 30).padding(.top, 24)
    }

    private func header(_ t: String) -> some View {
        HStack(spacing: 20) {
            Text(t).font(.app(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.55)).fixedSize()
            Rectangle().fill(TSurface.line).frame(height: 1)
        }
        .padding(.horizontal, 30).padding(.top, 8).padding(.bottom, 6)
    }

    private func row(_ p: MapPlace) -> some View {
        HStack(spacing: 12) {
            Button { openTrip(p) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.name).font(.app(size: 13.5, weight: .semibold)).foregroundStyle(.white)
                    Text(p.detail).font(.app(size: 11.5, weight: .medium)).foregroundStyle(Color(white: 0.55))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { asking = p } label: {
                VStack(spacing: 4) {
                    Image(systemName: "mappin").font(.system(size: 20, weight: .bold))
                    Text(distance(p)).font(.app(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(Color(white: 0.55))
                .frame(width: 50, height: 50)
                .background(RoundedRectangle(cornerRadius: 6).fill(TSurface.field))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Send to vehicle")
        }
        .padding(.leading, 30).padding(.trailing, 30).padding(.vertical, 10)
    }

    private func distance(_ p: MapPlace) -> String {
        guard let co = coord else { return "—" }
        let m = CLLocation(latitude: co.latitude, longitude: co.longitude).distance(from: CLLocation(latitude: p.lat, longitude: p.lon))
        if m < 1000 { return "\(Int((m / 10).rounded()) * 10) m" }
        return m < 10_000 ? String(format: "%.1f km", m / 1000) : "\(Int((m / 1000).rounded())) km"
    }

    /// "Today", "3 Days Ago", "1 Week Ago"…
    private func age(_ when: Double?) -> String {
        guard let when else { return "Earlier" }
        let cal = Calendar.current
        let d = cal.dateComponents([.day], from: cal.startOfDay(for: Date(timeIntervalSince1970: when)), to: cal.startOfDay(for: Date())).day ?? 0
        if d <= 0 { return "Today" }
        if d == 1 { return "Yesterday" }
        if d < 7 { return "\(d) Days Ago" }
        if d < 30 { return d < 14 ? "1 Week Ago" : "\(d / 7) Weeks Ago" }
        return d < 60 ? "1 Month Ago" : "\(d / 30) Months Ago"
    }

    // MARK: Data

    private var searchKm: Double { area == nil ? ChargerSearch.radiusKm : areaKm }

    /// Where "nearby" is: the phone, or the vehicle when the phone's position isn't available.
    private var here: CLLocationCoordinate2D? { phone.coordinate ?? coord }

    private func loadChargers() async {
        guard tab == .charging else { return }
        guard let key = ChargerSearch.key else {
            chargers = []; chargerNote = "Add your Open Charge Map API key: ☰ › Connection › Open Charge Map"; return
        }
        guard let co = area ?? here else { chargerNote = "No position yet"; return }
        let km = searchKm
        let at = "\(ChargerSearch.spot(co)),\(km)"
        if at == chargersFor && !chargers.isEmpty { chargerNote = nil; return }
        chargerNote = chargers.isEmpty ? "Finding chargers…" : nil
        do {
            var found: [NearbyCharger]
            if area == nil {
                found = try await ChargerSearch.cached(co, key: key)
            } else {
                // Sites around the middle of the map; distances still from you.
                found = try await ChargerSearch.around(co, radius: km, key: key)
                if let me = here {
                    let from = CLLocation(latitude: me.latitude, longitude: me.longitude)
                    for i in found.indices {
                        found[i].km = from.distance(from: CLLocation(latitude: found[i].place.lat, longitude: found[i].place.lon)) / 1000
                    }
                    found.sort { $0.km < $1.km }
                }
            }
            if Task.isCancelled { return }
            chargers = found
            chargersFor = at
            chargerNote = found.isEmpty ? "No chargers listed within \(Int(km)) km" : nil
        } catch {
            if !Task.isCancelled { chargerNote = error.localizedDescription }
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        results = []
        guard !q.isEmpty else { searching = false; return }
        searching = true
        try? await Task.sleep(for: .milliseconds(400))
        if Task.isCancelled { return }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        if let co = coord { req.region = MKCoordinateRegion(center: co, latitudinalMeters: 50_000, longitudinalMeters: 50_000) }
        let found = try? await MKLocalSearch(request: req).start()
        if Task.isCancelled { return }
        results = (found?.mapItems ?? []).map {
            let co = $0.placemark.coordinate
            return MapPlace(name: $0.name ?? q, detail: $0.placemark.title ?? "", lat: co.latitude, lon: co.longitude)
        }
        searching = false
    }

    private func send(_ p: MapPlace) {
        guard let t = TessieClient.configured(), let vin = model.vin else { model.show(.failed("Set up Tessie in My Vehicle settings first")); return }
        model.show(.sending("Sending to the vehicle…"))
        Task {
            do {
                try await t.share(vin, String(format: "%.6f,%.6f", p.lat, p.lon))
                model.show("Sent to the vehicle: \(p.name)")
            } catch {
                model.show(.failed(error))
            }
        }
    }
}

/// The search box, with its own focus so it works inside the scrolling window.
private struct NavigateField: View {
    @Binding var query: String
    @Binding var typing: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold))
            TextField("", text: $query, prompt: Text("Navigate").foregroundColor(Color(white: 0.55)))
                .font(.app(size: 14, weight: .semibold)).foregroundStyle(.white)
                .focused($focused).submitLabel(.search).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = ""; typing = false; focused = false } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
            }
        }
        .foregroundStyle(Color(white: 0.55))
        .padding(.horizontal, 16).frame(height: 41)
        .background(RoundedRectangle(cornerRadius: 6).fill(TSurface.field))
        .onChange(of: focused) { _, on in typing = on }
        .onChange(of: typing) { _, on in if focused != on { focused = on } }
    }
}

// MARK: - Menu › Connection › Open Charge Map

struct OpenChargeMapPage: View {
    @State private var key = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "API key")
                TRow("Key", icon: "key", last: true) {
                    SecureField("Open Charge Map API key", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                        .font(.app(size: 14)).frame(width: 220, alignment: .trailing)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(TSurface.field))
                }
                TFootnote(text: "Create a free key at openchargemap.org → sign in → My Apps → Register an application. It's kept in the iPhone Keychain and never goes into backups.\n\nCharger data: Open Charge Map (openchargemap.org), CC BY 4.0.")
            }
        }
        .teslaPage("Open Charge Map", black: true)
        .onAppear { key = Keychain.get(ChargerSearch.keyName) ?? "" }
        .onDisappear { Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: ChargerSearch.keyName) }
    }
}

// MARK: - Menu › Connection › Open-Meteo

struct OpenMeteoPage: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Elevation")
                TFootnote(text: "Adds the hills to the arrival estimate on My Car › Location. One request per new destination, then kept on the iPhone. No key needed.\n\nElevation data: Open-Meteo.com, CC BY 4.0.")
            }
        }
        .teslaPage("Open-Meteo", black: true)
    }
}

// MARK: - Trip page pop-ups

private struct SchedulePage: View {
    @Binding var when: Date?
    @Binding var byArrival: Bool
    let travel: TimeInterval
    @Environment(\.dismiss) private var dismiss
    @State private var arrival = false
    @State private var leave = Date()
    @State private var arrive = Date()
    @State private var changed = false

    private var earliestArrival: Date { Date().addingTimeInterval(travel) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Schedule").font(.app(size: 14.5, weight: .semibold))
                HStack {
                    Button { save() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Back")
                    Spacer()
                }
                .padding(.leading, 18)
            }
            .frame(height: 44).padding(.top, 9)

            HStack(spacing: 0) {
                segment("Departure", false)
                segment("Arrival", true)
            }
            .padding(1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.13)))
            .padding(.top, 12)

            Rectangle().fill(Color(white: 0.18)).frame(height: 1).padding(.top, 30)

            HStack {
                Text(arrival ? "Arrive by" : "Leave at").font(.app(size: 12.5, weight: .semibold))
                Spacer()
                Text(label(arrival ? arrive : leave)).font(.app(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.36, green: 0.52, blue: 0.93))
                    .frame(width: 100, height: 27)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.18, green: 0.18, blue: 0.21)))
            }
            .padding(.top, 35)

            Group {
                if arrival {
                    QuarterWheel(date: Binding(get: { arrive }, set: { arrive = $0; changed = true }), minimum: earliestArrival)
                        .id("arrival")
                } else {
                    QuarterWheel(date: Binding(get: { leave }, set: { leave = $0; changed = true }), minimum: Date())
                        .id("departure")
                }
            }
            .frame(maxWidth: .infinity).frame(height: 216)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.13)))
            .padding(.top, 10)

            Spacer()
            Button { when = nil; byArrival = false; dismiss() } label: {
                Text("Cancel and Leave Now").font(.app(size: 12.5, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 45)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.17)))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 6)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 30)
        .background(TSurface.page.ignoresSafeArea())
        .onAppear {
            let step = 15.0 * 60
            let soonest = Date(timeIntervalSince1970: (earliestArrival.timeIntervalSince1970 / step).rounded(.up) * step)
            arrival = byArrival
            leave = !byArrival ? (when ?? Date()) : Date()
            arrive = byArrival ? (when ?? soonest) : soonest
        }
    }

    private func segment(_ title: String, _ value: Bool) -> some View {
        Button { if arrival != value { arrival = value; changed = true } } label: {
            Text(title).font(.app(size: 12.5, weight: .semibold))
                .foregroundStyle(arrival == value ? .white : Color(white: 0.55))
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 4).fill(arrival == value ? Color(white: 0.21) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func label(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d, HH:mm"
        return f.string(from: d)
    }

    /// Keeps the chosen time; a departure that isn't in the future means Leave Now.
    private func save() {
        if changed {
            if arrival { when = arrive; byArrival = true }
            else { when = leave > Date().addingTimeInterval(60) ? leave : nil; byArrival = false }
        }
        dismiss()
    }
}

/// The iOS date-and-time wheel in 15-minute steps.
private struct QuarterWheel: UIViewRepresentable {
    @Binding var date: Date
    let minimum: Date

    func makeUIView(context: Context) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.datePickerMode = .dateAndTime
        picker.preferredDatePickerStyle = .wheels
        picker.minuteInterval = 15
        picker.locale = Locale(identifier: "en_GB")
        picker.minimumDate = minimum
        picker.date = date
        picker.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return picker
    }

    func updateUIView(_ picker: UIDatePicker, context: Context) {
        context.coordinator.parent = self
        // Only when set from outside, so a spinning wheel isn't interrupted.
        if abs(picker.date.timeIntervalSince(date)) >= 15 * 60 { picker.date = date }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: QuarterWheel
        init(_ parent: QuarterWheel) { self.parent = parent }
        @MainActor @objc func changed(_ picker: UIDatePicker) { parent.date = picker.date }
    }
}

/// "Set Energy", as in the Tesla app: a panel over the dimmed trip page.
private struct SetEnergyPanel: View {
    let what: String             // "departure" or "arrival"
    let initial: Double
    let live: Double?            // the car's charge now: offers "Use LIVE"
    @Binding var shown: Bool
    let save: (Double) -> Void
    @State private var value = 0.0

    var body: some View {
        VStack(spacing: 0) {
            Color.black.opacity(0.6).contentShape(Rectangle()).onTapGesture { shown = false }
            VStack(spacing: 0) {
                ZStack {
                    Text("Set Energy").font(.app(size: 13.5, weight: .semibold))
                    HStack {
                        Button { shown = false } label: {
                            Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color(white: 0.4))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Back")
                        Spacer()
                    }
                    .padding(.leading, 10)
                }
                .frame(height: 59)
                Rectangle().fill(Color(white: 0.2)).frame(height: 1)
                HStack(spacing: 10) {
                    Text("Set target energy at \(what) (\(Int(value))%)").font(.app(size: 13, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if let now = live?.rounded(), value != now {
                        Button { value = now } label: {
                            Text("Use LIVE").font(.app(size: 11, weight: .semibold)).foregroundStyle(TSurface.green)
                                .padding(.horizontal, 10).frame(height: 24)
                                .background(Capsule().fill(TSurface.green.opacity(0.18)))
                                .fixedSize()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 24)
                .padding(.horizontal, 30).padding(.top, 27)
                EnergySlider(value: $value)
                    .padding(.horizontal, 12)
                    .frame(height: 50)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.27)))
                    .padding(.horizontal, 30).padding(.top, 16)
                Button { save(value); shown = false } label: {
                    Text("Save").font(.app(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 45)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color(red: 0.20, green: 0.41, blue: 1.0)))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 30).padding(.top, 20)
                .padding(.bottom, 44)
            }
            .background(TSurface.page)
        }
        .foregroundStyle(.white)
        .onAppear { value = initial.rounded() }
    }
}

private struct EnergySlider: View {
    @Binding var value: Double

    var body: some View {
        GeometryReader { g in
            let knob: CGFloat = 21
            let x = knob / 2 + (g.size.width - knob) * CGFloat(value / 100)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.36)).frame(height: 6)
                Capsule().fill(.white).frame(width: x, height: 6)
                Circle().fill(Color(white: 0.86)).overlay(Circle().stroke(.white, lineWidth: 2.5))
                    .frame(width: knob, height: knob).offset(x: x - knob / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                value = (Double(min(max((d.location.x - knob / 2) / (g.size.width - knob), 0), 1)) * 100).rounded()
            })
        }
        .accessibilityElement()
        .accessibilityLabel("Target energy")
        .accessibilityValue("\(Int(value)) percent")
        .accessibilityAdjustableAction { value = min(100, max(0, value + ($0 == .increment ? 1 : -1))) }
    }
}
