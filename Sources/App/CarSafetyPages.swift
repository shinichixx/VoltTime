import SwiftUI
import MapKit
import CoreLocation

// Security and Location pages (opened from the car page rows).

// MARK: - Security

/// The car from above (the Tyres photo) with what is open on and around it; the modes below the fold;
/// Flash, Honk and Boombox pinned at the bottom. Points on a 393 pt wide screen.
struct CarSecurityPage: View {
    @ObservedObject var model: CarModel
    private var c: CarSnapshot { model.car }
    typealias K = TeslaApp

    var body: some View {
        GeometryReader { g in
            let k = g.size.width / 393
            ScrollView {
                VStack(spacing: 0) {
                    // At least as tall as the screen above the bar, so the modes start out of sight.
                    car(k).frame(height: max(665 * k, g.size.height - 40), alignment: .top)
                    modeRow(k, AnyView(SentryGlyph(on: c.sentry, size: 22 * k, color: K.grey)),
                            "Sentry Mode", "Cameras watch the vehicle when parked", c.sentry, .sentry)
                    modeRow(k, glyph("person.badge.key", k), "Valet Mode", "Limits speed, locks the glovebox", c.valet, .valet)
                    modeRow(k, glyph("person.2", k), "Guest Mode", "Hides your data for another driver", c.guest == true, .guest)
                    row(k, glyph("key", k), "Keyless Driving", "Drive without the phone key for 2 min") {
                        Button { model.tap(.keyless) } label: {
                            Text(model.busy == .keyless ? "…" : "Start")
                                .font(.app(size: 10 * k, weight: .semibold)).foregroundStyle(K.title)
                                .frame(width: 63 * k, height: 28 * k)
                                .background(Capsule().fill(K.track))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 12)
                }
                .frame(maxWidth: .infinity)
            }
            .fadeUnderBar()
            .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
        }
    }

    private func car(_ k: CGFloat) -> some View {
        let unlocked = c.locked == false
        return ZStack(alignment: .topLeading) {
            Color.clear
            if let img = UIImage(named: "controls_car.jpg") {
                Image(uiImage: img).resizable()
                    .frame(width: 393 * k, height: 1850.0 / 3 * k)
                    .offset(y: 6 * k)
                    .accessibilityHidden(true)
            }
            state(k, c.frunkOpen ? "Open" : "Closed", "Frunk", open: c.frunkOpen, onCar: true)
                .position(x: 196.5 * k, y: 114 * k)
            lock(k, unlocked: unlocked).position(x: 196.5 * k, y: 303 * k)
            state(k, c.trunkOpen ? "Open" : "Closed", "Trunk", open: c.trunkOpen, onCar: true)
                .position(x: 196.5 * k, y: 509 * k)
            ForEach(0..<4, id: \.self) { i in
                let value = c.doorOpen(i) ? "Open" : (c.windowsOpen[i] ? "Window" : "Closed")
                state(k, value, ["Front Left", "Front Right", "Rear Left", "Rear Right"][i],
                      open: value != "Closed", onCar: false)
                    .position(x: (i % 2 == 0 ? 41.5 : 351.5) * k, y: (i < 2 ? 282 : 392) * k)
            }
        }
        .frame(width: 393 * k)
    }

    /// Status over its name, with the Controls page's outer glow (orange when open).
    private func state(_ k: CGFloat, _ value: String, _ name: String, open: Bool, onCar: Bool) -> some View {
        VStack(spacing: 2 * k) {
            Text(value).font(.app(size: (onCar ? 15 : 16) * k, weight: .semibold))
                .foregroundStyle(open ? CarColors.orange : K.title)
            Text(name).font(.app(size: 10 * k, weight: .medium))
                .foregroundStyle(onCar ? Color(white: 0.75) : K.grey)
        }
        .lineLimit(1)
        .modifier(OrangeGlow(on: open))
        .modifier(DarkGlow(on: !open))
        .accessibilityElement(children: .combine)
    }

    private func lock(_ k: CGFloat, unlocked: Bool) -> some View {
        // Tessie sometimes only says that some door is open, not which.
        let someDoor = c.doors == nil && c.doorsOpen
        return Button { model.tap(.lock) } label: {
            VStack(spacing: 6 * k) {
                Group {
                    if model.busy == .lock { ProgressView().tint(.white) }
                    else { Image(systemName: unlocked ? "lock.open.fill" : "lock.fill").font(.system(size: 29 * k)) }
                }
                .frame(height: 34 * k)
                Text(unlocked ? "Unlocked" : "Locked").font(.app(size: 12 * k, weight: .semibold))
                if someDoor {
                    Text("A door is open").font(.app(size: 10 * k, weight: .medium)).foregroundStyle(CarColors.orange)
                }
            }
            .foregroundStyle(unlocked ? CarColors.orange : Color(white: 0.86))
            .modifier(OrangeGlow(on: unlocked))
            .modifier(DarkGlow(on: !unlocked))
            .frame(minWidth: 70 * k)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func glyph(_ name: String, _ k: CGFloat) -> AnyView {
        AnyView(Image(systemName: name).font(.system(size: 19 * k)).foregroundStyle(K.grey))
    }

    /// A Tesla app row: 70 pt tall, icon centred at 33 pt, text from 58 pt.
    private func row<T: View>(_ k: CGFloat, _ icon: AnyView, _ title: String, _ sub: String,
                              @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 0) {
            icon.frame(width: 26 * k).padding(.leading, 20.3 * k)
            VStack(alignment: .leading, spacing: 3 * k) {
                Text(title).font(.app(size: 12.4 * k, weight: .medium)).foregroundStyle(K.title)
                Text(sub).font(.app(size: 10 * k, weight: .medium)).foregroundStyle(K.grey)
            }
            .padding(.leading, 12 * k)
            Spacer(minLength: 8)
            trailing().padding(.trailing, 20 * k)
        }
        .frame(height: 70 * k)
    }

    private func modeRow(_ k: CGFloat, _ icon: AnyView, _ title: String, _ sub: String, _ on: Bool, _ control: CarControl) -> some View {
        row(k, icon, title, sub) {
            if model.busy == control {
                ProgressView().tint(.white).frame(width: 63 * k, height: 28 * k)
            } else {
                // Valet asks first (Quick controls setting); Sentry goes straight away.
                Button { model.tap(control) } label: {
                    Capsule().fill(on ? TSurface.green : Color(white: 0.557))
                        .frame(width: 63 * k, height: 28 * k)
                        .overlay(alignment: on ? .trailing : .leading) {
                            Capsule().fill(.white).frame(width: 37 * k, height: 24 * k).padding(2 * k)
                        }
                        .animation(.easeInOut(duration: 0.2), value: on)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(on ? "On" : "Off")
            }
        }
    }

    private var buttons: some View {
        HStack(alignment: .top, spacing: 0) {
            SecurityButton(title: "Flash", art: "ctl_flash", busy: model.busy == .flash) { model.tap(.flash) }
            SecurityButton(title: "Honk", art: "ctl_honk", busy: model.busy == .honk) { model.tap(.honk) }
            SecurityButton(title: "Boombox", symbol: "speaker.wave.2.fill", busy: model.busy == .boombox) { model.tap(.boombox) }
        }
        .padding(.top, 8).padding(.bottom, 8)
        .background(TSurface.page.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            // Same fade as above the Climate sheet.
            LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .top, endPoint: .bottom)
                .frame(height: 100.0 / 3).offset(y: -100.0 / 3).allowsHitTesting(false)
        }
    }
}

/// A bottom-bar button as on the Battery page; glows orange for a second when pressed.
private struct SecurityButton: View {
    let title: String
    var art: String? = nil
    var symbol: String? = nil
    let busy: Bool
    let action: () -> Void
    @State private var lit = false
    @State private var off: Task<Void, Never>?

    var body: some View {
        let col = lit ? CarColors.orange : Color(white: 0.55)
        Button {
            action()
            lit = true
            off?.cancel()
            off = Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { lit = false }
            }
        } label: {
            VStack(spacing: 8) {
                Group {
                    if busy { ProgressView().tint(.white) }
                    else if let art, let img = UIImage(named: art + ".png") {
                        Image(uiImage: img).renderingMode(.template)
                    } else if let symbol {
                        Image(systemName: symbol).font(.system(size: 23))
                    }
                }
                .modifier(OrangeGlow(on: lit))
                .frame(height: 32)
                Text(title).font(.app(size: 10.7, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(col)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}


/// Top right of the Security page, on the title's line: a softly glowing green shield with a tick,
/// shown only while the car is locked and everything (doors, frunk, trunk, windows) is closed.
struct SecuredBadge: View {
    @ObservedObject var model: CarModel
    private var secured: Bool {
        let c = model.car
        return c.locked == true && !c.frunkOpen && !c.trunkOpen && !c.doorsOpen
            && !c.anyWindowOpen && !(0..<4).contains { c.doorOpen($0) }
    }

    var body: some View {
        Image(systemName: "checkmark.shield")
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(Color(red: 0.55, green: 0.94, blue: 0.67))
            .shadow(color: Color(red: 0.18, green: 0.9, blue: 0.39).opacity(0.95), radius: 4)
            .shadow(color: Color(red: 0.18, green: 0.9, blue: 0.39).opacity(0.6), radius: 10)
            .opacity(secured ? 1 : 0)
            .animation(.easeInOut(duration: 0.6), value: secured)
            .accessibilityLabel("Secured")
            .accessibilityHidden(!secured)
    }
}
