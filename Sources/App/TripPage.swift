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
    @State private var showMap = false
    @ObservedObject private var hold = HoldLock.shared

    private static let barKm = Array(stride(from: 100.0, through: TripKeys.maxKm, by: 100))

    private var capacity: Double { car.health.capacityKWh ?? TripKeys.fallbackCapacity }
    private var usable: Double { capacity * ChargeSession.usableShare }

    private func inputs(_ km: Double) -> TripMath.Inputs {
        TripMath.Inputs(distanceKm: km, petrolPrice: parseNumber(petrolPrice) ?? 0, petrolKmPerL: petrolKmL,
                        batteryKWh: usable, homeRate: parseNumber(homeRate) ?? 0, dcRate: parseNumber(dcRate) ?? 0,
                        homeEff: homeEff / 100, dcEff: dcEff / 100, endSoc: Double(endSoc) / 100,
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
        .sheet(isPresented: $showMap) {
            TripMapSheet(start: startPoint) { km in
                distance = min(TripKeys.maxKm, max(10, (km / 10).rounded() * 10))
            }
        }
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
            if let d = dcLine, d > low, d < top {
                HStack(spacing: 6) {
                    Path { p in p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: 16, y: 1)) }
                        .stroke(Theme.blue, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(width: 16, height: 2)
                    Text("DC break-even · \(Int(d.rounded())) Wh/km (long-trip limit)")
                    Spacer()
                    RoundedRectangle(cornerRadius: 1).fill(Color.white).frame(width: 8, height: 8)
                    Text("Your trip")
                }
                .font(.app(size: 11))
                .foregroundStyle(TeslaDark.rowLabel)
                .padding(.horizontal, 20)
                .padding(.top, 6)
            }
        }
    }

    // MARK: Round trip slider

    private var distanceSection: some View {
        VStack(spacing: 8) {
            HStack {
                Text("ROUND TRIP").kerning(0.8)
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
            link("Battery", icon: "battery.100percent", String(format: "%.1f kWh · arrive %d%%", usable, endSoc)) {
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
/// Build 313: attached as a simultaneous gesture, so a normal swipe there still changes tab (the long press
/// fails as soon as the finger moves); once armed, HoldLock stops the pager and the page from moving.
private struct HoldToDrag: ViewModifier {
    let onX: (CGFloat) -> Void
    @GestureState private var armed = false

    func body(content: Content) -> some View {
        content
            .brightness(armed ? 0.08 : 0)
            .animation(.easeOut(duration: 0.15), value: armed)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .updating($armed) { v, state, _ in
                        if case .second(true, _) = v { state = true }
                    }
                    .onChanged { v in
                        if case .second(true, let drag?) = v { onX(drag.location.x) }
                    }
            )
            .onChange(of: armed) { _, on in
                HoldLock.shared.active = on
                if on { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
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
                    .padding(.horizontal, 20).padding(.top, 10)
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
                    .padding(.horizontal, 20).padding(.top, 10)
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
                    .padding(.horizontal, 20).padding(.top, 10)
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
                    .padding(.horizontal, 20).padding(.top, 10)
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

// MARK: - Pick on map

/// Start = home (Tessie's home zone, else the car); tap the map or search for the destination.
/// Driving distance from Apple Maps, doubled for the round trip.
struct TripMapSheet: View {
    let start: CLLocationCoordinate2D?
    let onUse: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition = .automatic
    @State private var end: CLLocationCoordinate2D?
    @State private var endName = ""
    @State private var route: MKRoute?
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var busy = false

    private var oneWayKm: Double? { route.map { $0.distance / 1000 } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(TeslaDark.rowLabel)
                    TextField("Search destination", text: $query)
                        .submitLabel(.search)
                        .onSubmit { Task { await search() } }
                }
                .font(.app(size: 15))
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(TSurface.field))
                .padding(.horizontal, 16).padding(.vertical, 8)

                if !results.isEmpty {
                    List(results, id: \.self) { item in
                        Button {
                            pick(item.placemark.coordinate, name: item.name ?? query)
                            results = []
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name ?? "").foregroundStyle(.white)
                                Text(item.placemark.title ?? "").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .frame(maxHeight: 220)
                }

                MapReader { proxy in
                    Map(position: $position) {
                        if let start { Marker("Home", coordinate: start).tint(.green) }
                        if let end { Marker(endName.isEmpty ? "Destination" : endName, coordinate: end).tint(.red) }
                        if let route { MapPolyline(route).stroke(Theme.blue, lineWidth: 5) }
                    }
                    .onTapGesture { p in
                        if let c = proxy.convert(p, from: .local) { pick(c, name: "") }
                    }
                }

                VStack(spacing: 10) {
                    HStack {
                        Text("Driving distance").foregroundStyle(.white)
                        Spacer()
                        if busy { ProgressView() }
                        else if let km = oneWayKm {
                            Text("\(Int(km.rounded())) km × 2 = ").foregroundStyle(TeslaDark.rowLabel)
                            + Text("\(Int((km * 2).rounded())) km").foregroundStyle(.white).bold()
                        } else {
                            Text(start == nil ? "Home location not known yet" : "Tap the map or search")
                                .foregroundStyle(TeslaDark.rowLabel)
                        }
                    }
                    .font(.app(size: 15))
                    Button {
                        if let km = oneWayKm { onUse(km * 2); dismiss() }
                    } label: {
                        Text(oneWayKm.map { "Use \(Int(($0 * 2).rounded())) km" } ?? "Use distance")
                            .font(.app(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 8).fill(oneWayKm == nil ? TSurface.field : Theme.blue))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(oneWayKm == nil)
                }
                .padding(16)
            }
            .background(TSurface.page.ignoresSafeArea())
            .navigationTitle("Round trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func pick(_ c: CLLocationCoordinate2D, name: String) {
        end = c
        endName = name
        route = nil
        Task { await directions() }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        if let start { req.region = MKCoordinateRegion(center: start, latitudinalMeters: 600_000, longitudinalMeters: 600_000) }
        results = (try? await MKLocalSearch(request: req).start())?.mapItems ?? []
    }

    private func directions() async {
        guard let start, let end else { return }
        busy = true
        defer { busy = false }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: end))
        req.transportType = .automobile
        route = try? await MKDirections(request: req).calculate().routes.first
        if let route { position = .rect(route.polyline.boundingMapRect.insetBy(dx: -20_000, dy: -20_000)) }
    }
}
