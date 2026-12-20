import SwiftUI

/// Fifth page (build 336): what a city trip costs in the Tesla against the Mazda CX-3.
/// Maths in `TripCostMath` (Core). All assumptions live in Settings; keys use the `trip.cost.` prefix (in backups).
enum CostKeys {
    static let energy = "trip.cost.energySen"       // sen/kWh, off-peak energy rate
    static let capacity = "trip.cost.capacitySen"
    static let network = "trip.cost.networkSen"
    static let afa = "trip.cost.afaSen"
    static let sst = "trip.cost.sstPct"             // % of (rate + AFA)
    static let kwtbb = "trip.cost.kwtbbPct"         // % of the rate
    static let source = "trip.cost.source"          // 0 = Solar, 1 = Night
    static let solarShare = "trip.cost.solarSharePct"
    static let eff = "trip.cost.effPct"
    static let tyrePrice = "trip.cost.tyrePrice"    // RM per set
    static let tyreKm = "trip.cost.tyreKm"
    static let alignPrice = "trip.cost.alignPrice"  // RM
    static let alignKm = "trip.cost.alignKm"
    static let petrol = "trip.cost.petrolPrice"     // RM/L
    static let whDefault = "trip.cost.whDefault", whMin = "trip.cost.whMin", whMax = "trip.cost.whMax"
    static let kmLDefault = "trip.cost.kmLDefault", kmLMin = "trip.cost.kmLMin", kmLMax = "trip.cost.kmLMax"
    static let distDefault = "trip.cost.distDefault", distMin = "trip.cost.distMin", distMax = "trip.cost.distMax"
}

struct TripCostPage: View {
    @AppStorage(CostKeys.energy) private var energy = 24.43
    @AppStorage(CostKeys.capacity) private var capacity = 4.55
    @AppStorage(CostKeys.network) private var network = 12.85
    @AppStorage(CostKeys.afa) private var afa = 3.61
    @AppStorage(CostKeys.sst) private var sst = 8.0
    @AppStorage(CostKeys.kwtbb) private var kwtbb = 1.6
    @AppStorage(CostKeys.source) private var source = 0
    @AppStorage(CostKeys.eff) private var eff = 90.0
    @AppStorage(CostKeys.tyrePrice) private var tyrePrice = 2600.0
    @AppStorage(CostKeys.tyreKm) private var tyreKm = 50000.0
    @AppStorage(CostKeys.alignPrice) private var alignPrice = 100.0
    @AppStorage(CostKeys.alignKm) private var alignKm = 10000.0
    @AppStorage(CostKeys.petrol) private var petrol = 1.99
    @AppStorage(CostKeys.whDefault) private var whDefault = 140.0
    @AppStorage(CostKeys.whMin) private var whMin = 100.0
    @AppStorage(CostKeys.whMax) private var whMax = 250.0
    @AppStorage(CostKeys.kmLDefault) private var kmLDefault = 8.0
    @AppStorage(CostKeys.kmLMin) private var kmLMin = 4.0
    @AppStorage(CostKeys.kmLMax) private var kmLMax = 16.0
    @AppStorage(CostKeys.distDefault) private var distDefault = 20.0
    @AppStorage(CostKeys.distMin) private var distMin = 1.0
    @AppStorage(CostKeys.distMax) private var distMax = 100.0
    @State private var wh = 140.0
    @State private var kmL = 8.0
    @State private var km = 20.0
    @State private var seeded = false

    private static let blue = Color(red: 0.243, green: 0.416, blue: 0.882)

    private var rates: TripCostMath.Rates {
        TripCostMath.Rates(energy: energy / 100, capacity: capacity / 100, network: network / 100,
                           afa: afa / 100, sst: sst / 100, kwtbb: kwtbb / 100)
    }
    private var upkeepPerKm: Double { (tyreKm > 0 ? tyrePrice / tyreKm : 0) + (alignKm > 0 ? alignPrice / alignKm : 0) }
    private var rate: Double { source == 0 ? rates.solar : rates.grid }
    private var tesla: (total: Double, kWh: Double, electricity: Double, upkeep: Double) {
        TripCostMath.tesla(km: km, whPerKm: wh, eff: eff / 100, rate: rate, upkeepPerKm: upkeepPerKm)
    }
    private var mazda: (total: Double, litres: Double) { TripCostMath.mazda(km: km, kmPerL: kmL, price: petrol) }

    private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), max(lo, hi)) }
    private func rm(_ v: Double) -> String { "RM" + v.formatted(.number.locale(Num.en).precision(.fractionLength(2))) }
    private func sen(_ total: Double) -> String { km > 0 ? String(format: "%.1f sen/km", total / km * 100) : "–" }

    var body: some View {
        GeometryReader { geo in
        VStack(spacing: 0) {
            // Title and subtitle exactly as Charge Calculator / Trip Calculator (PageTitle; subtitle at 54 pt).
            ZStack(alignment: .topLeading) {
                Text("Trip cost")
                    .font(.app(size: PageTitle.size, weight: .semibold))
                    .kerning(PageTitle.kerning)
                    .foregroundStyle(.white)
                    .frame(height: 32)
                    .padding(.top, PageTitle.top)
                Text("Tesla against the Mazda, per trip")
                    .font(.app(size: 15))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 54)
            }
            .padding(.bottom, 4)
            .padding(.leading, geo.size.width * 0.07 + PageTitle.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                NavigationLink { TripCostSettingsPage() } label: {
                    Image(systemName: "gearshape").font(.system(size: 19, weight: .light))
                        .foregroundStyle(TSurface.icon)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 14).padding(.top, PageTitle.top - 4)
            }

            ScrollView {
                VStack(spacing: 0) {
                    TripCostSlider(title: "Tesla consumption", icon: "bolt.car", value: $wh, range: whMin...max(whMin + 1, whMax), step: 1, unit: "Wh/km")
                    TripCostSlider(title: "Mazda consumption", icon: "fuelpump", value: $kmL, range: kmLMin...max(kmLMin + 1, kmLMax), step: 0.5, unit: "km/L")
                    TripCostSlider(title: "Distance", icon: "road.lanes", value: $km, range: distMin...max(distMin + 1, distMax), step: 1, unit: "km", last: true)
                    TFootnote(text: "Tesla consumption is measured at the battery.").padding(.top, 6)

                    let cheaperTesla = tesla.total <= mazda.total
                    let saving = abs(mazda.total - tesla.total)
                    teslaBox(win: cheaperTesla, saving: saving)
                    mazdaBox(win: !cheaperTesla, saving: saving)
                    TFootnote(text: source == 0
                              ? "Solar is not free: each exported kWh is netted at \(sen(rates.solar, 2)), so charging from solar gives that credit up."
                              : "Night grid kWh also pays AFA, SST and KWTBB, which NEM does not offset.")
                        .padding(.top, 14)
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
        }
        }
        .onAppear { if !seeded { seeded = true; reseed() } }
        .onChange(of: whDefault) { _, _ in reseed() }
        .onChange(of: kmLDefault) { _, _ in reseed() }
        .onChange(of: distDefault) { _, _ in reseed() }
    }

    private func reseed() {
        wh = clamp(whDefault, whMin, whMax); kmL = clamp(kmLDefault, kmLMin, kmLMax); km = clamp(distDefault, distMin, distMax)
    }
    private func sen(_ rate: Double, _ d: Int) -> String { String(format: "%.\(d)f sen/kWh", rate * 100) }

    // MARK: Boxes

    private func box<C: View>(win: Bool, strip: String?, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) {
            content().padding(16)
            if let strip {
                Text(strip).font(.app(size: 13, weight: .medium)).foregroundStyle(TSurface.green)
                    .frame(maxWidth: .infinity).padding(.vertical, 9)
                    .background(TSurface.green.opacity(0.14))
            }
        }
        .background(RoundedRectangle(cornerRadius: 14).fill(TeslaDark.card))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(win ? TSurface.green : TSurface.line, lineWidth: win ? 1.5 : 0.5))
        .padding(.horizontal, 20).padding(.top, 18)
    }

    private func headline(_ name: String, _ total: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            HStack(alignment: .firstTextBaseline) {
                Text(rm(total)).font(.app(size: 34, weight: .light)).foregroundStyle(.white)
                Spacer()
                Text(sen(total)).font(.app(size: 14)).foregroundStyle(TeslaDark.labelGrey)
            }
        }
    }

    private func line(_ l: String, _ v: String) -> some View {
        HStack {
            Text(l).foregroundStyle(TeslaDark.rowLabel)
            Spacer()
            Text(v).foregroundStyle(TeslaDark.labelGrey)
        }
        .font(.app(size: 13))
    }

    private func teslaBox(win: Bool, saving: Double) -> some View {
        box(win: win, strip: win ? "Tesla saves \(rm(saving))" : nil) {
            VStack(alignment: .leading, spacing: 12) {
                headline("Tesla Model 3", tesla.total)
                TSegment(items: ["Solar", "Night"], selected: source) { source = $0 }
                VStack(spacing: 6) {
                    line("Energy used", String(format: "%.2f kWh", tesla.kWh))
                    line("Electricity", rm(tesla.electricity))
                    line("Upkeep (tyres, alignment)", rm(tesla.upkeep))
                }
            }
        }
    }

    private func mazdaBox(win: Bool, saving: Double) -> some View {
        box(win: win, strip: win ? "Mazda saves \(rm(saving))" : nil) {
            VStack(alignment: .leading, spacing: 12) {
                headline("Mazda CX-3", mazda.total)
                VStack(spacing: 6) {
                    line("Petrol used", String(format: "%.2f L", mazda.litres))
                    line("Price per litre", rm(petrol))
                    line("Servicing", "Excluded")
                }
            }
        }
    }
}

/// Slider row: title, value on the right, range under the slider.
struct TripCostSlider: View {
    let title: String
    let icon: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    var last = false

    var body: some View {
        TripSliderRow(title: title, icon: icon, value: $value, range: range, step: step, unit: unit, last: last)
    }
}

// MARK: - Settings

struct TripCostSettingsPage: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Energy")
                row("Electricity tariff", icon: "bolt", "rates, SST, KWTBB") { CostTariffPage() }
                row("Solar and night charging", icon: "sun.max", "default source", last: true) { CostSourcePage() }
                TCaption(text: "Vehicles")
                row("Tesla Model 3", icon: "bolt.car", "efficiency, tyres, alignment") { CostTeslaPage() }
                row("Mazda CX-3", icon: "fuelpump", "petrol price", last: true) { CostMazdaPage() }
                TCaption(text: "Calculator")
                row("Sliders", icon: "slider.horizontal.3", "defaults and ranges") { CostSlidersPage() }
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

struct CostTariffPage: View {
    @AppStorage(CostKeys.energy) private var energy = 24.43
    @AppStorage(CostKeys.capacity) private var capacity = 4.55
    @AppStorage(CostKeys.network) private var network = 12.85
    @AppStorage(CostKeys.afa) private var afa = 3.61
    @AppStorage(CostKeys.sst) private var sst = 8.0
    @AppStorage(CostKeys.kwtbb) private var kwtbb = 1.6
    @FocusState private var focus: String?

    private var rates: TripCostMath.Rates {
        TripCostMath.Rates(energy: energy / 100, capacity: capacity / 100, network: network / 100, afa: afa / 100, sst: sst / 100, kwtbb: kwtbb / 100)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Rates (TNB time of use)")
                TRow("Energy (off-peak)", icon: "bolt") { TValueField(value: $energy, unit: "sen/kWh", focus: $focus, key: "e") }
                TRow("Capacity", icon: "gauge.with.dots.needle.33percent") { TValueField(value: $capacity, unit: "sen/kWh", focus: $focus, key: "c") }
                TRow("Network", icon: "point.3.connected.trianglepath.dotted") { TValueField(value: $network, unit: "sen/kWh", focus: $focus, key: "n") }
                TRow("AFA", icon: "arrow.up.arrow.down") { TValueField(value: $afa, unit: "sen/kWh", focus: $focus, key: "a") }
                TRow("SST", icon: "percent") { TValueField(value: $sst, unit: "%", focus: $focus, key: "s") }
                TRow("KWTBB", icon: "percent", last: true) { TValueField(value: $kwtbb, unit: "%", focus: $focus, key: "k") }
                TFootnote(text: "AFA is set monthly by TNB. SST applies to rate + AFA, KWTBB to the rate. The energy rate is the off-peak one (24.43 sen); the peak rate is 28.52 sen, weekdays 2 pm to 10 pm.")
                    .padding(.top, 10)
                TCaption(text: "Worked out")
                TRow("Solar kWh", icon: "sun.max") { TValue(value: String(format: "%.2f", rates.solar * 100), unit: "sen") }
                TRow("Night grid kWh", icon: "moon", last: true) { TValue(value: String(format: "%.2f", rates.grid * 100), unit: "sen") }
                TFootnote(text: "Assumes monthly import between 800 and 1,500 kWh (SST, AFA and the RM10 retail charge apply above 800 kWh; above 1,500 kWh the energy rate goes up 10 sen) and monthly export below import.")
                    .padding(.top, 10)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Electricity tariff", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }
}

struct CostSourcePage: View {
    @AppStorage(CostKeys.source) private var source = 0
    @AppStorage(CostKeys.solarShare) private var share = 100.0

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Charging source")
                TSegment(items: ["Solar", "Night"], selected: source) { source = $0 }.padding(.horizontal, 20).padding(.top, 4)
                TCaption(text: "Solar share")
                TripSliderRow(title: "Share of charging from solar", icon: "sun.max", value: $share, range: 0...100, step: 5, unit: "%", last: true)
                TFootnote(text: "Solar is not free. Each exported kWh is netted against import at energy + capacity + network, so charging from solar gives that credit up. A solar kWh costs 41.83 sen; a night kWh costs 49.74 sen. The share is kept for later, when solar and night cost will be blended from the real share of each charge.")
                    .padding(.top, 10)
            }
        }
        .teslaPage("Solar and night charging", black: true)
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

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Consumption")
                TRow("Default", icon: "gauge.with.dots.needle.50percent") { TValueField(value: $whDefault, unit: "Wh/km", focus: $focus, key: "w") }
                TripSliderRow(title: "Charging efficiency", icon: "powerplug", value: $eff, range: 80...100, step: 1, unit: "%", last: true)
                TCaption(text: "Upkeep")
                TRow("Tyres, per set", icon: "circle.dashed") { TValueField(value: $tyrePrice, unit: "RM", focus: $focus, key: "tp") }
                TRow("Tyres last", icon: "road.lanes") { TValueField(value: $tyreKm, unit: "km", focus: $focus, key: "tk") }
                TRow("Alignment etc.", icon: "wrench.adjustable") { TValueField(value: $alignPrice, unit: "RM", focus: $focus, key: "ap") }
                TRow("Alignment every", icon: "road.lanes", last: true) { TValueField(value: $alignKm, unit: "km", focus: $focus, key: "ak") }
                TFootnote(text: "Upkeep per km = tyres ÷ km + alignment ÷ km. Defaults: RM2,600 per 50,000 km and RM100 per 10,000 km, RM0.062/km. Charging efficiency turns battery Wh/km into wall kWh.")
                    .padding(.top, 10)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Tesla Model 3", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }
}

struct CostMazdaPage: View {
    @AppStorage(CostKeys.petrol) private var petrol = 1.99
    @AppStorage(CostKeys.kmLDefault) private var kmLDefault = 8.0
    @FocusState private var focus: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Mazda CX-3")
                TRow("Petrol price", icon: "fuelpump") { TValueField(value: $petrol, unit: "RM/L", focus: $focus, key: "p") }
                TRow("Default consumption", icon: "gauge.with.dots.needle.50percent") { TValueField(value: $kmLDefault, unit: "km/L", focus: $focus, key: "k") }
                TRow("Servicing", icon: "wrench.and.screwdriver", last: true) { TValue(value: "Excluded") }
                TFootnote(text: "RM1.99/L is the BUDI95 price; unsubsidised petrol is about RM3.40/L. Servicing is left out because it is paid for separately.")
                    .padding(.top, 10)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Mazda CX-3", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }
}

struct CostSlidersPage: View {
    @AppStorage(CostKeys.whDefault) private var whDefault = 140.0
    @AppStorage(CostKeys.whMin) private var whMin = 100.0
    @AppStorage(CostKeys.whMax) private var whMax = 250.0
    @AppStorage(CostKeys.kmLDefault) private var kmLDefault = 8.0
    @AppStorage(CostKeys.kmLMin) private var kmLMin = 4.0
    @AppStorage(CostKeys.kmLMax) private var kmLMax = 16.0
    @AppStorage(CostKeys.distDefault) private var distDefault = 20.0
    @AppStorage(CostKeys.distMin) private var distMin = 1.0
    @AppStorage(CostKeys.distMax) private var distMax = 100.0
    @FocusState private var focus: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                group("Tesla consumption", "Wh/km", $whDefault, $whMin, $whMax, "w")
                group("Mazda consumption", "km/L", $kmLDefault, $kmLMin, $kmLMax, "m")
                group("Distance", "km", $distDefault, $distMin, $distMax, "d")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Sliders", black: true)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
    }

    @ViewBuilder
    private func group(_ title: String, _ unit: String, _ def: Binding<Double>, _ lo: Binding<Double>, _ hi: Binding<Double>, _ k: String) -> some View {
        TCaption(text: title)
        TRow("Default", icon: "scope") { TValueField(value: def, unit: unit, focus: $focus, key: k + "d") }
        TRow("Lowest", icon: "arrow.down.to.line") { TValueField(value: lo, unit: unit, focus: $focus, key: k + "l") }
        TRow("Highest", icon: "arrow.up.to.line", last: true) { TValueField(value: hi, unit: unit, focus: $focus, key: k + "h") }
    }
}

struct CostExplainerPage: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Tesla")
                TFootnote(text: "Wall kWh per km = (Wh/km ÷ charging efficiency) ÷ 1000. Trip cost = distance × wall kWh per km × rate + distance × upkeep per km.")
                TCaption(text: "Rates")
                TFootnote(text: "Solar kWh = energy + capacity + network (41.83 sen). Night grid kWh = that + AFA + SST × (that + AFA) + KWTBB × that (49.74 sen). Solar saves only 7.91 sen per kWh against night charging, because each exported kWh is netted at energy + capacity + network and AFA, SST and KWTBB are not offset by NEM.")
                TCaption(text: "Mazda")
                TFootnote(text: "Trip cost = distance ÷ km per litre × petrol price. Servicing is not included.")
                TCaption(text: "Worked example, 20 km at the defaults")
                TFootnote(text: "Tesla on solar RM2.54 (12.7 sen/km), Tesla at night RM2.79 (13.9 sen/km), Mazda RM4.98 (24.9 sen/km).")
            }
        }
        .teslaPage("How costs are worked out", black: true)
    }
}
