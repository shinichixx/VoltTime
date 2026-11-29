import SwiftUI

// Controls (car seen from above), Climate, and Tyres.
// Every control shows what the car is doing now and sends the change through Tessie.

// MARK: - Controls

/// The Tesla app's Controls page: the car from above, filling the screen, with what you can open around it.
/// Everything is placed in points on a 393 × 852 screen and scaled to the phone.
struct ControlsPage: View {
    @ObservedObject var model: CarModel
    @ObservedObject var myHome: MyHomeModel
    @Environment(\.scenePhase) private var phase
    @State private var askUnlock = false
    private var c: CarSnapshot { model.car }

    /// The cable on controls_plugged.png, from the screen edge to the handle (fractions of the picture).
    private static let cable: [CGPoint] = {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        return [P(0.0000, 0.7826), P(0.0051, 0.7874), P(0.0102, 0.7922), P(0.0153, 0.7970), P(0.0204, 0.8018), P(0.0254, 0.8066), P(0.0305, 0.8115), P(0.0356, 0.8163), P(0.0407, 0.8211), P(0.0458, 0.8259), P(0.0509, 0.8308), P(0.0560, 0.8357), P(0.0611, 0.8405), P(0.0662, 0.8451), P(0.0712, 0.8497), P(0.0763, 0.8540), P(0.0814, 0.8582), P(0.0865, 0.8622), P(0.0916, 0.8659), P(0.0967, 0.8693), P(0.1018, 0.8725), P(0.1069, 0.8754), P(0.1120, 0.8781), P(0.1170, 0.8804), P(0.1221, 0.8825), P(0.1272, 0.8844), P(0.1323, 0.8860), P(0.1374, 0.8874), P(0.1425, 0.8885), P(0.1476, 0.8895), P(0.1527, 0.8903), P(0.1578, 0.8910), P(0.1628, 0.8916), P(0.1679, 0.8921), P(0.1730, 0.8926), P(0.1781, 0.8932), P(0.1832, 0.8939), P(0.1874, 0.8945)]
    }()

    private var watts: Double { (model.isHome ? myHome.liveCarW : nil) ?? (c.chargerPowerKW ?? 7) * 1000 }
    private var meterLive: Bool { phase == .active && c.charging && model.isHome }

    var body: some View {
        GeometryReader { g in
            let k = min(g.size.width / 393, g.size.height / 852)
            let left = (g.size.width - 393 * k) / 2
            ZStack(alignment: .topLeading) {
                Color.clear
                // Picture: the full width, from 110 pt down.
                ZStack {
                    if let img = UIImage(named: c.cableConnected ? "controls_plugged.jpg" : "controls_car.jpg") {
                        Image(uiImage: img).resizable()
                    }
                    if c.charging && c.cableConnected {
                        ChargeFlow(watts: watts, solid: c.fastCharger == true, route: Self.cable, scale: k)
                    }
                }
                .frame(width: 393 * k, height: 1850.0 / 3 * k)
                .offset(x: left, y: 110 * k)
                .allowsHitTesting(false)

                Group {
                    openLabel(glow: c.frunkOpen) {
                        if c.frunkOpen {
                            model.show(Banner(title: "Front trunk is open", detail: "You need to close it manually.",
                                              icon: "exclamationmark", tint: CarColors.orange))
                        } else { model.tap(.frunk) }
                    }
                    .accessibilityLabel("Front trunk")
                    .position(x: left + 196.5 * k, y: 195.3 * k)

                    lockButton.position(x: left + 196.5 * k, y: 393 * k)

                    openLabel(glow: c.trunkOpen) {
                        if c.trunkOpen { Task { await model.run(.trunk) } } else { model.tap(.trunk) }
                    }
                    .accessibilityLabel("Rear trunk")
                    .position(x: left + 196.5 * k, y: 592.7 * k)

                    if c.cableConnected {
                        ChargeZap(charging: c.charging, fast: c.fastCharger == true, watts: watts)
                            .frame(width: 21.4 * k, height: 39 * k)
                            .position(x: left + 57.4 * k, y: 622.2 * k)
                        textButton("Unlock") { askUnlock = true }
                            .position(x: left + 68.3 * k, y: 676.7 * k)
                    } else {
                        textButton("Open") {
                            Task { await model.send("open_charge_port", done: "Charge port open") { $0.portOpen = true } }
                        }
                        .accessibilityLabel("Open charge port")
                        .position(x: left + 76.7 * k, y: 661.7 * k)
                    }
                }

                Group {
                    PressControl(title: "Flash", icon: "ctl_flash") { model.tap(.flash) }
                        .position(x: left + 49 * k, y: 780 * k)
                    PressControl(title: "Honk", icon: "ctl_honk") { model.tap(.honk) }
                        .position(x: left + 147.3 * k, y: 780 * k)
                    startButton.position(x: left + 245.7 * k, y: 780 * k)
                    Button { model.tap(.windows) } label: {
                        ControlColumn(title: "Vent", icon: "ctl_vent", glow: c.anyWindowOpen, busy: model.busy == .windows)
                    }
                    .buttonStyle(.plain)
                    .position(x: left + 344 * k, y: 780 * k)
                }
            }
        }
        .ignoresSafeArea(.container)
        .alert("Unlock the charge cable?", isPresented: $askUnlock) {
            // Tessie open_charge_port unlocks the cable when the port door is already open.
            Button("Unlock") { Task { await model.send("open_charge_port", done: "Charge port unlocked") { $0.portOpen = true } } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The cable is released so you can unplug it.")
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(model.pollInterval))
            }
        }
        .task(id: meterLive) {
            guard meterLive else { myHome.liveCarW = nil; return }
            while !Task.isCancelled {
                await myHome.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func openLabel(glow: Bool, _ a: @escaping () -> Void) -> some View {
        textButton("Open", glow: glow, a)
    }

    private func textButton(_ t: String, glow: Bool = false, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.app(size: 14, weight: .semibold))
                .foregroundStyle(glow ? CarColors.orange : Color(white: 0.92))
                .modifier(OrangeGlow(on: glow))
                .frame(minWidth: 44, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var lockButton: some View {
        let open = c.locked == false
        return Button { model.tap(.lock) } label: {
            Group {
                if model.busy == .lock { ProgressView().tint(.white) }
                else {
                    Image(systemName: open ? "lock.open.fill" : "lock.fill").font(.system(size: 25))
                        .foregroundStyle(open ? CarColors.orange : Color(white: 0.8))
                        .modifier(OrangeGlow(on: open))
                }
            }
            .frame(width: 56, height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(open ? "Unlocked" : "Locked")
    }

    /// Remote start: the icon glows orange over the time left, from the moment the vehicle confirms.
    private var startButton: some View {
        Button { model.tap(.keyless) } label: {
            TimelineView(.periodic(from: (model.startedUntil ?? .now).addingTimeInterval(-120), by: 1)) { _ in
                let left = Int((model.startedUntil?.timeIntervalSinceNow ?? 0).rounded(.up))
                ControlColumn(title: left > 0 ? String(format: "%d:%02d", left / 60, left % 60) : "Start",
                              icon: "ctl_start", glow: left > 0, busy: model.busy == .keyless)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Start")
    }
}

/// One of the four bottom buttons: icon over its word, both orange with a glow when lit.
struct ControlColumn: View {
    let title: String
    let icon: String
    var glow = false
    var busy = false
    var body: some View {
        let col = glow ? CarColors.orange : Color(white: 0.55)
        VStack(spacing: 10) {
            Group {
                if busy { ProgressView().tint(.white) }
                else if let img = UIImage(named: icon + ".png") {
                    Image(uiImage: img).renderingMode(.template).foregroundStyle(col).modifier(OrangeGlow(on: glow))
                }
            }
            .frame(height: 32)
            Text(title).font(.app(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(col)
        }
        .frame(width: 80, height: 64)
        .contentShape(Rectangle())
    }
}

/// Flash and Honk: acts the moment it is touched and glows for 1 s, however long the finger stays.
struct PressControl: View {
    let title: String
    let icon: String
    let action: () -> Void
    @GestureState private var down = false
    @State private var lit = false
    @State private var off: Task<Void, Never>?

    var body: some View {
        ControlColumn(title: title, icon: icon, glow: lit)
            .gesture(DragGesture(minimumDistance: 0).updating($down) { _, state, _ in state = true })
            .onChange(of: down) { _, isDown in if isDown { press() } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { press() }
    }

    private func press() {
        action()
        lit = true
        off?.cancel()
        off = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { lit = false }
        }
    }
}

/// The soft orange light around something that is open or unlocked.
struct OrangeGlow: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        content
            .shadow(color: on ? CarColors.orange.opacity(0.9) : .clear, radius: 5)
            .shadow(color: on ? CarColors.orange.opacity(0.6) : .clear, radius: 10)
    }
}

struct ZapShape: Shape {
    func path(in r: CGRect) -> Path {
        // 64 × 117 drawing
        let pts: [(CGFloat, CGFloat)] = [(38, 0), (0, 63), (28, 63), (16, 117), (64, 43), (34, 43), (44, 0)]
        var p = Path()
        p.addLines(pts.map { CGPoint(x: r.minX + $0.0 / 64 * r.width, y: r.minY + $0.1 / 117 * r.height) })
        p.closeSubpath()
        return p
    }
}

/// The bolt above the charging handle: grey when plugged in and idle; fades in and out while charging on AC,
/// one fade every 2 s at 1 kW up to every 0.5 s at 8 kW; solid green on a DC fast charger.
struct ChargeZap: View {
    var charging: Bool
    var fast: Bool
    var watts: Double
    @Environment(\.scenePhase) private var phase
    @State private var clock = FlowClock()

    var body: some View {
        if !charging {
            ZapShape().fill(Color(white: 0.8).opacity(0.75))
        } else if fast {
            lit(1)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: phase != .active)) { tl in
                let kW = min(max(watts / 1000, 1), 8)
                let perSecond = 0.5 + (kW - 1) / 7 * 1.5
                // The phase carries on when the power changes, so the fade never jumps.
                let turn = clock.advance("zap", to: tl.date.timeIntervalSinceReferenceDate) { x, dt in
                    (x + perSecond * dt).truncatingRemainder(dividingBy: 1)
                }
                lit(0.5 + 0.5 * cos(2 * .pi * turn))
            }
        }
    }

    private func lit(_ f: Double) -> some View {
        ZStack {
            ZapShape().fill(Color(red: 30 / 255, green: 90 / 255, blue: 52 / 255))
            ZapShape().fill(TSurface.green)
                .shadow(color: TSurface.green.opacity(0.8), radius: 6)
                .opacity(f)
        }
    }
}

/// Small grey pill button used at the end of a row.
func pillButton(_ t: String, _ a: @escaping () -> Void) -> some View {
    Button(action: a) {
        Text(t).font(.app(size: 12, weight: .medium)).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(Capsule().fill(TSurface.selected))
    }
    .buttonStyle(.plain)
}

// MARK: - Controls › Climate

struct ClimateControlsPage: View {
    @ObservedObject var model: CarModel
    @State private var temp: Double?
    @State private var tempTask: Task<Void, Never>?
    private var c: CarSnapshot { model.car }
    private var shownTemp: Double { temp ?? c.setTempC ?? 22 }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("Inside \(deg(c.insideC)) · Outside \(deg(c.outsideC))")
                    .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 14)
                HStack(spacing: 26) {
                    round("minus") { step(-0.5) }
                    HStack(alignment: .top, spacing: 2) {
                        Text(String(format: "%.1f", shownTemp)).font(.app(size: 52, weight: .light)).monospacedDigit()
                        Text("°C").font(.app(size: 15)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 10)
                    }
                    .foregroundStyle(.white)
                    round("plus") { step(0.5) }
                }
                .padding(.top, 10)
                Text("Set temperature").font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 2)
                Button { model.tap(.climate) } label: {
                    HStack(spacing: 10) {
                        if model.busy == .climate { ProgressView().tint(.white).scaleEffect(0.8) }
                        else { Image(systemName: "fanblades").font(.system(size: 17)) }
                        Text(c.climateOn ? "Turn climate off" : "Turn climate on").font(.app(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(c.climateOn ? Color.white : CarColors.blue)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(Capsule().fill(c.climateOn ? TSurface.selected : Color(red: 30 / 255, green: 58 / 255, blue: 92 / 255)))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20).padding(.top, 18)

                TCaption(text: "Seats")
                seatRow("Driver seat cooling", "carseat.left.fan", seat: "driver", index: 0)
                seatRow("Passenger seat cooling", "carseat.right.fan", seat: "passenger", index: 1, last: true)

                TCaption(text: "Modes")
                TRow("Keep climate on", icon: "fanblades", subtitle: "After you leave the vehicle") { EmptyView() } below: {
                    TSegment(items: ["Off", "Keep", "Pet", "Camp"], selected: keepIndex) { i in
                        Task { await model.send("set_climate_keeper_mode", ["mode": String(i)], done: ["Keep climate off", "Keep climate on", "Pet mode on", "Camp mode on"][i]) {
                            $0.keeperMode = ["off", "on", "dog", "camp"][i] } }
                    }
                }
                TRow("Cabin overheat protection", icon: "sun.max.trianglebadge.exclamationmark", subtitle: "Cools the cabin when it's hot inside") { EmptyView() } below: {
                    TSegment(items: ["Off", "Fan only", "A/C"], selected: overheatIndex) { i in
                        let params = i == 0 ? ["on": "false"] : ["on": "true", "fan_only": i == 1 ? "true" : "false"]
                        Task { await model.send("set_cabin_overheat_protection", params, done: "Overheat protection " + ["off", "fan only", "on"][i]) {
                            $0.overheat = ["Off", "FanOnly", "On"][i] } }
                    }
                }
                TRow("Defrost", icon: "windshield.front.and.heat.waves") {
                    Toggle("", isOn: Binding(get: { c.defrost == true }, set: { on in
                        Task { await model.send(on ? "start_defrost" : "stop_defrost", done: on ? "Defrost on" : "Defrost off") { $0.defrost = on } }
                    })).labelsHidden().tint(TSurface.green)
                }
                TRow("Bioweapon defence", icon: "aqi.medium", last: true) {
                    Toggle("", isOn: Binding(get: { c.bioweapon == true }, set: { on in
                        Task { await model.send("set_bioweapon_mode", ["on": on ? "true" : "false"], done: on ? "Bioweapon defence on" : "Bioweapon defence off") { $0.bioweapon = on } }
                    })).labelsHidden().tint(TSurface.green)
                }
                Spacer(minLength: 40)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var keepIndex: Int? { ["off": 0, "on": 1, "dog": 2, "camp": 3][c.keeperMode] ?? 0 }
    private var overheatIndex: Int? {
        switch c.overheat { case "On": return 2; case "FanOnly": return 1; case "Off": return 0; default: return nil }
    }

    private func seatRow(_ t: String, _ icon: String, seat: String, index: Int, last: Bool = false) -> some View {
        TRow(t, icon: icon, last: last) {
            TSegment(items: ["Off", "1", "2", "3"], selected: c.seatCool?[index] ?? 0) { lvl in
                Task { await model.send("set_seat_cool", ["seat": seat, "level": String(lvl)], done: lvl == 0 ? "\(t) off" : "\(t) \(lvl)") {
                    var s = $0.seatCool ?? [0, 0]; s[index] = lvl; $0.seatCool = s } }
            }
            .frame(width: 150)
        }
    }

    private func step(_ d: Double) {
        let v = min(28, max(15, shownTemp + d))
        temp = v
        tempTask?.cancel()
        tempTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            await model.send("set_temperatures", ["temperature": String(format: "%.1f", v)], done: String(format: "Set to %.1f°C", v)) { $0.setTempC = v }
            temp = nil
        }
    }

    private func round(_ icon: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(.white)
                .frame(width: 48, height: 48).background(Circle().fill(TSurface.field))
        }
        .buttonStyle(.plain)
    }

    private func deg(_ v: Double?) -> String { v.map { String(format: "%.1f°C", $0) } ?? "–" }
}

// MARK: - Tyres

struct TyresPage: View {
    @ObservedObject var model: CarModel
    @AppStorage(CarModel.unitKey) private var unit = "bar"
    private var c: CarSnapshot { model.car }
    private let names = ["FRONT LEFT", "FRONT RIGHT", "REAR LEFT", "REAR RIGHT"]
    private let shortNames = ["Front left", "Front right", "Rear left", "Rear right"]

    var body: some View {
        let cols = (0..<4).map { CarModel.tyreColor(c.tyres[$0], normal: .white) }
        let d = TyreDiagram(colors: cols, lengthPt: 236)
        return ScrollView {
            VStack(spacing: 0) {
                HStack {
                    Circle().fill(lowOnes.isEmpty ? TSurface.green : worstColor).frame(width: 7, height: 7)
                    Text(statusText).font(.app(size: 14, weight: .medium)).foregroundStyle(lowOnes.isEmpty ? Color.white : worstColor)
                    Spacer()
                    Text(readText).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                }
                .padding(.horizontal, 20).padding(.top, 14)

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .trailing, spacing: 0) {
                        block(0, .trailing).padding(.top, max(0, d.frontAxle - 34))
                        Spacer(minLength: 0)
                        block(2, .trailing).padding(.bottom, max(0, d.lengthPt - d.rearAxle - 34))
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    d
                    VStack(alignment: .leading, spacing: 0) {
                        block(1, .leading).padding(.top, max(0, d.frontAxle - 34))
                        Spacer(minLength: 0)
                        block(3, .leading).padding(.bottom, max(0, d.lengthPt - d.rearAxle - 34))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: d.lengthPt)
                .padding(.horizontal, 12)
                .padding(.top, 22)

                summary.padding(.horizontal, 20).padding(.top, 18)

                TCaption(text: "Settings")
                TRow("Recommended (cold)", icon: "gauge.with.dots.needle.50percent", subtitle: "Model 3 · on the door pillar") {
                    TValue(value: fmt(CarModel.recommendedBar), unit: unit)
                }
                TRow("Colours", icon: "paintpalette", trailing: { EmptyView() }, below: {
                    VStack(spacing: 7) {
                        legend(Color(white: 0.55), "Normal", range(2.9, 3.3))
                        legend(CarColors.orange, "Low or high", range(2.0, 2.8) + "  ·  " + fmt(3.4) + " and above")
                        legend(CarColors.red, "Very low", fmt(1.9) + " and below")
                    }
                })
                TRow("Unit", icon: "ruler", last: true) {
                    TSegment(items: ["bar", "psi"], selected: unit == "psi" ? 1 : 0) { unit = $0 == 1 ? "psi" : "bar" }
                        .frame(width: 104)
                }
                TFootnote(text: "Readings come from the vehicle through Tessie. Tyres read about 0.2–0.3 bar higher when warm, so compare them in the morning.")
                Spacer(minLength: 40)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Tyres outside 2.9–3.3 bar (low, very low or high).
    private var lowOnes: [Int] { (0..<4).filter { low($0) } }
    private func low(_ i: Int) -> Bool { CarModel.tyreLevel(c.tyres[i]) != .ok }
    private var worstColor: Color {
        lowOnes.contains { CarModel.tyreLevel(c.tyres[$0]) == .flat } ? CarColors.red : CarColors.orange
    }
    private func word(_ i: Int) -> String {
        switch CarModel.tyreLevel(c.tyres[i]) {
        case .low: return "low"
        case .flat: return "very low"
        case .high: return "high"
        case .ok: return "OK"
        }
    }

    private var statusText: String {
        if c.tyres.allSatisfy({ $0 == nil }) { return "No reading yet" }
        if lowOnes.isEmpty { return "All 4 tyres OK" }
        if lowOnes.count == 1, let v = c.tyres[lowOnes[0]] { return "\(shortNames[lowOnes[0]]) \(word(lowOnes[0])) · \(fmt(v)) \(unit)" }
        return "\(lowOnes.count) tyres need checking"
    }

    private var readText: String {
        guard let d = c.tyresRead ?? c.updated else { return "" }
        return "Read " + d.formatted(date: .omitted, time: .shortened)
    }

    private func block(_ i: Int, _ align: HorizontalAlignment) -> some View {
        let v = c.tyres[i]
        let diff = v.map { $0 - CarModel.recommendedBar }
        return VStack(alignment: align, spacing: 2) {
            Text(names[i]).font(.app(size: 10, weight: .medium)).kerning(0.5).foregroundStyle(TeslaDark.rowLabel)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(v.map { fmt($0) } ?? "–").font(.app(size: 32, weight: .light)).foregroundStyle(CarModel.tyreColor(v, normal: .white))
                Text(unit).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            }
            if let diff {
                Text((diff >= 0 ? "+" : "−") + fmt(abs(diff)) + " vs " + fmt(CarModel.recommendedBar))
                    .font(.app(size: 11, weight: .medium)).foregroundStyle(CarModel.tyreColor(v, normal: TSurface.green))
            }
        }
        .frame(height: 68, alignment: .top)
    }

    private var summary: some View {
        let vals = c.tyres.compactMap { $0 }
        let hi = vals.max(), lo = vals.min()
        let spread = (hi != nil && lo != nil) ? hi! - lo! : nil
        let warnSpread = (spread ?? 0) >= 0.3
        return HStack(spacing: 0) {
            stat(hi.map { fmt($0) } ?? "–", "Highest", .white)
            Rectangle().fill(TSurface.line).frame(width: 0.5, height: 28)
            stat(lo.map { fmt($0) } ?? "–", "Lowest", CarModel.tyreColor(lo, normal: .white))
            Rectangle().fill(TSurface.line).frame(width: 0.5, height: 28)
            stat(spread.map { fmt($0) } ?? "–", "Difference", warnSpread ? CarColors.amber : .white)
        }
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12).fill(TSurface.field))
    }

    private func stat(_ v: String, _ cap: String, _ col: Color) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.app(size: 17, weight: .light)).foregroundStyle(col)
            Text(cap).font(.app(size: 10)).foregroundStyle(TeslaDark.rowLabel)
        }
        .frame(maxWidth: .infinity)
    }

    private func range(_ a: Double, _ b: Double) -> String { fmt(a) + " – " + fmt(b) + (unit == "psi" ? " psi" : " bar") }

    /// One line of the colour key: dot, what it means, the range on the right.
    private func legend(_ col: Color, _ name: String, _ r: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(col).frame(width: 8, height: 8)
            Text(name).font(.app(size: 13, weight: .medium)).foregroundStyle(Color(white: 0.8))
            Spacer(minLength: 8)
            Text(r).font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    /// Pressure in the chosen unit (bar with one decimal, psi whole numbers).
    private func fmt(_ bar: Double) -> String {
        unit == "psi" ? String(format: "%.0f", bar * 14.5038) : String(format: "%.1f", bar)
    }
}
