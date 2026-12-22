import SwiftUI
import CoreLocation

/// "Town" side of the Trip Calculator (build 337; a page of its own in 336): what a city trip costs in the Tesla against the Mazda CX-3.
/// Maths in `TripCostMath` (Core). All assumptions live in Settings; keys use the `trip.cost.` prefix (in backups).
enum CostKeys {
    static let source = "trip.cost.source"          // 0 = Solar, 1 = Night
    static let solarShare = "trip.cost.solarSharePct"
    static let eff = "trip.cost.effPct"
    static let tyrePrice = "trip.cost.tyrePrice"    // RM per set
    static let tyreKm = "trip.cost.tyreKm"
    static let alignPrice = "trip.cost.alignPrice"  // RM
    static let alignKm = "trip.cost.alignKm"
    static let mazdaService = "trip.cost.mazdaServiceRMkm"   // RM per km, 0 = excluded
    static let petrol = "trip.cost.petrolPrice"     // RM/L
    static let whDefault = "trip.cost.whDefault"
    static let kmLDefault = "trip.cost.kmLDefault"
    static let distDefault = "trip.cost.distDefault", distMin = "trip.cost.distMin", distMax = "trip.cost.distMax"
}

struct TripCostBody: View {
    @ObservedObject var car: CarModel
    @ObservedObject var myHome: MyHomeModel
    @AppStorage(CostKeys.mazdaService) private var mazdaService = 0.0
    @AppStorage(CostKeys.source) private var source = 0
    @AppStorage(CostKeys.eff) private var eff = 90.0
    @AppStorage(CostKeys.tyrePrice) private var tyrePrice = 2600.0
    @AppStorage(CostKeys.tyreKm) private var tyreKm = 50000.0
    @AppStorage(CostKeys.alignPrice) private var alignPrice = 100.0
    @AppStorage(CostKeys.alignKm) private var alignKm = 10000.0
    @AppStorage(CostKeys.petrol) private var petrol = 1.99
    @AppStorage(CostKeys.whDefault) private var whDefault = 140.0
    @AppStorage(CostKeys.kmLDefault) private var kmLDefault = 8.0
    @AppStorage(CostKeys.distDefault) private var distDefault = 20.0
    @AppStorage(CostKeys.distMin) private var distMin = 1.0
    @AppStorage(CostKeys.distMax) private var distMax = 100.0
    @AppStorage(Tariff.revKey) private var tariffRev = 0   // redraws when the electricity settings change
    @State private var km = 20.0
    @State private var showMap = false
    @State private var showPriceInfo = false
    @State private var townRoute: TripRouteData? = TripRouteData.load(file: TripRouteData.townFile)
    @State private var seeded = false

    private static let blue = Color(red: 0.243, green: 0.416, blue: 0.882)

    /// Solar = off-peak export (energy + capacity + network); night = off-peak import (adds AFA, SST, KWTBB).
    /// Both come from the app's own electricity settings (`Tariff`), so there is nothing to set twice.
    private var rates: (solar: Double, grid: Double) {
        _ = tariffRev
        let r = Tariff.rates()
        return (r.exportOff, r.importOff)
    }
    private var upkeepPerKm: Double { (tyreKm > 0 ? tyrePrice / tyreKm : 0) + (alignKm > 0 ? alignPrice / alignKm : 0) }
    // Live (build 337): battery and charging from Tessie, solar and house load from Home Assistant.
    private var usableKWh: Double { (car.health.capacityKWh ?? TripKeys.fallbackCapacity) * ChargeSession.usableShare }
    private var soc: Double? { car.away == true ? nil : car.car.soc }
    /// Charging power now: the Wall Connector via Home Assistant (the same live reading My Home shows).
    /// Tessie's last known state is only used when Home Assistant has no car power at all.
    private var chargingKW: Double? {
        if let w = myHome.carW { return w > 100 ? w / 1000 : nil }
        return car.car.charging ? car.car.chargerPowerKW : nil
    }
    private var pluggedIn: Bool {
        if myHome.carW != nil { return myHome.connected }
        return !["", "Disconnected"].contains(car.car.chargingState)
    }
    /// Share of the car's charging power that solar covers right now (after the rest of the house).
    private var solarShare: Double? {
        guard let kw = chargingKW, kw > 0, let solar = myHome.solarW else { return nil }
        let spare = max(0, solar - myHome.homeW) / 1000
        return min(1, spare / kw)
    }
    private var liveSource: Int? { solarShare.map { $0 >= 0.5 ? 0 : 1 } }
    /// The Tesla trip is priced at the night grid rate: that is when the stopped charge gets finished.
    private var rate: Double { rates.grid }
    private var solarTripTotal: Double {
        TripCostMath.tesla(km: km, whPerKm: whDefault, eff: eff / 100, rate: rates.solar, upkeepPerKm: upkeepPerKm).total
    }
    private var tripPct: Double { usableKWh > 0 ? km * whDefault / 1000 / usableKWh * 100 : 0 }
    private var lostPctPerHour: Double? { chargingKW.map { $0 * eff / 100 / usableKWh * 100 } }
    private var tesla: (total: Double, kWh: Double, electricity: Double, upkeep: Double) {
        TripCostMath.tesla(km: km, whPerKm: whDefault, eff: eff / 100, rate: rate, upkeepPerKm: upkeepPerKm)
    }
    private var mazdaFuel: (total: Double, litres: Double) { TripCostMath.mazda(km: km, kmPerL: kmLDefault, price: petrol) }
    private var mazdaServiceCost: Double { km * max(0, mazdaService) }
    private var mazda: (total: Double, litres: Double) { (mazdaFuel.total + mazdaServiceCost, mazdaFuel.litres) }

    private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), max(lo, hi)) }
    private func rm(_ v: Double) -> String { "RM" + TripCostMath.sen(v).formatted(.number.locale(Num.en).precision(.fractionLength(2))) }
    private func sen(_ total: Double) -> String { km > 0 ? String(format: "%.1f sen/km", total / km * 100) : "–" }

    private var cheaperTesla: Bool { tesla.total <= mazda.total }
    /// Saving as a share of the dearer trip ("49% less").
    private var savingPct: Int {
        let dear = max(tesla.total, mazda.total)
        return dear > 0 ? Int((abs(mazda.total - tesla.total) / dear * 100).rounded()) : 0
    }

    var body: some View {
    ScrollView {
        VStack(spacing: 0) {
            statusCard
            // Distance: big number over a ruler you drag sideways (build 337, design C).
            // Title stays centred; the MAP bubble sits at the right edge (build 343, option A).
            Text("PLANNED DISTANCE").font(.app(size: 12, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    Button { showMap = true } label: {
                        Text("MAP").font(.app(size: 12, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(Capsule().fill(Self.blue))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 20)
                }
                .padding(.top, 4)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(Int(km))").font(.app(size: 56, weight: .ultraLight)).foregroundStyle(.white)
                    .contentTransition(.numericText())
                Text("km").font(.app(size: 20)).foregroundStyle(TeslaDark.rowLabel)
            }
            // Always reserve this line so the ruler never shifts when a route is picked (build 344).
            // Equal gap above and below the line (build 345); long routes scroll right to left.
            MarqueeText(text: townRoute.flatMap { abs(km - $0.km.rounded()) < 0.5 ? "Home › " + $0.chain : nil } ?? " ")
                .padding(.horizontal, 24).padding(.top, -4).padding(.bottom, 5)
            DistanceRuler(km: $km, lo: Int(distMin), hi: max(Int(distMin) + 1, Int(distMax), Int((townRoute?.km ?? 0).rounded(.up))))
                .frame(height: 54)
                .padding(.top, 2)

            HStack(spacing: 6) {
                Text("YOUR OPTIONS FOR THIS TRIP").font(.app(size: 11, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
                Button { showPriceInfo = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .center).padding(.top, 20)
            HStack(alignment: .top, spacing: 12) {
                teslaBox()
                mazdaBox()
            }
            .padding(.horizontal, 20).padding(.top, 8)

            verdictCard
            TCaption(text: "Settings")
            NavigationLink { TripCostSettingsPage() } label: {
                TRow("Settings", icon: "slider.horizontal.3", last: true) {
                    HStack(spacing: 8) {
                        Text("vehicles, solar and night").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 24)   // starts below the 28 pt top fade, so the first row is not shaded at rest
        .padding(.bottom, 90)
    }
    // Rows fade out softly as they scroll up under the title, instead of a hard cut.
    .mask(
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 28)
            Color.black
        }
    )
    .ignoresSafeArea(.container, edges: .bottom)
    .onAppear {
        if !seeded {
            seeded = true
            km = townRoute.map { $0.km.rounded() } ?? clamp(distDefault, distMin, distMax)
        }
    }
    .infoSheet($showPriceInfo, title: "How the Tesla trip is priced",
               text: "Recharge priced at the night grid rate, because that is when the stopped charge gets finished. If the sun is out when you recharge, the Tesla trip costs \(rm(solarTripTotal)).\n\nSolar is not free: each exported kWh is netted at \(sen(rates.solar, 2)), so charging from solar gives that credit up.")
    .sheet(isPresented: $showMap) {
        TripMapSheet(start: startPoint, initial: townRoute) { data in
            data.save(file: TripRouteData.townFile)
            townRoute = data
            km = max(1, data.km.rounded())
        }
    }
    .onChange(of: distDefault) { _, _ in km = clamp(distDefault, distMin, distMax) }
    }

    private var startPoint: CLLocationCoordinate2D? {
        if let z = car.homeZone { return CLLocationCoordinate2D(latitude: z.lat, longitude: z.lon) }
        if let la = car.car.lat, let lo = car.car.lon { return CLLocationCoordinate2D(latitude: la, longitude: lo) }
        return nil
    }

    private func sen(_ rate: Double, _ d: Int) -> String { String(format: "%.\(d)f sen/kWh", rate * 100) }

    // MARK: Right now, and the verdict

    private var statusCard: some View {
        Group {
            if let soc {
                let after = max(0, soc - tripPct)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("RIGHT NOW").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                        Spacer()
                        Text(pluggedIn ? "plugged in at home" : "not plugged in")
                            .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                    }
                    HStack {
                        Text("Battery \(Int(soc.rounded()))%").font(.app(size: 15)).foregroundStyle(.white)
                        Spacer()
                        if let kw = chargingKW {
                            Text("Charging \(String(format: "%.1f", kw)) kW").font(.app(size: 15)).foregroundStyle(.white)
                            Text(liveSource == 0 ? "· solar" : "· grid").font(.app(size: 12))
                                .foregroundStyle(liveSource == 0 ? TeslaDark.importing : TeslaDark.rowLabel)
                        } else {
                            Text("Not charging").font(.app(size: 15)).foregroundStyle(TeslaDark.rowLabel)
                        }
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(TSurface.line)
                            Capsule().fill(Color(red: 0.91, green: 0.27, blue: 0.24)).frame(width: g.size.width * min(1, soc / 100))
                            Capsule().fill(.white).frame(width: g.size.width * min(1, after / 100))
                        }
                    }
                    .frame(height: 8)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(TeslaDark.card))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(TSurface.line, lineWidth: 0.5))
                .padding(.horizontal, 20).padding(.bottom, 12)
            }
        }
    }

    /// Last card: the decision. Drive the Tesla unless it would end under 15% or the Mazda is cheaper.
    private var verdictCard: some View {
        Group {
            if let soc {
                let back = soc - tripPct
                let saves = rm(abs(mazda.total - tesla.total))
                let low = back < 15
                let good = !low && cheaperTesla
                VStack(alignment: .leading, spacing: 4) {
                    Text(low ? "Take the Mazda" : (cheaperTesla ? "Drive the Tesla" : "The Mazda is cheaper"))
                        .font(.app(size: 15, weight: .medium))
                        .foregroundStyle(good ? TSurface.green : TeslaDark.importing)
                    Text(verdictText(back: back, saves: saves, low: low))
                        .font(.app(size: 12)).foregroundStyle(TeslaDark.labelGrey)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill((good ? TSurface.green : TeslaDark.importing).opacity(0.14)))
                .padding(.horizontal, 20).padding(.top, 12)
            }
        }
    }

    private func verdictText(back: Double, saves: String, low: Bool) -> String {
        let used = String(format: "%.1f%%", tripPct)
        if low { return "The trip uses \(used), so the Tesla would be back at only \(Int(max(0, back).rounded()))%." }
        var t = "The trip uses \(used), so you are back at \(Int(back.rounded()))%. "
        var extraCost = false
        if let kw = chargingKW, let lost = lostPctPerHour {
            let each = "\(String(format: "%.1f", kw)) kWh (\(String(format: "%.1f%%", lost)))"
            if liveSource == 0 {
                let extra = rm(kw * (rates.grid - rates.solar))
                t += "Stopping the solar charge gives up \(each), charging that at night costs \(extra) more (AFA, SST and KWTBB) for each hour you are out. "
                extraCost = true
            } else {
                t += "Stopping the charge pauses \(each) for each hour you are out; tonight's charge tops it up. "
            }
        }
        if cheaperTesla {
            t += "You \(extraCost ? "still " : "")save \(savingPct)% (\(saves)) compared with the Mazda for your planned trip."
        } else {
            t += "The Mazda saves \(savingPct)% (\(saves)) for your planned trip."
        }
        return t
    }

    // MARK: Option cards (side by side)

    private func card<C: View>(win: Bool, strip: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) {
            content().padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 12)
            Text(strip.isEmpty ? " " : strip).font(.app(size: 12.5, weight: .medium)).foregroundStyle(TSurface.green)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).padding(.vertical, 9)
                .background(win ? TSurface.green.opacity(0.14) : .clear)
        }
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(TeslaDark.card))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(win ? TSurface.green : TSurface.line, lineWidth: win ? 1.5 : 0.5))
    }

    private func best() -> some View {
        Text("BEST").font(.app(size: 12, weight: .bold)).foregroundStyle(Color(red: 0.05, green: 0.15, blue: 0.09))
            .padding(.horizontal, 14).padding(.vertical, 3)
            .background(Capsule().fill(TSurface.green))
            .padding(.top, 8)
    }

    private func headline(_ name: String, _ action: String, _ total: Double, _ color: Color) -> some View {
        let top = max(tesla.total, mazda.total)
        return VStack(alignment: .leading, spacing: 3) {
            Text(name.uppercased()).font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
            Text(action).font(.app(size: 13)).foregroundStyle(TeslaDark.labelGrey)
                .lineLimit(2).frame(minHeight: 34, alignment: .topLeading)
            Text(rm(total)).font(.app(size: 32, weight: .light)).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.7).padding(.top, 2)
            Text(sen(total)).font(.app(size: 13)).foregroundStyle(TeslaDark.labelGrey)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(TSurface.line)
                    Capsule().fill(color).frame(width: top > 0 ? g.size.width * total / top : 0)
                }
            }
            .frame(height: 5).padding(.top, 10)
        }
    }

    private func line(_ l: String, _ v: String) -> some View {
        HStack {
            Text(l).foregroundStyle(TeslaDark.rowLabel)
            Spacer(minLength: 4)
            Text(v).foregroundStyle(TeslaDark.labelGrey)
        }
        .font(.app(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
    }

    private var saveStrip: String { "Saves \(rm(abs(mazda.total - tesla.total))) · \(savingPct)% less" }

    private func teslaBox() -> some View {
        let win = cheaperTesla
        return VStack(spacing: 0) {
            NavigationLink { CostTeslaPage() } label: {
                card(win: win, strip: win ? saveStrip : "") {
                    VStack(alignment: .leading, spacing: 0) {
                        headline("Drive the Tesla", chargingKW != nil ? "Stop charging now, finish tonight" : "Recharge tonight", tesla.total, TSurface.green)
                        Rectangle().fill(TSurface.line).frame(height: 0.5).padding(.vertical, 12)
                        VStack(spacing: 7) {
                            line("Energy", String(format: "%.2f kWh", tesla.kWh))
                            line("Night power", rm(tesla.electricity))
                            line("Service", rm(tesla.upkeep))
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            if win { best() }
        }
    }

    private func mazdaBox() -> some View {
        let win = !cheaperTesla
        return VStack(spacing: 0) {
            NavigationLink { CostMazdaPage() } label: {
                card(win: win, strip: win ? saveStrip : "") {
                    VStack(alignment: .leading, spacing: 0) {
                        headline("Drive the Mazda", chargingKW != nil ? "Tesla keeps charging" : "Tesla stays parked", mazda.total, TeslaDark.rowLabel)
                        Rectangle().fill(TSurface.line).frame(height: 0.5).padding(.vertical, 12)
                        VStack(spacing: 7) {
                            line("Used", String(format: "%.2f L", mazdaFuel.litres))
                            line("Petrol", rm(mazdaFuel.total))
                            line("Service", mazdaService > 0 ? rm(mazdaServiceCost) : "Excluded")
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            if win { best() }
        }
    }
}

/// Distance ruler: a native horizontal scroll view of 1 km ticks that snaps to each km under a fixed centre line.
struct DistanceRuler: View {
    @Binding var km: Double
    let lo: Int
    let hi: Int
    @State private var id: Int?
    private let step: CGFloat = 14

    var body: some View {
        GeometryReader { g in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(lo...hi, id: \.self) { k in
                        VStack(spacing: 3) {
                            Text(k % 5 == 0 ? "\(k)" : " ").font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel).fixedSize()
                            Spacer(minLength: 0)
                            Rectangle().fill(k % 5 == 0 ? TeslaDark.dim : TSurface.line).frame(width: 1, height: k % 5 == 0 ? 28 : 15)
                        }
                        .frame(width: step, height: 54)
                        .id(k)
                    }
                }
                .scrollTargetLayout()
            }
            // Margins (not padding) so the snap point is the centre line: padding left the ticks snapping to the left edge (build 339).
            .contentMargins(.horizontal, max(0, (g.size.width - step) / 2), for: .scrollContent)
            .scrollPosition(id: $id, anchor: .center)
            .scrollTargetBehavior(.viewAligned)
            .overlay {
                Rectangle().fill(.white).frame(width: 2, height: 54).clipShape(Capsule()).allowsHitTesting(false)
            }
            .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .leading, endPoint: .trailing))
        }
        .onAppear { id = min(max(Int(km), lo), hi) }
        .onChange(of: id) { _, v in if let v, Double(v) != km { km = Double(v) } }
        .onChange(of: km) { _, v in if id != Int(v) { id = Int(v) } }
        .sensoryFeedback(.selection, trigger: id)
    }
}

// MARK: - Settings

struct TripCostSettingsPage: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Energy")
                row("Solar and night charging", icon: "sun.max", "Solar kWh vs Night grid kWh", last: true) { CostSourcePage() }
                TCaption(text: "Vehicles")
                row("Tesla Model 3", icon: "bolt.car", "efficiency, tyres, alignment") { CostTeslaPage() }
                row("Mazda CX-3", icon: "fuelpump", "petrol price", last: true) { CostMazdaPage() }
                TCaption(text: "Calculator")
                row("Distance ruler", icon: "ruler", "default and range") { CostSlidersPage() }
                row("How costs are worked out", icon: "info.circle", "", last: true) { CostExplainerPage() }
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

struct CostSourcePage: View {
    @AppStorage(CostKeys.solarShare) private var share = 100.0
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    var body: some View {
        _ = tariffRev
        let r = Tariff.rates()
        return ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "What a kWh costs")
                TRow("Solar kWh", icon: "sun.max") { TValue(value: String(format: "%.2f", r.exportOff * 100), unit: "sen") }
                TRow("Night grid kWh", icon: "moon", last: true) { TValue(value: String(format: "%.2f", r.importOff * 100), unit: "sen") }
                TFootnote(text: "Worked out from your electricity settings (off-peak rates, AFA, SST, KWTBB), so change them there. The month's AFA is picked up by itself from Suruhanjaya Tenaga (st.gov.my/AFA) when you open the app; a rate you type is never replaced. Solar saves \(String(format: "%.2f", (r.importOff - r.exportOff) * 100)) sen per kWh against night charging.")
                    .padding(.top, 10)
                TCaption(text: "Solar share")
                TripSliderRow(title: "Share of charging from solar", icon: "sun.max", value: $share, range: 0...100, step: 5, unit: "%", last: true)
                TFootnote(text: "Solar is not free. Each exported kWh is netted against import at energy + capacity + network, so charging from solar gives that credit up. The share is kept for later, when solar and night cost will be blended from the real share of each charge.")
                    .padding(.top, 10)
            }
        }
        .teslaPage("Solar and night charging", black: true)
    }
}

/// Shared pieces of the vehicle settings pages (live-result card, grouped cards, rows).
struct TCostHero: View {
    let title: String
    let total: Double
    let leftLabel: String, leftValue: Double
    let rightLabel: String, rightValue: Double

    var body: some View {
        let sum = leftValue + rightValue
        let share = sum > 0 ? leftValue / sum : 1
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("RM" + String(format: "%.3f", total)).font(.app(size: 36, weight: .light)).foregroundStyle(.white)
                Text("/km").font(.app(size: 15)).foregroundStyle(TeslaDark.rowLabel)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(TSurface.selected)
                    Capsule().fill(.white).frame(width: g.size.width * share)
                }
            }
            .frame(height: 6)
            HStack {
                Text(leftLabel + " RM" + String(format: "%.3f", leftValue))
                Spacer()
                Text(rightLabel + " RM" + String(format: "%.3f", rightValue))
            }
            .font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 18).fill(TSurface.field))
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }
}

struct TCostCard<C: View>: View {
    @ViewBuilder let content: () -> C
    var body: some View {
        VStack(spacing: 0) { content() }
            .background(RoundedRectangle(cornerRadius: 16).fill(TSurface.field))
            .padding(.horizontal, 20)
    }
}

struct TCostDivider: View {
    var body: some View { Rectangle().fill(TSurface.line).frame(height: 0.5).padding(.leading, 54) }
}

struct TCostLine<T: View>: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> T
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18, weight: .light)).foregroundStyle(TSurface.icon).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.app(size: 15)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
                if let subtitle { Text(subtitle).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing().fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct TRoundButton: View {
    let name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(Circle().fill(TSurface.selected))
        }
        .buttonStyle(.plain)
    }
}

struct CostTeslaPage: View {
    @AppStorage(CostKeys.eff) private var eff = 90.0
    @AppStorage(CostKeys.tyrePrice) private var tyrePrice = 2600.0
    @AppStorage(CostKeys.tyreKm) private var tyreKm = 50000.0
    @AppStorage(CostKeys.alignPrice) private var alignPrice = 100.0
    @AppStorage(CostKeys.alignKm) private var alignKm = 10000.0
    @AppStorage(CostKeys.whDefault) private var whDefault = 140.0
    @FocusState private var focus: String?

    private var tyrePerKm: Double { tyreKm > 0 ? tyrePrice / tyreKm : 0 }
    private var alignPerKm: Double { alignKm > 0 ? alignPrice / alignKm : 0 }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCostHero(title: "Upkeep cost", total: tyrePerKm + alignPerKm, leftLabel: "Tyres", leftValue: tyrePerKm, rightLabel: "Alignment", rightValue: alignPerKm)
                TCaption(text: "Consumption")
                TCostCard {
                    TCostLine(icon: "gauge.with.dots.needle.50percent", title: "Consumption", subtitle: "At the battery") {
                        HStack(spacing: 4) {
                            TRoundButton(name: "minus") { whDefault = max(0, whDefault - 1) }
                            TValueField(value: $whDefault, unit: "Wh/km", focus: $focus, key: "w", width: 40)
                            TRoundButton(name: "plus") { whDefault += 1 }
                        }
                    }
                    TCostDivider()
                    TripSliderRow(title: "Charging efficiency", icon: "powerplug", value: $eff, range: 80...100, step: 1, unit: "%", last: false)
                        .padding(.horizontal, -4)
                }
                TCaption(text: "Tyres")
                TCostCard {
                    TCostLine(icon: "circle.dashed", title: "Price per set") { TValueField(value: $tyrePrice, unit: "RM", focus: $focus, key: "tp") }
                    TCostDivider()
                    TCostLine(icon: "road.lanes", title: "Lasts") { TValueField(value: $tyreKm, unit: "km", focus: $focus, key: "tk") }
                }
                TCaption(text: "Alignment")
                TCostCard {
                    TCostLine(icon: "wrench.adjustable", title: "Cost per visit") { TValueField(value: $alignPrice, unit: "RM", focus: $focus, key: "ap") }
                    TCostDivider()
                    TCostLine(icon: "road.lanes", title: "Every") { TValueField(value: $alignKm, unit: "km", focus: $focus, key: "ak") }
                }
                Spacer(minLength: 40)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Tesla Model 3", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }
}

struct CostMazdaPage: View {
    @AppStorage(CostKeys.mazdaService) private var service = 0.0
    @AppStorage(CostKeys.petrol) private var petrol = 1.99
    @AppStorage(CostKeys.kmLDefault) private var kmLDefault = 8.0
    @FocusState private var focus: String?

    private var fuelPerKm: Double { kmLDefault > 0 ? petrol / kmLDefault : 0 }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCostHero(title: "Running cost", total: fuelPerKm + service, leftLabel: "Petrol", leftValue: fuelPerKm, rightLabel: "Service", rightValue: service)
                TCaption(text: "Fuel")
                TCostCard {
                    TCostLine(icon: "fuelpump", title: "Petrol price") { TValueField(value: $petrol, unit: "RM/L", focus: $focus, key: "p") }
                    TCostDivider()
                    TCostLine(icon: "gauge.with.dots.needle.50percent", title: "Consumption", subtitle: "Default") {
                        HStack(spacing: 4) {
                            TRoundButton(name: "minus") { kmLDefault = max(0, kmLDefault - 0.5) }
                            TValueField(value: $kmLDefault, unit: "km/L", focus: $focus, key: "k", width: 40)
                            TRoundButton(name: "plus") { kmLDefault += 0.5 }
                        }
                    }
                }
                TCaption(text: "Service")
                TCostCard {
                    TCostLine(icon: "wrench.and.screwdriver", title: "Service cost", subtitle: service == 0 ? "Excluded from trips" : nil) { TValueField(value: $service, unit: "RM/km", focus: $focus, key: "sv") }
                }
                Spacer(minLength: 40)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Mazda CX-3", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }
}

struct CostSlidersPage: View {
    @AppStorage(CostKeys.distDefault) private var distDefault = 20.0
    @AppStorage(CostKeys.distMin) private var distMin = 1.0
    @AppStorage(CostKeys.distMax) private var distMax = 100.0
    @FocusState private var focus: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Distance ruler")
                TRow("Default", icon: "scope") { TValueField(value: $distDefault, unit: "km", focus: $focus, key: "dd") }
                TRow("Lowest", icon: "arrow.down.to.line") { TValueField(value: $distMin, unit: "km", focus: $focus, key: "dl") }
                TRow("Highest", icon: "arrow.up.to.line", last: true) { TValueField(value: $distMax, unit: "km", focus: $focus, key: "dh") }
                TFootnote(text: "The ruler on the Town page starts at the default and runs from the lowest to the highest distance, one km per tick. Tesla and Mazda consumption are set on their own pages.")
                    .padding(.top, 10)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Distance", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }
}

struct CostExplainerPage: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Tesla")
                TFootnote(text: "Wall kWh per km = (Wh/km ÷ charging efficiency) ÷ 1000. Trip cost = distance × wall kWh per km × rate + distance × upkeep per km.")
                TCaption(text: "Rates")
                TFootnote(text: "Solar kWh = energy + capacity + network (41.83 sen at the standard rates). Night grid kWh = that + AFA + SST × (that + AFA) + KWTBB × that (49.74 sen with AFA 3.61). Both come from your electricity settings. Solar saves only about 7.91 sen per kWh against night charging, because each exported kWh is netted at energy + capacity + network and AFA, SST and KWTBB are not offset by NEM.")
                TCaption(text: "Mazda")
                TFootnote(text: "Trip cost = distance ÷ km per litre × petrol price. Servicing is not included.")
                TCaption(text: "Worked example, 20 km at the defaults")
                TFootnote(text: "Tesla on solar RM2.54 (12.7 sen/km), Tesla at night RM2.79 (13.9 sen/km), Mazda RM4.98 (24.9 sen/km).")
            }
        }
        .teslaPage("How costs are worked out", black: true)
    }
}


/// One-line caption that stays still when it fits and scrolls right to left, looping, when it is too long.
/// The long text must never widen the page: it is measured in a background and drawn in a clipped overlay.
struct MarqueeText: View {
    let text: String
    @State private var textW: CGFloat = 0
    @State private var boxW: CGFloat = 0
    private let gap: CGFloat = 40
    private let speed: Double = 30   // points per second

    private var overflows: Bool { boxW > 0 && textW > boxW + 0.5 }
    private func label() -> some View {
        Text(text).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).lineLimit(1).fixedSize()
    }

    var body: some View {
        // Same height as one line, as wide as the space offered (never wider).
        Text(" ").font(.app(size: 12)).hidden()
            .frame(maxWidth: .infinity)
            .background(GeometryReader { g in
                Color.clear.onAppear { boxW = g.size.width }.onChange(of: g.size.width) { _, w in boxW = w }
            })
            .background(alignment: .leading) {
                label().hidden().fixedSize()
                    .background(GeometryReader { g in
                        Color.clear.onAppear { textW = g.size.width }.onChange(of: g.size.width) { _, w in textW = w }
                    })
                    .frame(width: 0, height: 0, alignment: .leading)
            }
            .overlay {
                if overflows {
                    TimelineView(.animation) { ctx in
                        let cycle = textW + gap
                        let t = ctx.date.timeIntervalSinceReferenceDate * speed
                        let x = -CGFloat(t.truncatingRemainder(dividingBy: Double(cycle)))
                        HStack(spacing: gap) { label(); label() }
                            .offset(x: x)
                            .frame(width: boxW, alignment: .leading)
                    }
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                                 .init(color: .black, location: 0.96), .init(color: .clear, location: 1)],
                                         startPoint: .leading, endPoint: .trailing))
                } else {
                    Text(text).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).lineLimit(1)
                }
            }
            .clipped()
            .id(text)
    }
}
