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
    private struct Saved: Codable { var places: [MapPlace] = []; var readTo: Double = 0 }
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

    func sync(redownload: Bool = false) async {
        guard !loading, let t = TessieClient.configured(),
              let vin = UserDefaults.standard.string(forKey: TessieClient.vinKey), !vin.isEmpty else { return }
        loading = true
        defer { loading = false }
        let now = Date().timeIntervalSince1970
        var q = ["distance_format": "km", "timezone": TimeZone.current.identifier]
        if !redownload && saved.readTo > 0 {
            q["from"] = "\(Int(saved.readTo - 86400))"; q["to"] = "\(Int(now))"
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

    static func nearby(_ co: CLLocationCoordinate2D, key: String) async throws -> [MapPlace] {
        var c = URLComponents(string: "https://api.openchargemap.io/v3/poi/")!
        c.queryItems = ["output": "json", "latitude": "\(co.latitude)", "longitude": "\(co.longitude)", "distance": "100",
                        "distanceunit": "KM", "maxresults": "40", "compact": "false", "verbose": "false"]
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
        return list.compactMap { poi in
            guard let a = poi["AddressInfo"] as? [String: Any],
                  let la = (a["Latitude"] as? NSNumber)?.doubleValue, let lo = (a["Longitude"] as? NSNumber)?.doubleValue else { return nil }
            let town = [a["AddressLine1"] as? String, a["Town"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            let info = summary(poi["Connections"] as? [[String: Any]] ?? [])
            return MapPlace(name: a["Title"] as? String ?? "Charger", detail: info.isEmpty ? town : info, lat: la, lon: lo)
        }
    }

    /// "DC 180 kW · CCS2 · 2 plugs" for the site's fastest connector.
    private static func summary(_ list: [[String: Any]]) -> String {
        func n(_ c: [String: Any], _ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
        guard let best = list.max(by: { (n($0, "PowerKW") ?? 0) < (n($1, "PowerKW") ?? 0) }) else { return "" }
        var out: [String] = []
        let dc = n(best, "CurrentTypeID") == 30
        if let kw = n(best, "PowerKW"), kw > 0 { out.append((dc ? "DC " : "AC ") + "\(Int(kw.rounded())) kW") }
        else if dc { out.append("DC") }
        switch Int(n(best, "ConnectionTypeID") ?? 0) {
        case 33: out.append("CCS2")
        case 32: out.append("CCS1")
        case 25, 1036: out.append("Type 2")
        case 2: out.append("CHAdeMO")
        case 27, 30: out.append("Tesla")
        default: break
        }
        let plugs = list.reduce(0) { $0 + Int(n($1, "Quantity") ?? 1) }
        out.append(plugs == 1 ? "1 plug" : "\(plugs) plugs")
        return out.joined(separator: " · ")
    }
}

// MARK: - The phone's position

private final class PhonePosition: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var coordinate: CLLocationCoordinate2D?
    override init() { super.init(); manager.delegate = self }
    func start() { manager.requestWhenInUseAuthorization(); manager.startUpdatingLocation() }
    func stop() { manager.stopUpdatingLocation() }
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { coordinate = l.last?.coordinate }
}

// MARK: - Page

struct CarLocationPage: View {
    @ObservedObject var model: CarModel
    @ObservedObject private var recents = RecentPlaces.shared
    @StateObject private var phone = PhonePosition()
    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition = .automatic
    @State private var satellite = true
    @State private var onPhone = false
    @State private var tab = Tab.recents
    @State private var level = Level.middle
    @GestureState private var drag: CGFloat = 0
    @State private var query = ""
    @State private var results: [MapPlace] = []
    @State private var searching = false
    @State private var chargers: [MapPlace] = []
    @State private var chargersFor = ""
    @State private var chargerNote: String?
    @State private var asking: MapPlace?
    @FocusState private var typing: Bool
    // Trip page (a Recent, charger or search result was picked)
    @State private var trip: MapPlace?
    @State private var route: MKRoute?
    @State private var routeNote: String?
    @State private var depart: Date?          // nil = leave now
    @State private var departSoc: Double?     // nil = the car's charge now
    @State private var editing: TripEdit?
    @Environment(\.openURL) private var openURL
    private var c: CarSnapshot { model.car }

    private enum Tab { case recents, charging }
    private enum Level { case low, middle, high }
    private enum TripEdit: String, Identifiable { case time, energy; var id: String { rawValue } }

    private var coord: CLLocationCoordinate2D? {
        guard let la = c.lat, let lo = c.lon else { return nil }
        return CLLocationCoordinate2D(latitude: la, longitude: lo)
    }

    var body: some View {
        GeometryReader { g in
            let full = g.size.height + g.safeAreaInsets.bottom
            let heights: [Level: CGFloat] = trip == nil
                ? [.low: 217, .middle: 327, .high: full - 1]
                : [.middle: 390, .high: full + 5]
            let height = min(max((heights[level] ?? 327) - drag, heights.values.min()!), heights.values.max()!)
            ZStack(alignment: .bottom) {
                // The map ends under the sheet's top, so a centred pin stays in view.
                map
                    .padding(.bottom, min(height, heights[.middle]!) - 20)
                    .ignoresSafeArea()
                topButtons
                    .frame(maxHeight: .infinity, alignment: .top)
                Group {
                    if let trip { tripSheet(trip, heights) } else { sheet(heights) }
                }
                    .frame(height: height)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20)
                        .fill(TSurface.page).ignoresSafeArea(edges: .bottom))
                    .ignoresSafeArea(.container, edges: .bottom)
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: level)
        }
        .background(TSurface.page.ignoresSafeArea())
        .ignoresSafeArea(.keyboard)
        .onAppear { phone.start(); if let co = coord { camera = region(co) } }
        .onDisappear { phone.stop() }
        .onChange(of: "\(c.lat ?? 0),\(c.lon ?? 0)") { _, _ in
            if trip == nil && !onPhone, let co = coord { camera = region(co) }
        }
        .task { await recents.sync() }
        .task(id: tab == .charging ? String(format: "%.2f,%.2f", c.lat ?? 0, c.lon ?? 0) : "") { await loadChargers() }
        .task(id: query) { await search() }
        .task(id: "\(trip?.id ?? "")|\(depart?.timeIntervalSince1970 ?? 0)") { await loadRoute() }
        .sheet(item: $editing) { e in
            Group {
                if e == .time { DepartTimeSheet(depart: $depart) }
                else { DepartEnergySheet(soc: $departSoc, now: c.soc ?? 0) }
            }
            .presentationDetents([.height(330)])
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

    // MARK: Map

    private func region(_ co: CLLocationCoordinate2D) -> MapCameraPosition {
        .region(MKCoordinateRegion(center: co, latitudinalMeters: 350, longitudinalMeters: 350))
    }

    private var map: some View {
        Map(position: $camera) {
            UserAnnotation()
            if let co = coord {
                Annotation("", coordinate: co, anchor: .center) {
                    ZStack {
                        Circle().fill(CarColors.red).frame(width: 30, height: 30)
                            .overlay(Circle().stroke(.white, lineWidth: 2.5))
                            .shadow(color: .black.opacity(0.5), radius: 4)
                        Image(systemName: "location.north.fill")
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .rotationEffect(.degrees(c.heading ?? 0))   // points the way the car faces
                    }
                    .padding(7)
                    .contentShape(Circle())
                    .onTapGesture { copyPosition(co) }
                    .accessibilityLabel("Copy the vehicle's coordinates")
                }
            }
            if let route { MapPolyline(route.polyline).stroke(Color(red: 0.07, green: 0.33, blue: 0.75), lineWidth: 7) }
            if tab == .charging && trip == nil {
                ForEach(chargers) { p in
                    Marker(p.name, systemImage: "bolt.fill", coordinate: p.coordinate).tint(TSurface.green)
                }
            }
            if let p = trip { Marker(p.name, coordinate: p.coordinate).tint(Color(white: 0.55)) }
        }
        .mapStyle(satellite ? .hybrid(elevation: .flat) : .standard(elevation: .flat))
        .mapControls { }
        .environment(\.colorScheme, .dark)
    }

    // MARK: Top buttons

    private var topButtons: some View {
        HStack(alignment: .top, spacing: 0) {
            square("chevron.left", "Back") { if trip == nil { dismiss() } else { closeTrip() } }
            Spacer(minLength: 8)
            if trip != nil {
                Text(street).font(.app(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    .padding(.horizontal, 14).frame(minWidth: 161, minHeight: 40)
                    .background(RoundedRectangle(cornerRadius: 6).fill(TSurface.page))
                Spacer(minLength: 8)
                Color.clear.frame(width: 40, height: 40)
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
            VStack(spacing: 10) {
                square("arrowshape.turn.up.right.circle.fill", "Navigate to the vehicle in Waze", tint: Color(white: 0.55)) { openWaze() }
                    .disabled(coord == nil)
                square(onPhone ? "location.fill" : "location.north.fill", "Centre the map") { recentre() }
                square("globe.asia.australia.fill", "Map style") { satellite.toggle() }
                square("bolt.circle.fill", "Chargers", tint: tab == .charging ? .white : Color(white: 0.55)) {
                    typing = false; query = ""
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
        if !onPhone, let co = coord, camera.region?.center.latitude == co.latitude, let me = phone.coordinate {
            onPhone = true
            withAnimation { camera = region(me) }
        } else if let co = coord {
            onPhone = false
            withAnimation { camera = region(co) }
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
        route = nil; routeNote = nil; depart = nil; departSoc = nil
        trip = p; level = .middle
        withAnimation { camera = region(p.coordinate) }
    }

    private func closeTrip() {
        trip = nil; route = nil; level = .middle
        if let co = coord { withAnimation { camera = region(co) } }
    }

    private func loadRoute() async {
        guard let p = trip else { return }
        guard let co = coord else { routeNote = "No vehicle position yet"; return }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: co))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        req.transportType = .automobile
        if let depart, depart > Date() { req.departureDate = depart }
        do {
            let found = try await MKDirections(request: req).calculate().routes.first
            if Task.isCancelled || trip != p { return }
            route = found; routeNote = nil
            if let r = found?.polyline.boundingMapRect {
                withAnimation { camera = .rect(r.insetBy(dx: -max(r.width * 0.2, 500), dy: -max(r.height * 0.25, 500))) }
            }
        } catch {
            if !Task.isCancelled { routeNote = "No driving route found" }
        }
    }

    private var startSoc: Double? { departSoc ?? c.soc }

    /// Charge left on arrival, from the car's rated range.
    private var arrivalSoc: Double? {
        guard let route, let start = startSoc, let soc = c.soc, soc > 0, let range = c.rangeKm, range > 0 else { return nil }
        return max(0, start - route.distance / 1000 / (range / soc))
    }

    private var sendTitle: String {
        guard let route else { return "Send to Car" }
        return "Send to Car · \(Self.shortTime(route.expectedTravelTime)) · " + String(format: "%.1f km", route.distance / 1000)
    }

    /// "2h 39m", as in the Tesla app.
    private static func shortTime(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    private func tripSheet(_ p: MapPlace, _ heights: [Level: CGFloat]) -> some View {
        let blue = Color(red: 0.36, green: 0.52, blue: 0.93)
        return VStack(spacing: 0) {
            Capsule().fill(Color(white: 0.24)).frame(width: 100, height: 4).padding(.top, 10)
            HStack {
                Button { editing = .time } label: {
                    HStack(spacing: 8) {
                        Text(depart.map { "Leave " + $0.formatted(Calendar.current.isDateInToday($0) ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated).hour().minute()) } ?? "Leave Now")
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    }
                    .font(.app(size: 12.5, weight: .semibold)).foregroundStyle(Color(white: 0.6))
                    .padding(.horizontal, 10).frame(minWidth: 100, minHeight: 27)
                    .background(RoundedRectangle(cornerRadius: 6).fill(TSurface.field))
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 30).padding(.top, 16)

            VStack(spacing: 12) {
                tripCard {
                    ZStack {
                        Circle().fill(Color(red: 0.13, green: 0.18, blue: 0.31)).frame(width: 28, height: 28)
                        Circle().fill(Theme.blue).frame(width: 15, height: 15).overlay(Circle().stroke(.white, lineWidth: 3))
                    }
                } title: { "Car location" } line: {
                    battery(startSoc)
                    Text("·").foregroundStyle(blue)
                    Button("Set Departure Energy") { editing = .energy }.buttonStyle(.plain).foregroundStyle(blue)
                }
                tripCard {
                    Image(systemName: "mappin").font(.system(size: 22, weight: .bold)).foregroundStyle(Color(white: 0.5))
                } title: { p.name } line: {
                    battery(arrivalSoc)
                    if let route {
                        Text("·").foregroundStyle(Color(white: 0.6))
                        Text((depart ?? Date()).addingTimeInterval(route.expectedTravelTime).formatted(date: .omitted, time: .shortened))
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 30).padding(.top, 30)
            if let routeNote { note(routeNote) }
            Spacer(minLength: 0)
            Button { send(p); closeTrip() } label: {
                Text(sendTitle).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 45)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.20, green: 0.41, blue: 1.0)))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 30)
            Button { closeTrip() } label: {
                Text("Cancel").font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 14).padding(.bottom, 45)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(sheetDrag(heights))    // swipes anywhere on the trip page
        .clipped()
    }

    private func tripCard<Icon: View, Line: View>(@ViewBuilder _ icon: () -> Icon, title: () -> String,
                                                  @ViewBuilder line: () -> Line) -> some View {
        HStack(spacing: 10) {
            icon().frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(title()).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                HStack(spacing: 6) { line() }.font(.app(size: 11, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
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

    private func sheetDrag(_ heights: [Level: CGFloat]) -> some Gesture {
        DragGesture(coordinateSpace: .global)
            .updating($drag) { v, s, _ in s = v.translation.height }
            .onEnded { v in
                let end = (heights[level] ?? 327) - v.predictedEndTranslation.height
                level = heights.min { abs($0.value - end) < abs($1.value - end) }?.key ?? .middle
                if level == .low { typing = false }
            }
    }

    // MARK: Sheet

    private func sheet(_ heights: [Level: CGFloat]) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Capsule().fill(Color(white: 0.28)).frame(width: 100, height: 4).padding(.top, 10)
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold))
                    TextField("", text: $query, prompt: Text("Navigate").foregroundColor(Color(white: 0.55)))
                        .font(.app(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .focused($typing).submitLabel(.search).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = ""; typing = false } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(Color(white: 0.55))
                .padding(.horizontal, 16).frame(height: 41)
                .background(RoundedRectangle(cornerRadius: 6).fill(TSurface.field))
                .padding(.horizontal, 25).padding(.top, 24)
            }
            .padding(.bottom, 16)
            .contentShape(Rectangle())
            .gesture(sheetDrag(heights))
            .onChange(of: typing) { _, on in if on { level = .high } }

            if query.isEmpty {
                HStack(spacing: 0) {
                    tabButton("Recents", .recents)
                    Rectangle().fill(TSurface.line).frame(width: 1, height: 20)
                    tabButton("Charging", .charging)
                }
                .padding(.bottom, 8)
            }
            ScrollView {
                LazyVStack(spacing: 0) { list }
                    .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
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
        if !query.isEmpty {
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
            if !chargers.isEmpty {
                header("Nearby")
                ForEach(chargers) { row($0) }
                Text("Data: Open Charge Map").font(.app(size: 11)).foregroundStyle(TeslaDark.dim).padding(.top, 14)
            }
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

    private func loadChargers() async {
        guard tab == .charging else { return }
        guard let key = ChargerSearch.key else {
            chargers = []; chargerNote = "Add your Open Charge Map API key: ☰ › Connection › Open Charge Map"; return
        }
        guard let co = coord else { chargerNote = "No vehicle position yet"; return }
        let at = String(format: "%.2f,%.2f", co.latitude, co.longitude)
        if at == chargersFor && !chargers.isEmpty { chargerNote = nil; return }
        chargerNote = chargers.isEmpty ? "Finding chargers…" : nil
        do {
            let found = try await ChargerSearch.nearby(co, key: key)
            let here = CLLocation(latitude: co.latitude, longitude: co.longitude)
            chargers = found.sorted {
                here.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lon)) < here.distance(from: CLLocation(latitude: $1.lat, longitude: $1.lon))
            }
            chargersFor = at
            chargerNote = chargers.isEmpty ? "No chargers listed within 100 km" : nil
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
                TFootnote(text: "Create a free key at openchargemap.org → sign in → My Apps → Register an application. It's kept in the iPhone Keychain and never goes into backups.")
            }
        }
        .teslaPage("Open Charge Map", black: true)
        .onAppear { key = Keychain.get(ChargerSearch.keyName) ?? "" }
        .onDisappear { Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: ChargerSearch.keyName) }
    }
}

// MARK: - Trip page pop-ups

private struct DepartTimeSheet: View {
    @Binding var depart: Date?
    @Environment(\.dismiss) private var dismiss
    @State private var time = Date()

    var body: some View {
        VStack(spacing: 8) {
            DatePicker("Leave at", selection: $time, in: Date().addingTimeInterval(-60)...)
                .datePickerStyle(.wheel).labelsHidden()
            Button("Set time") { depart = time; dismiss() }.buttonStyle(.borderedProminent)
            Button("Leave Now") { depart = nil; dismiss() }.padding(.top, 4)
        }
        .padding()
        .onAppear { time = depart ?? Date() }
    }
}

private struct DepartEnergySheet: View {
    @Binding var soc: Double?
    let now: Double
    @Environment(\.dismiss) private var dismiss
    @State private var value = 0.0

    var body: some View {
        VStack(spacing: 18) {
            Text("Departure Energy").font(.app(size: 15, weight: .semibold))
            Text("\(Int(value))%").font(.app(size: 44, weight: .light))
            Slider(value: $value, in: 0...100, step: 1)
            Button("Set") { soc = value; dismiss() }.buttonStyle(.borderedProminent)
            Button("Use current \(Int(now))%") { soc = nil; dismiss() }
        }
        .padding(24)
        .onAppear { value = (soc ?? now).rounded() }
    }
}
