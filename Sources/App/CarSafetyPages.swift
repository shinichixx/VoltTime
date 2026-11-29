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

// MARK: - Location

struct CarLocationPage: View {
    @ObservedObject var model: CarModel
    @State private var camera: MapCameraPosition = .automatic
    @State private var lines: [String] = []
    @State private var geocodedFor = ""
    @State private var area: String?          // area name from the address lookup, e.g. "Kampung Geliga Besar"
    private var c: CarSnapshot { model.car }

    /// Home · Tessie's saved place while parked there · otherwise the area the car is in.
    private var title: String {
        if model.isHome && !model.driving { return "Home" }
        if !model.driving, let s = c.savedLocation, !s.isEmpty, !s.localizedCaseInsensitiveContains("home") { return s }
        return area ?? model.townWord ?? "Away"
    }
    typealias K = TeslaApp

    private var coord: CLLocationCoordinate2D? {
        guard let la = c.lat, let lo = c.lon else { return nil }
        return CLLocationCoordinate2D(latitude: la, longitude: lo)
    }

    private func carRegion(_ co: CLLocationCoordinate2D) -> MapCameraPosition {
        .region(MKCoordinateRegion(center: co, latitudinalMeters: 450, longitudinalMeters: 450))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                map
                HStack(alignment: .center, spacing: 10) {
                    Text(title).font(.app(size: 26, weight: .semibold)).foregroundStyle(K.title).lineLimit(1)
                    Text(tag.0).font(.app(size: 12, weight: .medium)).foregroundStyle(tag.1)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().fill(K.track))
                }
                .padding(.top, 18)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(addressLines, id: \.self) { Text($0) }
                }
                .font(.app(size: 15)).foregroundStyle(Color(white: 0.85))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .textSelection(.enabled)

                // Exact position, 5 decimals (about 1 m)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("GPS").font(.app(size: 11, weight: .semibold)).kerning(0.6).foregroundStyle(K.grey)
                        Text(gpsText).font(.app(size: 17, weight: .regular).monospacedDigit()).foregroundStyle(K.title)
                    }
                    Spacer()
                    Button {
                        UIPasteboard.general.string = gpsText
                        model.show(Banner(title: "Coordinates copied", detail: gpsText, icon: "doc.on.doc", tint: TSurface.green))
                    } label: {
                        Text("Copy").font(.app(size: 13, weight: .medium)).foregroundStyle(K.title)
                            .frame(width: 66, height: 32).background(Capsule().fill(K.track))
                    }
                    .buttonStyle(.plain)
                    .disabled(coord == nil)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 12).fill(K.panel))
                .padding(.top, 18)

                HStack(spacing: 10) {
                    Button(action: openMaps) { big("Open in Maps") }.buttonStyle(.plain).disabled(coord == nil)
                    ShareLink(item: shareText) { big("Share") }.disabled(coord == nil)
                }
                .padding(.top, 12)

                Text(updated).font(.app(size: 12)).foregroundStyle(K.grey).padding(.top, 14)
                Spacer(minLength: 40)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
        .fadeUnderBar()
        .task(id: "\(c.lat ?? 0),\(c.lon ?? 0)") {
            if let co = coord { camera = carRegion(co) }
            await geocode()
        }
    }

    private var map: some View {
        ZStack(alignment: .bottomTrailing) {
            if let co = coord {
                Map(position: $camera, interactionModes: [.pan, .zoom]) {
                    Annotation("", coordinate: co, anchor: .center) {
                        ZStack {
                            Circle().fill(CarColors.red).frame(width: 34, height: 34)
                                .overlay(Circle().stroke(.white, lineWidth: 3))
                                .shadow(color: .black.opacity(0.5), radius: 4)
                            Image(systemName: "location.north.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(c.heading ?? 0))   // points the way the car faces
                        }
                    }
                }
                .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                .mapControls { }
                .environment(\.colorScheme, .dark)
                Button { withAnimation { camera = carRegion(co) } } label: {
                    Image(systemName: "location.fill").font(.system(size: 15)).foregroundStyle(.white)
                        .frame(width: 40, height: 40).background(Circle().fill(Color.black.opacity(0.7)))
                }
                .buttonStyle(.plain)
                .padding(12)
            } else {
                Color(red: 0.06, green: 0.08, blue: 0.07)
                Text("No position yet").font(.app(size: 13)).foregroundStyle(K.grey)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func big(_ t: String) -> some View {
        Text(t).font(.app(size: 15, weight: .medium)).foregroundStyle(K.title)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 12).fill(K.panel))
    }

    private var tag: (String, Color) {
        if c.charging { return ("Charging", TSurface.green) }
        if ["D", "R", "N"].contains(c.gear) || (c.speedKmh ?? 0) > 0 { return ("Driving", K.title) }
        return ("Parked", K.grey)
    }

    private var gpsText: String {
        guard let la = c.lat, let lo = c.lon else { return "—" }
        return String(format: "%.5f, %.5f", la, lo)
    }

    private var addressLines: [String] {
        if !lines.isEmpty { return lines }
        if let a = c.address, !a.isEmpty { return [a] }
        return ["Address not available"]
    }

    private var shareText: String {
        var t = ProductNames.car(c.name) + " · " + title + "\n" + addressLines.joined(separator: "\n")
        if let la = c.lat, let lo = c.lon {
            t += "\n" + gpsText + "\nhttps://maps.apple.com/?ll=\(String(format: "%.5f,%.5f", la, lo))&q=\(ProductNames.car(c.name).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Vehicle")"
        }
        return t
    }

    private var updated: String {
        guard let u = c.located ?? c.updated else { return "" }
        return "Updated " + u.formatted(date: .omitted, time: .shortened)
    }

    private func openMaps() {
        guard let co = coord else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: co))
        item.name = ProductNames.car(c.name)
        item.openInMaps()
    }

    /// Full street address from the exact position (Apple's lookup); Tessie's address if that fails.
    private func geocode() async {
        guard let la = c.lat, let lo = c.lon else { return }
        let key = String(format: "%.5f,%.5f", la, lo)
        guard key != geocodedFor else { return }
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: la, longitude: lo),
                                                                       preferredLocale: Locale(identifier: "en_MY")).first else { return }
        let street = [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let first = [street.isEmpty ? p.name : street, p.subLocality].compactMap { $0 }.filter { !$0.isEmpty }
        let town = [p.postalCode, p.locality].compactMap { $0 }.joined(separator: " ")
        let second = [town, p.administrativeArea, p.country].compactMap { $0 }.filter { !$0.isEmpty }
        let out = [first.joined(separator: ", "), second.joined(separator: ", ")].filter { !$0.isEmpty }
        if !out.isEmpty { lines = out; geocodedFor = key }
        area = [p.subLocality, p.locality, p.name].compactMap { $0 }.first { !$0.isEmpty }
    }
}
