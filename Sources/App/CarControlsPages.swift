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

    /// The cable on controls_plug.jpg, from the screen edge to the handle (fractions of the picture).
    private static let cable: [CGPoint] = {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        return [P(-0.0002, 0.9966), P(0.0103, 0.9954), P(0.0202, 0.9941), P(0.0303, 0.9927), P(0.0407, 0.9912), P(0.0509, 0.9894), P(0.0606, 0.9873), P(0.0695, 0.9848), P(0.0779, 0.9820), P(0.0859, 0.9788), P(0.0934, 0.9755), P(0.1001, 0.9719), P(0.1061, 0.9681), P(0.1114, 0.9640), P(0.1161, 0.9597), P(0.1204, 0.9554), P(0.1242, 0.9510), P(0.1276, 0.9464), P(0.1305, 0.9417), P(0.1329, 0.9369), P(0.1351, 0.9323), P(0.1368, 0.9278), P(0.1377, 0.9233), P(0.1384, 0.9188), P(0.1393, 0.9146), P(0.1408, 0.9108), P(0.1427, 0.9073), P(0.1448, 0.9040), P(0.1475, 0.9011), P(0.1512, 0.8986), P(0.1563, 0.8967), P(0.1641, 0.8955), P(0.1733, 0.8949), P(0.1822, 0.8945), P(0.1890, 0.8942), P(0.1906, 0.8941)]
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
                ZStack(alignment: .topLeading) {
                    if let img = UIImage(named: "controls_car.jpg") {
                        Image(uiImage: img).resizable()
                    }
                    // Plugged in: only the corner that differs (cable, handle and open port), laid over the same car.
                    if c.cableConnected, let img = UIImage(named: "controls_plug.jpg") {
                        Image(uiImage: img).resizable()
                            .frame(width: 120 * k, height: 380.0 / 3 * k)
                            .offset(y: 490 * k)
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
                    .position(x: left + 196.5 * k, y: 196.3 * k)

                    lockButton.position(x: left + 196.5 * k, y: 393 * k)

                    openLabel(glow: c.trunkOpen) {
                        if c.trunkOpen { Task { await model.run(.trunk) } } else { model.tap(.trunk) }
                    }
                    .accessibilityLabel("Rear trunk")
                    .position(x: left + 196.5 * k, y: 593.3 * k)

                    if c.cableConnected {
                        zapButton(k).position(x: left + 57.4 * k, y: 622.2 * k)
                        textButton("Unlock") { askUnlock = true }
                            .position(x: left + 57 * k, y: 682.7 * k)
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
                        .position(x: left + 49 * k, y: 778.5 * k)
                    PressControl(title: "Honk", icon: "ctl_honk") { model.tap(.honk) }
                        .position(x: left + 147.3 * k, y: 778.5 * k)
                    startButton.position(x: left + 245.7 * k, y: 778.5 * k)
                    Button { model.tap(.windows) } label: {
                        ControlColumn(title: "Vent", icon: "ctl_vent", glow: c.anyWindowOpen, busy: model.busy == .windows)
                    }
                    .buttonStyle(.plain)
                    .position(x: left + 344 * k, y: 778.5 * k)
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
        textButton("Open", size: 15.4, glow: glow, a)
    }

    private func textButton(_ t: String, size: CGFloat = 14, glow: Bool = false, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.app(size: size, weight: .semibold))
                .foregroundStyle(glow ? CarColors.orange : Color(white: 0.92))
                .modifier(OrangeGlow(on: glow))
                .modifier(DarkGlow(on: !glow))
                .frame(minWidth: 44, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Tap the zap: start charging at the set amps, or stop. No confirmation.
    private func zapButton(_ k: CGFloat) -> some View {
        Button { Task { await model.run(.charge) } } label: {
            ZStack {
                if model.busy == .charge { ProgressView().tint(.white) }
                else {
                    ChargeZap(charging: c.charging, fast: c.fastCharger == true, watts: watts)
                        .frame(width: 21.4 * k, height: 39 * k)
                }
            }
            .frame(width: 48 * k, height: 48 * k)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy != nil)
        .accessibilityLabel(c.charging ? "Stop charging" : "Start charging")
    }

    private var lockButton: some View {
        let open = c.locked == false
        return Button { model.tap(.lock) } label: {
            Group {
                if model.busy == .lock { ProgressView().tint(.white) }
                else {
                    Image(systemName: open ? "lock.open.fill" : "lock.fill").font(.system(size: 29))
                        .foregroundStyle(open ? CarColors.orange : Color(white: 0.8))
                        .modifier(OrangeGlow(on: open))
                        .modifier(DarkGlow(on: !open))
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
        VStack(spacing: 8) {
            Group {
                if busy { ProgressView().tint(.white) }
                else if let img = UIImage(named: icon + ".png") {
                    Image(uiImage: img).renderingMode(.template).foregroundStyle(col).modifier(OrangeGlow(on: glow))
                }
            }
            .frame(height: 32)
            Text(title).font(.app(size: 10.7, weight: .semibold)).monospacedDigit().foregroundStyle(col)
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

/// The soft outer glow in the page colour (as on the Energy graph's scale, a little lighter).
struct DarkGlow: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        content
            .shadow(color: on ? TeslaDark.bg : .clear, radius: 1.5)
            .shadow(color: on ? TeslaDark.bg : .clear, radius: 3)
    }
}

/// The soft light around something that is lit: orange for open or unlocked.
struct OrangeGlow: ViewModifier {
    var on: Bool
    var color = CarColors.orange
    func body(content: Content) -> some View {
        content
            .shadow(color: on ? color.opacity(0.9) : .clear, radius: 5)
            .shadow(color: on ? color.opacity(0.6) : .clear, radius: 10)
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

/// The Tesla app's Climate page: the car pulled up close, seat cooling on the front seats, the cold air while
/// the A/C is on, and a panel that swipes up. Placed in pixels of a 1179 × 2556 screen and scaled to the phone.
struct ClimateControlsPage: View {
    @ObservedObject var model: CarModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var temp: Double?
    @State private var tempTask: Task<Void, Never>?
    @State private var seats: [Int: Int] = [:]          // tapped, not yet sent
    @State private var seatTasks: [Int: Task<Void, Never>] = [:]
    private var c: CarSnapshot { model.car }
    private var shownTemp: Double { temp ?? c.setTempC ?? 22 }
    private static let grey = Color(white: 0.55)
    static let blue = Color(red: 62 / 255, green: 140 / 255, blue: 1)
    private static let line = Color(red: 43 / 255, green: 44 / 255, blue: 46 / 255)

    var body: some View {
        GeometryReader { g in
            let k = min(g.size.width / 393, g.size.height / 852)
            let u = k / 3                                // one pixel of the drawing
            let left = (g.size.width - 393 * k) / 2
            ZStack(alignment: .topLeading) {
                Color.clear
                car(u).offset(x: left)
                LinearGradient(colors: [TSurface.page.opacity(0.92), TSurface.page.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 260 * u)
                    .allowsHitTesting(false)
                ForEach(0..<2, id: \.self) { seat in
                    seatButton(seat, u).position(x: left + (seat == 0 ? Self.seatRight : Self.seatLeft).x * u,
                                                 y: Self.seatLeft.y * u)
                }
                Button { dismiss() } label: {
                    BackChevron().stroke(.white, style: StrokeStyle(lineWidth: 8 * u, lineCap: .round, lineJoin: .round))
                        .frame(width: 20 * u, height: 42 * u)
                        .frame(width: 108 * u, height: 108 * u)
                        .background(RoundedRectangle(cornerRadius: 22 * u).fill(Color(red: 38 / 255, green: 39 / 255, blue: 41 / 255)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .position(x: left + 114 * u, y: 291 * u)

                SwipeSheet(low: 1746 * u, high: 913 * u, height: g.size.height, unit: u) {
                    panel(u)
                        .frame(width: 1179 * u, height: g.size.height, alignment: .top)
                        .frame(width: g.size.width)
                }
            }
        }
        .onChange(of: c.climateOn) { _, on in
            // A/C off: drop any seat tap not yet sent.
            guard !on else { return }
            seatTasks.values.forEach { $0.cancel() }
            seatTasks = [:]; seats = [:]
        }
        .ignoresSafeArea(.container)
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(model.pollInterval))
            }
        }
    }

    /// A point of the original photo on the 1179 px screen (the car is drawn 1.123 × the Controls size).
    private static func onCar(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: 589 + (x * 0.9914 + 36.3 - 589) * 1.123, y: 340 + (y * 0.9914 - 329.65 - 683) * 1.123)
    }
    private static let seatLeft = onCar(425, 1285)
    private static let seatRight = onCar(690, 1285)

    private func car(_ u: CGFloat) -> some View {
        let s: CGFloat = 1.123
        return ZStack(alignment: .topLeading) {
            Color.clear
            // Drawn as an overlay so its larger size never moves the page: its top left stays at the page's.
            Color.clear.overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if let img = UIImage(named: "controls_car.jpg") { Image(uiImage: img).resizable() }
                if c.cableConnected, let img = UIImage(named: "controls_plug.jpg") {
                    Image(uiImage: img).resizable()
                        .frame(width: 360 * s * u, height: 380 * s * u)
                        .offset(y: 1470 * s * u)
                }
            }
            .frame(width: 1179 * s * u, height: 1850 * s * u)
            .offset(x: (589 - 589 * s) * u, y: (340 - 683 * s) * u)
            }
            if c.climateOn {
                AirFlow(unit: u, point: Self.onCar)
            }
        }
        .frame(width: 1179 * u, height: 2556 * u, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    // MARK: Seat cooling (0 is the driver, on the right)

    private func level(_ seat: Int) -> Int { seats[seat] ?? c.seatCool?[seat] ?? 0 }

    private func seatButton(_ seat: Int, _ u: CGFloat) -> some View {
        let n = level(seat)
        return Button { tapSeat(seat) } label: {
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    WaveShape(index: i)
                        .stroke(i < n ? Self.blue : Color(white: 0.59), style: StrokeStyle(lineWidth: 9 * u, lineCap: .round))
                }
            }
            .shadow(color: .black.opacity(0.9), radius: 3)
            .frame(width: 130 * u, height: 80 * u)
            .frame(width: 180 * u, height: 180 * u)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(seat == 0 ? "Driver seat cooling" : "Passenger seat cooling")
        .accessibilityValue(n == 0 ? "Off" : "\(n)")
    }

    /// Each tap: 1, 2, 3, off. Only where the taps stop is sent.
    private func tapSeat(_ seat: Int) {
        let n = (level(seat) + 1) % 4
        seats[seat] = n
        seatTasks[seat]?.cancel()
        seatTasks[seat] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            // Sent on its own task, so a later tap never cuts off a command already on its way.
            Task { @MainActor in
                let name = seat == 0 ? "Driver seat cooling" : "Passenger seat cooling"
                await model.setSeatCool(seat, n, done: n == 0 ? "\(name) off" : "\(name) \(n)")
                if seats[seat] == n { seats[seat] = nil }
            }
        }
    }

    // MARK: Panel

    private func panel(_ u: CGFloat) -> some View {
        let on = c.climateOn
        return ZStack(alignment: .topLeading) {
            Color.clear
            Capsule().fill(Color(red: 72 / 255, green: 73 / 255, blue: 76 / 255))
                .frame(width: 300 * u, height: 12 * u)
                .frame(width: 400 * u, height: 90 * u)
                .position(x: 589 * u, y: 42 * u)
            Text("Interior \(deg(c.insideC))  ·  Exterior \(deg(c.outsideC))")
                .font(.app(size: 31 * u, weight: .semibold)).foregroundStyle(Self.grey)
                .position(x: 589 * u, y: 168 * u)

            Button { model.tap(.climate) } label: {
                VStack(spacing: 8) {
                    Group {
                        if model.busy == .climate { ProgressView().tint(.white) }
                        else { Image(systemName: "power").font(.system(size: 69 * u, weight: .medium)) }
                    }
                    .frame(height: 32)
                    Text(on ? "On" : "Off").font(.app(size: 31 * u, weight: .semibold))
                }
                .foregroundStyle(on ? Self.blue : Self.grey)
                .frame(width: 80, height: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Climate")
            .position(x: 150 * u, y: 289.5 * u)

            arrow("chevron.left", "Colder", u) { step(-0.5) }.position(x: 378 * u, y: 292 * u)
            Text(String(format: "%.1f°", shownTemp))
                .font(.app(size: 112 * u, weight: .light)).monospacedDigit()
                .foregroundStyle(on || temp != nil ? Color.white : Self.grey)
                .position(x: 593 * u, y: 292 * u)
            arrow("chevron.right", "Warmer", u) { step(0.5) }.position(x: 801 * u, y: 292 * u)

            Button { model.tap(.windows) } label: {
                ControlColumn(title: "Vent", icon: "ctl_vent", glow: c.anyWindowOpen, busy: model.busy == .windows)
            }
            .buttonStyle(.plain)
            .position(x: 1030 * u, y: 289.5 * u)

            card([("windshield.front.and.heat.waves", "Defrost Car", c.defrost == true, {
                let want = c.defrost != true
                Task { await model.send(want ? "start_defrost" : "stop_defrost", done: want ? "Defrost on" : "Defrost off") { $0.defrost = want } }
            })], u).offset(x: 90 * u, y: 488 * u)

            card([("tent.fill", "Camp Mode", c.keeperMode == "camp", { keeper("camp", "3", "Camp mode") }),
                  ("pawprint.fill", "Pet Mode", c.keeperMode == "dog", { keeper("dog", "2", "Pet mode") })], u)
                .offset(x: 90 * u, y: 728 * u)

            Rectangle().fill(Self.line).frame(width: 999 * u, height: 4 * u).offset(x: 90 * u, y: 1146 * u)
            VStack(alignment: .leading, spacing: 10 * u) {
                Text("Cabin Overheat Protection").font(.app(size: 36 * u, weight: .semibold)).foregroundStyle(.white)
                Text("Turning this on switches Low Power Mode off").font(.app(size: 30 * u, weight: .semibold)).foregroundStyle(Self.grey)
            }
            .offset(x: 90 * u, y: 1210 * u)
            overheat(u).offset(x: 90 * u, y: 1340 * u)
        }
        .frame(width: 1179 * u, height: 1560 * u, alignment: .topLeading)
    }

    private func arrow(_ icon: String, _ label: String, _ u: CGFloat, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: icon).font(.system(size: 48 * u, weight: .semibold)).foregroundStyle(Self.grey)
                .frame(width: 130 * u, height: 150 * u)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// One outlined box of rows; a row that is on turns blue.
    private func card(_ rows: [(String, String, Bool, () -> Void)], _ u: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                let r = rows[i]
                if i > 0 { Rectangle().fill(Self.line).frame(height: 6 * u) }
                Button(action: r.3) {
                    HStack(spacing: 0) {
                        Image(systemName: r.0).font(.system(size: 52 * u)).frame(width: 234 * u)
                        Text(r.1).font(.app(size: 36 * u, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(r.2 ? Self.blue : Self.grey)
                    .frame(height: (i > 0 ? 170 : 176) * u)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(r.2 ? "On" : "Off")
            }
        }
        .frame(width: 999 * u)
        .overlay(RoundedRectangle(cornerRadius: 16 * u).strokeBorder(Self.line, lineWidth: 6 * u))
    }

    private func overheat(_ u: CGFloat) -> some View {
        let selected: Int? = c.overheat == "On" ? 2 : c.overheat == "FanOnly" ? 1 : c.overheat == "Off" ? 0 : nil
        return HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { i in
                Button { Task { await model.setOverheat(i) } } label: {
                    Text(["Off", "No A/C", "On"][i]).font(.app(size: 36 * u, weight: .semibold))
                        .foregroundStyle(selected == i ? Color.white : Self.grey)
                        .frame(maxWidth: .infinity).frame(height: 144 * u)
                        .background(RoundedRectangle(cornerRadius: 14 * u)
                            .fill(selected == i ? Color(red: 53 / 255, green: 54 / 255, blue: 56 / 255) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected == i ? .isSelected : [])
            }
        }
        .padding(3 * u)
        .frame(width: 999 * u, height: 150 * u)
        .background(RoundedRectangle(cornerRadius: 16 * u).fill(Color(red: 34 / 255, green: 35 / 255, blue: 37 / 255)))
    }

    private func keeper(_ mode: String, _ code: String, _ name: String) {
        let want = c.keeperMode != mode
        Task { await model.send("set_climate_keeper_mode", ["mode": want ? code : "0"], done: name + (want ? " on" : " off")) { $0.keeperMode = want ? mode : "off" } }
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

    private func deg(_ v: Double?) -> String { v.map { String(format: "%.0f°C", $0) } ?? "–" }
}

/// A panel swiped between two heights. It is an ordinary scroll view, so it follows the finger, carries its
/// momentum and bounces off both ends the way iOS lists do.
struct SwipeSheet<Content: View>: View {
    let low: CGFloat          // where the panel's top rests
    let high: CGFloat         // and where it is when swiped up
    let height: CGFloat       // of the screen
    let unit: CGFloat
    @ViewBuilder let content: Content
    @State private var spot = Spot()

    /// Where the panel is now, kept outside the view's state so scrolling redraws nothing.
    private final class Spot { var top: CGFloat = .infinity }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: low - high).id("down")
                    content
                        .frame(height: height - high, alignment: .top)
                        .background(alignment: .top) { TSurface.page.frame(height: height * 2) }   // covers the bounce
                        .overlay(alignment: .top) {
                            LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .top, endPoint: .bottom)
                                .frame(height: 100 * unit)
                                .offset(y: -100 * unit)
                                .allowsHitTesting(false)
                        }
                        .overlay(alignment: .top) {
                            // Tapping the bar does the same as a swipe.
                            Color.clear.frame(width: 400 * unit, height: 90 * unit)
                                .contentShape(Rectangle())
                                .onTapGesture { toggle(proxy) }
                                .accessibilityLabel("More or fewer controls")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { toggle(proxy) }
                        }
                        .background(GeometryReader { g in
                            Color.clear.onChange(of: g.frame(in: .global).minY, initial: true) { _, y in spot.top = y }
                        })
                        .id("up")
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .scrollTargetBehavior(SheetSnap(distance: low - high))
            .frame(height: height - high)
            .padding(.top, high)
        }
        .frame(height: height, alignment: .top)
    }

    private func toggle(_ proxy: ScrollViewProxy) {
        let isUp = spot.top < (low + high) / 2
        withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) {
            if isUp { proxy.scrollTo("down", anchor: .top) } else { proxy.scrollTo("up", anchor: .bottom) }
        }
    }
}

/// Where a swipe ends: down or up, never between. A flick strong enough to pass an end is left alone,
/// so the system runs into the end and bounces.
struct SheetSnap: ScrollTargetBehavior {
    let distance: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let y = target.rect.minY
        guard y > 0, y < distance else { return }
        let wasUp = context.originalTarget.rect.minY > distance / 2
        // A third of the way from where it started is enough to move across.
        target.rect.origin.y = y > distance * (wasUp ? 2 : 1) / 3 ? distance : 0
    }
}

/// One of the three wavy lines of a seat icon, in a 130 × 80 box.
struct WaveShape: Shape {
    let index: Int
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addLines((0...54).map { (v: Int) -> CGPoint in
            let x = 37 + 28 * Double(index) + 7 * sin(Double(v) / 54 * 2 * .pi)
            return CGPoint(x: r.minX + x / 130 * r.width, y: r.minY + (13 + Double(v)) / 80 * r.height)
        })
        return p
    }
}

/// Cold air from the front vent, seen through the glass: soft blue streaks running back over the front seats.
struct AirFlow: View {
    let unit: CGFloat
    let point: (CGFloat, CGFloat) -> CGPoint
    @Environment(\.scenePhase) private var phase

    private static let starts: [Double] = [345, 385, 425, 465, 505, 610, 650, 690, 730, 770]
    private static let phases: [Double] = [0.09, 0.24, 0.80, 0.58, 0.09, 0.43, 0.26, 0.02, 0.73, 0.88]
    private static let glass: [(CGFloat, CGFloat)] = [(285, 900), (380, 840), (557, 815), (735, 840), (830, 900), (808, 1150), (800, 1480), (315, 1480), (308, 1150)]

    /// The glass either side of the roof pillar, on the 1179 px screen: the air shows only here, so it passes under the pillar.
    private static let windscreen: [(CGFloat, CGFloat)] = [(316, 240), (862, 240), (855, 400), (838, 460), (795, 461), (740, 447), (690, 438), (560, 440), (480, 450), (390, 450), (340, 440), (320, 405)]
    private static let roofGlass: [(CGFloat, CGFloat)] = [(362, 860), (360, 715), (345, 630), (343, 590), (355, 570), (375, 552), (400, 540), (450, 531), (500, 528), (740, 528), (790, 540), (815, 553), (830, 590), (833, 640), (832, 715), (825, 860)]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: phase != .active)) { tl in
            Canvas { ctx, _ in
                let t = (tl.date.timeIntervalSinceReferenceDate / 1.6).truncatingRemainder(dividingBy: 1)
                func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { let p = point(x, y); return CGPoint(x: p.x * unit, y: p.y * unit) }
                var glass = Path()
                glass.addLines(Self.glass.map { at($0.0, $0.1) })
                glass.closeSubpath()
                ctx.clip(to: glass)
                for (i, x0) in Self.starts.enumerated() {
                    let sway = (x0 - 557) * 0.10
                    func P(_ f: Double) -> CGPoint { at(x0 + sway * f + 9 * sin(f * 7 + Double(i) - t * 2 * .pi), 1040 + 400 * f) }
                    for j in 0..<30 {
                        let f = Double(j) / 30
                        let wave = max(0, sin(2 * .pi * (f * 1.4 - t + Self.phases[i])))
                        let a = (0.35 + 0.65 * wave * wave) * min(1, f * 6) * pow(1 - f, 0.7)
                        var seg = Path()
                        seg.move(to: P(f))
                        seg.addLine(to: P(f + 1.0 / 30))
                        ctx.stroke(seg, with: .color(Color(red: 90 / 255, green: 170 / 255, blue: 1).opacity(a * 0.85)),
                                   style: StrokeStyle(lineWidth: (8 + 26 * f) * unit, lineCap: .butt))
                    }
                }
            }
            .blur(radius: 8 * unit)
            .mask(Canvas { ctx, _ in
                for outline in [Self.windscreen, Self.roofGlass] {
                    var p = Path()
                    p.addLines(outline.map { CGPoint(x: $0.0 * unit, y: $0.1 * unit) })
                    p.closeSubpath()
                    ctx.fill(p, with: .color(.white))
                }
            }.blur(radius: 3 * unit))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Tyres

struct TyresPage: View {
    @ObservedObject var model: CarModel
    @AppStorage(CarModel.unitKey) private var unit = "bar"
    private var c: CarSnapshot { model.car }

    var body: some View {
        GeometryReader { g in
            let k = g.size.width / 393
            ScrollView {
                VStack(spacing: 0) {
                    car(k)
                    summary.padding(.horizontal, 20).padding(.top, 21)
                    TCaption(text: "Settings")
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
            .fadeUnderBar()
            // Stays put under the title while the page scrolls.
            .safeAreaInset(edge: .top, spacing: 0) {
                Text("Recommended Cold Pressure: \(fmt(CarModel.recommendedBar)) \(unit)")
                    .font(.app(size: 10.4, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                    .frame(height: 14 * k)
                    .frame(maxWidth: .infinity)
                    .offset(y: -1 * k)
                    .background(TSurface.page)
            }
        }
    }

    /// The car from above (the Controls photo, unplugged) with each pressure beside its wheel.
    /// Each block is centred on its wheel, midway between the body (mirrors aside) and the screen edge.
    /// Points on a 393 pt wide screen, measured from the bottom of the header.
    private func car(_ k: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let img = UIImage(named: "controls_car.jpg") {
                Image(uiImage: img).resizable()
                    .frame(width: 393 * k, height: 1850.0 / 3 * k)
                    .offset(y: 6 * k)
            }
            ForEach(0..<4, id: \.self) { i in
                block(i, k).position(x: (i % 2 == 0 ? 41.5 : 351.5) * k, y: (i < 2 ? 134 : 481) * k)
            }
        }
        .frame(width: 393 * k, height: 623 * k)
    }

    private func block(_ i: Int, _ k: CGFloat) -> some View {
        let v = c.tyres[i]
        return VStack(spacing: 3 * k) {
            Text(v.map { "\(fmt($0)) \(unit)" } ?? "–")
                .font(.app(size: 16 * k, weight: .semibold))
                .foregroundStyle(CarModel.tyreColor(v, normal: .white))
            Text(age).font(.app(size: 10 * k, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(width: 70 * k)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(["Front left", "Front right", "Rear left", "Rear right"][i])
        .accessibilityValue(v.map { "\(fmt($0)) \(unit), \(age)" } ?? "No reading")
    }

    /// How long ago the pressures were read.
    private var age: String {
        guard let d = c.tyresRead ?? c.updated else { return "" }
        let m = Int(max(0, -d.timeIntervalSinceNow) / 60)
        if m < 1 { return "Just now" }
        if m < 60 { return "\(m) min ago" }
        let h = m / 60
        if h < 24 { return h == 1 ? "1 hour ago" : "\(h) hours ago" }
        return h < 48 ? "1 day ago" : "\(h / 24) days ago"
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
