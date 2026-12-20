import SwiftUI
import MapKit
import Charts

/// Fourth page (swipe left from Simulation): Trip Calculator, Tesla Energy style (design E, build 311).
/// How fast the Tesla can go on a round trip and still cost no more than the petrol car's fuel:
/// the petrol money pays the home recharge first, the rest buys DC energy (TripMath in Core).
enum TripKeys {
    static let distance = "trip.distanceKm"
    static let mode = "trip.mode"                 // old: 0 = consumption, 1 = speed (unused since 321)
    static let planMode = "trip.planMode"         // 0 = My driving, 1 = Petrol match (build 321)
    static let petrolPrice = "trip.petrolPrice"   // String, RM/L
    static let petrolKmL = "trip.petrolKmL"       // Double, 8...20: the old car for Petrol match
    static let drivingKmL = "trip.drivingKmL"     // Double, 8...20: the old car for My driving (build 323, default 16)
    static let homeRate = "trip.homeRate"         // String, RM/kWh
    static let dcRate = "trip.dcRate"             // String, RM/kWh
    static let homeEff = "trip.homeEffPct"        // Double, 85...95
    static let dcEff = "trip.dcEffPct"            // Double, 90...100
    static let endSoc = "trip.endSocPct"          // Int
    static let samples = "trip.samples"           // "110:140;120:160"
    static let startSoc = "trip.startSocPct"      // Int, leave home with (default 100)
    static let reserve = "trip.reservePct"        // Int, lowest battery between charges (default 20)
    static let maxCharge = "trip.maxChargePct"    // Int, charge up to at a stop (default 90)
    static let destCharge = "trip.destCharge"     // Bool, charge where you stay (build 326, default off)
    static let destLeave = "trip.destLeavePct"    // Int, charge at a destination up to (default 100)
    static let destRate = "trip.destRate"         // String, RM/kWh at a destination charger (default 0.99)
    static let fastOnly = "trip.fastOnly"         // Bool, charge only in the fast part of the curve (build 326, default off)

    static let destinations = "trip.destinations" // "name|km;name|km" picked on the map, km from home along the route
    static let destDistance = "trip.destDistanceKm" // trip distance those destinations belong to

    /// Destinations picked on the map, shown on the Charging plan route. Only valid while the trip distance
    /// is still the one the map gave (bars and slider change it by steps of 10 or 100 km).
    static func destinations(_ s: String) -> [(name: String, km: Double)] {
        s.split(separator: ";").compactMap { p in
            let f = p.split(separator: "|", omittingEmptySubsequences: false)
            guard f.count == 2, let km = Double(f[1]) else { return nil }
            return (String(f[0]), km)
        }
    }
    static func encode(_ d: [(name: String, km: Double)]) -> String {
        d.map { "\($0.name.replacingOccurrences(of: ";", with: ",").replacingOccurrences(of: "|", with: "/"))|\(Int($0.km.rounded()))" }
            .joined(separator: ";")
    }

    static let maxKm = 1500.0
    static let fallbackCapacity = 80.4            // kWh, until Tessie's battery health has been read

    static func samples(_ s: String) -> [(speed: Double, whPerKm: Double)] {
        s.split(separator: ";").compactMap { p in
            let f = p.split(separator: ":").map { parseNumber(String($0)) }
            guard f.count == 2, let v = f[0], let w = f[1] else { return nil }
            return (v, w)
        }
    }
}

struct TripPage: View {
    @ObservedObject var car: CarModel
    @ObservedObject var myHome: MyHomeModel
    @ObservedObject private var recents = RecentPlaces.shared
    @AppStorage("trip.view") private var tripView = 1             // 0 = Town (Tesla vs Mazda sliders), 1 = Travel (route), build 337
    @AppStorage(TripKeys.planMode) private var planMode = 0       // 0 = My driving, 1 = Petrol match
    @AppStorage(TripKeys.petrolPrice) private var petrolPrice = "1.99"
    @AppStorage(TripKeys.petrolKmL) private var petrolKmL = 11.0
    @AppStorage(TripKeys.drivingKmL) private var drivingKmL = 16.0
    @AppStorage(TripKeys.homeRate) private var homeRate = "0.55"
    @AppStorage(TripKeys.dcRate) private var dcRate = "0.99"
    @AppStorage(TripKeys.homeEff) private var homeEff = 90.0
    @AppStorage(TripKeys.dcEff) private var dcEff = 95.0
    @AppStorage(TripKeys.endSoc) private var endSoc = 20
    @AppStorage(TripKeys.samples) private var samplesText = "110:140;120:160"
    @AppStorage(TripKeys.startSoc) private var startSoc = 100
    @AppStorage(TripKeys.reserve) private var reserve = 20
    @AppStorage(TripKeys.maxCharge) private var maxCharge = 90
    @AppStorage(TripKeys.destCharge) private var destCharge = false
    @AppStorage(TripKeys.destLeave) private var destLeave = 100
    @AppStorage(TripKeys.destRate) private var destRate = "0.99"
    @AppStorage(TripKeys.fastOnly) private var fastOnly = false
    @State private var route: TripRouteData? = TripRouteData.load()
    @State private var climb: Elevation.Climb?
    @State private var onRoute: [RouteCharger]?
    @State private var onRouteKey = ""
    @State private var planNote: String?
    @State private var progress = ""
    @State private var showMap = false
    @State private var showDCInfo = false
    @State private var confirmReset = false
    @State private var holdKm: Double?   // build 326: tap and hold on the battery graph

    private var capacity: Double { car.health.capacityKWh ?? TripKeys.fallbackCapacity }
    private var usable: Double { capacity * ChargeSession.usableShare }

    private func inputs(_ km: Double) -> TripMath.Inputs {
        TripMath.Inputs(distanceKm: km, petrolPrice: parseNumber(petrolPrice) ?? 0, petrolKmPerL: petrolKmL,
                        batteryKWh: usable, homeRate: parseNumber(homeRate) ?? 0, dcRate: parseNumber(dcRate) ?? 0,
                        homeEff: homeEff / 100, dcEff: dcEff / 100, endSoc: Double(endSoc) / 100, startSoc: Double(startSoc) / 100,
                        samples: TripKeys.samples(samplesText))
    }

    // MARK: Route maths (the same pieces Navigate uses: Apple Maps route, Open-Meteo hills, Open Charge Map chargers)

    private var km: Double { route?.km ?? 0 }
    private var hillsKWh: Double { max(0, climb.map(Elevation.extraKWh) ?? 0) }
    private var hillsWh: Double { km > 0 ? hillsKWh * 1000 / km : 0 }

    /// The car's rated Wh/km from its current charge and range, used until Tessie drive history is long enough.
    private var ratedWh: Double? {
        guard let soc = car.car.soc, soc > 0, let range = car.car.rangeKm, range > 0 else { return nil }
        return capacity * 10 * soc / range
    }
    private var historyWh: Double? { km > 0 ? recents.whPerKm(tripKm: km) : nil }

    /// My driving: the real Wh/km of the last 90 days (Navigate's number) plus the hills on this route.
    private var drivingWh: Double? {
        guard km > 0, let base = historyWh ?? ratedWh else { return nil }
        return base + hillsWh
    }
    /// Petrol match: the average Wh/km that costs the same as petrol, hills included.
    private var match: TripMath.Result? { km > 0 ? TripMath.calculate(inputs(km)) : nil }
    /// Flat-road cruising speed at that average: the hills take their share of the budget first.
    private var matchSpeed: Double? {
        guard let m = match, let f = TripMath.fit(TripKeys.samples(samplesText)) else { return nil }
        return TripMath.speed(forWhPerKm: m.maxWhPerKm - hillsWh, a: f.a, b: f.b)
    }

    private var planWh: Double? { planMode == 0 ? drivingWh : match?.maxWhPerKm }
    private var percentPerKm: Double? { planWh.map { $0 / 1000 / usable * 100 } }
    private var needsStops: Bool {
        guard let p = percentPerKm else { return false }
        return Double(startSoc) - km * p < Double(endSoc) - 0.05
    }
    /// Chargers are only looked up when a stop is needed.
    private var chargerKey: String { needsStops ? (route?.key ?? "") : "" }

    private var plan: ChargePlan? {
        guard needsStops, let route, let p = percentPerKm, onRouteKey == chargerKey, let onRoute else { return nil }
        return ChargePlanner.planTrip(chargers: onRoute, km: route.km, seconds: route.seconds, start: Double(startSoc), perKm: p,
                                      target: Double(endSoc), reserve: Double(reserve), maxCharge: Double(maxCharge),
                                      destinations: route.stops.map(\.km), destHasCharger: route.stops.map { $0.charger ?? true }, destLeave: destCharge ? Double(destLeave) : nil, fast: fastOnly)
    }
    private var arrivalSoc: Double? {
        if let plan { return plan.arrival }
        guard let p = percentPerKm else { return nil }
        return max(0, Double(startSoc) - km * p)
    }
    /// Why there is no plan yet: loading, no key, or no chain of chargers reaches the end.
    private var statusNote: String? {
        guard route != nil else { return nil }
        guard planWh != nil else { return "Needs drive history from Tessie, or the car's range" }
        guard needsStops, plan == nil else { return nil }
        if let planNote { return planNote }
        if onRouteKey != chargerKey { return "Finding chargers along the route\(progress)…" }
        return "No chargers along the route reach the end with these settings"
    }

    /// My driving: what this trip costs at your usual Wh/km, with the real charging stops.
    private var drivingResult: TripMath.Result? {
        guard let wh = drivingWh, let arrive = arrivalSoc, km > 0, statusNote == nil else { return nil }
        let price = parseNumber(petrolPrice) ?? 0
        guard drivingKmL > 0, price > 0 else { return nil }
        var dcKWh = plan?.stops.reduce(0) { $0 + ($1.leave - $1.arrive) / 100 * usable } ?? 0
        let destKWh = (plan?.destinations ?? []).filter { $0.nearby == nil }.reduce(0) { $0 + ($1.leave - $1.arrive) / 100 * usable }
        let nearKWh = (plan?.destinations ?? []).filter { $0.nearby != nil }.reduce(0) { $0 + ($1.leave - $1.arrive) / 100 * usable }
        let homeKWh = max(0, (Double(startSoc) - arrive) / 100 * usable)
        let homeCost = homeKWh / (homeEff / 100) * (parseNumber(homeRate) ?? 0)
        let dcCost = dcKWh / (dcEff / 100) * (parseNumber(dcRate) ?? 0)
            + destKWh / (homeEff / 100) * (parseNumber(destRate) ?? 0)   // destination charging counts with the public cost
            + nearKWh / (dcEff / 100) * (parseNumber(dcRate) ?? 0)       // a public charger near the destination
        dcKWh += destKWh + nearKWh
        let litres = km / drivingKmL
        return TripMath.Result(budget: litres * price, litres: litres, homeKWh: homeKWh, homeCost: homeCost, dcKWh: dcKWh, dcCost: dcCost,
                               totalKWh: homeKWh + dcKWh, maxWhPerKm: wh, homeOnly: false, maxSpeed: nil)
    }
    private var costResult: TripMath.Result? { planMode == 0 ? drivingResult : match }

    var body: some View {
        GeometryReader { geo in
        VStack(spacing: 0) {
            // Title, subtitle and switch exactly as on Simulation (PageTitle; subtitle line at 54 pt).
            ZStack(alignment: .topLeading) {
                Text("Trip Calculator")
                    .font(.app(size: PageTitle.size, weight: .semibold))
                    .kerning(PageTitle.kerning)
                    .foregroundStyle(.white)
                    .frame(height: 32)
                    .padding(.top, PageTitle.top)
                Text(tripView == 0 ? "Tesla against the Mazda, per trip" : "Your trip cost against the petrol car")
                    .font(.app(size: 15))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 54)
            }
            .padding(.bottom, 4)
            .padding(.leading, geo.size.width * 0.07 + PageTitle.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            TSegment(items: ["Town", "Travel"], selected: tripView) { tripView = $0 }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 4)

            if tripView == 0 {
                TripCostBody(car: car, myHome: myHome)
            } else {
            ScrollView {
                VStack(spacing: 0) {
                    destinationCard
                    if route == nil {
                        Text("Pick a destination to plan the route, the hills and the charging stops")
                            .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                            .multilineTextAlignment(.center)
                            .padding(.top, 22).padding(.horizontal, 30)
                    } else {
                        if planMode == 1 { hero }
                        costBars
                        batteryGraph
                        figures
                        planRow
                    }
                    figuresRow
                    settingsRow
                }
                .padding(.top, 24)   // starts below the 28 pt top fade, so the card is not shaded at rest
                .padding(.bottom, 90)
            }
            // Rows fade out softly as they scroll up under the switch, instead of a hard cut.
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 28)
                    Color.black
                }
            )
            .ignoresSafeArea(.container, edges: .bottom)
            }
        }
        }
        .infoSheet($showDCInfo, title: "DC break-even", text: dcInfoText)
        .confirmationDialog("Remove this route?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Remove route", role: .destructive) { resetTrip() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Removes the destinations and route. Charging plan options and settings stay.") }
        .sheet(isPresented: $showMap) {
            TripMapSheet(start: startPoint, initial: route) { data in
                data.save()
                route = data
                climb = nil; onRoute = nil; onRouteKey = ""; planNote = nil
            }
        }
        .task(id: route?.key ?? "") { await loadClimb() }
        .task(id: chargerKey) { await loadChargers() }
    }

    private var dcBreakEven: Double? {
        TripMath.singleRateWhPerKm(petrolPrice: parseNumber(petrolPrice) ?? 0, petrolKmPerL: petrolKmL,
                                   rate: parseNumber(dcRate) ?? 0, eff: dcEff / 100)
    }

    private var dcInfoText: String {
        let p = parseNumber(petrolPrice) ?? 0, r = parseNumber(dcRate) ?? 0
        let perKm = petrolKmL > 0 ? p / petrolKmL : 0
        let perBatteryKWh = dcEff > 0 ? r / (dcEff / 100) : 0
        let w = perBatteryKWh > 0 ? perKm / perBatteryKWh * 1000 : 0
        return """
        The most the Tesla can use per km if every kWh came from a DC charger, and still cost the same as the petrol car.

        Petrol car: RM\(String(format: "%.2f", p)) ÷ \(Self.num(petrolKmL)) km/L = RM\(String(format: "%.3f", perKm)) per km
        DC charging: RM\(String(format: "%.2f", r)) per kWh, \(Int(dcEff))% reaches the battery = RM\(String(format: "%.3f", perBatteryKWh)) per battery kWh
        Break-even: RM\(String(format: "%.3f", perKm)) ÷ RM\(String(format: "%.3f", perBatteryKWh)) = \(Int(w.rounded())) Wh/km

        The max Wh/km above is higher on short trips because more of the energy is cheap home charging. On longer trips more comes from DC, so it levels off towards this figure but never goes below it.
        """
    }

    private var startPoint: CLLocationCoordinate2D? {
        if let z = car.homeZone { return CLLocationCoordinate2D(latitude: z.lat, longitude: z.lon) }
        if let la = car.car.lat, let lo = car.car.lon { return CLLocationCoordinate2D(latitude: la, longitude: lo) }
        return nil
    }

    // MARK: Loading (hills, then chargers once a stop is needed)

    private func loadClimb() async {
        guard let route else { return }
        let found = await Elevation.climb(route.polyline, key: route.key)
        if !Task.isCancelled { climb = found }
    }

    private func loadChargers() async {
        planNote = nil; progress = ""
        let key = chargerKey
        guard !key.isEmpty, key != onRouteKey, let route else { return }
        guard let apiKey = ChargerSearch.key else { planNote = "Add your Open Charge Map key in Menu › Connection to find chargers"; return }
        do {
            let found = try await ChargePlanner.chargers(along: route.polyline, routeKm: route.km, routeKey: key, key: apiKey) { i, n in
                if !Task.isCancelled { progress = n > 1 ? " \(i) of \(n)" : "" }
            }
            if Task.isCancelled || key != chargerKey { return }
            onRoute = found; onRouteKey = key
        } catch {
            if !Task.isCancelled { planNote = (error as? APIError)?.message ?? "Couldn't load the chargers. Tap to retry" }
        }
    }

    // MARK: Destination (one line: Seremban › Ipoh › Kangar › Home)

    private static let tripBlue = Color(red: 0.243, green: 0.416, blue: 0.882)   // #3E6AE1, Tesla button blue

    /// Build 334: a card with the whole route (Home, stops, Home), the km, a blue Edit route button and Reset.
    /// With no route it is one big blue "Where to?" button.
    @ViewBuilder private var destinationCard: some View {
        if let route {
            let names = ["Home"] + route.stops.map { $0.name.isEmpty ? "Dropped pin" : $0.name } + (route.returnHome ? ["Home"] : [])
            let shown: [String] = names.count > 4 ? [names[0], names[1], "+ \(names.count - 3) more", names[names.count - 1]] : names
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { i, name in
                            if i > 0 {
                                Rectangle().fill(Color(white: 0.3)).frame(width: 2, height: 12).padding(.leading, 3).padding(.vertical, 2)
                            }
                            HStack(spacing: 12) {
                                Circle().fill(i == 0 || (route.returnHome && i == shown.count - 1) ? Color.white : Theme.orange)
                                    .frame(width: 8, height: 8)
                                Text(name).font(.app(size: 14)).foregroundStyle(.white).lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(Int(route.km.rounded()).formatted())").font(.app(size: 26, weight: .light))
                            Text("km").font(.app(size: 14)).foregroundStyle(TeslaDark.rowLabel)
                        }
                        .foregroundStyle(.white)
                        Text(route.stops.count == 1 ? "1 stop" : "\(route.stops.count) stops")
                            .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    }
                }
                .padding(16)
                Rectangle().fill(TSurface.line).frame(height: 0.5)
                HStack(spacing: 0) {
                    Button { showMap = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "pencil").font(.system(size: 13, weight: .semibold))
                            Text("Edit route").font(.app(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(Self.tripBlue)
                        .frame(maxWidth: .infinity).padding(.vertical, 14).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(TSurface.line).frame(width: 0.5, height: 48)
                    Button { confirmReset = true } label: {
                        Text("Reset").font(.app(size: 15)).foregroundStyle(Theme.rouge)
                            .frame(width: 90).padding(.vertical, 14).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(RoundedRectangle(cornerRadius: 18).fill(Theme.card))
            .padding(.horizontal, 20)
            .padding(.top, 8)
        } else {
            Button { showMap = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold))
                    Text("Where to?").font(.app(size: 18, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 58)
                .background(RoundedRectangle(cornerRadius: 14).fill(Self.tripBlue))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
    }

    // MARK: Hero

    private func hm(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m >= 60 ? "\(m / 60) h \(m % 60) m" : "\(m) m"
    }

    @ViewBuilder private var hero: some View {
        VStack(spacing: 4) {
            if let r = match {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(Int(r.maxWhPerKm.rounded()))").font(.app(size: 52, weight: .light))
                            Text("Wh/km").font(.app(size: 15, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
                        }
                        Text("Max consumption").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                    }
                    .frame(maxWidth: .infinity)
                    Rectangle().fill(Color(white: 0.2)).frame(width: 1, height: 60).padding(.top, 8)
                    VStack(spacing: 2) {
                        if let v = matchSpeed {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(Int(v.rounded()))").font(.app(size: 52, weight: .light))
                                Text("km/h").font(.app(size: 15, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
                            }
                        } else {
                            Text("—").font(.app(size: 52, weight: .light)).foregroundStyle(TeslaDark.dim)
                        }
                        Text("Max average speed").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                    }
                    .frame(maxWidth: .infinity)
                }
                .foregroundStyle(.white)
                if matchSpeed == nil {
                    Text("Add 2+ speed samples in Settings for a speed")
                        .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                }
            } else {
                Text("—").font(.app(size: 64, weight: .light)).foregroundStyle(TeslaDark.dim)
                Text("Check the petrol and charging settings")
                    .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            }
        }
        .padding(.top, 18)
        .padding(.horizontal, 20)
    }

    // MARK: Cost bars (build 323, Tesla style): muted shapes, labels inside, arrow for the saving

    private func rm0(_ v: Double) -> String { "RM\(Int(v.rounded()))" }
    private static let blueEdge = Color(red: 0.37, green: 0.53, blue: 0.91)
    private static let greenEdge = Color(red: 0.24, green: 0.64, blue: 0.42)

    @ViewBuilder private var costBars: some View {
        if planMode == 0, let note = statusNote {
            Button { Task { await loadChargers() } } label: {
                Text(note).font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel).multilineTextAlignment(.center)
                    .padding(.top, 40).padding(.horizontal, 30)
            }
            .buttonStyle(.plain)
        } else if let r = costResult {
            let tesla = r.homeCost + r.dcCost
            let saving = r.budget - tesla
            VStack(spacing: 0) {
                Text("Tesla total").font(.app(size: 14)).foregroundStyle(TeslaDark.rowLabel)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("RM").font(.app(size: 32, weight: .light))
                    Text("\(Int(tesla.rounded()))").font(.app(size: 76, weight: .light)).kerning(-2)
                }
                .foregroundStyle(.white)
                .padding(.top, 2)
                if planMode == 0, abs(saving) >= 0.5 {
                    let good = saving > 0
                    Text("\(good ? "↓" : "↑") \(rm0(abs(saving))) \(good ? "cheaper" : "more") than petrol")
                        .font(.app(size: 14))
                        .foregroundStyle(good ? Theme.green : Theme.orange)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(Capsule().fill((good ? Theme.green : Theme.orange).opacity(0.15)))
                        .padding(.top, 10)
                }
                Text("Petrol car · \(rm0(r.budget)) · \(String(format: "%.0f", r.litres)) L")
                    .font(.app(size: 14)).foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 12)
                GeometryReader { g in
                    HStack(spacing: 2) {
                        if r.dcCost > 0.5 {
                            Self.blueEdge.frame(width: max(4, (g.size.width - 2) * CGFloat(r.dcCost / max(tesla, 0.01))))
                        }
                        if r.homeCost > 0.5 { Self.greenEdge }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 10)
                .padding(.top, 18)
                HStack {
                    if r.dcCost > 0.5 {
                        HStack(spacing: 6) { Circle().fill(Self.blueEdge).frame(width: 8, height: 8); Text("Public charging \(rm0(r.dcCost))") }
                    }
                    Spacer()
                    HStack(spacing: 6) { Circle().fill(Self.greenEdge).frame(width: 8, height: 8); Text("Home \(rm0(r.homeCost))") }
                }
                .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                .padding(.top, 8)
            }
            .padding(.top, 22)
            .padding(.horizontal, 24)
            if r.homeOnly {
                Text("Short trip: the petrol money only covers home charging, so you arrive home above \(endSoc)%.")
                    .font(.app(size: 11)).foregroundStyle(TeslaDark.dim).multilineTextAlignment(.center)
                    .padding(.top, 8).padding(.horizontal, 24)
            }
        }
    }

    private func segment(_ text: String, _ fill: Color, _ edge: Color, _ height: CGFloat) -> some View {
        Text(text).font(.app(size: 12)).foregroundStyle(Color.white.opacity(0.88))
            .frame(maxWidth: .infinity, minHeight: 22)
            .frame(height: max(22, height))
            .background(fill)
            .overlay(alignment: .top) { Rectangle().fill(edge).frame(height: 2) }
    }

    // MARK: Battery along the route: charge % from home and back, hills behind it, stops as rings

    /// Battery % along the route. Between events (leave home, each charger, arrive) the drop is shared out by the
    /// road: the flat Wh/km for the distance plus the climb energy for each rise (65% of a descent comes back),
    /// so it falls faster uphill and flattens or rises downhill. Each leg still ends exactly where the plan says.
    /// Without the elevation profile it is a straight line per leg.
    private var socPoints: [(km: Double, soc: Double)] {
        guard let route else { return [] }
        var legs: [(a: Double, b: Double, from: Double, to: Double)] = []
        var at = 0.0, soc = Double(startSoc)
        let events = ((plan?.stops ?? []).map { (km: $0.charger.along, arrive: $0.arrive, leave: $0.leave) }
                      + (plan?.destinations ?? []).map { (km: $0.km, arrive: $0.arrive, leave: $0.leave) }).sorted { $0.km < $1.km }
        for s in events {
            legs.append((at, s.km, soc, s.arrive))
            at = s.km; soc = s.leave
        }
        legs.append((at, route.km, soc, arrivalSoc ?? Double(endSoc)))

        let prof = climb?.profile ?? []
        let n = prof.count
        var cum: [Double] = []
        if n > 1, let wh = planWh, route.km > 0 {
            let flat = max(20, wh - hillsWh)
            let dkm = route.km / Double(n - 1)
            var c = 0.0
            cum = [0]
            for i in 1..<n {
                let dh = prof[i] - prof[i - 1]
                c += flat * dkm / 1000 + 1900 * 9.81 * (dh > 0 ? dh : 0.65 * dh) / 3_600_000
                cum.append(c)
            }
        }
        func cumAt(_ km: Double) -> Double {
            let t = min(max(km / route.km, 0), 1) * Double(n - 1)
            let i = min(Int(t), n - 2)
            return cum[i] + (cum[i + 1] - cum[i]) * (t - Double(i))
        }
        var out: [(km: Double, soc: Double)] = []
        for l in legs {
            out.append((l.a, l.from))
            if cum.count == n, n > 1, l.b > l.a {
                let total = cumAt(l.b) - cumAt(l.a)
                if total > 0.0001 {
                    let i0 = Int((l.a / route.km * Double(n - 1)).rounded(.up))
                    let i1 = Int((l.b / route.km * Double(n - 1)).rounded(.down))
                    if i0 <= i1 {
                        for i in i0...i1 {
                            let k = route.km * Double(i) / Double(n - 1)
                            if k > l.a, k < l.b {
                                out.append((k, l.from - (l.from - l.to) * (cumAt(k) - cumAt(l.a)) / total))
                            }
                        }
                    }
                }
            }
            out.append((l.b, l.to))
        }
        return out
    }

    @ViewBuilder private var batteryGraph: some View {
        if let route, statusNote == nil || planMode == 1 {
            let pts = socPoints
            let lineColor = Color(red: 0.56, green: 0.69, blue: 1)
            VStack(spacing: 6) {
                TCaption(text: "Battery along the route").padding(.horizontal, 4).opacity(holdKm == nil ? 1 : 0)
                GeometryReader { g in
                    let w = g.size.width, h = g.size.height
                    let x: (Double) -> CGFloat = { w * CGFloat($0 / max(route.km, 1)) }
                    let y: (Double) -> CGFloat = { h - h * CGFloat(min(100, max(0, $0)) / 100) }
                    ZStack(alignment: .topLeading) {
                        ForEach([100.0, 50.0, 20.0], id: \.self) { p in
                            Path { q in q.move(to: CGPoint(x: 0, y: y(p))); q.addLine(to: CGPoint(x: w, y: y(p))) }
                                .stroke(Color(white: 0.17), style: StrokeStyle(lineWidth: 0.5, dash: [2, 4]))
                            Text("\(Int(p))%").font(.app(size: 9)).foregroundStyle(TeslaDark.dim)
                                .position(x: w - 12, y: y(p) - 7)
                        }
                        if let prof = climb?.profile, prof.count > 1, let lo = prof.min(), let hi = prof.max(), hi - lo > 1 {
                            Path { q in
                                q.move(to: CGPoint(x: 0, y: h))
                                for (i, e) in prof.enumerated() {
                                    q.addLine(to: CGPoint(x: w * CGFloat(i) / CGFloat(prof.count - 1), y: h - h * CGFloat((e - lo) / (hi - lo))))
                                }
                                q.addLine(to: CGPoint(x: w, y: h)); q.closeSubpath()
                            }
                            .fill(Color(white: 0.13))
                        }
                        Path { q in
                            q.move(to: CGPoint(x: 0, y: h))
                            for p in pts { q.addLine(to: CGPoint(x: x(p.km), y: y(p.soc))) }
                            q.addLine(to: CGPoint(x: w, y: h)); q.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [Theme.blue.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom))
                        Path { q in
                            q.move(to: CGPoint(x: x(pts[0].km), y: y(pts[0].soc)))
                            for p in pts.dropFirst() { q.addLine(to: CGPoint(x: x(p.km), y: y(p.soc))) }
                        }
                        .stroke(Theme.blue.opacity(0.5), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                        .blur(radius: 2.5)
                        Path { q in
                            q.move(to: CGPoint(x: x(pts[0].km), y: y(pts[0].soc)))
                            for p in pts.dropFirst() { q.addLine(to: CGPoint(x: x(p.km), y: y(p.soc))) }
                        }
                        .stroke(lineColor, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                        // Build 328: every charge is a white numbered ring in driving order: at the destinations
                        // where the car charges, and at the road stops. Destinations without a charge keep the orange dot.
                        let charges = ((plan?.stops ?? []).map { (km: $0.charger.along, arrive: $0.arrive, dest: -1) }
                                       + (plan?.destinations ?? []).filter { $0.leave > $0.arrive + 0.5 }.map { (km: $0.km, arrive: $0.arrive, dest: $0.index) })
                            .sorted { $0.km < $1.km }
                        let chargedDest = Set(charges.map(\.dest))
                        ForEach(Array(route.stops.enumerated()), id: \.offset) { i, d in
                            let px = min(w - 9, max(9, x(d.km)))
                            let py = min(h - 9, max(9, y(chargedDest.contains(i) ? (plan?.destinations.first { $0.index == i }?.arrive ?? socAt(d.km, pts)) : socAt(d.km, pts))))
                            Path { q in q.move(to: CGPoint(x: px, y: py + 9)); q.addLine(to: CGPoint(x: px, y: h)) }
                                .stroke(Color.orange.opacity(0.55), style: StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
                            if !chargedDest.contains(i) {
                                Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                                    .frame(width: 17, height: 17)
                                    .background(Circle().fill(Color.orange))
                                    .position(x: px, y: py)
                            }
                        }
                        ForEach(Array(charges.enumerated()), id: \.offset) { i, c in
                            Text("\(i + 1)").font(.system(size: 10, weight: .medium)).foregroundStyle(.white)
                                .frame(width: 17, height: 17)
                                .background(Circle().fill(Color(red: 0.09, green: 0.094, blue: 0.1)))
                                .overlay(Circle().stroke(Color(white: 0.85), lineWidth: 1.2))
                                .position(x: min(w - 9, max(9, x(c.km))), y: min(h - 9, max(9, y(c.arrive))))
                        }
                        if let k = holdKm {
                            let soc = socAt(k, pts)
                            let px = x(k)
                            Path { q in q.move(to: CGPoint(x: px, y: 0)); q.addLine(to: CGPoint(x: px, y: h)) }
                                .stroke(Color.white, lineWidth: 1)
                            Circle().fill(lineColor).frame(width: 9, height: 9).position(x: px, y: y(soc))
                            ChartReadingBox(summary: "km \(Int(k.rounded()))", items: [
                                ChartReadingBox.Item(icon: .sf(soc >= 88 ? "battery.100" : soc >= 63 ? "battery.75" : soc >= 38 ? "battery.50" : soc >= 13 ? "battery.25" : "battery.0"),
                                                     color: Theme.green, text: "\(Int(soc.rounded()))%")
                            ])
                            .position(x: min(max(px, 70), w - 70), y: -20)
                        }
                        Rectangle().fill(Color.clear).contentShape(Rectangle())
                            .holdToRead(after: 0.5) { at in
                                holdKm = at.map { min(max(Double($0 / max(w, 1)), 0), 1) * route.km }
                            }
                    }
                }
                .frame(height: 128)
                GeometryReader { g in
                    let w = g.size.width
                    ZStack(alignment: .topLeading) {
                        Text("Home").position(x: 14, y: 6)
                        if route.returnHome { Text("Home").position(x: w - 14, y: 6) }
                        ForEach(Array(route.stops.enumerated()), id: \.offset) { i, d in
                            Text(route.stops.count > 1 ? "Destination \(i + 1)" : "Destination").foregroundStyle(Color.orange.opacity(0.9)).lineLimit(1)
                                .fixedSize()
                                .position(x: min(w - 40, max(60, w * CGFloat(d.km / max(route.km, 1)))), y: 6)
                        }
                    }
                }
                .frame(height: 14)
                .font(.app(size: 10)).foregroundStyle(TeslaDark.dim)
            }
            .padding(.top, 8)
        }
    }

    /// Battery % at a distance along the route, read off the curve.
    private func socAt(_ km: Double, _ pts: [(km: Double, soc: Double)]) -> Double {
        guard var prev = pts.first else { return 0 }
        for p in pts.dropFirst() {
            if km <= p.km {
                let span = p.km - prev.km
                return span <= 0.001 ? p.soc : prev.soc + (p.soc - prev.soc) * (km - prev.km) / span
            }
            prev = p
        }
        return prev.soc
    }

    // MARK: Three figures under the graph

    @ViewBuilder private var figures: some View {
        if let route {
            let total = hm(plan?.total ?? route.seconds)
            let charging = (plan?.charging ?? 0) > 0 ? hm(plan?.charging ?? 0) : "none"
            HStack(spacing: 0) {
                figure(total, "Total time")
                Rectangle().fill(TSurface.line).frame(width: 0.5, height: 34)
                figure(charging, "Charging time")
                Rectangle().fill(TSurface.line).frame(width: 0.5, height: 34)
                if planMode == 0 {
                    figure(drivingWh.map { "\(Int($0.rounded())) Wh/km" } ?? "—", "Consumption")
                } else {
                    Button { showDCInfo = true } label: {
                        figure(dcBreakEven.map { "\(Int($0.rounded())) Wh/km" } ?? "—", "DC break-even ⓘ")
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 16).padding(.bottom, 6)
            .padding(.horizontal, 24)
        }
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.app(size: 19, weight: .light)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.app(size: 11)).foregroundStyle(TeslaDark.dim)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Charging plan row

    @ViewBuilder private var planRow: some View {
        if let route, let wh = planWh {
            let summary: String = {
                if let note = statusNote { return note.hasPrefix("Finding") ? "finding chargers…" : "no plan" }
                guard let p = plan, let first = p.stops.first else { return "no stop needed" }
                return p.stops.count == 1 ? "1 stop · at km \(Int(first.charger.along))" : "\(p.stops.count) stops · first at km \(Int(first.charger.along))"
            }()
            VStack(spacing: 0) {
                TCaption(text: "Charging")
                link("Charging plan", icon: "bolt.fill", summary) {
                    TripPlanPage(route: route, plan: plan, needsStops: needsStops, note: statusNote, wh: wh, usable: usable,
                                 arrival: arrivalSoc ?? 0)
                }
                link("Route map", icon: "map", "route and charging stops", last: true) {
                    TripRouteMapPage(route: route, plan: plan)
                }
            }
        }
    }

    // MARK: Settings (one row; Petrol car, EV charging, Battery and the speed samples live behind it)

    /// Build 332: "Reset" next to "Change" removes only the route and destinations. All settings stay.
    private func resetTrip() {
        TripRouteData.clear()
        route = nil; climb = nil; onRoute = nil; onRouteKey = ""; planNote = nil; progress = ""; holdKm = nil
    }

    /// Build 337: the My driving / Petrol match switch moved here from the top of the page (Travel only).
    private var figuresRow: some View {
        VStack(spacing: 0) {
            TCaption(text: "Cost figures")
            TRow("Based on", icon: "gauge.with.dots.needle.67percent", last: true) {
                Menu {
                    Picker("Based on", selection: $planMode) {
                        Text("My driving").tag(0)
                        Text("Petrol match").tag(1)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(planMode == 0 ? "My driving" : "Petrol match").font(.app(size: 15)).foregroundStyle(.white)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(TeslaDark.dim)
                    }
                }
            }
            TFootnote(text: "My driving uses your real Wh/km. Petrol match finds the Wh/km and speed that cost the same as petrol.").padding(.top, 10)
        }
    }

    private var settingsRow: some View {
        VStack(spacing: 0) {
            TCaption(text: "Settings")
            link("Settings", icon: "slider.horizontal.3", "petrol, charging, battery", last: true) {
                TripSettingsPage(capacity: capacity, usable: usable, fromTessie: car.health.capacityKWh != nil,
                                 limitWhPerKm: match?.maxWhPerKm)
            }
        }
    }

    static func num(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) }

    private func link<D: View>(_ title: String, icon: String, _ value: String, last: Bool = false, @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink { dest() } label: {
            TRow(title, icon: icon, last: last) {
                HStack(spacing: 8) {
                    Text(value).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Settings page (build 322)

struct TripSettingsPage: View {
    let capacity: Double
    let usable: Double
    let fromTessie: Bool
    let limitWhPerKm: Double?
    @AppStorage(TripKeys.petrolPrice) private var petrolPrice = "1.99"
    @AppStorage(TripKeys.petrolKmL) private var petrolKmL = 11.0
    @AppStorage(TripKeys.drivingKmL) private var drivingKmL = 16.0
    @AppStorage(TripKeys.homeRate) private var homeRate = "0.55"
    @AppStorage(TripKeys.dcRate) private var dcRate = "0.99"
    @AppStorage(TripKeys.homeEff) private var homeEff = 90.0
    @AppStorage(TripKeys.dcEff) private var dcEff = 95.0
    @AppStorage(TripKeys.endSoc) private var endSoc = 20
    @AppStorage(TripKeys.startSoc) private var startSoc = 100
    @AppStorage(TripKeys.samples) private var samplesText = "110:140;120:160"

    var body: some View {
        let n = TripKeys.samples(samplesText).count
        ScrollView {
            VStack(spacing: 0) {
                row("Petrol car", icon: "fuelpump", "\(Fmt.rm(parseNumber(petrolPrice) ?? 0).replacingOccurrences(of: " ", with: ""))/L · \(TripPage.num(drivingKmL)) / \(TripPage.num(petrolKmL)) km/L") {
                    TripPetrolPage()
                }
                row("EV charging", icon: "bolt.car", "RM\(homeRate) / RM\(dcRate) · \(Int(homeEff))% / \(Int(dcEff))%") {
                    TripChargingPage()
                }
                row("Battery", icon: "battery.100percent", String(format: "%.1f kWh · %d%% → %d%%", usable, startSoc, endSoc)) {
                    TripBatteryPage(capacity: capacity, fromTessie: fromTessie)
                }
                row("Energy consumption", icon: "gauge.with.dots.needle.67percent", n == 1 ? "1 sample" : "\(n) samples", last: true) {
                    TripSamplesPage(limitWhPerKm: limitWhPerKm)
                }
                TFootnote(text: "Energy consumption (speed samples) gives the Petrol match speed.").padding(.top, 10)
            }
        }
        .teslaPage("Settings", black: true)
    }

    private func row<D: View>(_ title: String, icon: String, _ value: String, last: Bool = false, @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink { dest() } label: {
            TRow(title, icon: icon, last: last) {
                HStack(spacing: 8) {
                    Text(value).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Hold to slide

/// While a hold-to-slide is active, the pager and the page's own scroll view stand still (build 313).
final class HoldLock: ObservableObject {
    static let shared = HoldLock()
    @Published var active = false
}

/// Build 312: the graph and the distance slider only follow the finger after a 0.5 s hold (with a tap of
/// haptics and a slight brighten), so scrolling the page or brushing past them no longer changes the distance.
/// Build 314: a normal swipe there changes tab (the hold fails as soon as the finger moves 10 pt);
/// once armed, HoldLock stops the pager and the page from moving.
private struct HoldToDrag: ViewModifier {
    let onX: (CGFloat) -> Void
    @State private var armed = false

    func body(content: Content) -> some View {
        content
            .brightness(armed ? 0.08 : 0)
            .animation(.easeOut(duration: 0.15), value: armed)
            // Build 314: the app's own holdToRead (a UIKit long press on iOS 18) instead of a SwiftUI gesture,
            // which kept the pager from seeing sideways swipes even as a simultaneous gesture.
            .holdToRead(after: 0.5) { x in
                if let x {
                    if !armed {
                        armed = true
                        HoldLock.shared.active = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    onX(x)
                } else {
                    armed = false
                    HoldLock.shared.active = false
                }
            }
    }
}

extension View {
    func holdToDrag(_ onX: @escaping (CGFloat) -> Void) -> some View { modifier(HoldToDrag(onX: onX)) }
}

// MARK: - Settings pages

/// A Tesla-style slider row: title and value, then the slider with its ends labelled.
struct TripSliderRow: View {
    let title: String
    let icon: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    var last = false

    var body: some View {
        TRow(title, icon: icon, last: last) {
            TValue(value: TripPage.num(value), unit: unit)
        } below: {
            VStack(spacing: 4) {
                Slider(value: $value, in: range, step: step).tint(.white)
                HStack {
                    Text(TripPage.num(range.lowerBound))
                    Spacer()
                    Text(TripPage.num(range.upperBound))
                }
                .font(.app(size: 11))
                .foregroundStyle(TeslaDark.rowLabel)
            }
        }
    }
}

struct TripPetrolPage: View {
    @AppStorage(TripKeys.petrolPrice) private var petrolPrice = "1.99"
    @AppStorage(TripKeys.petrolKmL) private var petrolKmL = 11.0
    @AppStorage(TripKeys.drivingKmL) private var drivingKmL = 16.0
    @FocusState private var focus: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Petrol car")
                TRow("Petrol price", icon: "fuelpump") {
                    TNumberField(text: $petrolPrice, unit: "RM/L", focus: $focus, key: "pp")
                }
                TripSliderRow(title: "Efficiency · My driving", icon: "gauge.with.dots.needle.50percent", value: $drivingKmL,
                              range: 8...20, step: 0.5, unit: "km/L")
                TripSliderRow(title: "Efficiency · Petrol match", icon: "gauge.with.dots.needle.50percent", value: $petrolKmL,
                              range: 8...20, step: 0.5, unit: "km/L", last: true)
                TFootnote(text: "Your old car's average fuel use, one value for each mode. The petrol cost is trip km ÷ km/L × petrol price.")
                    .padding(.top, 10)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Petrol car", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }
}

struct TripChargingPage: View {
    @AppStorage(TripKeys.homeRate) private var homeRate = "0.55"
    @AppStorage(TripKeys.dcRate) private var dcRate = "0.99"
    @AppStorage(TripKeys.homeEff) private var homeEff = 90.0
    @AppStorage(TripKeys.dcEff) private var dcEff = 95.0
    @FocusState private var focus: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Rates")
                TRow("Home rate", icon: "house") {
                    TNumberField(text: $homeRate, unit: "RM/kWh", focus: $focus, key: "hr")
                }
                TRow("DC charger rate", icon: "bolt", last: true) {
                    TNumberField(text: $dcRate, unit: "RM/kWh", focus: $focus, key: "dr")
                }
                TCaption(text: "Charging efficiency")
                TripSliderRow(title: "Home", icon: "powerplug", value: $homeEff, range: 85...95, step: 1, unit: "%")
                TripSliderRow(title: "DC charger", icon: "bolt.batteryblock", value: $dcEff, range: 90...100, step: 1, unit: "%", last: true)
                TFootnote(text: "Share of the energy you pay for that ends up in the battery. DC fast charging loses less than home AC charging.")
                    .padding(.top, 10)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("EV charging", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }
}

struct TripBatteryPage: View {
    let capacity: Double
    let fromTessie: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Battery")
                TRow("Usable battery", icon: "battery.100percent",
                     subtitle: "\(String(format: "%.1f", capacity)) kWh \(fromTessie ? "now (Tessie)" : "(default until Tessie reads it)") × 95.5% usable", last: true) {
                    TValue(value: String(format: "%.1f", capacity * ChargeSession.usableShare), unit: "kWh")
                }
                TFootnote(text: "You leave at 100% and charge back to 100% at home afterwards. The usable battery follows Tessie's battery health, so it shrinks as the pack ages.")
                    .padding(.top, 10)
            }
        }
        .teslaPage("Battery", black: true)
    }
}

/// Up to 10 speed / Wh/km readings; the best-fit curve (Wh/km = a + b × speed²) turns the max Wh/km into a speed.
struct TripSamplesPage: View {
    let limitWhPerKm: Double?
    @AppStorage(TripKeys.samples) private var samplesText = "110:140;120:160"
    @State private var rows: [Row] = []
    @FocusState private var focus: String?

    struct Row: Identifiable { let id = UUID(); var speed: String; var wh: String }

    private var parsed: [(speed: Double, whPerKm: Double)] {
        rows.compactMap { r in
            guard let v = parseNumber(r.speed), let w = parseNumber(r.wh), v > 0, w > 0 else { return nil }
            return (v, w)
        }
    }

    var body: some View {
        let fit = TripMath.fit(parsed)
        ScrollView {
            VStack(spacing: 0) {
                chart(fit)
                    .frame(height: 170)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                Text(fit.map { String(format: "Best-fit curve: Wh/km = %.0f + %.4f × speed²", $0.a, $0.b) }
                     ?? "Add two or more readings at different speeds (higher speed, higher Wh/km).")
                    .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 8)

                TCaption(text: "Samples", trailing: "\(rows.count) of 10")
                ForEach($rows) { $r in
                    let i = rows.firstIndex { $0.id == r.id } ?? 0
                    TRow("\(i + 1)") {
                        HStack(spacing: 8) {
                            TNumberField(text: $r.speed, unit: "km/h", focus: $focus, key: "v\(r.id)")
                            TNumberField(text: $r.wh, unit: "Wh/km", focus: $focus, key: "w\(r.id)")
                            Button { rows.removeAll { $0.id == r.id } } label: {
                                Image(systemName: "minus.circle").font(.system(size: 20)).foregroundStyle(Theme.rouge)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if rows.count < 10 {
                    Button { rows.append(Row(speed: "", wh: "")) } label: {
                        TRow("Add sample", icon: "plus.circle", last: true) { EmptyView() }
                    }
                    .buttonStyle(.plain)
                }
                TFootnote(text: "Read the trip meter's Wh/km after a stretch at a steady speed on a flat road, no wind. Two readings are enough; more give a better curve.")
                    .padding(.top, 10)
            }
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Energy consumption", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
        .onAppear {
            if rows.isEmpty {
                rows = TripKeys.samples(samplesText).map { Row(speed: TripPage.num($0.speed), wh: TripPage.num($0.whPerKm)) }
            }
        }
        .onChange(of: parsed.map { "\(TripPage.num($0.speed)):\(TripPage.num($0.whPerKm))" }) { _, v in
            samplesText = v.joined(separator: ";")
        }
    }

    @ViewBuilder private func chart(_ fit: (a: Double, b: Double)?) -> some View {
        let pts = parsed
        let lo = max(0, (pts.map(\.speed).min() ?? 60) - 10), hi = max(lo + 20, (pts.map(\.speed).max() ?? 120) + 20)
        Chart {
            if let fit {
                ForEach(Array(stride(from: lo, through: hi, by: 2)), id: \.self) { v in
                    LineMark(x: .value("km/h", v), y: .value("Wh/km", fit.a + fit.b * v * v))
                        .foregroundStyle(Theme.blue)
                        .interpolationMethod(.monotone)
                }
                if let w = limitWhPerKm, let v = TripMath.speed(forWhPerKm: w, a: fit.a, b: fit.b) {
                    RuleMark(y: .value("Limit", w))
                        .foregroundStyle(Theme.orange)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("\(Int(w.rounded())) Wh/km limit → \(Int(v.rounded())) km/h")
                                .font(.app(size: 10)).foregroundStyle(Theme.orange)
                        }
                }
            }
            ForEach(pts.indices, id: \.self) { i in
                PointMark(x: .value("km/h", pts[i].speed), y: .value("Wh/km", pts[i].whPerKm))
                    .foregroundStyle(.white)
            }
        }
        .chartXScale(domain: lo...hi)
        .chartXAxis { AxisMarks { AxisValueLabel().font(.app(size: 10)).foregroundStyle(TeslaDark.rowLabel) } }
        .chartYAxis { AxisMarks(position: .trailing) { AxisValueLabel().font(.app(size: 10)).foregroundStyle(TeslaDark.rowLabel) } }
    }
}

// MARK: - Pick on map (multi-stop, build 314)

/// Start = home (Tessie's home zone, else the car). Add up to 10 stops by tapping the map or searching;
/// each leg's driving distance comes from Apple Maps, in the order the stops were added, plus the way back
/// home (switch, on by default). The total becomes the trip distance.
struct TripMapSheet: View {
    let start: CLLocationCoordinate2D?
    let onUse: (TripRouteData) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition = .automatic
    @State private var stops: [Stop] = []
    @State private var legs: [UUID: MKRoute] = [:]      // keyed by the stop the leg ends at; `homeLeg` for the way back
    @State private var backHome: MKRoute?
    @State private var returnHome = true
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var busy = 0

    struct Stop: Identifiable, Equatable {
        let id = UUID()
        var name: String
        var lat: Double, lon: Double
        var charger = true   // build 329: a charger at this destination
        var coord: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    }

    private static let maxStops = 10

    /// `initial`: the saved route, so Change opens with the stops already on the map.
    init(start: CLLocationCoordinate2D?, initial: TripRouteData?, onUse: @escaping (TripRouteData) -> Void) {
        self.start = start
        self.onUse = onUse
        _stops = State(initialValue: (initial?.stops ?? []).map { Stop(name: $0.name, lat: $0.lat, lon: $0.lon, charger: $0.charger ?? true) })
        _returnHome = State(initialValue: initial?.returnHome ?? true)
    }

    /// Legs in order: home -> 1 -> 2 ... (and back home). nil while any leg is still missing.
    private var totalKm: Double? {
        guard !stops.isEmpty else { return nil }
        var m = 0.0
        for s in stops { guard let r = legs[s.id] else { return nil }; m += r.distance }
        if returnHome { guard let b = backHome else { return nil }; m += b.distance }
        return m / 1000
    }

    var body: some View {
        NavigationStack {
            // Map fills the page; the search field floats on top and the stop list sits in a card at the bottom.
            // The keyboard covers that card, so the search field and the results never move.
            MapReader { proxy in
                Map(position: $position) {
                    if let start { Marker("Home", systemImage: "house.fill", coordinate: start).tint(.green) }
                    ForEach(Array(stops.enumerated()), id: \.element.id) { i, s in
                        Marker(s.name, monogram: Text("\(i + 1)"), coordinate: s.coord).tint(.orange)
                    }
                    ForEach(stops) { s in
                        if let r = legs[s.id] { MapPolyline(r).stroke(Theme.blue, lineWidth: 5) }
                    }
                    if returnHome, let b = backHome {
                        MapPolyline(b).stroke(Theme.blue.opacity(0.6), style: StrokeStyle(lineWidth: 4, dash: [2, 8]))
                    }
                }
                .onTapGesture { p in
                    if stops.count < Self.maxStops, let c = proxy.convert(p, from: .local) {
                        add(c, name: "")
                    }
                }
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .overlay(alignment: .top) { searchArea }
            .overlay(alignment: .bottom) { stopsCard }
            .background(TSurface.page.ignoresSafeArea())
            .navigationTitle("Trip distance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onChange(of: returnHome) { _, _ in Task { await refreshBackHome() } }
            .task { await rebuild() }
        }
        .preferredColorScheme(.dark)
    }

    private var searchArea: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(TeslaDark.rowLabel)
                TextField(stops.count < Self.maxStops ? "Search a stop, or tap the map" : "10 stops is the limit", text: $query)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                    .disabled(stops.count >= Self.maxStops)
            }
            .font(.app(size: 16))
            .padding(.horizontal, 14).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 14).fill(TSurface.page.opacity(0.96)))

            if !results.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(results.enumerated()), id: \.offset) { i, item in
                            Button {
                                add(item.placemark.coordinate, name: item.name ?? query)
                                results = []; query = ""
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name ?? "").font(.app(size: 15)).foregroundStyle(.white)
                                    Text(item.placemark.title ?? "").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16).padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if i < results.count - 1 { Rectangle().fill(TSurface.line).frame(height: 0.5) }
                        }
                    }
                }
                .frame(maxHeight: 260).fixedSize(horizontal: false, vertical: true)
                .background(RoundedRectangle(cornerRadius: 14).fill(TSurface.page.opacity(0.96)))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(.horizontal, 16).padding(.top, 10)
    }

    private var stopsCard: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    stopRow(icon: AnyView(dot(.green, Image(systemName: "house.fill"))), name: "Home",
                            value: start == nil ? "location not known yet" : "start", remove: nil)
                    ForEach(Array(stops.enumerated()), id: \.element.id) { i, s in
                        destinationRow(i, s)
                    }
                    HStack {
                        Text("Return home").foregroundStyle(.white)
                        Spacer()
                        if returnHome, let b = backHome {
                            Text("+\(Int((b.distance / 1000).rounded())) km").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                        }
                        Toggle("", isOn: $returnHome).labelsHidden().fixedSize()
                    }
                    .padding(.horizontal, 4)
                    .font(.app(size: 15))
                    .padding(.vertical, 8)
                    .overlay(alignment: .top) { Rectangle().fill(TSurface.line).frame(height: 0.5) }
                    HStack {
                        Text("Total").foregroundStyle(.white)
                        Spacer()
                        if busy > 0 { ProgressView() }
                        else if let t = totalKm { Text("\(Int(t.rounded())) km").bold().foregroundStyle(.white) }
                        else { Text(stops.isEmpty ? "Add a stop" : "—").foregroundStyle(TeslaDark.rowLabel) }
                    }
                    .font(.app(size: 15))
                    .padding(.vertical, 12)
                    .overlay(alignment: .top) { Rectangle().fill(TSurface.line).frame(height: 0.5) }
                }
            }
            .frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)

            Button {
                if let t = totalKm, let data = routeData(totalKm: t) { onUse(data); dismiss() }
            } label: {
                Text(totalKm.map { "Use \(Int($0.rounded())) km" } ?? "Use distance")
                    .font(.app(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(totalKm == nil ? TSurface.field : Theme.blue))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(totalKm == nil)
            .padding(.top, 8)
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 16)
        .background(RoundedRectangle(cornerRadius: 18).fill(TSurface.page.opacity(0.97)))
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private func dot<C: View>(_ c: Color, _ content: C) -> some View {
        content.font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
            .frame(width: 22, height: 22).background(Circle().fill(c))
    }

    private func chargerBinding(_ id: UUID) -> Binding<Bool> {
        Binding<Bool>(
            get: { stops.first { $0.id == id }?.charger ?? true },
            set: { v in if let k = stops.firstIndex(where: { $0.id == id }) { stops[k].charger = v } })
    }

    private func destinationRow(_ i: Int, _ s: Stop) -> some View {
        let km: String = legs[s.id].map { "+\(Int(($0.distance / 1000).rounded())) km" } ?? "…"
        let icon = AnyView(dot(.orange, Text("\(i + 1)")))
        return stopRow(icon: icon, name: s.name, value: km, remove: { remove(s) },
                       reorder: (id: s.id, ()), charger: chargerBinding(s.id), canReorder: stops.count > 1)
    }

    @State private var dragID: UUID?
    @State private var swipeID: UUID?      // the row showing Delete
    @State private var swipeX: CGFloat = 0
    @State private var swipeOpen = false
    @State private var dragY: CGFloat = 0

    private func stopRow(icon: AnyView, name: String, value: String, remove: (() -> Void)?,
                         reorder: (id: UUID, _: Void)? = nil, charger: Binding<Bool>? = nil, canReorder: Bool = false) -> some View {
        HStack(spacing: 10) {
            icon
            Text(name.isEmpty ? "Dropped pin" : name).foregroundStyle(.white).lineLimit(1)
            Spacer()
            Text(value).font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            if let charger {
                // Build 329: is there a charger at this destination? Off = charge somewhere close instead.
                Toggle(isOn: charger) { Image(systemName: charger.wrappedValue ? "bolt.fill" : "bolt.slash") }
                    .toggleStyle(.button).tint(Theme.green).labelStyle(.iconOnly)
            }
            if let reorder, canReorder {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4)
                        .onChanged { dragID = reorder.id; dragY = $0.translation.height }
                        .onEnded { g in
                            let steps = Int((g.translation.height / 44).rounded())
                            dragID = nil; dragY = 0
                            if steps != 0, let s = stops.first(where: { $0.id == reorder.id }) { move(s, by: steps) }
                        })
            }
        }
        .font(.app(size: 15))
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(TSurface.line).frame(height: 0.5) }
        .background(reorder.map { dragID == $0.id } == true ? Color(white: 0.2) : TSurface.page)
        .offset(x: reorder.map { swipeID == $0.id ? swipeX : 0 } ?? 0)
        .background(alignment: .trailing) {
            // Build 329: swipe left to reveal a red Delete box; pressing it deletes the row.
            if let remove, let reorder, swipeID == reorder.id {
                Button {
                    swipeID = nil; swipeX = 0; swipeOpen = false
                    remove()
                } label: {
                    Text("Delete").font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                        .frame(width: Self.deleteWidth).frame(maxHeight: .infinity)
                        .background(Theme.rouge)
                }
                .buttonStyle(.plain)
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 18)
            .onChanged { g in
                guard abs(g.translation.width) > abs(g.translation.height), let id = reorder?.id else { return }
                let base: CGFloat = swipeID == id && swipeOpen ? -Self.deleteWidth : 0
                swipeID = id
                swipeX = min(0, max(-Self.deleteWidth, base + g.translation.width))
            }
            .onEnded { g in
                guard let id = reorder?.id, swipeID == id else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    swipeOpen = swipeX < -Self.deleteWidth / 2
                    swipeX = swipeOpen ? -Self.deleteWidth : 0
                    if !swipeOpen { swipeID = nil }
                }
            })
        .offset(y: reorder.map { dragID == $0.id } == true ? dragY : 0)
        .zIndex(reorder.map { dragID == $0.id } == true ? 1 : 0)
        .clipped()
    }
    private static let deleteWidth: CGFloat = 84

    /// Each stop's distance from home along the outward legs, in the order added.
    private func destinationKms() -> [(name: String, km: Double)] {
        var m = 0.0
        return stops.map { s in
            m += (legs[s.id]?.distance ?? 0) / 1000
            return (s.name.isEmpty ? "Dropped pin" : s.name, m)
        }
    }

    /// The route to keep: legs in order (and back home), thinned, with each stop's km from home.
    private func routeData(totalKm: Double) -> TripRouteData? {
        guard let start else { return nil }
        var lines = stops.compactMap { legs[$0.id]?.polyline }
        var seconds = stops.reduce(0.0) { $0 + (legs[$1.id]?.expectedTravelTime ?? 0) }
        if returnHome, let b = backHome { lines.append(b.polyline); seconds += b.expectedTravelTime }
        let kms = destinationKms()
        let list = stops.indices.map { TripRouteData.Stop(name: kms[$0].name, lat: stops[$0].lat, lon: stops[$0].lon, km: kms[$0].km, charger: stops[$0].charger) }
        return TripRouteData(start: [start.latitude, start.longitude], stops: list, returnHome: returnHome && backHome != nil,
                             km: totalKm, seconds: seconds, points: TripRouteData.thin(lines))
    }

    /// Opened on a saved route: draw its legs again.
    private func rebuild() async {
        guard !stops.isEmpty, legs.isEmpty else { return }
        var from = start
        for s in stops {
            await leg(to: s.id, from: from, at: s.coord)
            from = s.coord
        }
        await refreshBackHome()
    }

    // MARK: Stops and legs

    private func add(_ c: CLLocationCoordinate2D, name: String) {
        guard stops.count < Self.maxStops else { return }
        let s = Stop(name: name, lat: c.latitude, lon: c.longitude)
        let from = stops.last?.coord ?? start
        stops.append(s)
        if name.isEmpty { Task { await nameStop(s.id, c) } }
        Task {
            await leg(to: s.id, from: from, at: c)
            await refreshBackHome()
        }
    }

    /// Move a stop up or down the list: the order is the driving order, so every leg is worked out again.
    private func move(_ s: Stop, by d: Int) {
        guard let i = stops.firstIndex(of: s) else { return }
        let j = min(max(i + d, 0), stops.count - 1)
        guard j != i else { return }
        withAnimation(.easeInOut(duration: 0.2)) { stops.insert(stops.remove(at: i), at: j) }
        // Keep the old distances on screen until the new ones are ready, so the rows don't flicker.
        Task { await recalc() }
    }

    /// Work out every leg again in the current order and swap them in all at once.
    private func recalc() async {
        let order = stops
        var from = start
        var fresh: [UUID: MKRoute] = [:]
        for s in order {
            if let f = from, let r = await route(f, s.coord) { fresh[s.id] = r }
            from = s.coord
        }
        guard order == stops else { return }
        legs = fresh
        if returnHome, let last = order.last, let st = start { backHome = await route(last.coord, st) } else { backHome = nil }
        fit()
    }

    private func remove(_ s: Stop) {
        guard let i = stops.firstIndex(of: s) else { return }
        stops.remove(at: i)
        legs[s.id] = nil
        // The stop after it now starts from the one before it.
        if i < stops.count {
            let next = stops[i]
            legs[next.id] = nil
            let from = i > 0 ? stops[i - 1].coord : start
            Task { await leg(to: next.id, from: from, at: next.coord) }
        }
        Task { await refreshBackHome() }
    }

    private func leg(to id: UUID, from: CLLocationCoordinate2D?, at: CLLocationCoordinate2D) async {
        guard let from else { return }
        legs[id] = await route(from, at)
        fit()
    }

    private func refreshBackHome() async {
        guard returnHome, let last = stops.last, let start else { backHome = nil; return }
        let id = last.id
        let r = await route(last.coord, start)
        if stops.last?.id == id { backHome = r }
        fit()
    }

    private func route(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) async -> MKRoute? {
        busy += 1
        defer { busy -= 1 }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
        req.transportType = .automobile
        return try? await MKDirections(request: req).calculate().routes.first
    }

    private func nameStop(_ id: UUID, _ c: CLLocationCoordinate2D) async {
        let place = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude)).first
        guard let n = place?.locality ?? place?.name, let i = stops.firstIndex(where: { $0.id == id }) else { return }
        stops[i].name = n
    }

    private func fit() {
        var rect = MKMapRect.null
        for r in legs.values { rect = rect.union(r.polyline.boundingMapRect) }
        if let b = backHome { rect = rect.union(b.polyline.boundingMapRect) }
        guard !rect.isNull else { return }
        position = .rect(rect.insetBy(dx: -rect.width * 0.15 - 5_000, dy: -rect.height * 0.15 - 5_000))
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        if let c = stops.last?.coord ?? start { req.region = MKCoordinateRegion(center: c, latitudinalMeters: 600_000, longitudinalMeters: 600_000) }
        results = (try? await MKLocalSearch(request: req).start())?.mapItems ?? []
    }
}

// MARK: - Charging plan page (build 321: real chargers)

/// The plan behind the Trip Calculator, for both modes: leave home at "Leave home with", drive at the mode's Wh/km,
/// and charge at real DC chargers from Open Charge Map along the route (the same planner as Navigate).
/// Tap a charger to open it in Maps.
struct TripPlanPage: View {
    let route: TripRouteData
    let plan: ChargePlan?
    let needsStops: Bool
    let note: String?
    let wh: Double
    let usable: Double
    let arrival: Double
    @AppStorage(TripKeys.startSoc) private var startSoc = 100
    @AppStorage(TripKeys.reserve) private var reserve = 20
    @AppStorage(TripKeys.maxCharge) private var maxCharge = 90
    @AppStorage(TripKeys.endSoc) private var endSoc = 20   // set in the Settings below
    @AppStorage(TripKeys.destCharge) private var destCharge = false
    @AppStorage(TripKeys.destLeave) private var destLeave = 100
    @AppStorage(TripKeys.destRate) private var destRate = "0.99"
    @AppStorage(TripKeys.fastOnly) private var fastOnly = false
    @FocusState private var focus: String?

    private enum Kind { case charge(Int), destination(Int), nearby(Int) }
    private struct Item: Identifiable { let id: Int; let kind: Kind; let km: Double }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("\(Int(route.km.rounded())) km at \(Int(wh.rounded())) Wh/km · arrive at chargers with \(reserve)%\(destCharge ? " · charging at destinations" : "")")
                    .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 8)
                if let note {
                    Text(note).font(.app(size: 13)).foregroundStyle(Theme.rouge)
                        .multilineTextAlignment(.center).padding(20)
                } else {
                    let n = plan?.stops.count ?? 0
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(n)").font(.app(size: 56, weight: .light))
                        Text(destCharge ? (n == 1 ? "road stop" : "road stops") : (n == 1 ? "stop" : "stops")).font(.app(size: 20, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
                    }
                    .foregroundStyle(.white)
                    .padding(.top, 18)
                    Text(n == 0 ? "No charging needed on the way"
                         : n == 1 ? "Charge once, at \(plan?.stops.first?.charger.name ?? "a charger")"
                         : "First charge at \(plan?.stops.first?.charger.name ?? "a charger")")
                        .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                        .multilineTextAlignment(.center).padding(.horizontal, 30)
                    TCaption(text: "Route", trailing: needsStops ? "Real chargers" : "")
                    let nums = plan?.numbering ?? (stops: [], destinations: [:])
                    VStack(alignment: .leading, spacing: 0) {
                        step(dot: AnyView(Image(systemName: "house.fill")), color: Theme.green, title: "Leave home",
                             detail: "Battery \(startSoc)%", detail2: nil, km: "km 0", sub: nil, bar: nil, last: false)
                        ForEach(items) { item in
                            switch item.kind {
                            case .charge(let i):
                                let s = plan!.stops[i]
                                Button { open(s.charger) } label: {
                                    step(dot: AnyView(Text("\(nums.stops[i])")), color: Theme.orange,
                                         title: s.charger.name,
                                         detail: "DC \(Int(s.charger.kW)) kW · +\(String(format: "%.1f", (s.leave - s.arrive) / 100 * usable)) kWh · \(Int(s.minutes.rounded())) min",
                                         detail2: "Charge \(Int(s.arrive.rounded()))% → \(Int(s.leave.rounded()))%" + (s.charger.off >= 0.5 ? String(format: " · %.1f km off the route", s.charger.off) : ""),
                                         km: "km \(Int(s.charger.along.rounded()))", sub: "arrive \(Int(s.arrive.rounded()))%",
                                         bar: (s.arrive, s.leave), last: false)
                                }
                                .buttonStyle(.plain)
                            case .nearby(let i):
                                let dc = plan!.destinations.first { $0.index == i }!
                                step(dot: AnyView(Text("\(nums.destinations[i] ?? 0)")), color: Theme.orange,
                                     title: dc.nearby?.name ?? "Charger near the destination",
                                     detail: "No charger at the destination · +\(String(format: "%.1f", (dc.leave - dc.arrive) / 100 * usable)) kWh",
                                     detail2: "Charge \(Int(dc.arrive.rounded()))% → \(Int(dc.leave.rounded()))% · not counted in travel time",
                                     km: "km \(Int(dc.km.rounded()))", sub: nil, bar: (dc.arrive, dc.leave), last: false)
                            case .destination(let i):
                                let dc = plan?.destinations.first { $0.index == i && $0.nearby == nil && $0.leave > $0.arrive + 0.5 }
                                step(dot: AnyView(Image(systemName: "mappin")), color: Theme.blue,
                                     title: route.stops[i].name.isEmpty ? "Dropped pin" : route.stops[i].name, detail: "Destination \(i + 1)",
                                     detail2: dc.map { "Charge \(nums.destinations[i] ?? 0) there · \(Int($0.arrive.rounded()))% → \(Int($0.leave.rounded()))%" },
                                     km: "km \(Int(route.stops[i].km.rounded()))", sub: nil, bar: nil, last: false)
                            }
                        }
                        step(dot: AnyView(Image(systemName: route.returnHome ? "house.fill" : "mappin")),
                             color: route.returnHome ? Theme.green : Theme.blue,
                             title: route.returnHome ? "Arrive home" : (route.stops.last.map { $0.name.isEmpty ? "Dropped pin" : $0.name } ?? "Arrive"),
                             detail: "Battery \(Int(arrival.rounded()))%", detail2: nil, km: "km \(Int(route.km.rounded()))",
                             sub: route.returnHome ? "set below in Arrive home with" : nil, bar: nil, last: true)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    if let p = plan {
                        TCaption(text: "Time")
                        TRow("Driving", icon: "car") { TValue(value: Self.hm(p.driving)) }
                        TRow("Charging", icon: "bolt.fill", last: true) { TValue(value: Self.hm(p.charging)) }
                    }
                }

                TCaption(text: "Charging options")
                TRow("Charge at destinations", icon: "bed.double.fill", subtitle: "Top up where you stay, so you need fewer stops on the road") {
                    Toggle("", isOn: $destCharge).labelsHidden().fixedSize()
                }
                TRow("Fast charging only", icon: "bolt.fill", subtitle: "Arrive low and leave early, while the car charges fastest. Picks the quickest plan", last: true) {
                    Toggle("", isOn: $fastOnly).labelsHidden().fixedSize()
                }
                TCaption(text: "Battery")
                TRow("Leave home with", icon: "battery.100percent.bolt") {
                    HStack(spacing: 10) { TValue(value: "\(startSoc)%"); TStepper(value: $startSoc, range: 50...100, step: 5) }
                }
                TRow("Arrive at each charger with", icon: "battery.25percent") {
                    HStack(spacing: 10) { TValue(value: "\(reserve)%"); TStepper(value: $reserve, range: 5...50, step: 5) }
                }
                TRow("Charge each stop up to", icon: "bolt.fill") {
                    HStack(spacing: 10) { TValue(value: "\(maxCharge)%"); TStepper(value: $maxCharge, range: 50...100, step: 5) }
                }
                if destCharge {
                    TRow("Charge at destination up to", icon: "bed.double.fill") {
                        HStack(spacing: 10) { TValue(value: "\(destLeave)%"); TStepper(value: $destLeave, range: 50...100, step: 5) }
                    }
                }
                TRow("Arrive home with", icon: "battery.25percent", last: true) {
                    HStack(spacing: 10) { TValue(value: "\(endSoc)%"); TStepper(value: $endSoc, range: 0...90, step: 5) }
                }
                if destCharge {
                    TCaption(text: "Price")
                    TRow("Destination charging", icon: "creditcard", subtitle: "RM per kWh, e.g. a hotel charger", last: true) {
                        TextField("0.99", text: $destRate).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .font(.app(size: 15)).foregroundStyle(.white).frame(width: 70).focused($focus, equals: "dest")
                    }
                }
                TFootnote(text: "Chargers are DC CCS2 sites from Open Charge Map within a few km of the route, the same source as Navigate. The route and hills come from Apple Maps and Open-Meteo. Each stop charges only what the rest of the trip needs, up to the max. Destination charging is priced like home charging losses, at the destination price. Charge times follow the Model 3 charging curve at the charger's power.")
                    .padding(.top, 10)
            }
            .padding(.bottom, 40)
        }
        .teslaPage("Charging plan", black: true)
    }

    private static func hm(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m >= 60 ? "\(m / 60) h \(m % 60) m" : "\(m) m"
    }

    private func open(_ c: RouteCharger) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: c.coordinate))
        item.name = c.name
        item.openInMaps()
    }

    /// Charging stops and destinations in driving order (the last destination is the final row when not returning home).
    private var items: [Item] {
        var all: [(Double, Kind)] = (plan?.stops ?? []).indices.map { (plan!.stops[$0].charger.along, .charge($0)) }
        let shown = route.returnHome ? route.stops.count : max(0, route.stops.count - 1)
        all += (0..<shown).map { (route.stops[$0].km, .destination($0)) }
        all += (plan?.destinations ?? []).filter { $0.nearby != nil && $0.leave > $0.arrive + 0.5 }.map { ($0.km + 0.001, .nearby($0.index)) }
        all.sort { a, b in
            if a.0 != b.0 { return a.0 < b.0 }
            if case .destination = a.1 { return true }
            return false
        }
        return all.enumerated().map { Item(id: $0.offset, kind: $0.element.1, km: $0.element.0) }
    }

    private func step(dot: AnyView, color: Color, title: String, detail: String, detail2: String?, km: String, sub: String?,
                      bar: (Double, Double)?, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                dot.font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 26, height: 26).background(Circle().fill(color))
                if !last { Rectangle().fill(Color(white: 0.24)).frame(width: 2).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.app(size: 15)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                Text(detail).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                    .lineLimit(1).minimumScaleFactor(0.8)
                if let detail2 {
                    Text(detail2).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if let bar {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(TSurface.field)
                            Capsule().fill(Theme.blue)
                                .frame(width: g.size.width * CGFloat((bar.1 - bar.0) / 100))
                                .offset(x: g.size.width * CGFloat(bar.0 / 100))
                        }
                    }
                    .frame(width: 150, height: 6)
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, last ? 0 : 20)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(km).font(.app(size: 15)).foregroundStyle(.white)
                if let sub { Text(sub).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).multilineTextAlignment(.trailing) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Route map (build 327)

/// The whole trip on a map: the route line, home, the destinations and the numbered charging stops.
struct TripRouteMapPage: View {
    let route: TripRouteData
    let plan: ChargePlan?

    private var numbers: (stops: [Int], destinations: [Int: Int]) { plan?.numbering ?? (stops: [], destinations: [:]) }

    private var coords: [CLLocationCoordinate2D] { route.points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) } }
    private var home: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: route.start.first ?? 0, longitude: route.start.last ?? 0) }

    private var region: MKCoordinateRegion {
        let c = coords + [home]
        let lats = c.map(\.latitude), lons = c.map(\.longitude)
        guard let la = lats.min(), let lb = lats.max(), let lo = lons.min(), let lp = lons.max() else {
            return MKCoordinateRegion(center: home, latitudinalMeters: 500_000, longitudinalMeters: 500_000)
        }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (la + lb) / 2, longitude: (lo + lp) / 2),
                                  span: MKCoordinateSpan(latitudeDelta: max(0.05, (lb - la) * 1.3), longitudeDelta: max(0.05, (lp - lo) * 1.3)))
    }

    var body: some View {
        Map(initialPosition: .region(region)) {
            MapPolyline(coordinates: coords).stroke(Theme.blue, lineWidth: 5)
            Marker("Home", systemImage: "house.fill", coordinate: home).tint(.green)
            ForEach(Array(route.stops.enumerated()), id: \.offset) { i, d in
                Marker(d.name.isEmpty ? "Destination" : d.name, systemImage: "mappin", coordinate: CLLocationCoordinate2D(latitude: d.lat, longitude: d.lon)).tint(.orange)
            }
            ForEach(Array((plan?.stops ?? []).enumerated()), id: \.offset) { i, s in
                Marker(s.charger.name, monogram: Text("\(numbers.stops[i])"), coordinate: s.charger.coordinate).tint(.white)
            }
            // Charging at a destination: numbered like the road stops, at the charger close by or at the destination itself.
            ForEach(Array((plan?.destinations ?? []).filter { numbers.destinations[$0.index] != nil }.enumerated()), id: \.offset) { _, dc in
                let d = route.stops[dc.index]
                let c = dc.nearby?.coordinate ?? CLLocationCoordinate2D(latitude: d.lat, longitude: d.lon)
                Marker(dc.nearby?.name ?? "Charge at \(d.name.isEmpty ? "destination" : d.name)", monogram: Text("\(numbers.destinations[dc.index] ?? 0)"), coordinate: c).tint(.white)
            }
        }
        .overlay(alignment: .bottom) {
            let n = (plan?.stops.count ?? 0) + numbers.destinations.count
            Text("\(Int(route.km.rounded())) km · \(n == 0 ? "no charging stops" : n == 1 ? "1 charging stop" : "\(n) charging stops")")
                .font(.app(size: 13)).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Color(white: 0.12).opacity(0.92)))
                .padding(.bottom, 24)
        }
        .teslaPage("Route map", black: true, fade: false)
    }
}
