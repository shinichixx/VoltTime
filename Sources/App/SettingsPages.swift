import SwiftUI

/// Pages pushed from My Home.
enum Route: Hashable {
    case charging, chargeHistory, chargeCost, chargerMap
    case costDetail(CostKind)
    case energy, settings, tripCharge, vehicleCharging, ratePlan, chargeDetails, homeAssistant, charge, impact, energyGraph, calibration
    case menu, carDetail(CarDetail), energyView(EnergyComponent)
    case chargeSession(Double)   // a Charge History session, by its start time
    case backup   // opened by the weekly reminder
}

// MARK: - Shared dark building blocks

extension View {
    /// Dark page with our own slim top bar (Tesla app): thin grey back arrow, small centred title, optional
    /// item on the right. Replaces the system bar, which is much taller on iOS 26.
    func teslaPage(_ title: String, subtitle: String? = nil, black: Bool = false, lowered: Bool = false, product: Bool = false, trailing: AnyView? = nil, drop: CGFloat? = nil, tesla: Bool = false, car: Bool = false, fade: Bool = true) -> some View {
        let bg = black ? TSurface.page : TeslaDark.bg
        // Every page fades under the top bar once scrolled; pages with their own fade pass `fade: false`.
        return Group { if fade { self.fadeUnderBar(bg) } else { self } }
            .background(bg.ignoresSafeArea())
            .navigationTitle(title)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                TeslaTopBar(title: title, subtitle: subtitle, trailing: trailing, background: bg, lowered: lowered, product: product, drop: drop, tesla: tesla, car: car)
            }
    }

}

/// The slim top bar: 32 pt under the status bar; content starts right below it.
struct TeslaTopBar: View {
    let title: String
    var subtitle: String? = nil
    let trailing: AnyView?
    let background: Color
    var lowered = false   // Menu and My Products: title 22 pt lower, back arrow 11 pt further in (Tesla app)
    var product = false   // a product's page: the Tesla app's smaller header
    var drop: CGFloat? = nil   // Connection: title and arrow placed as on the Tesla app's User Access page
    var tesla = false   // Settings: lower, larger title and a white back arrow (Tesla app)
    var car = false     // Controls and Tyres: title, arrow and icons where the Tesla app has them
    /// Every page except a product's own page shares the Settings look: same title size, arrow position and height.
    private var std: Bool { !product }

    var body: some View {
        ZStack {
            VStack(spacing: product ? 6 : 4) {
                Text(title).font(.app(size: std ? 15.5 : 14.5, weight: .semibold)).foregroundStyle(.white)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.app(size: product ? 10.4 : 11, weight: product ? .semibold : .medium)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 64)
            HStack(spacing: 0) {
                PlainBackButton(small: product, tesla: std).padding(.leading, std ? 30 : 26)
                Spacer()
                if let trailing { trailing.padding(.trailing, car ? 29.7 : product ? 9 : 18).offset(y: car ? 2.3 : 0) }
            }
        }
        .frame(height: 32)
        .padding(.top, 22)   // one height for every page's title and back arrow
        .frame(maxWidth: .infinity)
        .background(background.ignoresSafeArea(edges: .top))
    }
}

/// 7 × 13 pt chevron in mid grey, like the Tesla app; the tap area stays 44 pt.
struct PlainBackButton: View {
    var small = false
    var tesla = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { dismiss() } label: {
            BackChevron()
                .stroke(tesla ? Color(white: 0.95) : Color(white: 0.54), style: StrokeStyle(lineWidth: tesla ? 2.3 : small ? 1.5 : 1.8, lineCap: .round, lineJoin: .round))
                .frame(width: tesla || small ? 6 : 7.5, height: tesla ? 12 : small ? 11 : 13.5)
                .frame(width: 44, height: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
    }
}

struct BackChevron: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.midY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        return p
    }
}

/// Keeps the swipe-from-the-edge back gesture working with the system back button hidden.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}

// MARK: - How tonight's charge works (the (i) beside Sat–Wed)

struct ChargeHowSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("How tonight's charge works").font(.app(size: 17, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color(white: 0.24)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 14)
            ScrollView {
                VStack(spacing: 0) {
                    row("bell", "Plugged in after 7pm, Sat–Wed", "Asked at your reminder times and when you plug in")
                    row("mappin.and.ellipse", Destinations.shared.summary, "Tomorrow's destination can also be edited in Main Menu › My Products › Ultra Rouge. No answer by 10pm means \(Destinations.shared.defaultText)")
                    row("clock", "The vehicle's schedule is set for you", "Mon–Wed never before 10:15pm. Backup start after 5 min")
                    row("slider.horizontal.3", "Routine mode only", "Change it with the mode buttons above", last: true)
                }
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .presentationBackground(Color(red: 0.133, green: 0.137, blue: 0.149))
        .preferredColorScheme(.dark)
    }

    private func row(_ icon: String, _ title: String, _ detail: String, last: Bool = false) -> some View {
        TRow(title, icon: icon, subtitle: detail, last: last) { EmptyView() }
    }
}

// MARK: - Settings (level 1)

/// My Home → Settings, laid out like the Tesla app.
struct SettingsPage: View {
    @ObservedObject var energy: EnergyStore
    @ObservedObject var myHome: MyHomeModel
    @Binding var path: [Route]
    @AppStorage(Tariff.revKey) private var tariffRev = 0
    @AppStorage(EnergyGraphSetting.key) private var graphStep = 5
    @AppStorage(SolarGlowOverlay.enabledKey) private var roofSweep = true

    private var rateSubtitle: String {
        Tariff.recordedAFA(Date()) != nil ? "TOU" : "TOU · Record \(Date().formatted(.dateTime.month(.wide).locale(Num.en))) AFA"
    }

    private var calibrationSubtitle: String {
        guard let m = Calibration.months.first(where: { Calibration.get($0) != nil }), let e = Calibration.get(m) else { return "No bill entered" }
        let u = energy.wholeMonthUse(m)
        return Calibration.name(m, short: true) + (u.imp > 0 ? " · " + Calibration.signedRM(e.amount - u.bill(m).total) : "")
    }

    var body: some View {
        let _ = tariffRev   // redraw when a rate changes
        ScrollView {
            VStack(spacing: 0) {
                caption("HOME SETTINGS").padding(.top, 38.7)
                SettingsRow(title: "Utility Rate Plan", icon: AnyView(PylonGlyph()), subtitle: rateSubtitle) { path.append(.ratePlan) }
                    .padding(.top, 11.3)
                SettingsRow(title: "Utility Bill Calibration",
                            icon: AnyView(Image(systemName: "slider.horizontal.3").font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(SettingsRow.grey)),
                            subtitle: calibrationSubtitle) { path.append(.calibration) }
                SettingsRow(title: "Energy Graph",
                            icon: AnyView(Image(systemName: "chart.xyaxis.line").font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(SettingsRow.grey)),
                            subtitle: EnergyGraphSetting.label(graphStep)) { path.append(.energyGraph) }
                // Roof Sweep: a switch rather than a page, same row layout as the others.
                HStack(spacing: 0) {
                    Image(systemName: "sun.max").font(.system(size: 20, weight: .semibold)).foregroundStyle(SettingsRow.grey)
                        .frame(width: 28).padding(.leading, 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Roof Sweep").font(.app(size: 15.0, weight: .semibold)).foregroundStyle(Color(white: 0.95))
                        Text(roofSweep ? "On" : "Off").font(.app(size: 12.0, weight: .semibold)).foregroundStyle(SettingsRow.grey)
                    }
                    .padding(.leading, 15)
                    Spacer(minLength: 12)
                    Toggle("", isOn: $roofSweep).labelsHidden().tint(TSurface.green).padding(.trailing, 20)
                }
                .frame(height: 60)
                caption("YOUR PRODUCTS").padding(.top, 30.3)
                SettingsRow(title: "Vehicle Charging", icon: AnyView(VehicleFrontGlyph()),
                            subtitle: myHome.carAway == true && (myHome.mode ?? "Routine") != "Off"
                                ? "Away · " + (myHome.mode ?? "Routine") + " resumes at home" : nil) { path.append(.vehicleCharging) }
                    .padding(.top, 10.7)
            }
        }
        .teslaPage("Settings", black: true, tesla: true)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(SettingsRow.grey)
            .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20, alignment: .leading)
            .padding(.leading, 20.3)
    }
}

/// A Settings row placed as in the Tesla app: no lines, icon centred at 34 pt, text from 63 pt.
struct SettingsRow: View {
    static let grey = Color(red: 138 / 255, green: 140 / 255, blue: 140 / 255)

    let title: String
    let icon: AnyView
    var subtitle: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                icon.frame(width: 28).padding(.leading, 20)
                ZStack(alignment: .leading) {
                    Text(title).font(.app(size: 15.0, weight: .semibold)).foregroundStyle(Color(white: 0.95))
                        .offset(y: subtitle == nil ? 0 : -9.3)
                    if let subtitle {
                        Text(subtitle).font(.app(size: 12.0, weight: .semibold)).foregroundStyle(Self.grey)
                            .offset(y: 10.7)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.leading, 15)
                Spacer(minLength: 12)
                BackChevron()
                    .stroke(Color(white: 0.23), style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                    .frame(width: 6.7, height: 12.7)
                    .scaleEffect(x: -1)
                    .padding(.trailing, 34.3)
            }
            .frame(height: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Front of a vehicle (drawn on a 76 × 56 px grid taken from the mockup).
struct VehicleFrontGlyph: View {
    var body: some View {
        Canvas { c, s in
            let k = s.width / 76
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (x - 62) * k, y: (y - 973) * k) }
            func box(_ a: CGFloat, _ b: CGFloat, _ d: CGFloat, _ e: CGFloat, _ r: CGFloat) -> Path {
                Path(roundedRect: CGRect(origin: pt(a, b), size: CGSize(width: (d - a) * k, height: (e - b) * k)), cornerRadius: r * k)
            }
            let grey = GraphicsContext.Shading.color(SettingsRow.grey)
            let hole = GraphicsContext.Shading.color(TSurface.page)
            var roof = Path()
            roof.addLines([pt(72, 998), pt(80, 979), pt(88, 975), pt(113, 975), pt(121, 979), pt(129, 998)])
            c.stroke(roof, with: grey, style: StrokeStyle(lineWidth: 4 * k, lineJoin: .round))
            for p in [box(66, 992, 135, 1017, 10), box(66, 1010, 76, 1027, 3), box(125, 1010, 135, 1027, 3),
                      box(63, 986, 74, 992, 3), box(127, 986, 138, 992, 3)] { c.fill(p, with: grey) }
            for (x, d) in [(CGFloat(70), CGFloat(1)), (131, -1)] {
                var lamp = Path()
                lamp.addLines([pt(x, 996), pt(x + d * 14, 1000), pt(x + d * 12, 1005), pt(x + d * 2, 1002)])
                lamp.closeSubpath()
                c.fill(lamp, with: hole)
            }
            c.fill(box(84, 1012, 117, 1015, 1), with: hole)
        }
        .frame(width: 25.3, height: 18.7)
    }
}

/// Transmission tower (drawn on a 60 × 72 px grid taken from the mockup).
struct PylonGlyph: View {
    var body: some View {
        Canvas { c, s in
            let k = s.width / 60
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (x - 72) * k, y: (y - 601) * k) }
            var p = Path()
            for line in [[pt(94, 605), pt(110, 605)], [pt(94, 605), pt(94, 635), pt(75, 669)], [pt(110, 605), pt(110, 635), pt(129, 669)],
                         [pt(76, 626), pt(76, 616), pt(128, 616), pt(128, 626)], [pt(76, 647), pt(76, 637), pt(128, 637), pt(128, 647)],
                         [pt(94, 637), pt(122, 659)], [pt(110, 637), pt(82, 659)]] {
                p.addLines(line)
            }
            c.stroke(p, with: .color(Color(red: 138 / 255, green: 140 / 255, blue: 140 / 255)),
                     style: StrokeStyle(lineWidth: 7 * k, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 20, height: 24)
    }
}
