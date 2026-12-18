import SwiftUI
import MapKit
import Charts

/// Fourth page (swipe left from Simulation): Trip Calculator, Tesla Energy style (design E, build 311).
/// How fast the Tesla can go on a round trip and still cost no more than the petrol car's fuel:
/// the petrol money pays the home recharge first, the rest buys DC energy (TripMath in Core).
enum TripKeys {
    static let distance = "trip.distanceKm"
    static let mode = "trip.mode"                 // 0 = consumption, 1 = speed
    static let petrolPrice = "trip.petrolPrice"   // String, RM/L
    static let petrolKmL = "trip.petrolKmL"       // Double, 8...20
    static let homeRate = "trip.homeRate"         // String, RM/kWh
    static let dcRate = "trip.dcRate"             // String, RM/kWh
    static let homeEff = "trip.homeEffPct"        // Double, 85...95
    static let dcEff = "trip.dcEffPct"            // Double, 90...100
    static let endSoc = "trip.endSocPct"          // Int
    static let samples = "trip.samples"           // "110:140;120:160"
    static let startSoc = "trip.startSocPct"      // Int, leave home with (default 100)
    static let reserve = "trip.reservePct"        // Int, lowest battery between charges (default 20)
    static let maxCharge = "trip.maxChargePct"    // Int, charge up to at a stop (default 90)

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
    @AppStorage(TripKeys.distance) private var distance = 530.0
    @AppStorage(TripKeys.mode) private var mode = 0
    @AppStorage(TripKeys.petrolPrice) private var petrolPrice = "1.99"
    @AppStorage(TripKeys.petrolKmL) private var petrolKmL = 11.0
    @AppStorage(TripKeys.homeRate) private var homeRate = "0.55"
    @AppStorage(TripKeys.dcRate) private var dcRate = "0.99"
    @AppStorage(TripKeys.homeEff) private var homeEff = 90.0
    @AppStorage(TripKeys.dcEff) private var dcEff = 95.0
    @AppStorage(TripKeys.endSoc) private var endSoc = 20
    @AppStorage(TripKeys.samples) private var samplesText = "110:140;120:160"
    @AppStorage(TripKeys.startSoc) private var startSoc = 100
    @AppStorage(TripKeys.reserve) private var reserve = 20
    @AppStorage(TripKeys.maxCharge) private var maxCharge = 90
    @AppStorage("pub.speed") private var chargerKW = "250"
    @AppStorage(TripKeys.destinations) private var destText = ""
    @AppStorage(TripKeys.destDistance) private var destDistance = 0.0
    @State private var showMap = false
    @State private var showDCInfo = false
    @ObservedObject private var hold = HoldLock.shared

    private static let barKm = Array(stride(from: 100.0, through: TripKeys.maxKm, by: 100))

    private var capacity: Double { car.health.capacityKWh ?? TripKeys.fallbackCapacity }
    private var usable: Double { capacity * ChargeSession.usableShare }

    private func inputs(_ km: Double) -> TripMath.Inputs {
        TripMath.Inputs(distanceKm: km, petrolPrice: parseNumber(petrolPrice) ?? 0, petrolKmPerL: petrolKmL,
                        batteryKWh: usable, homeRate: parseNumber(homeRate) ?? 0, dcRate: parseNumber(dcRate) ?? 0,
                        homeEff: homeEff / 100, dcEff: dcEff / 100, endSoc: Double(endSoc) / 100, startSoc: Double(startSoc) / 100,
                        samples: TripKeys.samples(samplesText))
    }

    var body: some View {
        let r = TripMath.calculate(inputs(distance))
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
                Text("Match the petrol car's fuel cost")
                    .font(.app(size: 15))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 54)
            }
            .padding(.bottom, 4)
            .padding(.leading, geo.size.width * 0.07 + PageTitle.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            TSegment(items: ["Consumption", "Speed"], selected: mode) { mode = $0 }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 4)

            ScrollView {
                VStack(spacing: 0) {
                    hero(r)
                    bars
                        .padding(.top, 18)
                    distanceSection
                    if let r { cost(r) }
                    if let r { planRow(r) }
                    settings
                }
                .padding(.bottom, 90)
            }
            .scrollDisabled(hold.active)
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
        .infoSheet($showDCInfo, title: "DC break-even", text: dcInfoText)
        .sheet(isPresented: $showMap) {
            TripMapSheet(start: startPoint) { km, dests in
                distance = min(TripKeys.maxKm, max(10, (km / 10).rounded() * 10))
                destText = TripKeys.encode(dests)
                destDistance = distance
            }
        }
    }

    private var dcInfoText: String {
        let p = parseNumber(petrolPrice) ?? 0, r = parseNumber(dcRate) ?? 0
        let perKm = petrolKmL > 0 ? p / petrolKmL : 0
        let perBatteryKWh = dcEff > 0 ? r / (dcEff / 100) : 0
        let w = perBatteryKWh > 0 ? perKm / perBatteryKWh * 1000 : 0
        return """
        The dotted line is the most the Tesla can use per km if every kWh came from a DC charger, and still cost the same as the petrol car.

        Petrol car: RM\(String(format: "%.2f", p)) ÷ \(Self.num(petrolKmL)) km/L = RM\(String(format: "%.3f", perKm)) per km
        DC charging: RM\(String(format: "%.2f", r)) per kWh, \(Int(dcEff))% reaches the battery = RM\(String(format: "%.3f", perBatteryKWh)) per battery kWh
        Break-even: RM\(String(format: "%.3f", perKm)) ÷ RM\(String(format: "%.3f", perBatteryKWh)) = \(Int(w.rounded())) Wh/km

        Each bar is the limit for that trip distance: the Wh/km at which the Tesla costs exactly the same as petrol. Drive under it and the Tesla is cheaper. Bars are higher on short trips because more of the energy is cheap home charging; on longer trips more comes from DC, so the bars level off towards this line but never go below it.
        """
    }

    private var startPoint: CLLocationCoordinate2D? {
        if let z = car.homeZone { return CLLocationCoordinate2D(latitude: z.lat, longitude: z.lon) }
        if let la = car.car.lat, let lo = car.car.lon { return CLLocationCoordinate2D(latitude: la, longitude: lo) }
        return nil
    }

    // MARK: Hero

    @ViewBuilder private func hero(_ r: TripMath.Result?) -> some View {
        VStack(spacing: 2) {
            if let r {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if mode == 0 {
                        Text("\(Int(r.maxWhPerKm.rounded()))").font(.app(size: 64, weight: .light))
                        Text("Wh/km").font(.app(size: 20, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
                    } else if let v = r.maxSpeed {
                        Text("\(Int(v.rounded()))").font(.app(size: 64, weight: .light))
                        Text("km/h").font(.app(size: 20, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
                    } else {
                        Text("—").font(.app(size: 64, weight: .light)).foregroundStyle(TeslaDark.dim)
                    }
                }
                .foregroundStyle(.white)
                Text(subtitle(r))
                    .font(.app(size: 13))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .multilineTextAlignment(.center)
            } else {
                Text("—").font(.app(size: 64, weight: .light)).foregroundStyle(TeslaDark.dim)
                Text("Check the petrol and charging settings below")
                    .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            }
        }
        .padding(.top, 14)
        .padding(.horizontal, 20)
    }

    private func subtitle(_ r: TripMath.Result) -> String {
        let speed = r.maxSpeed.map { "up to \(Int($0.rounded())) km/h" } ?? "add 2+ speed samples for a speed"
        if mode == 0 { return "Max average · \(speed)" }
        return r.maxSpeed == nil ? "Add 2+ speed samples for a speed"
                                 : "Max cruising speed · \(Int(r.maxWhPerKm.rounded())) Wh/km average"
    }

    // MARK: Bars (edge to edge; tap or drag to pick the distance)

    private var bars: some View {
        let values = Self.barKm.map { km -> Double in
            guard let r = TripMath.calculate(inputs(km)) else { return 0 }
            return mode == 0 ? r.maxWhPerKm : (r.maxSpeed ?? 0)
        }
        let top = values.max() ?? 1
        let low = (values.filter { $0 > 0 }.min() ?? 0) * 0.6
        let picked = Int(min(Double(Self.barKm.count), max(1, (distance / 100).rounded()))) - 1
        let dcLine: Double? = mode == 0
            ? TripMath.singleRateWhPerKm(petrolPrice: parseNumber(petrolPrice) ?? 0, petrolKmPerL: petrolKmL,
                                         rate: parseNumber(dcRate) ?? 0, eff: dcEff / 100)
            : nil
        let h: CGFloat = 150
        func y(_ v: Double) -> CGFloat { top > low ? h * CGFloat((v - low) / (top - low)) : 0 }
        return VStack(spacing: 6) {
            GeometryReader { g in
                let step = g.size.width / CGFloat(values.count)
                ZStack(alignment: .bottomLeading) {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(values.indices, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(i == picked ? Color.white : Color(white: 0.36))
                                .frame(height: max(2, y(values[i])))
                        }
                    }
                    .padding(.horizontal, 2)
                    if let d = dcLine, d > low, d < top {
                        Path { p in
                            p.move(to: CGPoint(x: 0, y: h - y(d)))
                            p.addLine(to: CGPoint(x: g.size.width, y: h - y(d)))
                        }
                        .stroke(Theme.blue, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        // Label just under the line, over the bars: dark halo to read over them, blue glow to stand out.
                        Button { showDCInfo = true } label: {
                            HStack(spacing: 4) {
                                Text("DC break-even · \(Int(d.rounded())) Wh/km")
                                Image(systemName: "info.circle").font(.system(size: 11, weight: .medium))
                            }
                            .font(.app(size: 11, weight: .medium))
                            .foregroundStyle(Color(red: 0.62, green: 0.74, blue: 1))
                            .chartLabelGlow()
                            .shadow(color: Theme.blue.opacity(0.45), radius: 3)
                            .fixedSize()
                            .padding(.vertical, 6)
                            .padding(.leading, 6)
                            .padding(.trailing, 6)   // text ends 6 pt from the screen edge, like the "1,500" axis label
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(width: g.size.width, alignment: .trailing)
                        .position(x: g.size.width / 2, y: h - y(d) + 12)
                    }
                }
                .frame(height: h)
                .contentShape(Rectangle())
                .holdToDrag { x in
                    let i = Int(min(CGFloat(values.count - 1), max(0, x / step)))
                    distance = Self.barKm[i]
                }
            }
            .frame(height: h)
            HStack {
                ForEach([100, 500, 1000, 1500], id: \.self) { km in
                    Text("\(km)")
                    if km != 1500 { Spacer() }
                }
            }
            .font(.app(size: 10))
            .foregroundStyle(TeslaDark.rowLabel)
            .padding(.horizontal, 6)
        }
    }

    // MARK: Round trip slider

    private var distanceSection: some View {
        VStack(spacing: 8) {
            HStack {
                Text("TRIP DISTANCE").kerning(0.8)
                Spacer()
                Button { showMap = true } label: {
                    Label("Pick on map", systemImage: "map")
                }
                .buttonStyle(.plain)
            }
            .font(.app(size: 11, weight: .medium))
            .foregroundStyle(TeslaDark.rowLabel)
            GeometryReader { g in
                let f = CGFloat(min(1, max(0, distance / TripKeys.maxKm)))
                ZStack(alignment: .leading) {
                    Capsule().fill(TSurface.field)
                    Capsule().fill(Theme.blue).frame(width: max(34, g.size.width * f))
                    HStack {
                        Text("\(Int(distance)) km").foregroundStyle(.white)
                        Spacer()
                        Text("\(Int(TripKeys.maxKm))").foregroundStyle(TeslaDark.rowLabel)
                    }
                    .font(.app(size: 14))
                    .padding(.horizontal, 14)
                }
                .contentShape(Capsule())
                .holdToDrag { x in
                    let km = Double(x / g.size.width) * TripKeys.maxKm
                    distance = min(TripKeys.maxKm, max(10, (km / 10).rounded() * 10))
                }
            }
            .frame(height: 34)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
    }

    // MARK: Cost comparison

    private func cost(_ r: TripMath.Result) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("COST COMPARISON").kerning(0.8)
                Spacer()
                Text("\(Fmt.rm(r.budget)) each").kerning(0.4)
            }
            .font(.app(size: 11, weight: .medium))
            .foregroundStyle(TeslaDark.rowLabel)
            .padding(.top, 26)
            .padding(.bottom, 4)

            line("Petrol car", String(format: "%.1f L", r.litres))
            thinBar([(1, Color(white: 0.56))])
            line("Tesla", String(format: "%.1f kWh", r.totalKWh))
            thinBar([(r.homeKWh, Theme.green), (r.dcKWh, Theme.blue)])
            HStack(spacing: 0) {
                legend(Theme.green, "Home · \(String(format: "%.1f", r.homeKWh)) kWh · \(Fmt.rm(r.homeCost))")
                Spacer(minLength: 6)
                legend(Theme.blue, "DC charger · \(String(format: "%.1f", r.dcKWh)) kWh · \(Fmt.rm(r.dcCost))")
            }
            .padding(.top, 6)
            if r.homeOnly {
                Text("Short trip: the petrol money only covers home charging, so you arrive home above \(endSoc)%.")
                    .font(.app(size: 11)).foregroundStyle(TeslaDark.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 20)
    }

    private func line(_ l: String, _ r: String) -> some View {
        HStack { Text(l); Spacer(); Text(r) }
            .font(.app(size: 14))
            .foregroundStyle(.white)
            .padding(.top, 14)
    }

    private func thinBar(_ parts: [(Double, Color)]) -> some View {
        let total = max(0.0001, parts.reduce(0) { $0 + $1.0 })
        return GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(parts.indices, id: \.self) { i in
                    if parts[i].0 > 0 {
                        Rectangle().fill(parts[i].1)
                            .frame(width: max(0, (g.size.width - 2) * CGFloat(parts[i].0 / total)))
                    }
                }
            }
        }
        .frame(height: 6)
        .background(TSurface.field)
        .clipShape(Capsule())
        .padding(.top, 7)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 6, height: 6)
            Text(t).lineLimit(1).minimumScaleFactor(0.75)
        }
        .font(.app(size: 10))
        .foregroundStyle(TeslaDark.rowLabel)
    }

    // MARK: Charging plan row

    private func plan(_ r: TripMath.Result) -> TripMath.Plan? {
        TripMath.plan(distanceKm: distance, whPerKm: r.maxWhPerKm, usableKWh: usable, startSoc: Double(startSoc),
                      reserve: Double(reserve), maxCharge: Double(maxCharge), chargerKW: parseNumber(chargerKW) ?? 250)
    }

    private func planRow(_ r: TripMath.Result) -> some View {
        let p = plan(r)
        let summary: String = {
            guard let p else { return "check the settings" }
            guard let first = p.stops.first else { return "no stop needed" }
            return p.stops.count == 1 ? "1 stop · at km \(Int(first.km))" : "\(p.stops.count) stops · first at km \(Int(first.km))"
        }()
        return VStack(spacing: 0) {
            TCaption(text: "Charging")
            link("Charging plan", icon: "bolt.fill", summary, last: true) {
                TripPlanPage(distance: distance, whPerKm: r.maxWhPerKm, usable: usable, chargerKW: parseNumber(chargerKW) ?? 250,
                             destinations: abs(destDistance - distance) < 1 ? TripKeys.destinations(destText) : [])
            }
        }
    }

    // MARK: Settings

    private var settings: some View {
        let n = TripKeys.samples(samplesText).count
        return VStack(spacing: 0) {
            TCaption(text: "Settings")
            link("Petrol car", icon: "fuelpump", "\(Fmt.rm(parseNumber(petrolPrice) ?? 0).replacingOccurrences(of: " ", with: ""))/L · \(Self.num(petrolKmL)) km/L") {
                TripPetrolPage()
            }
            link("EV charging", icon: "bolt.car", "RM\(homeRate) / RM\(dcRate) · \(Int(homeEff))% / \(Int(dcEff))%") {
                TripChargingPage()
            }
            link("Battery", icon: "battery.100percent", String(format: "%.1f kWh · %d%% → %d%%", usable, startSoc, endSoc)) {
                TripBatteryPage(capacity: capacity, fromTessie: car.health.capacityKWh != nil)
            }
            link("Energy consumption", icon: "gauge.with.dots.needle.67percent", n == 1 ? "1 sample" : "\(n) samples", last: true) {
                TripSamplesPage(limitWhPerKm: TripMath.calculate(inputs(distance))?.maxWhPerKm)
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
    @FocusState private var focus: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Petrol car")
                TRow("Petrol price", icon: "fuelpump") {
                    TNumberField(text: $petrolPrice, unit: "RM/L", focus: $focus, key: "pp")
                }
                TripSliderRow(title: "Efficiency", icon: "gauge.with.dots.needle.50percent", value: $petrolKmL,
                              range: 8...20, step: 0.5, unit: "km/L", last: true)
                TFootnote(text: "Your old car's average fuel use. The trip budget is round trip ÷ km/L × petrol price.")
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
    @AppStorage(TripKeys.endSoc) private var endSoc = 20

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Battery")
                TRow("Usable battery", icon: "battery.100percent",
                     subtitle: "\(String(format: "%.1f", capacity)) kWh \(fromTessie ? "now (Tessie)" : "(default until Tessie reads it)") × 95.5% usable") {
                    TValue(value: String(format: "%.1f", capacity * ChargeSession.usableShare), unit: "kWh")
                }
                TRow("Arrive home with", icon: "battery.25percent", last: true) {
                    HStack(spacing: 10) {
                        TValue(value: "\(endSoc)%")
                        TStepper(value: $endSoc, range: 0...90, step: 5)
                    }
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
    let onUse: (Double, [(name: String, km: Double)]) -> Void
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
        var coord: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    }

    private static let maxStops = 10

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
                        stopRow(icon: AnyView(dot(.orange, Text("\(i + 1)"))), name: s.name,
                                value: legs[s.id].map { "+\(Int(($0.distance / 1000).rounded())) km" } ?? "…",
                                remove: { remove(s) })
                    }
                    HStack {
                        Text("Return home").foregroundStyle(.white)
                        Spacer()
                        if returnHome, let b = backHome {
                            Text("+\(Int((b.distance / 1000).rounded())) km").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                        }
                        Toggle("", isOn: $returnHome).labelsHidden()
                    }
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
                if let t = totalKm { onUse(t, destinationKms()); dismiss() }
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

    private func stopRow(icon: AnyView, name: String, value: String, remove: (() -> Void)?) -> some View {
        HStack(spacing: 10) {
            icon
            Text(name.isEmpty ? "Dropped pin" : name).foregroundStyle(.white).lineLimit(1)
            Spacer()
            Text(value).font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            if let remove {
                Button(action: remove) {
                    Image(systemName: "minus.circle").font(.system(size: 20)).foregroundStyle(Theme.rouge)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.app(size: 15))
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(TSurface.line).frame(height: 0.5) }
    }

    /// Each stop's distance from home along the outward legs, in the order added.
    private func destinationKms() -> [(name: String, km: Double)] {
        var m = 0.0
        return stops.map { s in
            m += (legs[s.id]?.distance ?? 0) / 1000
            return (s.name.isEmpty ? "Dropped pin" : s.name, m)
        }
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

// MARK: - Charging plan page (build 314)

/// Where to charge so the battery never drops below the reserve: leave at "Leave home with", drive at the
/// Trip Calculator's max Wh/km, and at each stop charge only what the rest of the trip needs (up to the max).
struct TripPlanPage: View {
    let distance: Double
    let whPerKm: Double
    let usable: Double
    let chargerKW: Double
    /// Stops picked on the map (name, km from home), shown between the charging stops.
    var destinations: [(name: String, km: Double)] = []
    @AppStorage(TripKeys.startSoc) private var startSoc = 100
    @AppStorage(TripKeys.reserve) private var reserve = 20
    @AppStorage(TripKeys.maxCharge) private var maxCharge = 90
    @AppStorage(TripKeys.endSoc) private var endSoc = 20   // set in the Battery page

    private var plan: TripMath.Plan? {
        TripMath.plan(distanceKm: distance, whPerKm: whPerKm, usableKWh: usable, startSoc: Double(startSoc),
                      reserve: Double(reserve), maxCharge: Double(maxCharge), chargerKW: chargerKW, endSoc: Double(endSoc))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("\(Int(distance)) km at \(Int(whPerKm.rounded())) Wh/km · arrive at chargers with \(reserve)%")
                    .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 8)
                if let p = plan {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(p.stops.count)").font(.app(size: 56, weight: .light))
                        Text(p.stops.count == 1 ? "stop" : "stops").font(.app(size: 20, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
                    }
                    .foregroundStyle(.white)
                    .padding(.top, 18)
                    Text(p.stops.isEmpty ? "No charging needed on the way"
                         : p.stops.count == 1 ? "Charge once, at about km \(Int(p.stops[0].km))"
                         : "First charge at about km \(Int(p.stops[0].km))")
                        .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    TCaption(text: "Route", trailing: destinations.isEmpty ? "Kilometer mode" : "Destination mode")
                    VStack(alignment: .leading, spacing: 0) {
                        step(dot: AnyView(Image(systemName: "house.fill")), color: Theme.green, title: "Leave home",
                             detail: "Battery \(startSoc)%", km: "km 0", sub: nil, bar: nil, last: false)
                        ForEach(routeItems(p)) { item in
                            switch item.kind {
                            case .charge(let i):
                                let s = p.stops[i]
                                step(dot: AnyView(Text("\(i + 1)")), color: Theme.orange,
                                     title: "Charge \(Int(s.arriveSoc))% → \(Int(s.chargeTo.rounded()))%",
                                     detail: "+\(String(format: "%.1f", s.addedKWh)) kWh · \(Int(s.minutes.rounded())) min",
                                     km: "km \(Int(s.km))", sub: "arrive \(Int(s.arriveSoc))%",
                                     bar: (s.arriveSoc, s.chargeTo), last: false)
                            case .destination(let i):
                                step(dot: AnyView(Image(systemName: "mappin")), color: Theme.blue,
                                     title: destinations[i].name, detail: "Destination \(i + 1)",
                                     km: "km \(Int(destinations[i].km.rounded()))", sub: nil, bar: nil, last: false)
                            }
                        }
                        step(dot: AnyView(Image(systemName: "house.fill")), color: Theme.green, title: "Arrive home",
                             detail: "Battery \(Int(p.arriveHomeSoc.rounded()))%", km: "km \(Int(distance))", sub: "set in Battery › Arrive home with", bar: nil, last: true)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    if let first = p.stops.first {
                        TFootnote(text: "Reach a charger before km \(Int(first.km)): plan each stop at a charger a little before the km shown.")
                            .padding(.top, 4)
                    }
                } else {
                    Text("Not possible with these settings: leave home and charge up to must both be above the arrive-at-charger battery.")
                        .font(.app(size: 13)).foregroundStyle(Theme.rouge)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(20)
                }

                TCaption(text: "Settings")
                TRow("Leave home with", icon: "battery.100percent.bolt") {
                    HStack(spacing: 10) { TValue(value: "\(startSoc)%"); TStepper(value: $startSoc, range: 50...100, step: 5) }
                }
                TRow("Arrive at DC charger", icon: "battery.25percent") {
                    HStack(spacing: 10) { TValue(value: "\(reserve)%"); TStepper(value: $reserve, range: 5...50, step: 5) }
                }
                TRow("Charge up to", icon: "bolt.fill", last: true) {
                    HStack(spacing: 10) { TValue(value: "\(maxCharge)%"); TStepper(value: $maxCharge, range: 50...100, step: 5) }
                }
                TFootnote(text: "Uses the usable battery (\(String(format: "%.1f", usable)) kWh), the trip distance and the max Wh/km from the Trip Calculator. Arrive home uses the \"Arrive home with\" value from the Battery page. Each stop charges only what the rest of the trip needs, up to the max. Charge times follow the Model 3 charging curve at the charger speed set in Simulation › Public charging.")
                    .padding(.top, 10)
            }
            .padding(.bottom, 40)
        }
        .teslaPage("Charging plan", black: true)
    }

    private struct RouteItem: Identifiable {
        enum Kind { case charge(Int), destination(Int) }
        let id: Int
        let kind: Kind
        let km: Double
    }

    /// Charging stops and map destinations in driving order (a destination goes first on a tie).
    private func routeItems(_ p: TripMath.Plan) -> [RouteItem] {
        var all: [(Double, RouteItem.Kind)] = p.stops.indices.map { (p.stops[$0].km, .charge($0)) }
        all += destinations.indices.map { (destinations[$0].km, .destination($0)) }
        all.sort { a, b in
            if a.0 != b.0 { return a.0 < b.0 }
            if case .destination = a.1 { return true }
            return false
        }
        return all.enumerated().map { RouteItem(id: $0.offset, kind: $0.element.1, km: $0.element.0) }
    }

    private func step(dot: AnyView, color: Color, title: String, detail: String, km: String, sub: String?,
                      bar: (Double, Double)?, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                dot.font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 26, height: 26).background(Circle().fill(color))
                if !last { Rectangle().fill(Color(white: 0.24)).frame(width: 2).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.app(size: 15)).foregroundStyle(.white)
                Text(detail).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                    .lineLimit(1).minimumScaleFactor(0.8)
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
                if let sub { Text(sub).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
