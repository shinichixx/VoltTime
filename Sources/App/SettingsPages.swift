import SwiftUI

/// Pages pushed from My Home.
enum Route: Hashable {
    case charging, chargeHistory, chargeCost, chargerMap
    case costDetail(CostKind)
    case energy, settings, tripCharge, vehicleCharging, ratePlan, chargeDetails, homeAssistant, charge, impact, energyGraph, calibration
    case menu, carDetail(CarDetail), energyView(EnergyComponent)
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

private struct ChargeHowSheet: View {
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

/// A month's AFA rate and threshold, with the unit inside each field.
/// Settings → Utility Rate Plan, laid out like the Tesla app's rate plan "Summary".
struct UtilityRatePlanPage: View {
    let firstDay: Date?
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    private let green = Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)
    private let red = Color(red: 1, green: 59 / 255, blue: 59 / 255)

    var body: some View {
        let _ = tariffRev   // redraw when a rate changes
        let r = Tariff.rates()
        let month = Date().formatted(.dateTime.month(.wide).year().locale(Num.en))
        ScrollView {
            VStack(spacing: 0) {
                RateHeader(title: "Weekday Schedule") { EmptyView() }.padding(.top, 25)
                bar(peak: true).padding(.top, 19)
                legend(red, "Peak", "14:00 - 22:00").padding(.top, 8)
                legend(green, "Off-Peak", "22:00 - 14:00").padding(.top, 1)

                RateHeader(title: "Weekend & Holiday Schedule") {
                    NavigationLink { PublicHolidaysPage() } label: { RateEditLabel() }
                }
                .padding(.top, 27)
                bar(peak: false).padding(.top, 18)
                legend(green, "Off-Peak", "0:00 - 0:00").padding(.top, 9)

                RateHeader(title: "Pricing · \(month)") {
                    NavigationLink { MonthlyAFAPage(month: Date(), firstDay: firstDay, showPrevious: true) } label: { RateEditLabel() }
                }
                .padding(.top, 27)
                price(green, "Off-Peak", r.importOff, r.exportOff).padding(.top, 21)
                price(red, "Peak", r.importPeak, r.exportPeak).padding(.top, 15)
            }
            .padding(.horizontal, 30.3)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NavigationLink { RateComponentsPage() } label: {
                Text("Rate Components").font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(red: 44 / 255, green: 44 / 255, blue: 47 / 255), lineWidth: 1.7))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 30.3)
            .padding(.top, 8).padding(.bottom, 22)
            .background(TSurface.page)
        }
        .teslaPage("Summary", black: true, tesla: true)
    }

    /// 24-hour bar; the weekday peak is 14:00–22:00.
    private func bar(peak: Bool) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(green).frame(height: 8)
                if peak {
                    Rectangle().fill(red).frame(width: g.size.width * 8 / 24, height: 16)
                        .offset(x: g.size.width * 14 / 24)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .leading)
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }

    private func dot(_ c: Color) -> some View { Circle().fill(c).frame(width: 8, height: 8) }

    private func legend(_ c: Color, _ name: String, _ hours: String) -> some View {
        HStack(spacing: 8) {
            dot(c)
            Text(name)
            Spacer()
            Text(hours)
        }
        .font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
        .frame(height: 24)
    }

    private func price(_ c: Color, _ name: String, _ buy: Double, _ sell: Double) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) { dot(c); Text(name).font(.app(size: 12.7, weight: .medium)) }
            HStack {
                priceColumn("Buy Price", buy, .leading)
                Spacer()
                priceColumn("Sell Price", sell, .trailing)
            }
            .padding(.leading, 16)
        }
        .foregroundStyle(TeslaDark.rowLabel)
    }

    private func priceColumn(_ title: String, _ value: Double, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(title).font(.app(size: 10.3, weight: .medium))
            Text("RM \(String(format: "%.4f", value)) / kWh").font(.app(size: 12.7, weight: .medium))
        }
    }
}

private struct RateHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack {
            Text(title).font(.app(size: 12.7, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            trailing
        }
        .frame(height: 20)
    }
}

private struct RateEditLabel: View {
    var body: some View {
        Text("Edit").font(.app(size: 12.7, weight: .semibold))
            .foregroundStyle(Color(red: 54 / 255, green: 104 / 255, blue: 1))
            .padding(.trailing, 11)
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            .contentShape(Rectangle())
            .padding(.vertical, -12)
    }
}

/// One month's AFA rate and threshold, as a row that leads to its page.
private struct AFAMonthRow: View {
    let month: Date

    var body: some View {
        let saved = Tariff.recordedAFA(month)
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(AFAMonthRow.name(month)).font(.app(size: 12.7, weight: .medium)).foregroundStyle(.white)
                Text("Threshold \(Int(Tariff.threshold(month))) kWh"
                     + (saved == nil ? " · AFA using \(String(format: "%.2f", Tariff.afa(month)))" : ""))
                    .font(.app(size: 10.3, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
            }
            Spacer()
            if let saved {
                Text("\(String(format: "%.2f", saved)) sen").font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
            } else {
                Text("Record").font(.app(size: 12.7, weight: .medium)).foregroundStyle(Color(red: 54 / 255, green: 104 / 255, blue: 1))
            }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
        }
        .frame(height: 44)
        .contentShape(Rectangle())
    }

    static func name(_ d: Date) -> String { d.formatted(.dateTime.month(.wide).year().locale(Num.en)) }
}

/// Summary → Pricing → Edit: one month's AFA rate and threshold.
struct MonthlyAFAPage: View {
    let month: Date
    let firstDay: Date?
    var showPrevious = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Tariff.revKey) private var tariffRev = 0
    @State private var text = ""
    @State private var limit = ""
    @State private var loaded = false
    @FocusState private var focus: Int?

    var body: some View {
        let _ = tariffRev
        let kWh = Int(Double(limit.trimmingCharacters(in: .whitespaces)) ?? Tariff.standardThreshold)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                RateHeader(title: AFAMonthRow.name(month)) { EmptyView() }.padding(.top, 25)
                label("AFA Rate").padding(.top, 15)
                field($text, unit: "sen/kWh", id: 0, keyboard: .numbersAndPunctuation, name: "AFA Rate")
                note("Positive is a surcharge, negative (−) is a rebate.")
                label("AFA Threshold").padding(.top, 14)
                field($limit, unit: "kWh", id: 1, keyboard: .numberPad, name: "AFA Threshold")
                note("Import of \(kWh) kWh or less in the month: no AFA, retail charge or service tax.")
                if showPrevious {
                    NavigationLink { PreviousMonthsPage(firstDay: firstDay) } label: {
                        HStack {
                            Text("Previous months").font(.app(size: 12.7, weight: .medium)).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                        }
                        .frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 24)
                }
            }
            .padding(.horizontal, 30.3)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: save) {
                Text("Save").font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(Color(red: 62 / 255, green: 106 / 255, blue: 225 / 255), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 30.3)
            .padding(.top, 8).padding(.bottom, 22)
            .background(TSurface.page)
        }
        .teslaPage("Monthly AFA", black: true, tesla: true)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .onAppear {
            guard !loaded else { return }   // keep typed values when coming back from Previous months
            loaded = true
            text = Tariff.recordedAFA(month).map { String(format: "%.2f", $0) } ?? ""
            limit = String(Int(Tariff.threshold(month)))
        }
    }

    private func save() {
        if let v = Double(text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
            .trimmingCharacters(in: .whitespaces)) {
            Tariff.setAFA(v, month)
        }
        let kWh = Double(limit.trimmingCharacters(in: .whitespaces))
        Tariff.setThreshold(kWh == Tariff.standardThreshold ? nil : kWh, month)
        focus = nil
        dismiss()
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel).padding(.bottom, 7)
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.app(size: 10.5, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 8.5)
    }

    private func field(_ value: Binding<String>, unit: String, id: Int, keyboard: UIKeyboardType, name: String) -> some View {
        HStack {
            TextField("", text: value).keyboardType(keyboard).focused($focus, equals: id)
                .font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                .accessibilityLabel(name)
            Text(unit).font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
        }
        .padding(.horizontal, 13).frame(height: 50)
        .overlay(RoundedRectangle(cornerRadius: 5)
            .strokeBorder(focus == id ? Color(red: 62 / 255, green: 106 / 255, blue: 225 / 255) : Color(white: 0.24), lineWidth: 1.3))
        .contentShape(Rectangle())
        .onTapGesture { focus = id }
    }
}

/// Monthly AFA → Previous months: every month before this one.
struct PreviousMonthsPage: View {
    let firstDay: Date?
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    /// Last month back to the first month with energy data (at least back to August 2026, the first seeded AFA).
    private var months: [Date] {
        let cal = Calendar.current
        let now = cal.dateInterval(of: .month, for: Date())?.start ?? Date()
        let seeded = cal.date(from: DateComponents(year: 2026, month: 8, day: 1)) ?? now
        let data = firstDay.flatMap { cal.dateInterval(of: .month, for: $0)?.start } ?? seeded
        let first = min(data, seeded)
        var out: [Date] = [], m = now
        while out.count < 240, let p = cal.date(byAdding: .month, value: -1, to: m), p >= first {
            out.append(p)
            m = p
        }
        return out
    }

    var body: some View {
        let _ = tariffRev
        ScrollView {
            VStack(spacing: 1) {
                ForEach(months, id: \.self) { m in
                    NavigationLink { MonthlyAFAPage(month: m, firstDay: firstDay) } label: { AFAMonthRow(month: m) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 30.3)
            .padding(.top, 25)
            .padding(.bottom, 40)
        }
        .teslaPage("Previous months", black: true, tesla: true)
    }
}

/// Utility Rate Plan → Public holidays: off-peak all day. Five are fixed; the rest are set each year.
struct PublicHolidaysPage: View {
    @AppStorage(Tariff.revKey) private var tariffRev = 0
    @State private var year = Calendar(identifier: .gregorian).component(.year, from: Date())
    @State private var editing: Holiday?
    @State private var picked = Date()
    private let cal = Calendar(identifier: .gregorian)
    private let blue = Color(red: 0.24, green: 0.55, blue: 1)

    private func short(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).locale(Num.en)) }
    private func arrow(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 12, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    /// Placed like a Charge Cost row: icon, name and the date under it. Fixed dates can't be changed.
    private func holidayRow(_ h: Holiday) -> some View {
        let d = Tariff.holidayDate(h, year)
        let fixed = h.fixed != nil
        return Button {
            guard !fixed else { return }
            var today = cal.dateComponents([.month, .day], from: Date())
            today.year = year
            picked = d ?? cal.date(from: today) ?? bounds(year).lowerBound
            editing = h
        } label: {
            HStack(spacing: 0) {
                Image(systemName: "calendar").font(.system(size: 20, weight: .semibold)).foregroundStyle(SettingsRow.grey)
                    .frame(width: 28).padding(.leading, 20)
                ZStack(alignment: .leading) {
                    Text(h.name).font(.app(size: 15, weight: .semibold)).foregroundStyle(Color(white: 0.95)).offset(y: -9.3)
                    Text(d.map { fixed ? "\(short($0)) · Fixed" : short($0) } ?? "Set date")
                        .font(.app(size: 12, weight: .semibold)).foregroundStyle(d == nil ? blue : SettingsRow.grey)
                        .offset(y: 10.7)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.leading, 15)
                Spacer(minLength: 12)
                BackChevron()
                    .stroke(Color(white: 0.23), style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                    .frame(width: 6.7, height: 12.7)
                    .scaleEffect(x: -1)
                    .padding(.trailing, 34.3)
                    .opacity(fixed ? 0 : 1)
            }
            .frame(height: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func bounds(_ y: Int) -> ClosedRange<Date> {
        let a = cal.date(from: DateComponents(year: y, month: 1, day: 1)) ?? Date()
        let b = cal.date(from: DateComponents(year: y, month: 12, day: 31)) ?? a
        return a...b
    }

    var body: some View {
        let _ = tariffRev
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                arrow("chevron.left") { year -= 1 }
                Spacer()
                Text(String(year)).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                Spacer()
                arrow("chevron.right") { year += 1 }
            }
            .padding(.horizontal, 72)
            .frame(height: 52)
            .padding(.top, 14)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Holiday.allCases) { h in holidayRow(h) }
                }
                .padding(.top, 4)
                .padding(.bottom, 30)
            }
        }
        .teslaPage("Public Holidays", tesla: true)
        .sheet(item: $editing) { h in
            VStack(spacing: 8) {
                Text(h.name).font(.app(size: 17, weight: .semibold))
                HStack(spacing: 0) {
                    Picker("Day", selection: dayPart(.day)) {
                        ForEach(1...daysInPickedMonth, id: \.self) { Text(String($0)).tag($0) }
                    }
                    .frame(width: 90)
                    Picker("Month", selection: dayPart(.month)) {
                        ForEach(1...12, id: \.self) { Text(monthNames[$0 - 1]).tag($0) }
                    }
                    .frame(width: 180)
                }
                .pickerStyle(.wheel)
                .frame(height: 180)
                HStack(spacing: 12) {
                    if Tariff.holidayDate(h, year) != nil {
                        Button("Remove") { Tariff.setHoliday(h, year, nil); editing = nil }.foregroundStyle(Theme.rouge)
                    } else {
                        Button("Cancel") { editing = nil }.foregroundStyle(.white)
                    }
                    Spacer()
                    Button("Save") { Tariff.setHoliday(h, year, picked); editing = nil }.foregroundStyle(blue)
                }
                .font(.app(size: 16, weight: .semibold))
                .padding(.horizontal, 8)
            }
            .padding(20)
            .presentationDetents([.height(320)])
            .preferredColorScheme(.dark)
        }
    }

    private var monthNames: [String] {
        let f = DateFormatter()
        f.locale = Num.en
        return f.monthSymbols
    }
    private var daysInPickedMonth: Int { cal.range(of: .day, in: .month, for: picked)?.count ?? 31 }

    /// One wheel of the picked date (day or month); the year stays the page's year, and the day is kept within the month.
    private func dayPart(_ part: Calendar.Component) -> Binding<Int> {
        Binding(get: { cal.component(part, from: picked) }, set: { v in
            let month = part == .month ? v : cal.component(.month, from: picked)
            let first = cal.date(from: DateComponents(year: year, month: month, day: 1)) ?? picked
            let last = cal.range(of: .day, in: .month, for: first)?.count ?? 28
            let day = min(part == .day ? v : cal.component(.day, from: picked), last)
            picked = cal.date(from: DateComponents(year: year, month: month, day: day)) ?? picked
        })
    }
}

/// Utility Rate Plan → Rate components (read-only).
struct RateComponentsPage: View {
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    var body: some View {
        let _ = tariffRev
        let now = Date()
        ScrollView {
            VStack(spacing: 0) {
                RateHeader(title: "Monthly AFA · \(AFAMonthRow.name(now))") { EmptyView() }.padding(.top, 25).padding(.bottom, 8)
                line("AFA Rate", "\(String(format: "%.2f", Tariff.afa(now))) sen/kWh")
                line("AFA Threshold", "\(Int(Tariff.threshold(now))) kWh")
                section("Energy")
                row("Peak", .energyPeak, "RM")
                row("Off-Peak", .energyOff, "RM")
                section("Other Charges")
                row("Capacity", .capacity, "RM")
                row("Network", .network, "RM")
                section("Taxes on Import")
                row("Service Tax", .st, "%")
                row("KWTBB", .kwtbb, "%")
                Text("Solar used is valued at the import rate. Export offsets the month's off-peak import at the off-peak export rate, then the rest at the peak export rate. Impact leaves out the energy efficiency incentive; Utility Bill (Energy page) includes it.")
                    .font(.app(size: 9.5)).foregroundStyle(TeslaDark.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 28)
            }
            .padding(.horizontal, 30.3)
            .padding(.bottom, 16)
        }
        .teslaPage("Rate Components", black: true, tesla: true)
    }

    private func section(_ title: String) -> some View {
        RateHeader(title: title) { EmptyView() }.padding(.top, 22).padding(.bottom, 8)
    }

    private func row(_ title: String, _ part: Tariff.Part, _ unit: String) -> some View {
        let v = Tariff.part(part).formatted(.number.grouping(.never).precision(.fractionLength(0...4)).locale(Num.en))
        return line(title, unit == "RM" ? "RM \(v)" : "\(v)%")
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
        }
        .font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
        .frame(height: 25)
    }
}

// MARK: - Vehicle Charging

struct VehicleChargingPage: View {
    @ObservedObject var home: HomeModel
    @ObservedObject var myHome: MyHomeModel
    @ObservedObject var energy: EnergyStore
    @ObservedObject var car: CarModel
    @ObservedObject private var dest = Destinations.shared
    @Binding var path: [Route]
    @State private var showHow = false
    private var routine: Bool { (myHome.mode ?? "Routine") == "Routine" }
    /// The vehicle is somewhere else (a hotel, say): the modes wait until it is home again.
    private var away: Bool { car.car.lat != nil && !car.isHome && (myHome.mode ?? "Routine") != "Off" }
    /// Away in any mode: the page shows only what applies wherever the vehicle is.
    private var vehicleAway: Bool { car.away == true }
    @State private var awayLimit: Double?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Vehicle charging mode")
                    .padding(.top, 0)            // close under the slim top bar
                modeTiles
                    .padding(.horizontal, 20)
                Text(away ? "Away · " + (myHome.mode ?? "Routine") + " resumes at home"
                     : routine && home.activeTrip != nil ? "Trip charge on · night plan paused"
                     : ChargingMode.named(myHome.pendingMode ?? myHome.mode ?? "Routine").detail)
                    .font(.app(size: 12))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
                    .padding(.horizontal, 20)
                if let msg = myHome.message ?? home.message {
                    Text(msg).font(.app(size: 12)).foregroundStyle(TeslaDark.importing)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 6)
                }

                if vehicleAway {
                    awaySection
                } else {
                if routine {
                    TNavRow(title: "Trip charge", icon: "road.lanes",
                            subtitle: home.activeTrip.map { "On · Ready \(tripTime($0.ready)) · \(Int($0.limit.rounded()))%" }
                                ?? "Be ready on time, any night") { path.append(.tripCharge) }
                        .padding(.top, 8)
                }

                // Tonight's charge only in Routine; other modes just keep Charge details (charger settings apply to all).
                if routine {
                    if home.activeTrip != nil {
                        TCaption(text: "Trip charge")
                    } else {
                        TCaption(text: "Tonight's charge", trailing: "Sat–Wed", info: { showHow = true })
                    }
                    tonight
                } else {
                    Rectangle().fill(Color.clear).frame(height: 20)
                    TNavRow(title: "Charge details", icon: "list.bullet.rectangle",
                            subtitle: "Reminders, safety buffer, charger settings", last: true) {
                        path.append(.chargeDetails)
                    }
                }
                }

                Spacer(minLength: 12)
            }
        }
        .teslaPage("Vehicle Charging", black: true, tesla: true)
        .sheet(isPresented: $showHow) {
            ChargeHowSheet()
                .presentationDetents([.height(390), .large])
                .presentationDragIndicator(.visible)
        }
        .task {
            await home.refresh()
            await myHome.refresh()
        }
    }

    // MARK: Away

    /// The vehicle is away from home (a hotel, say): no night plan, just its level, the limit and any charging there.
    private var awaySection: some View {
        let c = car.car
        let soc = c.soc ?? home.liveSoc ?? 0
        let limit = awayLimit ?? car.pendingLimit ?? c.limit ?? home.limit
        return VStack(spacing: 0) {
            if routine {
                TNavRow(title: "Trip charge", icon: "road.lanes",
                        subtitle: home.activeTrip.map { "Away · Trip charge ready \(tripTime($0.ready))" }
                            ?? "Be ready on time, any night") { path.append(.tripCharge) }
            }
            TCaption(text: "Away" + (car.townWord.map { " · " + $0 } ?? ""), trailing: c.charging ? "Charging" : "Parked")
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(soc.rounded()))%").font(.app(size: 28, weight: .light)).foregroundStyle(.white)
                    Text("now").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Spacer()
                    Text("Limit").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Text("\(Int(limit.rounded()))%").font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                }
                TBatteryBar(now: soc, limit: limit)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)

            if c.charging {
                TRow("Charging here", icon: "bolt.fill",
                     subtitle: c.minutesToLimit.flatMap { $0 > 0 ? Fmt.longDuration(Int($0)) + " to limit" : nil }) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(c.chargerPowerKW.map { String(format: "%.0f kW", $0) } ?? "—")
                            .font(.app(size: 22, weight: .light)).foregroundStyle(TSurface.green)
                        if let e = c.energyAddedKWh {
                            Text(String(format: "+%.1f kWh", e)).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Charge limit").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Spacer()
                    Text("\(Int(limit.rounded()))%").font(.app(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
                Slider(value: Binding(get: { limit }, set: { awayLimit = $0.rounded() }), in: 50...100, step: 1, onEditingChanged: { editing in
                    if !editing, let v = awayLimit {
                        car.setLimit(v)
                        awayLimit = nil
                    }
                })
                .tint(.white)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            TRow("Ready by", icon: "clock", subtitle: "Applies when you're home") {
                Text(String(format: "%02d:%02d", home.readyMinutes / 60, home.readyMinutes % 60))
                    .font(.app(size: 15)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(TSurface.field))
            }
            TNavRow(title: "Charge details", icon: "list.bullet.rectangle",
                    subtitle: "Reminders, safety buffer, charger settings", last: true) {
                path.append(.chargeDetails)
            }
        }
        .padding(.top, 8)
    }

    // MARK: Mode tiles

    private var modeTiles: some View {
        HStack(spacing: 8) {
            ForEach(myHome.modeOptions, id: \.self) { option in
                let mode = ChargingMode.named(option)
                let selected = (myHome.pendingMode ?? myHome.mode) == option
                let emoji = mode.title.split(separator: " ").last.map(String.init) ?? ""
                Button {
                    Task { await myHome.setMode(option) }
                } label: {
                    VStack(spacing: 5) {
                        ZStack {
                            Text(emoji).font(.app(size: 22)).opacity(myHome.pendingMode == option ? 0.25 : 1)
                            if myHome.pendingMode == option { ProgressView().tint(.white).scaleEffect(0.7) }
                        }
                        Text(option == "Excess Solar" ? "Solar" : option)
                            .font(.app(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : TeslaDark.rowLabel)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 13).fill(selected ? Color(white: 0.17) : TSurface.field))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? Color.white : Color.clear, lineWidth: 1.2))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(myHome.pendingMode != nil)
            }
        }
        .animation(.easeOut(duration: 0.15), value: myHome.mode)
    }

    // MARK: Tonight's charge

    /// Routine on a Thursday or Friday night: nothing is scheduled.
    private var noNight: Bool { routine && HomeMath.isNoChargeNight(Date(), calendar: .current) }

    private var nowSoc: Double { home.liveSoc ?? home.startSoc }

    private var shownLimit: Double { home.activeTrip?.limit ?? home.limit }

    /// "08:00" today, otherwise "Sat 08:00".
    private func tripTime(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: d)
    }

    private var tonight: some View {
        let r = home.result
        return VStack(spacing: 0) {
            if !routine {
                Label("Used in Routine mode only. Now on \(myHome.mode ?? "another mode"), so no night schedule is set.",
                      systemImage: "pause.circle")
                    .font(.app(size: 12))
                    .foregroundStyle(Theme.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }

            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(nowSoc.rounded()))%").font(.app(size: 28, weight: .light)).foregroundStyle(.white)
                    Text("now").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Spacer()
                    Text("Limit").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Text("\(Int(shownLimit.rounded()))%").font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                }
                TBatteryBar(now: nowSoc, limit: shownLimit)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)

            if let t = home.activeTrip {
                TRow("Ready by", icon: "clock") {
                    Text(tripTime(t.ready)).font(.app(size: 17, weight: .light)).foregroundStyle(.white)
                }
                TRow("Starts charging", icon: "powerplug", subtitle: home.charging == true ? "Charging now" : "Set by Trip charge") {
                    if home.charging == true {
                        Text("Charging").font(.app(size: 22, weight: .light)).foregroundStyle(TSurface.green)
                    } else {
                        // An already passed start time isn't shown.
                        Text(t.start.flatMap { $0 > Date() && $0 < t.ready ? tripTime($0) : nil } ?? "—")
                            .font(.app(size: 17, weight: .light)).foregroundStyle(.white)
                    }
                }
            } else {
            TSegment(items: [dest.presets[0].name, dest.presets[1].name, "Others"],
                     subs: ["\(Int(dest.presets[0].limit))%", "\(Int(dest.presets[1].limit))%", "Slider"],
                     selected: tripIndex, disabled: home.settingLimit) { i in
                    guard !home.settingLimit else { return }
                switch i {
                case 0: Task { await home.chooseTrip(dest.presets[0].name, limit: dest.presets[0].limit) }
                case 1: Task { await home.chooseTrip(dest.presets[1].name, limit: dest.presets[1].limit) }
                default: home.showLimitSheet = true
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(CarColors.amber, lineWidth: 1.2)
                .opacity(unsent ? 1 : 0))
            .padding(.horizontal, 20)
            Text(unsent ? "Tap tomorrow's trip to send \(Fmt.clock(home.plannedStart(), calendar: .current)) to the vehicle"
                        : "Where you're going tomorrow")
                .font(.app(size: 11)).foregroundStyle(unsent ? CarColors.amber : TeslaDark.dim)
                .padding(.top, 7)
                .padding(.bottom, 14)

            if noNight && home.charging != true {
                TRow("No night charge tonight", icon: "moon", subtitle: "Charges from excess solar by day") { EmptyView() }
            } else {
                TRow("Ready by", icon: "clock") {
                    DatePicker("", selection: readyBinding, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                TRow("Starts charging", icon: "powerplug", subtitle: statusText) {
                    startTime(r)
                } below: {
                    syncTag.padding(.top, -4)
                }
            }
            }
            TNavRow(title: "Charge details", icon: "list.bullet.rectangle",
                    subtitle: r.minutes == 0 || noNight || home.activeTrip != nil ? "Reminders, safety buffer, charger settings"
                        : "\(Fmt.longDuration(r.minutes)) · +\(Int(r.deltaPct.rounded()))% · \(String(format: "%.1f kWh", r.packKWh))",
                    last: true) {
                path.append(.chargeDetails)
            }
        }
    }

    @ViewBuilder private func startTime(_ r: HomeResult) -> some View {
        if home.charging == true {
            // Charging now: show that and the current, not a start time that has already passed.
            VStack(alignment: .trailing, spacing: 1) {
                Text("Charging").font(.app(size: 22, weight: .light)).foregroundStyle(TSurface.green)
                if let a = myHome.currentNow ?? myHome.chargeAmps {
                    Text("\(Int(a.rounded())) A").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
        } else if r.minutes == 0 {
            Text("Not needed").font(.app(size: 17, weight: .light)).foregroundStyle(TeslaDark.labelGrey)
        } else {
            // The time actually set in the car wins over the app's own estimate, unless an edit is waiting to be sent.
            let start = (home.active && home.startSync == .live ? home.scheduledStart : nil) ?? home.plannedStart()
            let c = splitClock(Fmt.clock(start, calendar: .current))
            VStack(alignment: .trailing, spacing: 1) {
                Text(c.time).font(.app(size: 28, weight: .light)).foregroundStyle(.white)
                if !c.suffix.isEmpty {
                    Text(c.suffix).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
        }
    }

    private var statusText: String {
        let r = home.result
        if home.charging == true {
            let mode = myHome.mode ?? "Routine"
            return mode == "Routine" ? "Charging now" : "Charging now in \(mode == "Excess Solar" ? "Solar" : mode) mode"
        }
        if r.minutes == 0 {
            return "Already at \(Int(nowSoc.rounded()))%, limit \(Int(home.limit.rounded()))%. Nothing to add tonight."
        }
        if !routine { return "Night plan paused" }
        if home.active && home.startSync != .live {
            let b = home.bufferMinutes
            return "\(dayLabel(home.plannedStart()))" + (b > 0 ? " · \(b) min buffer" : "")
        }
        if home.active, let st = home.scheduledStart {
            return "\(dayLabel(st)) · set in the vehicle"
        }
        return "\(dayLabel(home.plannedStart())). Set in the vehicle when you plug in after 7pm"
    }

    private var unsent: Bool {
        home.startSync == .pending && routine && !noNight && home.charging != true && home.result.minutes > 0
    }

    /// Not sent yet → Checking in car… → Live, under the Starts charging line.
    @ViewBuilder private var syncTag: some View {
        if routine && home.active && home.charging != true && home.result.minutes > 0 {
            let (text, col): (String, Color) = switch home.startSync {
                case .pending: ("Not sent yet", CarColors.amber)
                case .checking: ("Checking in vehicle…", TeslaDark.labelGrey)
                case .live: ("Live", TSurface.green)
            }
            HStack(spacing: 5) {
                Circle().fill(col).frame(width: 6, height: 6)
                Text(text).font(.app(size: 10.5, weight: .medium)).foregroundStyle(col)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(col.opacity(0.16)))
        }
    }

    private var tripIndex: Int? {
        if !home.destination.isEmpty { return dest.index(ofDestination: home.destination) }
        if abs(home.limit - dest.presets[0].limit) < 0.5 { return 0 }
        if abs(home.limit - dest.presets[1].limit) < 0.5 { return 1 }
        return nil
    }

    private var readyBinding: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: home.readyMinutes / 60, minute: home.readyMinutes % 60, second: 0, of: Date()) ?? Date() },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                home.readyMinutes = (c.hour ?? 5) * 60 + (c.minute ?? 45)
            }
        )
    }
}

func dayLabel(_ d: Date) -> String {
    let cal = Calendar.current
    let h = cal.component(.hour, from: d)
    if cal.isDateInToday(d) { return h >= 17 ? "Tonight" : "Today" }
    if cal.isDateInTomorrow(d) { return h < 12 ? "After midnight" : "Tomorrow" }
    return d.formatted(.dateTime.weekday(.abbreviated))
}

// MARK: - Charge details (level 2)

struct ChargeDetailsPage: View {
    @ObservedObject var model: HomeModel

    var body: some View {
        let r = model.result
        ScrollView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("CHARGE TIME").kerning(0.8)
                        Spacer()
                        Text("COST").kerning(0.8)
                    }
                    .font(.app(size: 11, weight: .medium))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 20)
                    .padding(.bottom, 4)
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.minutes == 0 ? "Not needed" : Fmt.longDuration(r.minutes))
                            .font(.app(size: r.minutes == 0 ? 30 : 42, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Spacer()
                        Text(Fmt.rm(r.cost)).font(.app(size: 28, weight: .bold)).foregroundStyle(TSurface.green)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Text(r.minutes == 0
                         ? "Already at \(Int(model.startSoc))%, limit \(Int(model.limit.rounded()))%"
                         : "+\(Int(r.deltaPct.rounded()))% (\(Int(model.startSoc))% → \(Int(model.limit.rounded()))%) · \(String(format: "%.1f", r.packKWh)) kWh into battery")
                        .font(.app(size: 13))
                        .foregroundStyle(TeslaDark.rowLabel)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)

                NavigationLink { RemindersPage(model: model) } label: {
                    TRow("Reminders", icon: "bell") {
                        HStack(spacing: 8) {
                            Text(reminderSummary).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
                        }
                    }
                }
                .buttonStyle(.plain)
                TRow("Safety buffer", icon: "shield") {
                    HStack(spacing: 10) {
                        TValue(value: "\(model.bufferMinutes)", unit: "min")
                        TStepper(value: $model.bufferMinutes, range: 0...60, step: 5)
                    }
                }
                NavigationLink { ChargerBatteryPage(model: model) } label: {
                    TRow("Charger & battery", icon: "bolt", last: true) {
                        HStack(spacing: 8) {
                            Text("\(Int(model.amps))A · \(Int(model.volts))V · \(model.efficiency.plain)%")
                                .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
                        }
                    }
                }
                .buttonStyle(.plain)

                Text("Finishes \(model.bufferMinutes) min before your ready time. Saved to Home Assistant, which re-plans tonight's start when these change.")
                    .font(.app(size: 11)).foregroundStyle(TeslaDark.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                Spacer(minLength: 40)
            }
        }
        .teslaPage("Charge details", black: true, tesla: true)
    }

    private var reminderSummary: String {
        if !model.remindersAvailable { return "Update HA package" }
        if !model.remindersOn { return "Off" }
        return model.reminderTimes.sorted().map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }.joined(separator: " · ")
    }
}

/// Charge details → Reminders.
struct RemindersPage: View {
    @ObservedObject var model: HomeModel

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                TRow("Ask where I'm going", icon: "bell", last: !model.remindersOn) {
                    Toggle("", isOn: Binding(get: { model.remindersOn }, set: { model.setRemindersOn($0) })).tint(TSurface.green)
                        .labelsHidden()
                        .tint(TSurface.green)
                }
                if model.remindersOn {
                    ForEach(Array(model.reminderTimes.enumerated()), id: \.offset) { i, t in
                        TRow(ordinal(i + 1) + " reminder", icon: nil) {
                            DatePicker("", selection: timeBinding(i, t), in: eveningRange, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                        }
                        .modifier(SwipeToDelete(enabled: model.reminderTimes.count > 1) { model.removeReminder(at: i) })
                        .id("\(i)|\(model.reminderTimes.count)")   // shut again after a delete
                    }
                    if model.reminderTimes.count < 6 {
                        Button { model.addReminder() } label: {
                            TRow("Add reminder", icon: "plus", last: true) { EmptyView() }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Rectangle().fill(TSurface.line).frame(height: 0.5).padding(.leading, 58).padding(.trailing, 20)
                    }
                }
                TFootnote(text: model.remindersAvailable
                          ? "Sent by Home Assistant Sat–Wed, only while Ultra Rouge is plugged in at home and you haven't answered. Between 5 pm and 9:59 pm. No answer by 10 pm = \(Destinations.shared.defaultText)."
                            + (model.remindersOn && model.reminderTimes.count > 1 ? " Swipe left on a reminder to delete it." : "")
                          : "Update Teslar's Home Assistant package (volttime.yaml) to use reminders.",
                          color: model.remindersAvailable ? TeslaDark.dim : TeslaDark.importing)
                Spacer(minLength: 40)
            }
        }
        .teslaPage("Reminders", black: true, tesla: true)
    }

    private func ordinal(_ n: Int) -> String {
        switch n {
        case 1: return "1st"
        case 2: return "2nd"
        case 3: return "3rd"
        default: return "\(n)th"
        }
    }

    private var eveningRange: ClosedRange<Date> {
        let cal = Calendar.current
        let a = cal.date(bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date()
        let b = cal.date(bySettingHour: 21, minute: 59, second: 0, of: Date()) ?? Date()
        return a...b
    }

    private func timeBinding(_ i: Int, _ minutes: Int) -> Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                model.setReminder(at: i, minutes: (c.hour ?? 19) * 60 + (c.minute ?? 0))
            }
        )
    }
}

/// Charge details → Charger & battery: start charge, charger settings and the worked-out numbers.
struct ChargerBatteryPage: View {
    @ObservedObject var model: HomeModel
    @FocusState private var focus: String?

    var body: some View {
        let r = model.result
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Battery")
                TRow("Start charge", icon: "battery.50percent", badge: socBadge, last: true) {
                    TValue(value: "\(Int(model.startSoc))%")
                } below: {
                    Slider(value: $model.startSoc, in: 0...99, step: 1).tint(.white)
                }

                TCaption(text: "Settings")
                TRow("Current") { TValueField(value: $model.amps, unit: "A", focus: $focus, key: "amps") }
                TRow("Voltage") { TValueField(value: $model.volts, unit: "V", focus: $focus, key: "volts") }
                TRow("Efficiency") { TValueField(value: $model.efficiency, unit: "%", focus: $focus, key: "eff") }
                TRow("Capacity") { TValueField(value: $model.capacity, unit: "kWh", focus: $focus, key: "cap") }
                TRow("Tariff", subtitle: "Off-peak, from Utility Rate Plan", last: true) {
                    TValue(value: String(format: "%.4f", model.tariff), unit: "RM/kWh")
                }

                TCaption(text: "Numbers")
                TRow("From the wall") { TValue(value: String(format: "%.2f", r.wallKWh), unit: "kWh") }
                TRow("Power", subtitle: "From the wall → into the battery") {
                    TValue(value: String(format: "%.2f → %.2f", r.grossKW, r.netKW), unit: "kW")
                }
                TRow("Pace", last: true) {
                    TValue(value: "\(r.secondsPerPct / 60)m \(String(format: "%02d", r.secondsPerPct % 60))s", unit: "per 1%")
                }

                Button("Reset to defaults") { model.resetDefaults() }
                    .font(.app(size: 14)).foregroundStyle(Theme.rouge)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20)
                Spacer(minLength: 40)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Charger & battery", black: true, tesla: true)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
    }

    private var socBadge: AnyView? {
        if model.socIsLive { return AnyView(Badge(text: "LIVE", color: TSurface.green)) }
        if let live = model.liveSoc {
            return AnyView(
                Button("Use vehicle \(Int(live.rounded()))%") { model.startSoc = live.rounded() }
                    .font(.app(size: 12, weight: .medium)).foregroundStyle(TeslaDark.labelGrey)
                    .buttonStyle(.plain)
            )
        }
        return nil
    }
}

// MARK: - "Others" limit sheet

struct LimitSheet: View {
    @ObservedObject var model: HomeModel
    @Environment(\.dismiss) private var dismiss
    @State private var value: Double = 80

    private static let picks = [60, 70, 80, 90, 100]

    var body: some View {
        let now = model.liveSoc ?? model.startSoc
        VStack(spacing: 0) {
            Text("Charge limit for tomorrow").font(.app(size: 16, weight: .semibold)).foregroundStyle(.white)
                .padding(.top, 28)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(Int(value))").font(.app(size: 60, weight: .light))
                Text("%").font(.app(size: 24, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
            }
            .foregroundStyle(.white)
            .padding(.top, 8)
            Text("Drag the battery to set").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                .padding(.bottom, 20)

            TBatteryBar(now: now, limit: max(value, now), range: 50...100) { value = $0 }
                .padding(.horizontal, 20)
            HStack {
                (Text("\(Int(now.rounded()))%").foregroundStyle(.white) + Text(" now"))
                Spacer()
                Text(value > now ? "+\(Int((value - now).rounded()))%" : "No charge needed")
            }
            .font(.app(size: 13))
            .foregroundStyle(TeslaDark.rowLabel)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 18)

            TSegment(items: Self.picks.map { "\($0)%" }, selected: Self.picks.firstIndex(of: Int(value))) {
                value = Double(Self.picks[$0])
            }
            .padding(.horizontal, 20)

            Button {
                let v = value
                Task { await model.chooseTrip("Others", limit: v) }
                dismiss()
            } label: {
                Text("Set limit").font(.app(size: 16, weight: .medium)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(TSurface.selected))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 31 / 255, green: 32 / 255, blue: 34 / 255).ignoresSafeArea())
        .onAppear { value = (model.liveLimit ?? model.limit).rounded() }
        .preferredColorScheme(.dark)
    }
}
