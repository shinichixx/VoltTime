import SwiftUI

/// Fourth page (swipe left from Simulation): Trip Calculator. How fast the Tesla can go on a trip and still
/// cost no more than the petrol car's fuel (the budget is spent on home recharge first, the rest on DC).
struct TripPage: View {
    @AppStorage("trip.mode") private var mode = 0            // 0 = trip budget, 1 = single rate
    @AppStorage("trip.distance") private var distance = "530"
    @AppStorage("trip.petrolPrice") private var petrolPrice = "1.99"
    @AppStorage("trip.petrolKmL") private var petrolKmL = "11"
    @AppStorage("trip.battery") private var battery = "79"
    @AppStorage("trip.homeRate") private var homeRate = "0.55"
    @AppStorage("trip.dcRate") private var dcRate = "0.99"
    @AppStorage("trip.homeEff") private var homeEff = "92"
    @AppStorage("trip.dcEff") private var dcEff = "92"
    @AppStorage("trip.endSoc") private var endSoc = "20"
    @AppStorage("trip.v1") private var v1 = "110"
    @AppStorage("trip.w1") private var w1 = "140"
    @AppStorage("trip.v2") private var v2 = "120"
    @AppStorage("trip.w2") private var w2 = "160"
    @AppStorage("trip.singleDC") private var singleDC = false
    @FocusState private var focus: String?

    private func n(_ s: String) -> Double? { parseNumber(s) }

    private var inputs: TripMath.Inputs {
        TripMath.Inputs(distanceKm: n(distance) ?? 0, petrolPrice: n(petrolPrice) ?? 0, petrolKmPerL: n(petrolKmL) ?? 0,
                        batteryKWh: n(battery) ?? 0, homeRate: n(homeRate) ?? 0, dcRate: n(dcRate) ?? 0,
                        homeEff: (n(homeEff) ?? 0) / 100, dcEff: (n(dcEff) ?? 0) / 100, endSoc: (n(endSoc) ?? -1) / 100,
                        v1: n(v1), w1: n(w1), v2: n(v2), w2: n(w2))
    }

    var body: some View {
        GeometryReader { geo in
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Text("Trip Calculator")
                    .font(.app(size: PageTitle.size, weight: .semibold))
                    .kerning(PageTitle.kerning)
                    .foregroundStyle(.white)
                    .frame(height: 32)
                    .padding(.top, PageTitle.top)
                Text("How fast you can go and still match petrol")
                    .font(.app(size: 15))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 54)
            }
            .padding(.bottom, 4)
            .padding(.leading, geo.size.width * 0.07 + PageTitle.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            TSegment(items: ["Trip budget", "Single rate"], selected: mode) { mode = $0 }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 4)

            ScrollView {
                VStack(spacing: 0) {
                    if mode == 0 { tripBody } else { singleBody }
                }
                .padding(.bottom, 90)
            }
            .scrollDismissesKeyboard(.interactively)
            .ignoresSafeArea(.container, edges: .bottom)
        }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
    }

    // MARK: Trip budget

    @ViewBuilder private var tripBody: some View {
        let r = TripMath.calculate(inputs)
        hero(r)

        TCaption(text: "Trip")
        field("Round trip", "arrow.left.arrow.right", $distance, "km", "dist")
        field("Arrive home with", "battery.25percent", $endSoc, "%", "soc", last: true)

        TCaption(text: "Petrol car")
        field("Petrol price", "fuelpump", $petrolPrice, "RM/L", "pp")
        field("Efficiency", "gauge", $petrolKmL, "km/L", "pe", last: true)

        TCaption(text: "Tesla and charging")
        field("Battery", "battery.100percent", $battery, "kWh", "bat")
        field("Home rate", "house", $homeRate, "RM/kWh", "hr")
        field("DC fast rate", "bolt", $dcRate, "RM/kWh", "dr")
        field("Home efficiency", "powerplug", $homeEff, "%", "he")
        field("DC efficiency", "bolt.batteryblock", $dcEff, "%", "de", last: true)

        TCaption(text: "Speed estimate (optional)")
        field("Speed 1", "speedometer", $v1, "km/h", "v1")
        field("Consumption 1", "chart.line.uptrend.xyaxis", $w1, "Wh/km", "w1")
        field("Speed 2", "speedometer", $v2, "km/h", "v2")
        field("Consumption 2", "chart.line.uptrend.xyaxis", $w2, "Wh/km", "w2", last: true)

        if let r {
            TCaption(text: "Numbers")
            TRow("Petrol budget") { TValue(value: String(format: "%.2f", r.budget), unit: "RM") }
            TRow("Home recharge") { TValue(value: String(format: "%.1f", r.homeKWh), unit: "kWh") }
            TRow("Home recharge cost") { TValue(value: String(format: "%.2f", r.homeCost), unit: "RM") }
            TRow("Left for DC") { TValue(value: String(format: "%.2f", max(0, r.dcBudget)), unit: "RM") }
            TRow("DC energy into battery") { TValue(value: String(format: "%.1f", r.dcKWh), unit: "kWh") }
            TRow("Total trip energy", last: true) { TValue(value: String(format: "%.1f", r.totalKWh), unit: "kWh") }
        }
        TFootnote(text: "Start at 100%, recharge to 100% at home afterwards. Home recharge is paid first; what is left of the petrol budget buys DC energy. Consumption is at the battery. The speed is a cruising speed from a curve through your two reference points (consumption = a + b × speed²) and ignores time at chargers.")
            .padding(.horizontal, 20)
            .padding(.top, 14)
    }

    @ViewBuilder private func hero(_ r: TripMath.Result?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("MAX CONSUMPTION").kerning(0.8)
                Spacer()
                Text("MAX SPEED").kerning(0.8)
            }
            .font(.app(size: 11, weight: .medium))
            .foregroundStyle(TeslaDark.rowLabel)
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 6)
            if let r {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(Int(r.maxWhPerKm.rounded()))").font(.app(size: 50, weight: .bold))
                    Text("Wh/km").font(.app(size: 17, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
                    Spacer()
                    if let v = r.maxSpeed {
                        Text("\(Int(v.rounded())) km/h").font(.app(size: 32, weight: .bold)).foregroundStyle(Theme.orange)
                            .minimumScaleFactor(0.6).lineLimit(1)
                    } else {
                        Text("—").font(.app(size: 32, weight: .bold)).foregroundStyle(TeslaDark.dim)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                if r.homeExceedsBudget {
                    Label("Home recharge alone (RM \(String(format: "%.2f", r.homeCost))) is more than the petrol budget (RM \(String(format: "%.2f", r.budget))). No DC charging fits; raise the arrival level or shorten the trip.",
                          systemImage: "exclamationmark.triangle")
                        .font(.app(size: 13)).foregroundStyle(Theme.rouge)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20).padding(.top, 6)
                } else {
                    Text(String(format: "%.1f kWh for the trip: %.1f from home, %.1f from DC", r.totalKWh, r.homeKWh, r.dcKWh))
                        .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                        .padding(.horizontal, 20)
                }
                if r.maxSpeed == nil {
                    Text("No speed estimate: the two reference points must be different speeds, with higher consumption at the higher speed, and the limit must be above the curve's base consumption.")
                        .font(.app(size: 11)).foregroundStyle(TeslaDark.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20).padding(.top, 4)
                }
            } else {
                Text("Fill in every number above (efficiencies and arrival level in %) to see the result.")
                    .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    .padding(.horizontal, 20)
            }
        }
    }

    // MARK: Single rate

    @ViewBuilder private var singleBody: some View {
        let rate = singleDC ? n(dcRate) : n(homeRate)
        let eff = (singleDC ? n(dcEff) : n(homeEff)).map { $0 / 100 }
        let w = TripMath.singleRateWhPerKm(petrolPrice: n(petrolPrice) ?? 0, petrolKmPerL: n(petrolKmL) ?? 0, rate: rate ?? 0, eff: eff ?? 0)
        VStack(alignment: .leading, spacing: 0) {
            Text("BREAK-EVEN CONSUMPTION").kerning(0.8)
                .font(.app(size: 11, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
                .padding(.top, 20).padding(.bottom, 6)
            if let w {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(Int(w.rounded()))").font(.app(size: 50, weight: .bold))
                    Text("Wh/km").font(.app(size: 17, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
                }
                .foregroundStyle(.white)
                Text(String(format: "Same cost per km as petrol at RM %.2f/kWh", rate ?? 0))
                    .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            } else {
                Text("Fill in the petrol price, efficiency, rate and charging efficiency.")
                    .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)

        TCaption(text: "Charging rate")
        TSegment(items: ["Home", "DC fast"], selected: singleDC ? 1 : 0) { singleDC = $0 == 1 }
            .padding(.horizontal, 20).padding(.bottom, 8)
        if singleDC {
            field("DC fast rate", "bolt", $dcRate, "RM/kWh", "dr")
            field("DC efficiency", "bolt.batteryblock", $dcEff, "%", "de", last: true)
        } else {
            field("Home rate", "house", $homeRate, "RM/kWh", "hr")
            field("Home efficiency", "powerplug", $homeEff, "%", "he", last: true)
        }
        TCaption(text: "Petrol car")
        field("Petrol price", "fuelpump", $petrolPrice, "RM/L", "pp")
        field("Efficiency", "gauge", $petrolKmL, "km/L", "pe", last: true)
        TFootnote(text: "Ignores trip distance: the consumption at which one km costs the same in the Tesla (at the rate above) as in the petrol car.")
            .padding(.horizontal, 20)
            .padding(.top, 14)
    }

    private func field(_ title: String, _ icon: String, _ text: Binding<String>, _ unit: String, _ key: String, last: Bool = false) -> some View {
        TRow(title, icon: icon, last: last) {
            TNumberField(text: text, unit: unit, focus: $focus, key: key)
        }
    }
}
