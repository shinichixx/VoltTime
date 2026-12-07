import SwiftUI
import MapKit

/// The top bar of a vehicle page. Climate has none: its car fills the top, with its own back button.
private struct CarDetailBar: ViewModifier {
    let title: String
    let detail: CarDetail
    let model: CarModel
    @ViewBuilder func body(content: Content) -> some View {
        if detail == .climate || detail == .location {
            content.background(TSurface.page.ignoresSafeArea())
                .navigationTitle(title)
                .toolbar(.hidden, for: .navigationBar)
        } else {
            content.teslaPage(title, black: true, trailing: detail == .controls ? AnyView(ControlsTopButtons(model: model)) : detail == .security ? AnyView(SecuredBadge(model: model)) : nil, tesla: true,
                              car: detail == .controls || detail == .tyres || detail == .security)
        }
    }
}

enum CarDetail: String, Hashable { case controls, climate, tyres, battery, security, location, odometer }

struct CarDetailPage: View {
    @ObservedObject var model: CarModel
    let detail: CarDetail
    let myHome: MyHomeModel
    @ObservedObject private var history = BatteryHistory.shared
    @State private var healthRange = 2
    @State private var cellRange = 2
    @State private var editCell = false
    @Environment(\.scenePhase) private var phase
    private var c: CarSnapshot { model.car }

    var body: some View {
        Group {
            switch detail {
            case .controls: ControlsPage(model: model, myHome: myHome)
            case .climate: ClimateControlsPage(model: model)
            case .tyres: TyresPage(model: model)
            case .security: CarSecurityPage(model: model)
            case .location: CarLocationPage(model: model)
            default:
                ScrollView {
                    VStack(spacing: 0) {
                        switch detail {
                        case .battery: battery
                        default: odometer
                        }
                        Spacer(minLength: 40)
                    }
                    .frame(maxWidth: .infinity)
                }
                .fadeUnderBar()
                // Battery: its three switches stay put at the bottom (as on Controls).
                .safeAreaInset(edge: .bottom, spacing: 0) { if detail == .battery { batteryButtons } }
            }
        }
        .modifier(CarDetailBar(title: title, detail: detail, model: model))
        .modifier(CarConfirm(model: model))
        .task(id: phase) {
            guard phase == .active else { return }
            await model.keepPolling(detail)   // one shared Tessie loop; Battery / Location add their extra reads
        }
        .onAppear { if detail == .battery { S3XYLink.shared.batteryPageOpen = true } }
        .onDisappear { if detail == .battery { S3XYLink.shared.batteryPageOpen = false } }
    }

    private var title: String {
        switch detail {
        case .controls: return "Controls"
        case .climate: return "Climate"
        case .tyres: return "Tyres"
        case .battery: return "Battery"
        case .security: return "Security"
        case .location: return "Location"
        case .odometer: return "Odometer"
        }
    }

    private var battery: some View {
        let h = model.health
        let K = TeslaApp.self
        let soc = c.soc ?? 0
        let limit = c.limit ?? 80
        return VStack(alignment: .leading, spacing: 0) {
            // Charge now and the limit, with a bar marked at the limit
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .lastTextBaseline) {
                    Text("\(Int(soc))%").font(.app(size: 56, weight: .light)).foregroundStyle(K.title)
                    Spacer()
                    Text("Limit \(Int(limit))%").font(.app(size: 12, weight: .medium)).foregroundStyle(K.grey)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(K.track)
                        Capsule().fill(K.sliderGreen).frame(width: g.size.width * soc / 100)
                        Rectangle().fill(K.title).frame(width: 2, height: 18).offset(x: g.size.width * limit / 100 - 1)
                    }
                }
                .frame(height: 10)
                .padding(.top, 8)
                Text(batteryStatus).font(.app(size: 12, weight: .medium)).foregroundStyle(K.grey).padding(.top, 12)
            }
            .padding(.horizontal, 21)
            .padding(.top, 18)

            caption("Status")
            liveRow("road.lanes", "Range Left", c.rangeKm.map { "\(Int($0.rounded())) km" })
            liveRow("minus.plus.batteryblock", "Energy Left", c.energyLeftKWh.map { String(format: "%.1f kWh", $0) })
            liveRow("bolt", "Voltage", c.packVoltage.map { "\(Int($0.rounded())) V" })
            liveRow("thermometer.medium", "Pack Temperature", c.packTempC.map { "\(Int($0.rounded())) °C" })

            rule
            caption("Health", top: 19)
            HStack(alignment: .lastTextBaseline) {
                Text(h.healthPercent.map { String(format: "%.1f%%", $0) } ?? "–").font(.app(size: 44, weight: .light)).foregroundStyle(K.title)
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if let now = h.capacityKWh, let new = h.originalCapacityKWh {
                        Text(String(format: "%.1f of %.1f kWh", now, new)).font(.app(size: 15, weight: .semibold)).foregroundStyle(K.title)
                        Text(String(format: "%.1f%% lost", max(0, (1 - now / new) * 100))).font(.app(size: 12, weight: .medium)).foregroundStyle(K.grey)
                    }
                }
            }
            .padding(.horizontal, 21)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(K.track)
                    Capsule().fill(K.sliderGreen).frame(width: g.size.width * min(1, (h.healthPercent ?? 0) / 100))
                }
            }
            .frame(height: 8)
            .padding(.horizontal, 21)
            .padding(.top, 10)
            .padding(.bottom, 12)
            liveRow("road.lanes", "Max Range at 100%", h.maxRangeKm.map { "\(Int($0.rounded())) km" })
            liveRow("arrow.clockwise", "Cycles", h.cycles(lifetimeKWh: c.lifetimeKWh).map { "\(Int($0.rounded()))" })
            healthGraph

            cellBalance
        }
        .padding(.bottom, 24)
    }

    /// Icon, name, value on the right: spaced as the rows of the Tesla app (50 pt, icon at 39, text from 69).
    private func liveRow(_ icon: String, _ k: String, _ v: String?) -> some View {
        HStack(spacing: 0) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(TeslaApp.grey).frame(width: 26)
            Text(k).font(.app(size: 15, weight: .semibold)).foregroundStyle(TeslaApp.title).padding(.leading, 17)
            Spacer(minLength: 8)
            Text(v ?? "–").font(.app(size: 15, weight: .medium)).foregroundStyle(TeslaApp.grey)
        }
        .frame(height: 50)
        .padding(.leading, 26).padding(.trailing, 24)
        .accessibilityElement(children: .combine)
    }

    /// Precondition, Low Power and Accessory: grey, glowing orange while on.
    /// Tesla doesn't share Low Power Mode, so: "Unknown", or what Teslar last set ("Off · set 09:30") for 3 hours.
    private var batteryButtons: some View {
        let known = model.lowPowerKnown
        let sub = known.map { ($0 ? "On" : "Off") + " · set " + (model.lowPowerNote?.at.formatted(date: .omitted, time: .shortened) ?? "") } ?? "Unknown"
        let low = known == true
        let acc = c.accessoryPower
        // Preheating shows until the pack reaches 40 °C. Display only: nothing is sent to the vehicle.
        let heating = c.preconditioning && (c.packTempC ?? 0) < 40
        return HStack(alignment: .top, spacing: 0) {
            batteryButton("Precondition", glow: heating ? CarColors.orange : nil, busy: model.busy == .precondition,
                          action: { model.confirming = .precondition }) { col in
                PreconditionGlyph(on: false, size: 26, color: col)
            }
            batteryButton("Low Power", sub: sub, glow: low ? TSurface.green : nil, busy: model.busy == .lowPower,
                          action: { model.choosingLowPower = true }) { _ in
                Image(systemName: low ? "leaf.fill" : "leaf").font(.system(size: 23))
            }
            // Keep accessory power: green while off, orange while on.
            batteryButton("Accessory", sub: acc.map { $0 ? "On" : "Off" } ?? "Unknown",
                          glow: acc.map { $0 ? CarColors.orange : TSurface.green }, busy: model.busy == .accessoryPower,
                          action: { Task { await model.run(.accessoryPower) } }) { col in
                ControlIcon(control: .accessoryPower, car: c, size: 23, color: col, weight: .regular)
            }
        }
        .padding(.top, 8).padding(.bottom, 8)
        .background(TSurface.page.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            // Same fade as above the Climate sheet.
            LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .top, endPoint: .bottom)
                .frame(height: 100.0 / 3).offset(y: -100.0 / 3).allowsHitTesting(false)
        }
    }

    private func batteryButton<Icon: View>(_ title: String, sub: String? = nil, glow: Color?, busy: Bool,
                                           action: @escaping () -> Void, @ViewBuilder icon: (Color) -> Icon) -> some View {
        let col = glow ?? Color(white: 0.55)
        return Button(action: action) {
            VStack(spacing: 8) {
                Group {
                    if busy { ProgressView().tint(.white) }
                    else {
                        icon(col).foregroundStyle(col)
                            .modifier(OrangeGlow(on: glow != nil, color: glow ?? CarColors.orange))
                    }
                }
                .frame(height: 32)
                VStack(spacing: 2) {
                    Text(title).font(.app(size: 10.7, weight: .semibold))
                    if let sub { Text(sub).font(.app(size: 10, weight: .medium)) }
                }
                .foregroundStyle(col)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 72, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy != nil)
    }

    private var batteryStatus: String {
        if c.charging, let m = c.minutesToLimit, m > 0 {
            let mm = Int(m.rounded())
            let f = SharedFormat.date("HH:mm", locale: "en_GB")
            return "Charging · " + (mm >= 60 ? "\(mm / 60)h \(mm % 60)m" : "\(mm)m") + " to limit (" + f.string(from: (c.updated ?? Date()).addingTimeInterval(m * 60)) + ")"
        }
        if c.chargingState == "Complete" { return "Charge complete" }
        return c.cableConnected ? "Plugged in · not charging" : "Not plugged in"
    }

    /// Edge-to-edge line between sections.
    private var rule: some View {
        Rectangle().fill(Color(red: 52 / 255, green: 53 / 255, blue: 56 / 255)).frame(height: 1).padding(.top, 14)
    }

    private func caption(_ t: String, top: CGFloat = 34) -> some View {
        Text(t.uppercased()).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(TeslaApp.grey)
            .padding(.top, top).padding(.bottom, 14).padding(.leading, 21)
    }

    // MARK: Battery history (build 47)

    private static let blue = Color(red: 90 / 255, green: 200 / 255, blue: 250 / 255)

    private var healthGraph: some View {
        let opts: [(String, Int?)] = [("6M", 183), ("1Y", 365), ("All", nil)]
        let cut = RangePicker.cutoff(opts[healthRange].1)
        let pts = history.health.filter { cut == nil || $0.date >= cut! }.map { HistoryGraph.Point(date: $0.date, value: $0.percent) }
        let vals = pts.map(\.value)
        let low = min(vals.min() ?? 99, 99.2) - 0.2, high = max(vals.max() ?? 100, 100)
        let step = [0.25, 0.5, 1, 2, 5, 10, 20].first { (high - low) / $0 <= 4.5 } ?? 25
        let lo = (low / step).rounded(.down) * step, hi = (high / step - 0.001).rounded(.up) * step
        return VStack(alignment: .leading, spacing: 0) {
            if pts.count >= 2 {
                HistoryGraph(points: pts, lo: lo, hi: hi, step: step, color: Self.blue,
                             startLabel: pts.first.map { Self.day.string(from: $0.date) } ?? "", endLabel: "Today",
                             format: { String(format: "%.1f%%", $0) },
                             scaleLabel: { v, top in String(format: "%g", v) + (top ? "%" : "") })
                    .frame(height: 140)
                    .overlay(alignment: .topLeading) { RangePicker(options: opts, selected: $healthRange) }
            } else {
                RangePicker(options: opts, selected: $healthRange)
                Text("Fills in day by day: one reading a day from Tessie.")
                    .font(.app(size: 12)).foregroundStyle(TeslaApp.grey).frame(height: 40).padding(.horizontal, 21)
            }
        }
        .padding(.top, 16)
    }

    private static let day: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM yyyy"; return f }()
    private static let shortDay: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM"; return f }()
    private static let stamp: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM, HH:mm"; return f }()

    private var cellBalance: some View {
        let K = TeslaApp.self
        let opts: [(String, Int?)] = [("6M", 183), ("1Y", 365), ("All", nil)]
        let cut = RangePicker.cutoff(opts[cellRange].1)
        let hist = history.parked.filter { cut == nil || $0.date >= cut! }
        let pts = hist.map { HistoryGraph.Point(date: $0.date, value: $0.mv) }
        let last = history.latestParked
        let live = S3XYLink.shared
        let top = max(20, pts.map(\.value).max() ?? 0)
        let step: Double = [5.0, 10, 20, 25, 50, 100].first { top / $0 <= 4 } ?? 200
        let hi = (top / step).rounded(.up) * step
        return VStack(alignment: .leading, spacing: 0) {
            rule
            HStack(alignment: .lastTextBaseline) {
                caption("Cell balance", top: 19)
                Text("S3XY Commander").font(.app(size: 11, weight: .medium)).foregroundStyle(K.grey)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .padding(.bottom, 12)
                Spacer()
                Button { editCell = true } label: {
                    Text("Edit").font(.app(size: 13, weight: .semibold)).foregroundStyle(TyreRanges.blue)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit Cell balance")
                .padding(.trailing, 21).padding(.bottom, 4)
            }
            .sheet(isPresented: $editCell) {
                NavigationStack { CellEditPage() }
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(.dark)
            }
            VStack(alignment: .leading, spacing: 0) {
                if let r = last {
                    let st = CellStatus(r)
                    HStack(alignment: .center) {
                        HStack(alignment: .lastTextBaseline, spacing: 8) {
                            Text("\(Int(r.mv.rounded()))").font(.app(size: 48, weight: .light)).foregroundStyle(K.title)
                            Text("mV apart").font(.app(size: 13, weight: .medium)).foregroundStyle(K.grey)
                        }
                        Spacer()
                        Circle().fill(st.color).frame(width: 7, height: 7)
                        Text(st == .notJudged ? "Below 20% · not judged" : st.word)
                            .font(.app(size: st == .notJudged ? 12 : 15, weight: .semibold))
                            .foregroundStyle(st == .notJudged ? K.grey : K.title)
                    }
                    Group {
                        Text("Parked · " + Self.stamp.string(from: r.date))
                        Text((r.soc.map { "SoC \(Int($0.rounded()))% · " } ?? "")
                             + (r.isManual ? "Manual" : String(format: "Highest %.3f V · Lowest %.3f V", r.maxV, r.minV)))
                    }
                    .font(.app(size: 12.5, weight: .medium)).foregroundStyle(K.grey)
                    .lineLimit(1).minimumScaleFactor(0.8).padding(.bottom, 3)
                    cellBar(r.mv, dim: st == .notJudged)
                } else {
                    Text(live.state == .receiving ? "Reading the cells…" : "No reading yet")
                        .font(.app(size: 15, weight: .semibold)).foregroundStyle(K.title)
                    Text("In the vehicle, join the S3XY_OBD Wi-Fi and open Teslar. Menu › Connection › S3XY Commander shows how.")
                        .font(.app(size: 12)).foregroundStyle(K.grey).padding(.top, 4).padding(.bottom, 6)
                }
                if let road = history.road {
                    Text("\(Int(road.mv.rounded())) mV max").font(.app(size: 15, weight: .semibold)).foregroundStyle(K.title)
                        .padding(.top, 18)
                    Text("Driving · " + Self.stamp.string(from: road.date))
                        .font(.app(size: 12.5, weight: .medium)).foregroundStyle(K.grey).padding(.top, 3)
                }
            }
            .padding(.leading, 21).padding(.trailing, 24)
            if !history.parked.isEmpty {
                if pts.count >= 2 {
                    HistoryGraph(points: pts, lo: 0, hi: hi, step: step, color: TSurface.green,
                                 startLabel: pts.first.map { $0.date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB"))) } ?? "",
                                 endLabel: pts.last.map { Self.shortDay.string(from: $0.date) } ?? "",
                                 format: { "\(Int($0.rounded())) mV" },
                                 scaleLabel: { v, top in String(format: "%g", v) + (top ? " mV" : "") },
                                 marks: [(10, Color(red: 30 / 255, green: 120 / 255, blue: 60 / 255)),
                                         (20, Color(red: 240 / 255, green: 200 / 255, blue: 40 / 255))])
                        .frame(height: 140)
                        .overlay(alignment: .topLeading) { RangePicker(options: opts, selected: $cellRange) }
                        .padding(.top, 24)
                } else {
                    RangePicker(options: opts, selected: $cellRange).padding(.top, 18)
                    Text("The trend shows from the second day.").font(.app(size: 12)).foregroundStyle(K.grey).frame(height: 36)
                        .padding(.horizontal, 21)
                }
            }
        }
    }

    /// 0–60 mV: green under 10, darker green to 20, amber to 50, red beyond; white dot at the reading.
    private func cellBar(_ mv: Double, dim: Bool) -> some View {
        VStack(spacing: 6) {
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        Rectangle().fill(TSurface.green).frame(width: w * 10 / 60)
                        Rectangle().fill(Color(red: 40 / 255, green: 150 / 255, blue: 70 / 255)).frame(width: w * 10 / 60)
                        Rectangle().fill(CarColors.amber).frame(width: w * 30 / 60)
                        Rectangle().fill(CarColors.red)
                    }
                    .opacity(dim ? 0.3 : 0.6)
                    .frame(height: 6)
                    Circle().fill(.white).frame(width: 10, height: 10).offset(x: w * min(mv, 60) / 60 - 5)
                }
                .frame(height: 10)
            }
            .frame(height: 10)
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    ForEach([0, 10, 20, 50], id: \.self) { v in
                        Text("\(v)").offset(x: v == 0 ? 0 : w * Double(v) / 60 - 6)
                    }
                    Text("mV").frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .font(.app(size: 10)).foregroundStyle(TeslaApp.grey)
            .frame(height: 12)
        }
        .padding(.top, 12).padding(.bottom, 10)
    }

    private var odometer: some View {
        TStats(items: [TStat(value: c.odometerKm.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "–", unit: "km", caption: "Odometer")])
            .padding(.top, 40)
    }

    private func f(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "–" }
}
