import SwiftUI
import Charts

/// Tesla-app style Energy page: "Today" and the boxed timescale picker at the top, one component at a time
/// (floating bar at the bottom), a graph you swipe through continuously (Day runs on across midnight; Week,
/// Month and Year settle on a whole period), the kW / kWh scale fitted to what's on screen, and Energy Flow
/// tables below.
enum EnergyComponent: String, CaseIterable, Identifiable, Hashable {
    case all, home, solar, vehicle, grid
    var id: String { rawValue }

    /// Order on the floating bar.
    static let barOrder: [EnergyComponent] = [.all, .home, .vehicle, .solar, .grid]

    /// Page title (Tesla app: the component's name).
    var pageTitle: String {
        switch self {
        case .all: return "Energy"
        case .home: return "Home"
        case .solar: return "Solar"
        case .vehicle: return "Vehicle"
        case .grid: return "Grid"
        }
    }

    /// The graph's colour, used for the dot under the selected icon.
    var color: Color {
        switch self {
        case .all: return .white
        case .home: return EnergyColor.home
        case .solar: return EnergyColor.solar
        case .vehicle: return EnergyColor.vehicle
        case .grid: return EnergyColor.grid
        }
    }

    var glyph: FlowGlyph.Kind {
        switch self {
        case .all: return .all
        case .home: return .home
        case .solar: return .solar
        case .vehicle: return .car
        case .grid: return .grid
        }
    }
}

enum EnergyColor {
    static let solar = Color(red: 1, green: 0.8, blue: 0.2)
    static let home = Color(red: 0.36, green: 0.61, blue: 1)
    static let vehicle = Color(red: 0.9, green: 0.22, blue: 0.23)
    /// Grid import: grey; export: Powerwall green (the Grid view's export bars are yellow: it comes from solar).
    static let grid = Color(red: 133 / 255, green: 133 / 255, blue: 138 / 255)
    static let exported = Color(red: 18 / 255, green: 187 / 255, blue: 106 / 255)
    /// The car's own use (below zero on the Vehicle view): purple, as blue is Home's.
    static let used = Color(red: 0.69, green: 0.49, blue: 1)
    static let standby = Color(red: 0.55, green: 0.45, blue: 0.72)
    /// Row border and the eye filter's lines (Tesla app).
    static let focus = Color(red: 58 / 255, green: 86 / 255, blue: 226 / 255)
    /// Layers not tapped: barely there.
    static let muted = Color(white: 0.15)
}

/// How the graph is filtered: tapped table rows (each tapped layer keeps colour and fill, the rest go grey lines)
/// and the eye (one total in the view's own colour, fading to black at 0).
struct EnergyLook: Equatable {
    var focus: Set<String> = []
    var outline = false
    func style(_ key: String, _ c: Color) -> (line: Color, fill: Bool) {
        if !focus.isEmpty { return focus.contains(key) ? (c, true) : (outline ? EnergyColor.focus : EnergyColor.muted, false) }
        return outline ? (EnergyColor.focus, false) : (c, true)
    }
}

struct EnergyPart: Identifiable {
    let name: String
    let color: Color
    let kwh: Double
    var glyph: FlowGlyph.Kind = .grid
    /// Which graph layer this row is (defaults to the name).
    var key: String? = nil
    var layer: String { key ?? name }
    /// Money saved by this row (Solar view).
    var saved: Double? = nil
    var id: String { name }
}

/// One time step on a graph: the energy flow in that step, and the factor that turns it into what the graph
/// shows (×12 for a 5-minute step gives kW; 1 for a day or month bar gives kWh).
struct FlowPoint: Identifiable {
    let date: Date
    let flow: EnergyFlow
    let k: Double
    /// Vehicle view: energy the car used in this step (kWh), driving and parked.
    var drive: Double = 0
    var idle: Double = 0
    /// Vehicle use graph: the most it draws (kW or kWh), so bursts run off the edge instead of squashing the scale.
    var capKW: Double = .infinity
    var id: Double { date.timeIntervalSince1970 }
}

// MARK: - Page

struct EnergyView: View {
    @ObservedObject var store: EnergyStore
    @AppStorage("energy.period") private var periodRaw = ImpactPeriod.day.rawValue
    @State private var compRaw: String
    /// 0 = the current day / week / month / year, -1 = the one before, …
    @State private var offset = 0
    /// Tap and hold on the graph: the time (or bar) being read.
    @State private var selection: Date?
    /// Table-row filter and the eye (reset each time Energy opens).
    @State private var look = EnergyLook()
    @State private var folded = false
    /// Grid › Utility Bill: the breakdown stays hidden (eye crossed) until asked for.
    @State private var showBreakdown = false
    @State private var billFolded = false
    @AppStorage("energy.billAdjusted") private var billAdjusted = true
    @AppStorage(Tariff.revKey) private var tariffRev = 0
    @ObservedObject private var vehicle = VehicleHistory.shared
    /// Settings › Energy Graph: the Day graph's step (5 minutes to 1 hour).
    @AppStorage(EnergyGraphSetting.key) private var dayStep = 5
    /// Vehicle: the car's use graph below zero. Off each time the page opens (charging only).
    @State private var showUsed = false
    /// Tap and hold on Charge Level (the page doesn't scroll meanwhile).
    @State private var chargeHold = false
    /// Links the two graphs' paging.
    @StateObject private var link = PagerLink()
    @Environment(\.scenePhase) private var phase
    /// Where the plot sits inside the graph (the same for every period).
    @State private var plot = CGRect.zero

    init(store: EnergyStore, start: EnergyComponent = .all) {
        _store = ObservedObject(wrappedValue: store)
        _compRaw = State(initialValue: start.rawValue)
    }

    private let cal = Calendar.current
    private var period: ImpactPeriod { ImpactPeriod(stored: periodRaw) ?? .day }
    private var comp: EnergyComponent { EnergyComponent(rawValue: compRaw) ?? .all }

    private var range: PeriodRange { PeriodRange.make(period, offset: offset, firstDay: store.startDay, stored: periodRaw) }
    private var cover: Coverage { store.coverage(range) }
    /// Nothing recorded at all: show "–", not 0 (which would look like a real reading).
    private var noData: Bool { cover.have == 0 && !store.loading }
    private var total: EnergyFlow {
        let r = range
        if period == .day { return store.flow(r.start) ?? EnergyFlow() }
        return store.flowTotal(from: r.start, to: r.end)
    }

    private func graph(_ r: PeriodRange, _ o: Int, scale: EnergyScale?) -> EnergyChartView {
        EnergyChartView(store: store, vehicle: vehicle, period: period, comp: comp, range: r,
                        selection: o == offset ? $selection : .constant(nil), look: look,
                        canHold: true, showUsed: showUsed, shared: scale,
                        onPlot: { if plot != $0 { plot = $0 } },
                        between: link.visible.count > 1)
    }

    /// One scale for everything on screen: both periods while between them, then fitted to the one shown.
    private var scale: EnergyScale {
        var on = link.visible
        if !on.contains(offset) || on.count > 2 { on = offset...offset }
        let all = on.map { o in
            graph(PeriodRange.make(period, offset: o, firstDay: store.startDay, stored: periodRaw), o, scale: nil).ownScale
        }
        if all.count == 1 { return all[0] }
        return EnergyScale(lo: all.map(\.domain.lowerBound).min() ?? 0, hi: all.map(\.domain.upperBound).max() ?? 0)
    }

    var body: some View {
        let t = total
        let shared = scale
        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                // Pinned: the title row, the totals and the graph down to the line under it; only what's below scrolls.
                titleRow.padding(.horizontal, 20)
                header(t)
                    .padding(.horizontal, 20)
                    PeriodPager(period: period, stored: periodRaw, firstDay: store.startDay, offset: $offset,
                                held: selection != nil, link: link) { o, r in
                        graph(r, o, scale: shared)
                            .frame(height: 248)
                    }
                    .frame(height: 248)   // 22 pt shorter for the lower title: the line below stays put
                    .scrollClipDisabled()
                    .clipShape(OpenTopClip())   // the slide stays inside the graph; the reading box may rise above it
                    // Gridlines, numbers and Import / Export stay put; only the curves and times slide.
                    .background { scaleLayer(shared, lines: true) }
                    .overlay { scaleLayer(shared, lines: false) }
                    .overlay(alignment: .topLeading) {
                        if comp == .grid || comp == .all || comp == .vehicle {
                            VStack(alignment: .leading) {
                                Text(comp == .vehicle ? "Charge" : (mirrored ? "Supply" : "Import"))
                                Spacer()
                                // Only when the graph goes below zero.
                                if shared.domain.lowerBound < 0 { Text(comp == .vehicle ? "Used" : (mirrored ? "Usage" : "Export")) }
                            }
                            .font(.app(size: 10)).foregroundStyle(TeslaDark.dim)
                            .chartLabelGlow()
                            .padding(.vertical, 4).padding(.leading, 6)
                            .frame(height: plot.height, alignment: .top)
                            .offset(y: plot.minY)
                            .allowsHitTesting(false)
                        }
                    }
                    .animation(.easeInOut(duration: 0.25), value: shared.domain)
                    .padding(.top, 18)
                if let note = cover.note(day: period == .day, loading: store.loading), cover.have > 0 {
                    Text(note).font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
                        .padding(.horizontal, 20).padding(.top, 8)
                }
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.top, 14)
                    .opacity(selection == nil ? 1 : 0.25)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if comp == .vehicle {
                            // Battery % in front of the charge limit, edge to edge (Tesla app).
                            ChargeLevelGraph(vehicle: vehicle, period: period, range: range,
                                             offset: $offset, stored: periodRaw, firstDay: store.startDay, link: link,
                                             between: link.visible.count > 1,
                                             onHold: { chargeHold = $0 }, selection: $selection)
                            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.top, 16)
                                .opacity(selection == nil ? 1 : 0.25)
                        }
                        Group {
                            Group {
                                if comp == .grid || comp == .all {
                                    Text(netLine(t)).font(.app(size: 14, weight: .semibold)).padding(.top, 16)
                                }
                                HStack(spacing: 18) {
                                    Text("Energy Flow").font(.app(size: 14, weight: .semibold))
                                    Spacer()
                                    // Crossed while the eye or any row filter is on; tapping it then shows everything again.
                                    Button {
                                        if look.outline || !look.focus.isEmpty { look = EnergyLook() } else { look.outline = true }
                                    } label: {
                                        Image(systemName: look.outline || !look.focus.isEmpty ? "eye.slash" : "eye").font(.system(size: 15, weight: .medium))
                                            .frame(width: 26, height: 26)
                                    }
                                    Button { withAnimation(.easeInOut(duration: 0.3)) { folded.toggle() } } label: {
                                        Image(systemName: "chevron.up").font(.system(size: 14, weight: .medium))
                                            .rotationEffect(.degrees(folded ? 180 : 0))
                                            .frame(width: 26, height: 26)
                                    }
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.white)
                                .padding(.top, 22)
                                VStack(alignment: .leading, spacing: 0) {
                                    if !folded {
                                        flowTables(t)
                                            .transition(.move(edge: .top).combined(with: .opacity))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .clipped()
                                if comp == .grid {   // build 259: peak import / export against the main DB's 63 A
                                    GridCurrentSection(store: store, period: period, range: range)
                                }
                                let _ = tariffRev   // redraw when a rate or holiday changes
                                if comp != .solar {   // Solar shows its savings in Energy Flow
                                    UtilityBillSection(store: store, period: period, range: range,
                                                       showBreakdown: $showBreakdown, folded: $billFolded, share: comp)
                                }
                            }
                            if let msg = store.message {
                                Text(msg).font(.app(size: 11)).foregroundStyle(TeslaDark.importing).padding(.top, 8)
                            }
                        }
                        .padding(.horizontal, 20)
                        .opacity(selection == nil ? 1 : 0.25)   // dims while reading a graph (Tesla app)
                        .animation(.easeOut(duration: 0.15), value: selection == nil)
                        Color.clear.frame(height: 96)   // clear of the floating bar
                    }
                }
                .scrollIndicators(.hidden)
                .scrollDisabled(chargeHold)   // reading Charge Level: the finger moves the line, not the page
                .mask(VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 12)
                    Color.black
                })
            }
            // Tesla app: content fades to black from just above the floating bar, solid from two-thirds down it.
            VStack(spacing: 0) {
                LinearGradient(stops: [.init(color: TeslaDark.bg.opacity(0), location: 0),
                                       .init(color: TeslaDark.bg.opacity(0.55), location: 0.5),
                                       .init(color: TeslaDark.bg, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 44)
                Color.clear.frame(height: 21)
                    .background(TeslaDark.bg.ignoresSafeArea(edges: .bottom))
            }
            .allowsHitTesting(false)
            EnergyTabBar(selected: Binding(get: { comp }, set: { compRaw = $0.rawValue; selection = nil }))
                .padding(.bottom, 6)
        }
        .teslaPage(comp.pageTitle, tesla: true, fade: false)
        .onChange(of: compRaw) { _, _ in look.focus = []; showUsed = false; showBreakdown = false }   // back to charging only from another view
        .onChange(of: periodRaw) { _, _ in look.focus = [] }
        .onChange(of: offset) { _, _ in look.focus = []; selection = nil }
        .task(id: "\(periodRaw)|\(offset)") {
            // Saved days show at once; this only tops up today / missing days (at most once a minute).
            await store.refresh()
        }
        .task(id: "auto|\(phase == .active)|\(offset == 0)") {
            // Keeps today current while the page is open and the app is in front: one top-up a minute
            // (refresh skips itself if the last one was under a minute ago). Stops when the page is covered
            // or the app goes to the background; coming back to the front tops up at once.
            guard phase == .active, offset == 0 else { return }
            await store.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { break }
                await store.refresh()
            }
        }
        .task(id: "car|\(periodRaw)|\(offset)|\(compRaw)") {
            // Vehicle: the car's use and battery % from Tessie (saved days aren't read again).
            if comp == .vehicle { await vehicle.ensure(period, range) }
        }
    }

    /// All view bars: supply above 0, usage and export below.
    private var mirrored: Bool { comp == .all && period != .day }

    private func scaleLayer(_ s: EnergyScale, lines: Bool) -> some View {
        EnergyScaleLayer(lo: s.domain.lowerBound, hi: s.domain.upperBound, scale: s,
                         unit: period == .day ? "kW" : "kWh", plot: plot, lines: lines)
            .allowsHitTesting(false)
    }

    // MARK: Header

    /// "Today" and the Day box: pinned under the top bar, the page scrolls beneath.
    private var titleRow: some View {
        HStack(alignment: .center) {
            Text(headerLabel).font(.app(size: 17, weight: .semibold))
            if store.loading && selection == nil { ProgressView().tint(.white).scaleEffect(0.6) }
            Spacer()
            PeriodMenu(periodRaw: $periodRaw, offset: $offset, boxed: true, firstDay: store.startDay)
                .opacity(selection == nil ? 1 : 0)
                .allowsHitTesting(selection == nil)
        }
        .padding(.top, 6)
    }

    private func header(_ t: EnergyFlow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
            switch comp {
            case .all:
                HStack(alignment: .top, spacing: 0) {
                    figure("Total Used", arrow: nil, t.house + t.car)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Self-Powered").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                        Text(selfPowered(t)).font(.app(size: 24, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 14)
            case .grid:
                HStack(alignment: .top, spacing: 0) {
                    figure("Imported", arrow: "arrow.up", t.imp)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    figure("Exported", arrow: "arrow.down", t.exp)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 14)
            case .home:
                figure("Total Used", arrow: nil, t.house).padding(.top, 14)
            case .solar:
                figure("Total Generated", arrow: nil, t.solar).padding(.top, 14)
            case .vehicle:
                HStack(alignment: .top, spacing: 0) {
                    figure("Charged", arrow: "arrow.up", t.car)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // Tap Used to show or hide the car's use below zero; the page below slides to make room.
                    Button { withAnimation(.easeInOut(duration: 0.3)) { showUsed.toggle() } } label: {
                        figure("Used", arrow: "arrow.down", carUsed.drive + carUsed.idle, missing: carMissing, eye: showUsed)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 14)
            }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(selection == nil ? 1 : 0)   // the reading takes this space while you hold the graph
            .overlay(alignment: .topLeading) {
                // Week / Month / Year: the held bar's reading sits here instead of a box (Tesla app).
                if let sel = selection, period != .day {
                    let gs = EnergyReading.groups(comp, selectedFlow(sel), 1, unit: "kWh", gridBoth: true, whole: whole,
                                                  used: comp == .vehicle && showUsed ? selectedUsed(sel) : nil)
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(gs.indices, id: \.self) { i in
                            EnergyReadingView(group: gs[i], unit: "kWh", large: true)
                                .frame(maxWidth: gs.count > 1 ? .infinity : nil, alignment: .leading)
                        }
                    }
                    .padding(.top, 14)
                }
            }
        }
    }

    /// The held bar's day or month (as the chart sums it: up to today).
    private func selectedSpan(_ sel: Date) -> (Date, Date) {
        let byMonth = period == .year || period == .lifetime
        let start = byMonth ? (cal.dateInterval(of: .month, for: sel)?.start ?? sel) : cal.startOfDay(for: sel)
        let next = cal.date(byAdding: byMonth ? .month : .day, value: 1, to: start) ?? start
        let end = min(next, cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? next)
        return (max(start, range.start), end)
    }
    private func selectedFlow(_ sel: Date) -> EnergyFlow {
        let s = selectedSpan(sel)
        return store.flowTotal(from: s.0, to: s.1)
    }
    private func selectedUsed(_ sel: Date) -> (drive: Double, idle: Double) {
        let s = selectedSpan(sel)
        return vehicle.used(from: s.0, to: s.1)
    }

    /// Vehicle: what the car used over the period on screen (Tessie), and whether there's any reading at all.
    private var carUsed: (drive: Double, idle: Double) { vehicle.used(from: range.start, to: min(range.end, Date())) }
    private var carMissing: Bool { !vehicle.covered(from: range.start, to: range.end) }

    /// "Today", or while reading the graph "Today · 2:35 PM" (Day) / the bar's day or month.
    private var headerLabel: String {
        guard let sel = selection else { return range.label }
        switch period {
        case .day:
            // The point sits mid-slot; show the time the slot starts.
            let step = Double(max(store.curve(range.start)?.minutes ?? 5, dayStep)) * 60
            let from = (sel.timeIntervalSince(range.start) / step).rounded(.down) * step
            return range.label + " · " + range.start.addingTimeInterval(from).formatted(date: .omitted, time: .shortened)
        case .week, .month, .custom:
            return sel.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        default:
            return sel.formatted(.dateTime.month(.wide).year())
        }
    }

    private func figure(_ title: String, arrow: String?, _ v: Double, missing: Bool? = nil, eye: Bool? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if let arrow { Image(systemName: arrow).font(.system(size: 11, weight: .medium)) }
                Text(title).font(.app(size: 13))
                // A toggle: crossed-out eye = graph off, purple open eye = on.
                if let eye { Image(systemName: eye ? "eye" : "eye.slash").font(.system(size: 12, weight: .medium)).padding(.leading, 3) }
            }
            .foregroundStyle(eye == true ? EnergyColor.used : TeslaDark.rowLabel)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text((missing ?? noData) ? "–" : Num.kwh(v, whole: whole)).font(.app(size: 24, weight: .semibold))
                Text("kWh").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            }
        }
    }

    private func netLine(_ t: EnergyFlow) -> String {
        if noData { return "Net Grid Usage: –" }
        let net = t.imp - t.exp
        return "Net Grid Usage: \(Num.kwh(abs(net), whole: whole)) kWh \(net >= 0 ? "Imported" : "Exported")"
    }

    // MARK: Energy Flow tables

    @ViewBuilder private func flowTables(_ t: EnergyFlow) -> some View {
        switch comp {
        case .home:
            table("Used From", arrow: nil, [
                EnergyPart(name: "Solar", color: EnergyColor.solar, kwh: t.homeSolar, glyph: .solar),
                EnergyPart(name: "Grid", color: EnergyColor.grid, kwh: t.homeGrid, glyph: .grid)])
        case .vehicle:
            table("Charged From", arrow: nil, [
                EnergyPart(name: "Solar", color: EnergyColor.solar, kwh: t.carSolar, glyph: .solar),
                EnergyPart(name: "Grid", color: EnergyColor.grid, kwh: t.carGrid, glyph: .grid)])
            let u = carUsed
            table("Used By", arrow: nil, [
                EnergyPart(name: "Driving", color: EnergyColor.used, kwh: u.drive, glyph: .car),
                EnergyPart(name: "Standby", color: TeslaDark.rowIcon, kwh: u.idle, glyph: .standby)], missing: carMissing)
        case .solar:
            let adjust = store.billAdjust(range)
            let use = billAdjusted ? adjust : nil
            let s = store.billSummary(period, range, adjust: use)
            let priced = s.have > 0
            table("Used By · (Savings)", arrow: nil, [
                EnergyPart(name: "Home", color: EnergyColor.home, kwh: t.homeSolar, glyph: .home,
                           saved: priced ? s.homeSaved : nil),
                EnergyPart(name: "Vehicle", color: EnergyColor.vehicle, kwh: t.carSolar, glyph: .car,
                           saved: priced ? s.carSaved : nil),
                EnergyPart(name: "Grid", color: EnergyColor.exported, kwh: use != nil && priced ? s.exported : t.exp, glyph: .grid,
                           saved: priced ? s.bill.credit : nil)], adjust: adjust)
        case .grid:
            table("Used By", arrow: "arrow.up", [
                EnergyPart(name: "Home", color: EnergyColor.home, kwh: t.homeGrid, glyph: .home),
                EnergyPart(name: "Vehicle", color: EnergyColor.vehicle, kwh: t.carGrid, glyph: .car)])
            table("Exported From", arrow: "arrow.down", [
                EnergyPart(name: "Solar", color: EnergyColor.solar, kwh: t.exp, glyph: .solar, key: "Exported")])
        case .all:
            table("Supplied By", arrow: nil, [
                EnergyPart(name: "Solar", color: EnergyColor.solar, kwh: t.solar, glyph: .solar, key: "solar"),
                EnergyPart(name: "Grid", color: EnergyColor.grid, kwh: t.imp, glyph: .grid, key: "imp")])
            table("Used By", arrow: nil, [
                EnergyPart(name: "Home", color: EnergyColor.home, kwh: t.house, glyph: .home, key: "home"),
                EnergyPart(name: "Vehicle", color: EnergyColor.vehicle, kwh: t.car, glyph: .car, key: "car"),
                EnergyPart(name: "Grid", color: EnergyColor.exported, kwh: t.exp, glyph: .grid, key: "export")])
        }
    }

    /// " · (RM 3.64)" after the kWh, in green bold.
    private func savedText(_ rm: Double?) -> Text {
        guard let rm else { return Text("") }
        let amount = abs(rm).formatted(.number.locale(Num.en).precision(.fractionLength(2)))
        return Text(" · ") + Text("(RM \(amount))").font(.app(size: 13.5, weight: .semibold)).foregroundColor(.green)
    }

    /// Share of home + car covered without the grid.
    private func selfPowered(_ f: EnergyFlow) -> String {
        let used = f.house + f.car
        guard used > 0 else { return "—" }
        return "\(Int((max(0, min(1, 1 - f.imp / used)) * 100).rounded()))%"
    }

    /// Bordered table: icon, percentage, name, kWh (Tesla app).
    private func table(_ caption: String, arrow: String?, _ parts: [EnergyPart], missing: Bool? = nil, adjust: BillAdjust? = nil) -> some View {
        let sum = parts.reduce(0) { $0 + $1.kwh }
        let noData = missing ?? self.noData
        let border = Color(white: 0.24)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                if let arrow { Image(systemName: arrow).font(.system(size: 11, weight: .medium)) }
                Text(caption).font(.app(size: 13))
                if let adjust {
                    Spacer()
                    BillSwitch(name: adjust.name, on: $billAdjusted)
                }
            }
            .foregroundStyle(TeslaDark.rowLabel)
            VStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                    if i > 0 { Rectangle().fill(border).frame(height: 1) }
                    HStack(spacing: 0) {
                        FlowGlyph(kind: p.glyph, color: p.color, height: 15, maxWidth: 18)
                            .frame(width: 34, alignment: .center)
                        Text(noData ? "–" : sum > 0 ? "\(Int((p.kwh / sum * 100).rounded()))%" : "0%")
                            .font(.app(size: 14, weight: .semibold))
                            .frame(width: 48, alignment: .leading)
                        Text(p.name).font(.app(size: 13.5)).foregroundStyle(TeslaDark.rowLabel)
                        Spacer()
                        (Text(noData ? "–" : Num.kwh(p.kwh, whole: whole) + " kWh") + savedText(noData ? nil : p.saved))
                            .font(.app(size: 13.5)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                    .overlay {
                        if look.focus.contains(p.layer) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(EnergyColor.focus, lineWidth: 2)
                        }
                    }
                    // Tap: add this layer to the ones keeping their colour on the graph; tap again to remove it.
                    .onTapGesture {
                        look.outline = false   // a row filter replaces the eye's total outline
                        look.focus.formSymmetricDifference([p.layer])
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(border, lineWidth: 1))
        }
        .padding(.top, 14)
    }

    private func kwh(_ v: Double) -> String { Num.kwh(v, whole: whole) + " kWh" }
    /// Year and Lifetime show whole kWh.
    private var whole: Bool { period == .year || period == .lifetime }

}
