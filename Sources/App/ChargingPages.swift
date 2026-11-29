import SwiftUI
import CoreLocation

// My Car › Charging: Vehicle Charging, Charge History (Tessie's sessions) and Charge Cost (home, public, total).
// Home cost = the vehicle's share of the TNB bill + the solar instalment × (solar the vehicle used directly
// + its share of grid import × solar exported).

/// One charge as Tessie recorded it.
struct ChargeSession: Codable, Identifiable {
    var start: Double
    var end: Double
    var kWh: Double          // energy added to the battery
    var cost: Double?
    var supercharger: Bool
    var place: String
    var lat: Double?
    var lon: Double?
    var id: Double { start }
    var date: Date { Date(timeIntervalSince1970: start) }
    var minutes: Int { max(Int(((end - start) / 60).rounded()), 0) }
}

/// The solar system's monthly instalment, counted up to and including its last month.
enum SolarInstalment {
    static let amountKey = "tariff.solarInstalment"
    static let lastKey = "tariff.solarLastMonth"     // year × 12 + month − 1
    static let defaultAmount = 383.16
    static let defaultLast = 2030 * 12 + 10          // November 2030
    static func index(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        return (c.year ?? 2000) * 12 + (c.month ?? 1) - 1
    }
    static func label(_ i: Int) -> String {
        let d = Calendar.current.date(from: DateComponents(year: i / 12, month: i % 12 + 1)) ?? Date()
        return d.formatted(.dateTime.month(.abbreviated).year())
    }
}

/// Charge sessions by month. Kept in Caches (Tessie can send them again).
@MainActor
final class ChargeLog: ObservableObject {
    static let shared = ChargeLog()
    @Published private(set) var months: [String: [ChargeSession]] = [:]
    @Published private(set) var loading = false
    @Published var message: String?
    /// The month shown on the cost pages (0 = this one).
    @Published var costOffset = 0
    private var fetched: [String: Date] = [:]
    private static var file: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("charges.json")
    }

    private init() {
        if let d = try? Data(contentsOf: Self.file), let m = try? JSONDecoder().decode([String: [ChargeSession]].self, from: d) { months = m }
    }

    static func month(_ offset: Int) -> PeriodRange { PeriodRange.make(.month, offset: offset, firstDay: nil) }
    private func key(_ r: PeriodRange) -> String { String(SolarInstalment.index(r.start)) }
    func sessions(_ r: PeriodRange) -> [ChargeSession]? { months[key(r)] }

    func load(_ r: PeriodRange, vin: String?) async {
        let k = key(r)
        if let t = fetched[k], Date().timeIntervalSince(t) < 60 { return }
        guard let t = TessieClient.configured(), let vin = vin ?? UserDefaults.standard.string(forKey: TessieClient.vinKey) else {
            message = "Add your Tessie token in the menu › Connection."
            return
        }
        loading = true
        defer { loading = false }
        do {
            let rows = try await t.charges(vin, from: r.start, to: r.end.addingTimeInterval(-1))
            months[k] = rows.filter { $0.date >= r.start && $0.date < r.end }.sorted { $0.start > $1.start }
            fetched[k] = Date()
            message = nil
            if let d = try? JSONEncoder().encode(months) { try? d.write(to: Self.file, options: .atomic) }
        } catch {
            if !Task.isCancelled { message = "Couldn't update from Tessie: \(error.localizedDescription)" }
        }
    }
}

extension TessieClient {
    func charges(_ vin: String, from: Date, to: Date) async throws -> [ChargeSession] {
        let list = try await chargeRows(vin, query: [
            "from": "\(Int(from.timeIntervalSince1970))", "to": "\(Int(to.timeIntervalSince1970))",
            "distance_format": "km", "timezone": TimeZone.current.identifier])
        return list.compactMap { r in
            func n(_ k: String) -> Double? { (r[k] as? NSNumber)?.doubleValue }
            guard let s = n("started_at") else { return nil }
            return ChargeSession(start: s, end: n("ended_at") ?? s, kWh: n("energy_added") ?? 0, cost: n("cost"),
                                 supercharger: r["is_supercharger"] as? Bool ?? false, place: r["location"] as? String ?? "",
                                 lat: n("latitude"), lon: n("longitude"))
        }
    }
}

/// Whether a session was at home: inside the Home-Outer zone (remembered on the phone for when HA can't be reached).
private enum HomePlace {
    static let key = "car.homeZoneSaved"     // [lat, lon, radius]
    static func remember(_ z: [Double]) { UserDefaults.standard.set(z, forKey: key) }
    static func isHome(_ s: ChargeSession) -> Bool? {
        if s.supercharger { return false }
        guard let z = UserDefaults.standard.array(forKey: key) as? [Double], z.count == 3,
              let la = s.lat, let lo = s.lon else { return nil }
        return CLLocation(latitude: la, longitude: lo).distance(from: CLLocation(latitude: z[0], longitude: z[1])) <= z[2]
    }
    static func name(_ s: ChargeSession) -> String {
        if isHome(s) == true { return "Home" }
        if s.supercharger { return "Supercharger" }
        return s.place.split(separator: ",").first.map(String.init) ?? "Away"
    }
}

/// The figures of one month's charging cost.
struct ChargeCost {
    var hasHome = false
    var gridBill = 0.0, gridShare = 0.0, directShare = 0.0, exportShare = 0.0, instalment = 0.0, homeKWh = 0.0
    var directRM: Double { instalment * directShare }
    var exportRM: Double { instalment * gridShare * exportShare }
    var home: Double { gridBill + directRM + exportRM }

    var publicSessions: [ChargeSession] = []
    var publicKnown = false      // the month's sessions have been read
    var publicRM: Double { publicSessions.reduce(0) { $0 + ($1.cost ?? 0) } }
    var publicKWh: Double { publicSessions.reduce(0) { $0 + $1.kWh } }
    var unpriced: Int { publicSessions.filter { ($0.cost ?? 0) <= 0 }.count }
    var total: Double { (hasHome ? home : 0) + publicRM }
    var totalKWh: Double { (hasHome ? homeKWh : 0) + publicKWh }

    @MainActor
    static func make(_ r: PeriodRange, energy: EnergyStore, log: ChargeLog) -> ChargeCost {
        var o = ChargeCost()
        let s = energy.billSummary(.month, r)
        if s.have > 0 {
            o.hasHome = true
            let grid = s.homeGrid + s.carGrid, solar = s.homeSolar + s.carSolar + s.exported
            o.gridBill = s.car.total
            o.gridShare = grid > 0 ? s.carGrid / grid : 0
            o.directShare = solar > 0 ? s.carSolar / solar : 0
            o.exportShare = solar > 0 ? s.exported / solar : 0
            o.homeKWh = s.carGrid + s.carSolar
            let d = UserDefaults.standard
            let amount = d.object(forKey: SolarInstalment.amountKey) as? Double ?? SolarInstalment.defaultAmount
            let last = d.object(forKey: SolarInstalment.lastKey) as? Int ?? SolarInstalment.defaultLast
            o.instalment = SolarInstalment.index(r.start) <= last ? amount : 0
        }
        if let all = log.sessions(r) {
            o.publicKnown = true
            o.publicSessions = all.filter { HomePlace.isHome($0) == false }
        }
        return o
    }
}

// MARK: - Shared pieces

private func rm(_ v: Double) -> String {
    (v <= -0.005 ? "−" : "") + "RM " + abs(v).formatted(.number.locale(Num.en).precision(.fractionLength(2)))
}
private func share(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
private let hairline = Color(white: 0.18)

private struct ChargeMonthSwitcher: View {
    @Binding var offset: Int
    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", shown: offset > -96) { offset -= 1 }
            Spacer()
            Text(ChargeLog.month(offset).label).font(.app(size: 13.5, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
            Spacer()
            arrow("chevron.right", shown: offset < 0) { offset += 1 }
        }
        .padding(.horizontal, 58)
        .frame(height: 52)
    }
    private func arrow(_ name: String, shown: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 15, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(shown ? 1 : 0)
        .disabled(!shown)
    }
}

private struct ChargeMenuRow: View {
    let title: String
    let subtitle: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.app(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Text(subtitle).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
            }
            .padding(.horizontal, 24)
            .frame(height: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ChargeCardRow: View {
    let title: String
    let subtitle: String
    let value: String
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.app(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
            }
            Spacer(minLength: 0)
            Text(value).font(.app(size: 13.5, weight: .semibold)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
    }
}

private struct ChargeCard<C: View>: View {
    @ViewBuilder let content: C
    var body: some View {
        VStack(spacing: 0) { content }
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(white: 0.24), lineWidth: 1))
            .padding(.horizontal, 20)
    }
}

private var rule: some View { Rectangle().fill(hairline).frame(height: 1) }

// MARK: - Charging

struct ChargingMenuPage: View {
    @ObservedObject var myHome: MyHomeModel
    @ObservedObject var energy: EnergyStore
    @ObservedObject var car: CarModel
    @Binding var path: [Route]
    @ObservedObject private var log = ChargeLog.shared
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    var body: some View {
        let r = ChargeLog.month(0)
        let _ = tariffRev
        let c = ChargeCost.make(r, energy: energy, log: log)
        let month = r.start.formatted(.dateTime.month(.wide))
        ScrollView {
            VStack(spacing: 0) {
                ChargeMenuRow(title: "Vehicle Charging", subtitle: "Charging mode" + (myHome.mode.map { " · \($0)" } ?? "")) { path.append(.vehicleCharging) }
                ChargeMenuRow(title: "Charge History", subtitle: "Sessions from Tessie") { path.append(.chargeHistory) }
                ChargeMenuRow(title: "Charge Cost", subtitle: c.hasHome || c.publicKnown ? "\(month) · \(rm(c.total))" : month) {
                    log.costOffset = 0
                    path.append(.chargeCost)
                }
            }
            .padding(.top, 12)
        }
        .teslaPage("Charging")
        .task {
            await myHome.refresh()
            await loadCost(r, energy: energy, car: car)
        }
    }
}

@MainActor
private func loadCost(_ r: PeriodRange, energy: EnergyStore, car: CarModel) async {
    if let z = await car.loadZone() { HomePlace.remember([z.lat, z.lon, z.radius]) }
    await ChargeLog.shared.load(r, vin: car.vin)
    await energy.refresh()
}

// MARK: - Charge History

struct ChargeHistoryPage: View {
    @ObservedObject var car: CarModel
    @ObservedObject private var log = ChargeLog.shared
    @State private var offset = 0
    @State private var export: ExportFile?

    private struct ExportFile: Identifiable { let url: URL; var id: URL { url } }
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "H:mm"
        return f
    }()

    var body: some View {
        let r = ChargeLog.month(offset)
        let list = log.sessions(r)
        VStack(spacing: 0) {
            ChargeMonthSwitcher(offset: $offset)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list ?? []) { s in row(s) }
                    if list?.isEmpty ?? true {
                        if log.loading { ProgressView().tint(.white).padding(.top, 40) }
                        else if list != nil { note("No charging this month.") }
                    }
                    if let m = log.message { note(m) }
                }
                .padding(.bottom, 30)
            }
        }
        .teslaPage("Charge History", trailing: AnyView(
            Button { share(list ?? [], r) } label: {
                Image(systemName: "arrow.down.to.line").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(list?.isEmpty ?? true ? 0.3 : 1)
            .disabled(list?.isEmpty ?? true)
            .accessibilityLabel("Export CSV")
        ))
        .task(id: offset) {
            if let z = await car.loadZone() { HomePlace.remember([z.lat, z.lon, z.radius]) }
            await log.load(ChargeLog.month(offset), vin: car.vin)
        }
        .sheet(item: $export) { f in ChargeShareSheet(url: f.url).presentationDetents([.medium, .large]) }
    }

    private func row(_ s: ChargeSession) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(Self.day.string(from: s.date)) · \(Self.time.string(from: s.date))").font(.app(size: 14, weight: .semibold))
                    Text("\(s.minutes / 60) hr \(s.minutes % 60) min · \(HomePlace.name(s))")
                        .font(.app(size: 11.5, weight: .medium)).foregroundStyle(TeslaDark.rowLabel).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(Num.one(s.kWh) + " kWh").font(.app(size: 14, weight: .semibold))
            }
            .frame(height: 50)
            rule
        }
        .padding(.horizontal, 30)
    }

    private func note(_ t: String) -> some View {
        Text(t).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).multilineTextAlignment(.center)
            .padding(.horizontal, 30).padding(.top, 24)
    }

    private func share(_ list: [ChargeSession], _ r: PeriodRange) {
        var csv = "date,time,minutes,kWh added,cost,location\n"
        for s in list {
            let place = s.place.replacingOccurrences(of: "\"", with: "\"\"")
            csv += "\(Self.day.string(from: s.date)),\(Self.time.string(from: s.date)),\(s.minutes),\(s.kWh),\(s.cost.map { String($0) } ?? ""),\"\(place)\"\n"
        }
        let name = "Teslar-charges-" + Self.day.string(from: r.start).prefix(7) + ".csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(String(name))
        do { try Data(csv.utf8).write(to: url, options: .atomic); export = ExportFile(url: url) }
        catch { log.message = "Couldn't make the file." }
    }
}

private struct ChargeShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Charge Cost

enum CostKind: Hashable {
    case home, publicCharging, total
    var title: String {
        switch self {
        case .home: return "Home Charging Cost"
        case .publicCharging: return "Public Charging Cost"
        case .total: return "Total Charging Cost"
        }
    }
}

struct ChargeCostPage: View {
    var kind: CostKind? = nil     // nil: the menu of the three
    @ObservedObject var energy: EnergyStore
    @ObservedObject var car: CarModel
    @Binding var path: [Route]
    @ObservedObject private var log = ChargeLog.shared
    @AppStorage(Tariff.revKey) private var tariffRev = 0
    @AppStorage(SolarInstalment.amountKey) private var amount = SolarInstalment.defaultAmount
    @AppStorage(SolarInstalment.lastKey) private var last = SolarInstalment.defaultLast
    @State private var editing = false

    var body: some View {
        let r = ChargeLog.month(log.costOffset)
        let _ = (tariffRev, amount, last)
        let c = ChargeCost.make(r, energy: energy, log: log)
        VStack(spacing: 0) {
            ChargeMonthSwitcher(offset: $log.costOffset)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch kind {
                    case nil: menu(c)
                    case .home: home(c)
                    case .publicCharging: away(c)
                    case .total: total(c)
                    }
                    if let m = log.message ?? energy.message { footnote(m) }
                }
                .padding(.bottom, 30)
            }
        }
        .teslaPage(kind?.title ?? "Charge Cost")
        .task(id: log.costOffset) { await loadCost(ChargeLog.month(log.costOffset), energy: energy, car: car) }
        .sheet(isPresented: $editing) {
            InstalmentSheet(amount: $amount, last: $last)
                .presentationDetents([.height(330)])
                .presentationDragIndicator(.visible)
        }
    }

    private func menu(_ c: ChargeCost) -> some View {
        VStack(spacing: 0) {
            ChargeMenuRow(title: CostKind.home.title, subtitle: c.hasHome ? rm(c.home) : "–") { path.append(.costDetail(.home)) }
            ChargeMenuRow(title: CostKind.publicCharging.title, subtitle: c.publicKnown ? rm(c.publicRM) : "–") { path.append(.costDetail(.publicCharging)) }
            ChargeMenuRow(title: CostKind.total.title, subtitle: c.hasHome || c.publicKnown ? rm(c.total) : "–") { path.append(.costDetail(.total)) }
        }
    }

    private func hero(_ value: Double?, _ kWh: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(log.costOffset == 0 ? "Month so far" : "Full month").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            Text(value.map(rm) ?? "–").font(.app(size: 34, weight: .semibold))
            if let value, kWh > 0.05 {
                Text("\(Num.kwh(kWh)) kWh · \(rm(value / kWh))/kWh").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private func section(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.top, 8)
            Text(title).font(.app(size: 14, weight: .semibold)).padding(.horizontal, 20).padding(.vertical, 14)
        }
    }

    private func footnote(_ t: String) -> some View {
        Text(t).font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel).padding(.horizontal, 20).padding(.top, 12)
    }

    @ViewBuilder private func home(_ c: ChargeCost) -> some View {
        hero(c.hasHome ? c.home : nil, c.homeKWh)
        if c.hasHome {
            section("Breakdown")
            ChargeCard {
                ChargeCardRow(title: "Grid bill share", subtitle: "\(share(c.gridShare)) of grid import", value: rm(c.gridBill))
                rule
                ChargeCardRow(title: "Direct solar", subtitle: "\(plain(c.instalment)) × \(share(c.directShare))", value: rm(c.directRM))
                rule
                ChargeCardRow(title: "Export share", subtitle: "\(plain(c.instalment)) × \(share(c.gridShare)) × \(share(c.exportShare))", value: rm(c.exportRM))
            }
        }
        section("Solar Instalment")
        ChargeCard { ChargeCardRow(title: "Monthly", subtitle: "Counted until \(SolarInstalment.label(last))", value: rm(amount)) }
        HStack {
            Spacer()
            Button("Edit") { editing = true }.font(.app(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                .padding(.vertical, 12).padding(.horizontal, 24)
        }
    }

    private func plain(_ v: Double) -> String { v.formatted(.number.locale(Num.en).precision(.fractionLength(2))) }

    @ViewBuilder private func away(_ c: ChargeCost) -> some View {
        hero(c.publicKnown ? c.publicRM : nil, c.publicKWh)
        section("Sessions")
        if c.publicSessions.isEmpty {
            footnote(c.publicKnown ? "No public charging this month." : "Reading from Tessie…")
        } else {
            ChargeCard {
                ForEach(Array(c.publicSessions.enumerated()), id: \.element.id) { i, s in
                    if i > 0 { rule }
                    ChargeCardRow(title: HomePlace.name(s),
                            subtitle: "\(s.date.formatted(.dateTime.day().month(.abbreviated))) · \(Num.one(s.kWh)) kWh",
                            value: (s.cost ?? 0) > 0 ? rm(s.cost ?? 0) : "No cost")
                }
            }
            if c.unpriced > 0 { footnote("A session with no cost counts as RM 0.00. Add its cost in Tessie.") }
        }
    }

    @ViewBuilder private func total(_ c: ChargeCost) -> some View {
        hero(c.hasHome || c.publicKnown ? c.total : nil, c.totalKWh)
        section("Split")
        ChargeCard {
            ChargeCardRow(title: "Home", subtitle: c.hasHome ? "\(share(c.total > 0 ? c.home / c.total : 0)) · \(Num.kwh(c.homeKWh)) kWh" : "No data",
                    value: c.hasHome ? rm(c.home) : "–")
            rule
            ChargeCardRow(title: "Public", subtitle: c.publicKnown ? "\(share(c.total > 0 ? c.publicRM / c.total : 0)) · \(Num.kwh(c.publicKWh)) kWh" : "No data",
                    value: c.publicKnown ? rm(c.publicRM) : "–")
        }
    }
}

private struct InstalmentSheet: View {
    @Binding var amount: Double
    @Binding var last: Int
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: String?
    @State private var value = 0.0

    var body: some View {
        VStack(spacing: 14) {
            Text("Solar Instalment").font(.app(size: 16, weight: .semibold)).padding(.top, 26)
            HStack {
                Text("Monthly").font(.app(size: 14))
                Spacer()
                TValueField(value: $value, unit: "RM", focus: $focus, key: "instalment")
            }
            HStack {
                Text("Last month").font(.app(size: 14))
                Spacer()
                Picker("Month", selection: Binding(get: { last % 12 }, set: { last = last / 12 * 12 + $0 })) {
                    ForEach(0..<12, id: \.self) { Text(Calendar.current.shortMonthSymbols[$0]).tag($0) }
                }
                Picker("Year", selection: Binding(get: { last / 12 }, set: { last = $0 * 12 + last % 12 })) {
                    ForEach(2024...2045, id: \.self) { Text(String($0)).tag($0) }
                }
            }
            .tint(.white)
            Button {
                focus = nil
                DispatchQueue.main.async { amount = max(value, 0); dismiss() }
            } label: {
                Text("Done").font(.app(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.2)))
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .background(TeslaDark.bg.ignoresSafeArea())
        .onAppear { value = amount }
    }
}
