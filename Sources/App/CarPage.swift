import SwiftUI
import MapKit

/// The car page (Tesla-app style list). `active` is false while another page is showing.
struct CarPage: View {
    @ObservedObject var car: CarModel
    @ObservedObject var home: HomeModel
    @ObservedObject var myHome: MyHomeModel
    @Binding var path: [Route]
    var active = true
    var topInset: CGFloat = 42               // where the page starts from the top of the screen: rows scroll up above it and fade out
    @Environment(\.scenePhase) private var phase

    var body: some View {
        CarView2(model: car, home: home, myHome: myHome, path: $path, active: active, topInset: topInset)
            .task(id: phase) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    await car.refresh()
                    try? await Task.sleep(for: .seconds(car.pollInterval))
                }
            }
            .modifier(CarConfirm(model: car))
    }
}

/// Centred question for buttons that ask first: title and line centred, Cancel and the action side by side
/// (drawn by VoltTime, like the iOS alert, so the title can be centred and set in Albert Sans).
struct CarConfirm: ViewModifier {
    @ObservedObject var model: CarModel

    func body(content: Content) -> some View {
        content
            .overlay {
                if let c = model.confirming {
                    let q = model.question(c)
                    ZStack {
                        Color.black.opacity(0.5).ignoresSafeArea()
                            .onTapGesture { cancel() }
                        VStack(spacing: 0) {
                            Text(q.title)
                                .font(.app(size: 19, weight: .semibold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                            if !q.message.isEmpty {
                                Text(q.message)
                                    .font(.app(size: 15))
                                    .foregroundStyle(Color(white: 0.6))
                                    .multilineTextAlignment(.center)
                                    // one-line messages stay on one line (shrinking a little if needed)
                                    .lineLimit(q.message.contains("\n") ? 3 : 1).minimumScaleFactor(0.75)
                                    .padding(.top, 8)
                            }
                            HStack(spacing: 10) {
                                button("Cancel", color: .white) { cancel() }
                                button(q.action, color: q.destructive ? CarColors.red : .white) { Task { await model.run(c) } }
                            }
                            .padding(.top, 22)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 26)
                        .padding(.bottom, 16)
                        .frame(width: 310)
                        .background(
                            RoundedRectangle(cornerRadius: 34, style: .continuous)
                                .fill(Color(red: 44 / 255, green: 44 / 255, blue: 46 / 255))
                                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                                .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
                        )
                    }
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
                }
            }
            .overlay {
                if model.choosingLowPower {
                    ZStack {
                        Color.black.opacity(0.5).ignoresSafeArea()
                            .onTapGesture { model.choosingLowPower = false }
                        VStack(spacing: 0) {
                            Text("Low Power Mode").font(.app(size: 19, weight: .semibold)).foregroundStyle(.white)
                            Text("Tesla doesn't share whether it's on.").font(.app(size: 15)).foregroundStyle(Color(white: 0.6))
                                .lineLimit(1).minimumScaleFactor(0.75).padding(.top, 8)
                            VStack(spacing: 10) {
                                button("Turn on", color: .white) { Task { await model.setLowPower(true) } }
                                button("Turn off", color: .white) { Task { await model.setLowPower(false) } }
                                Button { model.choosingLowPower = false } label: {
                                    Text("Cancel").font(.app(size: 17)).foregroundStyle(Color(white: 0.6))
                                        .frame(maxWidth: .infinity).frame(height: 44)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, 22)
                        }
                        .padding(.horizontal, 16).padding(.top, 26).padding(.bottom, 10)
                        .frame(width: 310)
                        .background(
                            RoundedRectangle(cornerRadius: 34, style: .continuous)
                                .fill(Color(red: 44 / 255, green: 44 / 255, blue: 46 / 255))
                                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                                .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
                        )
                    }
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
                }
            }
            .animation(.easeOut(duration: 0.18), value: model.confirming)
            .animation(.easeOut(duration: 0.18), value: model.choosingLowPower)
    }

    private func cancel() { model.confirming = nil; model.gateAway = nil }

    private func button(_ t: String, color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.app(size: 17, weight: .semibold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(Capsule().fill(Color(white: 0.3)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ScrollY: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// How far the page has scrolled (0 at rest). iOS 18+ reads it from the scroll view itself;
/// iOS 17 falls back to the preference read from the top of the content.
struct TrackScroll: ViewModifier {
    @Binding var y: CGFloat
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { g in
                g.contentOffset.y + g.contentInsets.top
            } action: { _, v in
                y = v
            }
        } else {
            content.onPreferenceChange(ScrollY.self) { y = $0 }
        }
    }
}

// MARK: - View 2 (Tesla-app style list)

/// Sizes, colours and spacing measured from the Tesla app (iPhone, 393 pt wide).
enum TeslaApp {
    static let bg = Color(red: 22 / 255, green: 23 / 255, blue: 24 / 255)
    static let panel = Color(red: 33 / 255, green: 34 / 255, blue: 35 / 255)
    static let amps = Color(red: 51 / 255, green: 51 / 255, blue: 51 / 255)
    static let track = Color(red: 44 / 255, green: 45 / 255, blue: 47 / 255)
    static let green = Color(red: 0, green: 226 / 255, blue: 134 / 255)          // battery %
    static let sliderGreen = Color(red: 1 / 255, green: 215 / 255, blue: 128 / 255)
    static let batteryBody = Color(red: 45 / 255, green: 47 / 255, blue: 52 / 255)
    static let title = Color(white: 0.953)        // #F3F3F3
    static let boxText = Color(white: 0.91)       // #E8E8E8
    static let grey = Color(white: 0.541)         // #8A8B8B
    static let boxGrey = Color(white: 0.52)       // #858585
    static let buttonText = Color(white: 0.48)    // #7A7B7B
    static let chevron = Color(white: 0.27)       // #454546
    static let icon = Color(red: 205 / 255, green: 206 / 255, blue: 208 / 255)   // top-row buttons, readable on the car
    static let margin: CGFloat = 30
}

struct CarView2: View {
    @ObservedObject var model: CarModel
    @ObservedObject var home: HomeModel
    @ObservedObject var myHome: MyHomeModel
    @Binding var path: [Route]
    var active = true
    var topInset: CGFloat = 42
    @State private var sliderLimit: Double?
    @State private var limitArmed = false     // press and hold 0.5 s before the limit slider moves
    @State private var scroll: CGFloat = 0
    @EnvironmentObject private var fx: PagerFX
    @State private var portAsk: PortAsk?
    @Environment(\.scenePhase) private var phase
    @State private var leftApp = false       // minimised since the last time the app was in front
    @AppStorage(ProductNames.carKey) private var carName = ""
    @State private var onScreen = true       // live copy of `active` for the delayed scroll reset
    @ObservedObject private var history = BatteryHistory.shared
    @ObservedObject private var drivingChargers = DrivingChargers.shared
    @AppStorage(TyreRanges.revKey) private var tyreRangesRev = 0
    private var c: CarSnapshot { model.car }
    typealias K = TeslaApp

    enum PortAsk: Identifiable { case open, unlock; var id: Self { self } }

    // Layout (points from the top of the page, the same reference as My Home's title):
    private let headerBottom: CGFloat = 105      // title, battery line, "remaining…" line
    private let buttonsTop: CGFloat = 356        // first thing that scrolls (icon row below the car)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let px = geo.frame(in: .global).minX
            ZStack(alignment: .top) {
                Color.clear
                    .task(id: meterLive) {
                        guard meterLive else { myHome.liveCarW = nil; return }   // never show an old reading later
                        while !Task.isCancelled {
                            await myHome.refresh()   // every 5 s, like My Home
                            try? await Task.sleep(nanoseconds: 5_000_000_000)
                        }
                    }
                Color.clear
                    .task(id: chargersLive) {
                        // The loop only looks at the saved position; Open Charge Map is read when a new area is due.
                        while chargersLive, !Task.isCancelled {
                            let car = model.car
                            await drivingChargers.update(lat: car.lat, lon: car.lon, heading: car.heading)
                            try? await Task.sleep(for: .seconds(5))
                        }
                    }
                // Background and car photo are drawn behind the pager (ContentView), so the swipe never cuts the car.
                Color.clear
                    .onAppear { if !fx.pagerDriven { fx.carX = px } }
                    .onChange(of: px) { _, v in if !fx.pagerDriven { fx.carX = v } }
                    .onChange(of: scroll) { _, v in fx.carScroll = v }

                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        GeometryReader { g in
                            Color.clear.preference(key: ScrollY.self, value: topInset - g.frame(in: .named("v2")).minY)
                        }
                        .frame(height: 0)
                        .id("top")
                        Color.clear.frame(height: buttonsTop)
                        ControlStrip(model: model)
                            .padding(.horizontal, 20)
                        if c.onAC {   // only while plugged into an AC charger (hidden unplugged and on DC fast chargers)
                            chargingPanel
                                .padding(.horizontal, 10)
                                .padding(.top, 19)
                        }
                        rows.padding(.top, 22)
                        carInfo.padding(.top, 20)
                        Text(model.error ?? model.updatedText + " · pull to refresh")
                            .font(.app(size: 11)).foregroundStyle(model.error == nil ? K.grey : CarColors.amber)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 24)
                            .padding(.top, 8)
                        Color.clear.frame(height: 66)   // the last line stops clear of the page dots
                    }
                }
                .coordinateSpace(name: "v2")
                .modifier(TrackScroll(y: $scroll))
                .scrollIndicators(.hidden)
                .contentMargins(.top, topInset, for: .scrollContent)   // at rest everything sits where it always did
                .refreshable { await model.refresh() }
                .alert(portAsk == .unlock ? "Unlock the charge cable?" : "Open the charge port?",
                       isPresented: Binding(get: { portAsk != nil }, set: { if !$0 { portAsk = nil } }),
                       presenting: portAsk) { a in
                    Button(a == .unlock ? "Unlock" : "Open") {
                        Task {
                            // Tessie open_charge_port opens the door, or unlocks the cable if the door is already open.
                            await model.send("open_charge_port", done: a == .unlock ? "Charge port unlocked" : "Charge port open") { $0.portOpen = true }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { a in
                    Text(a == .unlock ? "The cable is released so you can unplug it." : "The port door opens, ready for the cable.")
                }
                // Tesla app: rows keep scrolling up under the clock and fade away as they near the top of the
                // screen (gone 30 pt from the top, full again 60 pt lower) instead of being cut off.
                // At the bottom they run to the very edge of the screen, no fade.
                // (topInset is where the page starts, 17 pt above the safe area; the fade is fixed to the screen.)
                .mask {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: max(0, topInset - 12))
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: 60)
                        Color.black
                    }
                }
                .ignoresSafeArea(.container)
                .padding(.top, -topInset)   // the scroll view itself reaches the top of the screen
                // Swiped away to My Home: back to the top, so the car page always opens at the top.
                // Minimised: back to the resting position, so reopening never shows the rows scrolled up.
                // (A glance at Notification Centre or the app switcher alone keeps the place.)
                .onChange(of: phase) { _, p in
                    if p == .background { leftApp = true }
                    guard p == .background || (p == .active && leftApp) else { return }
                    var t = Transaction(); t.disablesAnimations = true
                    withTransaction(t) { proxy.scrollTo("top", anchor: .top) }
                    if p == .active { leftApp = false }
                }
                .onChange(of: active) { _, on in
                    // Back to the top only once the swipe has settled on another page (out of sight),
                    // and not if you've swiped back to My Car in the meantime.
                    onScreen = on
                    guard !on else { return }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(650))
                        guard !onScreen else { return }
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) { proxy.scrollTo("top", anchor: .top) }
                    }
                }
                }

                // Header: pinned; fades out as the shortcut row comes up to it (Tesla app), back in on the way down.
                // On screen the row's icons sit ~19 pt lower than `gap` says: start ~10 pt before they reach the
                // "Asleep · Parked" line, ~60% when they touch it, gone ~15 pt under it.
                let gap = (buttonsTop - scroll) - headerBottom
                let headerOpacity = Double(min(1, max(0, (gap + 34) / 25)))
                header(w)
                    .opacity(headerOpacity)
                    .allowsHitTesting(false)
                // ☰ (Tesla app, top right): My Car settings and backup.
                HStack {
                    Spacer()
                    Button { path.append(.menu) } label: { MenuGlyph() }
                        .buttonStyle(.plain)
                        .accessibilityLabel("My Vehicle settings")
                }
                .padding(.top, 24 + 16 - 23)
                .padding(.trailing, 17.5)   // centred where the Tesla app's ☰ is
                .opacity(headerOpacity)
                .allowsHitTesting(headerOpacity > 0.5)
            }
        }
    }

    // MARK: Header, sizes and positions measured from the Tesla app (build 114): 20.3 pt title, then the
    // battery line and the "remaining" line.

    private func header(_ w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(ProductNames.shown(carName, or: c.name))
                    .font(.app(size: PageTitle.size, weight: .semibold))
                    .kerning(PageTitle.kerning)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.trailing, 40)
                Spacer(minLength: 0)
            }
            .frame(height: 32)
            HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3.5).fill(K.batteryBody).frame(width: 36, height: 16)
                    RoundedRectangle(cornerRadius: 2).fill(socColor).frame(width: max(2, 32 * (c.soc ?? 0) / 100), height: 12).padding(.leading, 2)
                }
                .overlay(alignment: .trailing) { RoundedRectangle(cornerRadius: 1).fill(K.batteryBody).frame(width: 1.5, height: 5.5).offset(x: 2.5) }
                HStack(spacing: 6) {
                    Text("\(Int(c.soc ?? 0))%").font(.app(size: 14.3, weight: .semibold)).foregroundStyle(socColor)
                    if c.charging { Image(systemName: "bolt.fill").font(.system(size: 15.6)).foregroundStyle(K.green).padding(.leading, 5) }
                    Text("· \(c.rangeKm.map { "\(Int($0.rounded())) km" } ?? "—")").font(.app(size: 13, weight: .medium)).foregroundStyle(K.grey)
                }
            }
            .frame(height: 16)
            .padding(.top, 2.6)
            Text(subline).font(.app(size: 12.3, weight: .semibold)).foregroundStyle(K.grey)
                .lineLimit(1).minimumScaleFactor(0.8)     // shrinks only if a line is ever too long
                .frame(height: 16)
                .padding(.top, 8.7)
        }
        .padding(.leading, w * 0.07 + PageTitle.inset)
        .padding(.trailing, 18)
        .padding(.top, PageTitle.top)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let hhmm: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "HH:mm"; return f
    }()

    private static let dayMonth: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d MMM"; return f
    }()

    /// "22:26", "tomorrow 07:15" or "30 Nov, 07:15".
    private static func finishText(_ d: Date) -> String {
        let t = hhmm.string(from: d)
        if Calendar.current.isDateInToday(d) { return t }
        if Calendar.current.isDateInTomorrow(d) { return "tomorrow " + t }
        return dayMonth.string(from: d) + ", " + t
    }

    private var socColor: Color {
        if c.charging { return K.green }
        return (c.soc ?? 0) < 20 ? CarColors.amber : K.title
    }

    private var subline: String {
        if c.charging, let m = c.minutesToLimit, m > 0 {
            let mm = Int(m.rounded())
            let done = (c.updated ?? Date()).addingTimeInterval(m * 60)
            return (mm >= 60 ? "\(mm / 60)h \(mm % 60)m" : "\(mm)m") + " to charge limit · est. " + Self.finishText(done)
        }
        if c.chargingState == "Complete" { return "Charge complete" }
        let place = model.whereLine
        // "Driving · Kemaman" already says it: don't repeat "Driving" from the status word
        return (model.statusWord == "Driving" ? [place] : [model.statusWord, place]).joined(separator: " · ")
    }

    // MARK: Charging box (Tesla app: 10 pt margins, 4 pt corners, 178 + 1 + 46 pt)

    private var chargingPanel: some View {
        let limit = sliderLimit ?? model.pendingLimit ?? c.limit ?? 80
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    if limitArmed {
                        Text("Slide to set the limit").font(.app(size: 13, weight: .semibold)).foregroundStyle(K.boxText)
                    } else {
                        Text("Charge limit: \(Int(limit))%").font(.app(size: 13, weight: .semibold)).foregroundStyle(K.boxText)
                        Text("  ·  " + boxState).font(.app(size: 13, weight: .medium)).foregroundStyle(K.boxGrey).lineLimit(1)
                    }
                }
                .frame(height: 16)
                if c.charging {   // like the Tesla app: kW / amps / volts only while charging
                    Text(chargeLine).font(.app(size: 12, weight: .medium)).foregroundStyle(K.boxGrey).lineLimit(1)
                        .frame(height: 15)
                        .padding(.top, 6)
                }
                GeometryReader { g in
                    let w = g.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(K.track).frame(height: 4.4)
                        Capsule().fill(c.charging ? K.sliderGreen : (c.soc ?? 0) < 20 ? CarColors.amber : K.sliderGreen)
                            .frame(width: max(4, w * (c.soc ?? 0) / 100), height: 4.4)
                        Circle().fill(K.boxText).frame(width: limitArmed ? 19 : 15, height: limitArmed ? 19 : 15)
                            .overlay(Circle().stroke(.white, lineWidth: 1.5).padding(-3).opacity(limitArmed ? 1 : 0))
                            .offset(x: w * limit / 100 - (limitArmed ? 9.5 : 7.5))
                        if limitArmed {
                            Text("\(Int(limit))%").font(.app(size: 12, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color(white: 0.3)))
                                .fixedSize()
                                .offset(x: w * limit / 100 - 20, y: -24)
                        }
                    }
                    .frame(height: 30)
                    .contentShape(Rectangle())
                    // A quick swipe goes to the page swipe; press and hold half a second to move the limit.
                    .gesture(LongPressGesture(minimumDuration: 0.5).sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { v in
                            guard case .second(true, let drag) = v else { return }
                            if !limitArmed {
                                limitArmed = true
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            }
                            if let drag { sliderLimit = min(max((drag.location.x / w * 100).rounded(), 50), 100) }
                        }
                        .onEnded { _ in
                            if let s = sliderLimit { model.setLimit(s) }
                            sliderLimit = nil
                            limitArmed = false
                        })
                }
                .frame(height: 30)
                .padding(.top, 12.7)
                let amps = Int(c.chargeAmps ?? Double(c.ampsCap))
                HStack {
                    // 5–32 A: no left arrow at 5 A, no right arrow at 32 A.
                    Button { Task { await model.setAmps(amps - 1) } } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 45)
                    }
                    .opacity(amps <= 5 ? 0 : 1).disabled(amps <= 5)
                    Spacer()
                    Text("\(amps) A").font(.app(size: 13, weight: .semibold)).foregroundStyle(K.boxText)
                    Spacer()
                    Button { Task { await model.setAmps(amps + 1) } } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 45)
                    }
                    .opacity(amps >= c.ampsCap ? 0 : 1).disabled(amps >= c.ampsCap)
                }
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(K.grey)
                .padding(.horizontal, 2)
                .frame(height: 45)
                .background(RoundedRectangle(cornerRadius: 7).fill(K.amps))
                .buttonStyle(.plain)
                .padding(.top, 14.6)
            }
            .padding(.horizontal, 20)
            .padding(.top, 15)
            .padding(.bottom, 25)
            .frame(height: c.charging ? 178.3 : 158.3, alignment: .top)   // shorter when the kW / amps line is hidden
            let full = (c.soc ?? 0) >= limit
            // Left: stop while charging; start only with the cable in and room below the limit.
            let left: String? = c.charging ? "Stop Charging" : (c.cableConnected && !full ? "Start Charging" : nil)
            // Right: unlock when the port is open / cable in; open otherwise (hidden once full with no cable).
            let unlock = c.portOpen || c.cableConnected
            let right: String? = full && !c.cableConnected ? nil : (unlock ? "Unlock Charge Port" : "Open Charge Port")
            if left != nil || right != nil {
                Rectangle().fill(K.bg).frame(height: 1)
                HStack(spacing: 0) {
                    if let left { panelButton(left) { Task { await model.run(.charge) } } }
                    if left != nil && right != nil { Rectangle().fill(K.bg).frame(width: 1) }
                    if let right { panelButton(right) { portAsk = unlock ? .unlock : .open } }
                }
                .frame(height: 46)
            }
        }
        .background(RoundedRectangle(cornerRadius: 4).fill(K.panel))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private var boxState: String {
        switch c.chargingState {
        case "Charging": return "Charging"
        case "Complete": return "Complete"
        case "NoPower": return "No power"
        default: return c.cableConnected ? "Plugged in" : "Not plugged in"
        }
    }

    private var chargeLine: String {
        var parts: [String] = []
        if let p = c.chargerPowerKW, c.charging { parts.append("\(Int(p.rounded())) kW") }
        if let e = c.energyAddedKWh, e > 0 { parts.append(String(format: "+%.0f kWh", e)) }
        if let a = c.chargeAmps { parts.append("\(Int(a))/\(Int(c.chargeAmpsMax ?? a))A") }
        if let v = c.chargerVoltage, v > 0 { parts.append("\(Int(v))V") }
        if parts.isEmpty { parts.append(c.cableConnected ? "Plugged in" : "Unplugged") }
        return parts.joined(separator: "  ·  ")
    }

    private func panelButton(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.app(size: 13, weight: .medium)).foregroundStyle(K.buttonText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Rows (title ≈17 pt, grey line 12 pt, text at 64 pt, one-line 60 pt, two-line 76 pt)

    private var rows: some View {
        let h = model.health
        let health = [h.healthPercent.map { String(format: "Health %.0f%%", $0) },
                      h.maxRangeKm.map { "Max \(Int($0.rounded())) km" },
                      h.cycles(lifetimeKWh: c.lifetimeKWh).map { "\(Int($0.rounded())) cycles" }].compactMap { $0 }
        let tyres = c.tyres.map { $0.map { String(format: "%.1f", $0) } ?? "–" }.joined(separator: " · ") + " bar"
        let street = c.address?.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) }
        return VStack(spacing: 0) {
            row("car.side", "Controls", nil) { path.append(.carDetail(.controls)) }
            row(c.climateOn ? "fanblades.fill" : "fanblades", "Climate", climateSub) { path.append(.carDetail(.climate)) }
            row(c.charging ? "bolt.fill" : "bolt", "Charging",
                drivingNow ? drivingChargers.line(lat: c.lat, lon: c.lon) : chargingSub, rich: drivingNow ? nil : chargingNow,
                iconColor: c.charging ? TSurface.green : nil) { path.append(.charging) }
            row("minus.plus.batteryblock", "Battery", health.isEmpty ? "—" : health.joined(separator: " · "), rich: batteryLine) { path.append(.carDetail(.battery)) }
            row("circle.circle", "Tyres", tyres, rich: tyreLine) { path.append(.carDetail(.tyres)) }
            row("lock.shield", "Security", [c.locked == true ? "Locked" : "Unlocked", c.anyWindowOpen ? "Window open" : "Windows closed",
                                            "Sentry \(c.sentry ? "on" : "off")"].joined(separator: " · ")) { path.append(.carDetail(.security)) }
            row("location.north.fill", "Location", locationLine(street)) { path.append(.carDetail(.location)) }
        }
    }

    // MARK: Bottom block (Tesla app: divider, model name, trim, km / VIN / software, two pill buttons)

    /// The Model 3 badge (same width as the VIN line); other models keep the spaced-out name.
    @ViewBuilder private var modelBadge: some View {
        if c.modelName == "MODEL 3", UIImage(named: "ModelWordmark") != nil {
            Image("ModelWordmark").resizable().scaledToFit().frame(width: 133, alignment: .leading)
        } else {
            Text(c.modelName).font(.app(size: 14, weight: .semibold)).kerning(4.5).foregroundStyle(TeslaApp.title)
        }
    }

    private var carInfo: some View {
        let vin = c.vin ?? model.vin
        let lines = [c.odometerKm.map { "\($0.formatted(.number.precision(.fractionLength(0)))) km" },
                     vin.map { "VIN: " + $0 },
                     c.software.map { "Software: " + $0 }].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color(white: 0.133)).frame(height: 1)
            modelBadge
                .padding(.top, 29)
            if let t = c.trimName {
                Text(t).font(.app(size: 13, weight: .semibold)).foregroundStyle(K.grey).padding(.top, 10)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines, id: \.self) {
                    Text($0).font(.app(size: 10.5, weight: .semibold)).foregroundStyle(K.grey).frame(height: 13, alignment: .leading)
                }
            }
            .padding(.top, 22)
            HStack(spacing: 10) {
                pill("Copy VIN") {
                    UIPasteboard.general.string = vin
                    model.show("VIN copied")
                }
                pill("Open Tessie") {
                    if let u = URL(string: "https://dash.tessie.com") { UIApplication.shared.open(u) }
                }
            }
            .padding(.top, 26)
        }
        .padding(.horizontal, K.margin)
        .padding(.bottom, 18)
    }

    private func pill(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.app(size: 13, weight: .medium)).foregroundStyle(Color(white: 0.59))
                .padding(.horizontal, 10).frame(height: 25)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(red: 42 / 255, green: 43 / 255, blue: 45 / 255)))
        }
        .buttonStyle(.plain)
    }

    /// Under "Charging": the Home Assistant charging mode; Routine shows tonight's start and ready time.
    /// Keeps the meter reading live while this page shows a charge at home.
    private var meterLive: Bool { active && phase == .active && c.charging && model.isHome }

    private var drivingNow: Bool { model.statusWord == "Driving" }

    /// Driving, with My Car in front.
    private var chargersLive: Bool { drivingNow && active && path.isEmpty && phase == .active }

    /// While charging: "7.2 kW · 62% solar · +18 kWh this session" (solar share only at home, from Home Assistant).
    private var chargingNow: Text? {
        guard c.charging else { return nil }
        var parts: [String] = []
        if model.isHome, let s = myHome.solarW {
            let supply = max(s, 0) + max(myHome.gridW ?? 0, 0)
            if supply > 50 { parts.append("\(Int((max(s, 0) / supply * 100).rounded()))% solar") }
        }
        if let e = c.energyAddedKWh { parts.append(String(format: "+%.0f kWh this session", e)) }
        // At home: the Wall Connector's meter, as under Model 3 on My Home. Public / Supercharger (or no meter reading): Tessie.
        let meterKW = model.isHome ? myHome.liveCarW.map { MyHomeModel.kw($0) + " kW" } : nil
        let kw = meterKW ?? c.chargerPowerKW.map { String(format: "%.1f kW", $0) } ?? "Charging"
        return Text(([kw] + parts).joined(separator: " · ")).foregroundColor(K.grey)
    }

    /// "08:00" today, otherwise "Sat 08:00".
    private static func day(_ d: Date) -> String {
        let t = hhmm.string(from: d)
        if Calendar.current.isDateInToday(d) { return t }
        return d.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "en_GB"))) + " " + t
    }

    private var chargingSub: String? {
        // Away from home the modes wait: nothing starts at a hotel, so no start time is shown.
        if c.lat != nil, !model.isHome, let m = home.chargingMode {
            if let lim = c.limit, let soc = c.soc, soc >= lim - 0.5 { return "Ready to go · at \(Int(lim.rounded()))% limit" }
            if m == "Off" { return "Off · no charging required" }
            return "Away · " + m + " resumes at home"
        }
        if let t = home.trip, t.ready > Date() {
            if let soc = c.soc, soc >= t.limit - 0.5 { return "Ready to go · at \(Int(t.limit.rounded()))% limit" }
            // An old or already passed start time isn't shown.
            let start = t.start.flatMap { $0 > Date() && $0 < t.ready ? "Starts " + Self.hhmm.string(from: $0) + " · " : nil }
            return "Trip · " + (start ?? "") + "Ready " + Self.day(t.ready)
        }
        guard let m = home.chargingMode else { return nil }
        if let lim = c.limit, let soc = c.soc, soc >= lim - 0.5 {
            return "Ready to go · at \(Int(lim.rounded()))% limit"
        }
        switch m {
        case "Routine":
            let h = Calendar.current.component(.hour, from: Date())
            guard h >= 19 || h < 7, !HomeMath.isNoChargeNight(Date(), calendar: .current) else {
                return "Charges from excess solar at home"
            }
            let start = (home.active ? home.scheduledStart : nil) ?? home.plannedStart()
            let r = home.readyMinutes
            return "Starts " + Self.hhmm.string(from: start) + " · Ready by " + String(format: "%02d:%02d", r / 60, r % 60)
        case "Excess Solar": return "Charges from excess solar at home"
        case "Fast": return "Fast · charges at \(c.ampsCap)A when plugged in"
        case "Off": return "Off · no charging required"
        default: return ChargingMode.named(m).title
        }
    }

    /// "Health 99.5% · Max 615 km · 31 cycles · 12 mV": health amber below 80 %, red below 70 %;
    /// the cell gap amber or red only when the latest parked reading needs attention.
    private var batteryLine: Text? {
        let h = model.health
        guard let hp = h.healthPercent else { return nil }
        let healthCol: Color = hp < 70 ? CarColors.red : (hp < 80 ? CarColors.amber : K.grey)
        var t = Text(String(format: "Health %.0f%%", hp)).foregroundColor(healthCol)
        if let r = h.maxRangeKm { t = t + Text(" · Max \(Int(r.rounded())) km").foregroundColor(K.grey) }
        if let cy = h.cycles(lifetimeKWh: c.lifetimeKWh) { t = t + Text(" · \(Int(cy.rounded())) cycles").foregroundColor(K.grey) }
        if let cell = history.latestParked {
            t = t + Text(" · ").foregroundColor(K.grey)
                + Text("\(Int(cell.mv.rounded())) mV").foregroundColor(CellStatus(cell).rowColor ?? K.grey)
        }
        return t
    }

    /// Each tyre in its own colour: grey normal, orange low or high, red very low.
    private var tyreLine: Text {
        _ = tyreRangesRev   // redraw when the colour ranges change
        var t = Text("")
        for i in 0..<4 {
            let v = c.tyres[i]
            t = t + Text(v.map { String(format: "%.1f", $0) } ?? "–").foregroundColor(CarModel.tyreColor(v, normal: K.grey))
            t = t + Text(i < 3 ? " · " : " bar").foregroundColor(K.grey)
        }
        return t
    }

    /// "Kuantan · Home", "Kemaman · PGB TSET"; when the place is just the town again, the state instead ("Cukai · Terengganu").
    private func locationLine(_ town: String?) -> String {
        let parts = (c.address ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var second = model.placeWord
        if let town, second.caseInsensitiveCompare(town) == .orderedSame {
            second = parts.count > 1 ? parts[1] : ""
        }
        return [town, second.isEmpty ? nil : second].compactMap { $0 }.joined(separator: " · ")
    }

    private var climateSub: String { "\(c.climateOn ? "On" : "Off") · Interior \(deg0(c.insideC)) · Exterior \(deg0(c.outsideC))" }

    private func row(_ icon: String, _ title: String, _ sub: String?, tag: String? = nil, rich: Text? = nil, iconColor: Color? = nil,
                     _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon).font(.system(size: 20)).foregroundStyle(iconColor ?? K.grey)
                    .frame(width: 44)
                    .padding(.leading, 15)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.app(size: 16, weight: .semibold)).foregroundStyle(K.title)
                    if let rich {
                        rich.font(.app(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                    } else if let sub {
                        (Text(sub).foregroundColor(K.grey) + Text(tag.map { "  · \($0)" } ?? "").foregroundColor(CarColors.amber))
                            .font(.app(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                .padding(.leading, 5)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(K.chevron)
                    .padding(.trailing, 34)
            }
            .frame(minHeight: sub == nil ? 60 : 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func deg(_ v: Double?) -> String { v.map { String(format: "%.1f°C", $0) } ?? "—" }
    private func deg0(_ v: Double?) -> String { v.map { String(format: "%.0f°C", $0) } ?? "—" }
}

// MARK: - Detail pages (opened from View 2's rows)

/// Controls, top right: Wake and Autogate.
struct ControlsTopButtons: View {
    @ObservedObject var model: CarModel
    var body: some View {
        HStack(spacing: 22) {
            button(.wake, "Wake vehicle") {
                Image(systemName: "power").font(.system(size: 21.7, weight: .medium)).foregroundStyle(Color(white: 0.59))
            }
            button(.gate, "Autogate") {
                if let km = model.kmFromHome, !model.gateSent {
                    // Away: dimmed, with how far the vehicle is from home.
                    VStack(spacing: 1) {
                        GateGlyph(size: 22.5, color: Color(white: 0.59)).opacity(0.4)
                        Text(CarModel.kmText(km)).font(.app(size: 9, weight: .medium))
                            .foregroundStyle(Color(white: 0.5)).lineLimit(1).fixedSize()
                    }
                    .offset(y: 5)
                } else {
                    GateGlyph(size: 22.5, color: model.gateSent ? TSurface.green : Color(white: 0.59))
                }
            }
        }
    }

    private func button<V: View>(_ c: CarControl, _ label: String, @ViewBuilder _ icon: () -> V) -> some View {
        Button { model.tap(c) } label: {
            ZStack {
                if model.busy == c { ProgressView().tint(.white) } else { icon() }
            }
            .frame(width: 30, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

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
            let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "HH:mm"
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
