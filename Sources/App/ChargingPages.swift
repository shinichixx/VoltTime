import SwiftUI
import CoreLocation

// My Car › Charging: Vehicle Charging, Charge History (Tessie's sessions) and Charge Cost (home, public, total).
// Home cost = the vehicle's share of the TNB bill + the solar instalment × (solar the vehicle used directly
// + its share of grid import × solar exported). The running month counts the instalment day by day.
// Charge History shares a month's home cost across its home sessions by kWh drawn from the wall (Tuya meter,
// Tessie's kWh until measured). Tapping a session opens its page (ChargeSessionPage.swift).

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
    // Build 254: battery % at start and end (Tessie), and for home sessions what the Wall Connector's Tuya meter
    // measured (kept for good, worked out once in ChargeSessionPage.swift).
    var startSoc: Double? = nil
    var endSoc: Double? = nil
    var usedKWh: Double? = nil        // from the wall, between the exact power-on and power-off
    var usedExact: Bool? = nil        // true: power readings; false: 5-minute / hourly energy (older than HA keeps)
    var onAt: Double? = nil           // power on / off seen by the meter
    var offAt: Double? = nil
    var powerKW: [Float]? = nil       // build 254 only: 5-minute average power (now powerCW)
    var powerCW: [Int]? = nil         // build 255: 5-minute average power from onAt (or start), in 10 W steps
    var noReadings: Bool? = nil       // Home Assistant answered but had no meter readings: not asked again
    // Build 256: public sessions. Tessie's energy used; Tesla's own Supercharger record (Fleet API, when signed in);
    // the power curve and pack temperature from Tessie's states (read once when the session is opened).
    var tessieUsedKWh: Double? = nil
    var teslaKWh: Double? = nil       // Supercharger meter: "Energy Delivered" in the Tesla app
    var teslaCost: Double? = nil      // what Tesla billed (0 with credits)
    var teslaCurrency: String? = nil
    var teslaMinutes: Int? = nil      // plug-in to unplug, as the Tesla app shows it
    // Build 257: Tessie's states every 30 s from start to end, for the Charge Curve (all sessions).
    var curveT: [Int]? = nil          // seconds from the session's start
    var curveSoc: [Int]? = nil        // battery % × 10
    var curveKW: [Int]? = nil         // charger power, kW × 10
    var curveA: [Int]? = nil          // charging current, A
    var curveTemp: [Int]? = nil       // hottest module, °C × 10
    var tempMax: Double? = nil        // peak of the hottest module
    var curveVersion: Int? = nil      // 2: read with times (build 257); older reads are read again once
    // Build 297: home electrical status during a home session, from Home Assistant (read once, kept for good).
    var homeT: [Int]? = nil           // seconds from the session's start, 30 s steps
    var homeA: [Int]? = nil           // whole-home grid current (sensor.grid_current), A × 10, highest in each step
    var cableC: [Int]? = nil          // cable temperature at the Tuya meter, °C × 10 (-9999: no reading)
    var gridPeakA: Double? = nil      // highest grid amps during the session
    var cablePeakC: Double? = nil     // highest cable temperature during the session
    var homeVersion: Int? = nil       // 1: read; set even when Home Assistant had nothing
    var capacityKWh: Double? = nil    // Tessie's pack capacity nearest the session (buffer included)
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
    static let packageKey = "tariff.solarPackage"
    static let finalKey = "tariff.solarFinalPayment"
    static let firstKey = "tariff.solarFirstMonth"   // year × 12 + month − 1
    static let defaultPackage = 22990.0
    static let defaultFinal = 383.56
    static let defaultFirst = 2025 * 12 + 11         // December 2025
    /// The month's instalment: the final payment in the last month.
    static func amount(for i: Int, monthly: Double, final: Double, last: Int) -> Double { i == last ? final : monthly }
    /// Months counted up to this one (the running month included), at most `of`.
    static func paidMonths(first: Int, last: Int, now: Date = Date()) -> (done: Int, of: Int) {
        let of = max(last - first + 1, 0)
        return (min(max(index(now) - first + 1, 0), of), of)
    }
    static func paid(first: Int, last: Int, monthly: Double, final: Double, now: Date = Date()) -> Double {
        let n = paidMonths(first: first, last: last, now: now)
        return Double(n.done) * monthly + (n.done == n.of && n.of > 0 ? final - monthly : 0)
    }
    static func index(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        return (c.year ?? 2000) * 12 + (c.month ?? 1) - 1
    }
    /// Days counted and days in the month, only while that month is running.
    static func progress(_ start: Date, now: Date = Date()) -> (day: Int, of: Int)? {
        let c = Calendar.current
        guard c.isDate(start, equalTo: now, toGranularity: .month), let n = c.range(of: .day, in: .month, for: now)?.count else { return nil }
        return (c.component(.day, from: now), n)
    }
    static func label(_ i: Int) -> String {
        let d = Calendar.current.date(from: DateComponents(year: i / 12, month: i % 12 + 1)) ?? Date()
        return d.formatted(.dateTime.month(.abbreviated).year())
    }
}

/// Charge sessions and drives, read once and kept in Application Support (and in backups).
@MainActor
final class ChargeLog: ObservableObject {
    static let shared = ChargeLog()
    @Published private(set) var saved = Saved()
    @Published private(set) var loading = false
    @Published var message: String?
    /// The month shown on the cost pages (0 = this one).
    @Published var costOffset = 0
    private var syncedAt: Date?
    private var task: Task<Void, Never>?
    var curveReads: [Double: Task<Bool, Never>] = [:]
    var prefetching = false
    var prefetchingHome = false

    struct Saved: Codable {
        var sessions: [ChargeSession] = []
        var drives: [String: Double] = [:]    // start time -> km
        var capacity: [String: Double]? = nil // Tessie battery health readings: time -> capacity kWh (build 254)
    }

    nonisolated static var file: URL { AppData.support.appendingPathComponent("charges-history.json") }

    private init() {
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s }
    }

    static func month(_ offset: Int) -> PeriodRange { PeriodRange.make(.month, offset: offset, firstDay: nil) }

    /// The first charge or drive on record.
    var firstRecord: Date? {
        (saved.sessions.map(\.start) + saved.drives.keys.compactMap(Double.init)).min().map { Date(timeIntervalSince1970: $0) }
    }

    /// nil until the history has been read once.
    func sessions(_ r: PeriodRange) -> [ChargeSession]? {
        let list = saved.sessions.filter { $0.date >= r.start && $0.date < r.end }.sorted { $0.start > $1.start }
        return list.isEmpty && SyncMark.get("charges") == nil ? nil : list
    }

    /// Km driven in a period.
    func distance(_ r: PeriodRange) -> Double? {
        guard SyncMark.get("charges") != nil else { return nil }
        let a = r.start.timeIntervalSince1970, b = r.end.timeIntervalSince1970
        return saved.drives.reduce(0) { sum, e in
            guard let t = Double(e.key), t >= a, t < b else { return sum }
            return sum + e.value
        }
    }

    /// Reads what came since the last successful update (everything the first time, or on `redownload`).
    func sync(redownload: Bool = false) async {
        if let task { await task.value; if !redownload { return } }
        if !redownload, let s = syncedAt, Date().timeIntervalSince(s) < 60 { return }
        guard let t = TessieClient.configured(),
              let vin = UserDefaults.standard.string(forKey: TessieClient.vinKey), !vin.isEmpty else {
            message = "Add your Tessie token in the menu › Connection."
            return
        }
        let run = Task { @MainActor in
            loading = true
            defer { loading = false }
            let now = Date()
            // A day and a half back: a charge or drive that was still running at the last update.
            // Builds 254 / 256: everything once more, to pick up each session's battery % and Tessie's energy used.
            let soc = SyncMark.get("charges.v256") != nil || saved.sessions.isEmpty
            let from = redownload || !soc ? nil : SyncMark.get("charges")?.addingTimeInterval(-36 * 3600)
            do {
                let charges = try await t.charges(vin, from: from, to: now)
                let drives = try await t.drives(vin, from: from, to: now)
                var s = redownload && !charges.isEmpty ? Saved() : saved
                var byStart = Dictionary(s.sessions.map { ($0.start, $0) }, uniquingKeysWith: { _, b in b })
                let before = Dictionary(saved.sessions.map { ($0.start, $0) }, uniquingKeysWith: { _, b in b })
                for var c in charges {
                    if let old = before[c.start] { c.keep(old) }
                    byStart[c.start] = c
                }
                if s.capacity == nil { s.capacity = saved.capacity }
                s.sessions = byStart.values.sorted { $0.start < $1.start }
                if redownload && s.drives.isEmpty && drives.isEmpty { s.drives = saved.drives }
                for d in drives { s.drives[String(Int(d.start))] = d.km }
                saved = s
                write()
                SyncMark.set("charges", now)
                SyncMark.set("charges.ok", now)
                SyncMark.set("charges.v256", now)
                syncedAt = now
                message = nil
            } catch {
                if !Task.isCancelled { message = "Couldn't update from Tessie: \(error.localizedDescription)" }
            }
        }
        task = run
        await run.value
        task = nil
    }

    func write() {
        if let d = try? JSONEncoder().encode(saved) { DiskWriter.write(d, to: Self.file) }
    }

    /// Puts measured sessions and capacity readings back (ChargeSessionPage.swift works them out).
    func store(_ sessions: [ChargeSession], capacity: [String: Double]?) {
        var s = saved
        var byStart = Dictionary(s.sessions.map { ($0.start, $0) }, uniquingKeysWith: { _, b in b })
        for c in sessions { byStart[c.start] = c }
        s.sessions = byStart.values.sorted { $0.start < $1.start }
        if let capacity { s.capacity = capacity }
        saved = s
        write()
    }

    /// Restore: adds charges and drives the phone doesn't have.
    func merge(_ data: Data) -> Int {
        guard let s = try? JSONDecoder().decode(Saved.self, from: data) else { return 0 }
        let have = Set(saved.sessions.map(\.start))
        let new = s.sessions.filter { !have.contains($0.start) }
        let backed = Dictionary(s.sessions.map { ($0.start, $0) }, uniquingKeysWith: { _, b in b })
        var mine = saved.sessions
        for i in mine.indices { if let b = backed[mine[i].start] { mine[i].keep(b) } }
        saved.sessions = (mine + new).sorted { $0.start < $1.start }
        saved.drives.merge(s.drives) { old, _ in old }
        if let c = s.capacity { saved.capacity = (saved.capacity ?? [:]).merging(c) { old, _ in old } }
        write()
        return new.count
    }
}

extension TessieClient {
    private func span(_ from: Date?, _ to: Date) -> [String: String] {
        var q = ["distance_format": "km", "timezone": TimeZone.current.identifier]
        if let from { q["from"] = "\(Int(from.timeIntervalSince1970))"; q["to"] = "\(Int(to.timeIntervalSince1970))" }
        return q
    }

    /// Drives (all of them when `from` is nil): start time and length.
    func drives(_ vin: String, from: Date?, to: Date) async throws -> [(start: Double, km: Double)] {
        try await driveRows(vin, query: span(from, to)).compactMap { r in
            guard let s = (r["started_at"] as? NSNumber)?.doubleValue else { return nil }
            return (s, (r["odometer_distance"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    func charges(_ vin: String, from: Date?, to: Date) async throws -> [ChargeSession] {
        let list = try await chargeRows(vin, query: span(from, to))
        return list.compactMap { r in
            func n(_ k: String) -> Double? { (r[k] as? NSNumber)?.doubleValue }
            guard let s = n("started_at") else { return nil }
            return ChargeSession(start: s, end: n("ended_at") ?? s, kWh: n("energy_added") ?? 0, cost: n("cost"),
                                 supercharger: r["is_supercharger"] as? Bool ?? false, place: r["location"] as? String ?? "",
                                 lat: n("latitude"), lon: n("longitude"),
                                 startSoc: n("starting_battery"), endSoc: n("ending_battery"), tessieUsedKWh: n("energy_used"))
        }
    }
}

/// Whether a session was at home: inside the Home-Outer zone (remembered on the phone for when HA can't be reached).
enum HomePlace {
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
    var tnb = false      // the month has a TNB bill record
    var gridBill = 0.0, gridShare = 0.0, directShare = 0.0, exportShare = 0.0, instalment = 0.0, homeKWh = 0.0
    var directRM: Double { instalment * directShare }
    var exportRM: Double { instalment * gridShare * exportShare }
    var home: Double { gridBill + directRM + exportRM }

    var homeSessionKWh = 0.0
    var homeWallKWh = 0.0     // the same sessions, by energy from the wall (Tuya meter where measured)
    /// A home session's part of the month's home cost, by its energy from the wall.
    func homeCost(_ s: ChargeSession) -> Double? {
        hasHome && homeWallKWh > 0 ? home * s.wallKWh / homeWallKWh : nil
    }

    var publicSessions: [ChargeSession] = []
    var publicKnown = false      // the month's sessions have been read
    var publicRM: Double { publicSessions.reduce(0) { $0 + ($1.paid ?? 0) } }
    var publicKWh: Double { publicSessions.reduce(0) { $0 + $1.kWh } }
    var unpriced: Int { publicSessions.filter { !$0.supercharger && ($0.paid ?? 0) <= 0 }.count }
    var total: Double { (hasHome ? home : 0) + publicRM }
    var totalKWh: Double { (hasHome ? homeKWh : 0) + publicKWh }

    @MainActor
    static func make(_ r: PeriodRange, energy: EnergyStore, log: ChargeLog) -> ChargeCost {
        var o = ChargeCost()
        // TNB's figures for a recorded month, else calibrated ones where a month is switched on.
        let s = energy.billSummary(.month, r, adjust: energy.billAdjust(r)).settled
        o.tnb = energy.tnbMonth(r.start) != nil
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
            let part = SolarInstalment.progress(r.start).map { Double($0.day) / Double($0.of) } ?? 1
            let final = d.object(forKey: SolarInstalment.finalKey) as? Double ?? SolarInstalment.defaultFinal
            let first = d.object(forKey: SolarInstalment.firstKey) as? Int ?? SolarInstalment.defaultFirst
            let i = SolarInstalment.index(r.start)
            o.instalment = i >= first && i <= last ? SolarInstalment.amount(for: i, monthly: amount, final: final, last: last) * part : 0
        }
        if let all = log.sessions(r) {
            o.publicKnown = true
            o.publicSessions = all.filter { HomePlace.isHome($0) == false }
            let home = all.filter { HomePlace.isHome($0) == true }
            o.homeSessionKWh = home.reduce(0) { $0 + $1.kWh }
            o.homeWallKWh = home.reduce(0) { $0 + $1.wallKWh }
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
            Text(ChargeLog.month(offset).label).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
            Spacer()
            arrow("chevron.right", shown: offset < 0) { offset += 1 }
        }
        .padding(.horizontal, 72)
        .frame(height: 52)
        .padding(.top, 14)
    }
    private func arrow(_ name: String, shown: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 12, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(shown ? 1 : 0)
        .disabled(!shown)
    }
}

private func symbol(_ name: String) -> AnyView {
    AnyView(Image(systemName: name).font(.system(size: 20, weight: .semibold)).foregroundStyle(SettingsRow.grey))
}
private var ringgitGlyph: AnyView {
    AnyView(Text("RM").font(.app(size: 9, weight: .bold)).foregroundStyle(SettingsRow.grey)
        .frame(width: 23, height: 23)
        .overlay(Circle().strokeBorder(SettingsRow.grey, lineWidth: 2.2)))
}
private func rate(_ value: Double, _ kWh: Double) -> String {
    kWh > 0.05 ? " · \(rm(value / kWh))/kWh" : ""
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
        // The month's energy charged, split between home and public.
        let charged = c.homeSessionKWh + c.publicKWh
        let homePct = charged > 0 ? Int((c.homeSessionKWh / charged * 100).rounded()) : 0
        let split: String? = c.publicKnown && charged > 0 ? "\(homePct)% home · \(100 - homePct)% public" : nil
        ScrollView {
            VStack(spacing: 0) {
                Text("VEHICLE SETTINGS").font(.app(size: 12.5, weight: .semibold)).foregroundStyle(SettingsRow.grey)
                    .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20, alignment: .leading)
                    .padding(.leading, 20.3)
                    .padding(.top, 38.7)
                SettingsRow(title: "Vehicle Charging", icon: AnyView(VehicleFrontGlyph()), subtitle: myHome.mode.map { "\($0)" }) { path.append(.vehicleCharging) }
                    .padding(.top, 11.3)
                ChargerSitesRow(car: car) { path.append(.chargerMap) }
                SettingsRow(title: "Charge History", icon: symbol("clock.arrow.circlepath"), subtitle: split) { path.append(.chargeHistory) }
                SettingsRow(title: "Charge Cost", icon: ringgitGlyph,
                            subtitle: c.hasHome || c.publicKnown ? "\(rm(c.total))\(rate(c.total, c.totalKWh))" : nil) {
                    log.costOffset = 0
                    path.append(.chargeCost)
                }
            }
        }
        .fadeUnderBar()
        .teslaPage("Settings", black: true, tesla: true)
        .task {
            await myHome.refresh()
            await loadCost(r, energy: energy, car: car)
        }
    }
}

@MainActor
private func loadCost(_ r: PeriodRange, energy: EnergyStore, car: CarModel) async {
    if let z = await car.loadZone() { HomePlace.remember([z.lat, z.lon, z.radius]) }
    await ChargeLog.shared.sync()
    await energy.refresh()
}

// MARK: - Charge History

struct ChargeHistoryPage: View {
    @ObservedObject var energy: EnergyStore
    @ObservedObject var car: CarModel
    @ObservedObject private var log = ChargeLog.shared
    @AppStorage(Tariff.revKey) private var tariffRev = 0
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
        let _ = tariffRev
        let c = ChargeCost.make(r, energy: energy, log: log)
        VStack(spacing: 0) {
            ChargeMonthSwitcher(offset: $offset)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list ?? []) { s in
                        NavigationLink(value: Route.chargeSession(s.start)) { row(s, c) }.buttonStyle(.plain)
                    }
                    if list?.isEmpty ?? true {
                        if log.loading { ProgressView().tint(.white).padding(.top, 40) }
                        else if list != nil { note("No charging this month.") }
                    }
                    if let m = log.message { note(m) }
                }
                .padding(.top, 13.7)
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
        ), tesla: true)
        .task(id: offset) {
            if let z = await car.loadZone() { HomePlace.remember([z.lat, z.lon, z.radius]) }
            await log.sync()
            await energy.refresh()
            await log.measure(energy: energy, capacityNow: car.health.capacityKWh)
        }
        .sheet(item: $export) { f in ChargeShareSheet(url: f.url).presentationDetents([.medium, .large]) }
    }

    private func cost(_ s: ChargeSession, _ c: ChargeCost) -> String? {
        switch HomePlace.isHome(s) {
        case true?: return c.homeCost(s).map(rm)
        default:
            if let v = s.paid, v > 0 { return rm(v) }
            return s.supercharger ? "Free" : nil
        }
    }

    private func row(_ s: ChargeSession, _ c: ChargeCost) -> some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 4) {
                HStack {
                    Text("\(Self.day.string(from: s.date)) · \(Self.time.string(from: s.date))")
                    Spacer(minLength: 8)
                    Text(Num.one(HomePlace.isHome(s) == true ? s.wallKWh : s.kWh) + " kWh")
                }
                .font(.app(size: 12.5, weight: .semibold))
                HStack(spacing: 4) {
                    Image(systemName: HomePlace.isHome(s) == true ? "house.fill" : "bolt.fill").font(.system(size: 9))
                        .frame(width: 10)
                    Text("\(s.minutes / 60) hr \(s.minutes % 60) min").font(.app(size: 10, weight: .semibold))
                    Spacer(minLength: 0)
                    if let v = cost(s, c) { Text(v).font(.app(size: 10, weight: .semibold)) }
                }
                .foregroundStyle(TeslaDark.rowLabel)
            }
            .frame(maxHeight: .infinity)
            rule
        }
        .frame(height: 51)
        .padding(.leading, 30)
        .padding(.trailing, 30.5)
        .contentShape(Rectangle())
    }

    private func note(_ t: String) -> some View {
        Text(t).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).multilineTextAlignment(.center)
            .padding(.horizontal, 30).padding(.top, 24)
    }

    private func share(_ list: [ChargeSession], _ r: PeriodRange) {
        var csv = "date,time,minutes,kWh added (Tessie),kWh used (meter),kWh added (battery %),efficiency,cost,location\n"
        for s in list {
            let place = s.place.replacingOccurrences(of: "\"", with: "\"\"")
            func f(_ v: Double?, _ d: Int = 2) -> String { v.map { String(format: "%.\(d)f", $0) } ?? "" }
            csv += "\(Self.day.string(from: s.date)),\(Self.time.string(from: s.date)),\(s.minutes),\(s.kWh),\(f(s.energyUsed)),\(f(s.addedKWh)),\(f(s.efficiency, 3)),\(s.paid.map { String($0) } ?? ""),\"\(place)\"\n"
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
    @AppStorage(SolarInstalment.packageKey) private var pkg = SolarInstalment.defaultPackage
    @AppStorage(SolarInstalment.finalKey) private var finalPay = SolarInstalment.defaultFinal
    @AppStorage(SolarInstalment.firstKey) private var first = SolarInstalment.defaultFirst
    @State private var editing = false
    @State private var explaining = false

    var body: some View {
        let r = ChargeLog.month(log.costOffset)
        let _ = (tariffRev, amount, last, finalPay, first, pkg)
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
        .teslaPage(kind?.title ?? "Charge Cost", tesla: true)
        .task(id: log.costOffset) {
            let month = ChargeLog.month(log.costOffset)
            await loadCost(month, energy: energy, car: car)
            if kind == .total { await log.sync() }
        }
        .sheet(isPresented: $editing) {
            InstalmentSheet(pkg: $pkg, amount: $amount, finalPay: $finalPay, first: $first, last: $last)
                .presentationDetents([.height(480)])
                .presentationDragIndicator(.visible)
        }
    }

    private func menu(_ c: ChargeCost) -> some View {
        func line(_ known: Bool, _ value: Double, _ kWh: Double) -> String { known ? rm(value) + rate(value, kWh) : "–" }
        return VStack(spacing: 0) {
            SettingsRow(title: "Home", icon: symbol("house.fill"),
                        subtitle: line(c.hasHome, c.home, c.homeKWh)) { path.append(.costDetail(.home)) }
            SettingsRow(title: "Public", icon: symbol("bolt.fill"),
                        subtitle: line(c.publicKnown, c.publicRM, c.publicKWh)) { path.append(.costDetail(.publicCharging)) }
            SettingsRow(title: "Total", icon: symbol("sum"),
                        subtitle: line(c.hasHome || c.publicKnown, c.total, c.totalKWh)) { path.append(.costDetail(.total)) }
        }
        .padding(.top, 4)
    }

    private func hero(_ value: Double?, _ kWh: Double, km: Double? = nil, basis: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text((log.costOffset == 0 ? "Month so far" : "Full month") + (basis.map { " · " + $0 } ?? "")).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            Text(value.map(rm) ?? "–").font(.app(size: 34, weight: .semibold))
            if let value, kWh > 0.05 {
                Text("\(Num.kwh(kWh)) kWh · \(rm(value / kWh))/kWh").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            }
            if let value, let km, km >= 0.5 {
                Text("\(km.formatted(.number.locale(Num.en).precision(.fractionLength(0)))) km · \(rm(value / km))/km")
                    .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private func section<A: View>(_ title: String, @ViewBuilder accessory: () -> A) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.top, 8)
            HStack {
                Text(title).font(.app(size: 14, weight: .semibold))
                Spacer()
                accessory().frame(height: 17)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
    }

    private func section(_ title: String) -> some View { section(title) { EmptyView() } }

    private func explanation(_ c: ChargeCost) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            explain("\(share(c.gridShare)) of grid import",
                    "Car's grid energy ÷ all grid import. The car pays this share of the TNB bill.")
            explain("× \(share(c.directShare)) · Direct solar",
                    "Solar used by the car ÷ all solar generated. Applied to the \(rm(c.instalment)) instalment.")
            explain("× \(share(c.gridShare)) × \(share(c.exportShare)) · Export share",
                    "\(share(c.exportShare)) of solar is exported to the grid. The car gets \(share(c.gridShare)) of it, as exports offset grid import.")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(white: 0.138)))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func explain(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.app(size: 12, weight: .semibold))
            Text(text).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func footnote(_ t: String) -> some View {
        Text(t).font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel).padding(.horizontal, 20).padding(.top, 12)
    }

    @ViewBuilder private func home(_ c: ChargeCost) -> some View {
        hero(c.hasHome ? c.home : nil, c.homeKWh, basis: c.tnb ? "TNB bill" : "estimated")
        if c.hasHome {
            section("Breakdown") {
                Button { withAnimation(.easeInOut(duration: 0.2)) { explaining.toggle() } } label: {
                    Image(systemName: explaining ? "info.circle.fill" : "info.circle")
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        .contentShape(Rectangle().inset(by: -14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("How the breakdown is worked out")
            }
            if explaining { explanation(c) }
            ChargeCard {
                ChargeCardRow(title: "Grid bill share", subtitle: "\(share(c.gridShare)) of grid import", value: rm(c.gridBill))
                rule
                ChargeCardRow(title: "Direct solar", subtitle: "\(rm(c.instalment)) × \(share(c.directShare))", value: rm(c.directRM))
                rule
                ChargeCardRow(title: "Export share", subtitle: "\(rm(c.instalment)) × \(share(c.gridShare)) × \(share(c.exportShare))", value: rm(c.exportRM))
            }
        }
        section("Solar Instalment") {
            Button("Edit") { editing = true }.font(.app(size: 13, weight: .semibold))
                .foregroundStyle(Color(red: 62 / 255, green: 130 / 255, blue: 247 / 255))
                .contentShape(Rectangle().inset(by: -14))
        }
        let start = ChargeLog.month(log.costOffset).start
        let running = SolarInstalment.index(start) <= last ? SolarInstalment.progress(start) : nil
        ChargeCard {
            ChargeCardRow(title: "Monthly",
                          subtitle: running.map { "\(rm(amount * Double($0.day) / Double($0.of))) so far · day \($0.day) of \($0.of)" }
                              ?? "Counted until \(SolarInstalment.label(last))",
                          value: rm(amount))
        }
    }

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
                            subtitle: "\(s.date.formatted(.dateTime.day().month(.abbreviated))) · \(Num.one(s.kWh)) kWh" + ((s.paid ?? 0) > 0 ? rate(s.paid ?? 0, s.kWh) : ""),
                            value: (s.paid ?? 0) > 0 ? rm(s.paid ?? 0) : s.supercharger ? "Free" : "No cost")
                }
            }
            if c.unpriced > 0 { footnote("A session with no cost counts as RM 0.00. Add its cost in Tessie.") }
        }
    }

    @ViewBuilder private func total(_ c: ChargeCost) -> some View {
        hero(c.hasHome || c.publicKnown ? c.total : nil, c.totalKWh, km: log.distance(ChargeLog.month(log.costOffset)), basis: c.tnb ? "TNB bill" : "estimated")
        section("Split")
        ChargeCard {
            ChargeCardRow(title: "Home", subtitle: c.hasHome ? "\(share(c.total > 0 ? c.home / c.total : 0)) · \(Num.kwh(c.homeKWh)) kWh\(rate(c.home, c.homeKWh))" : "No data",
                    value: c.hasHome ? rm(c.home) : "–")
            rule
            ChargeCardRow(title: "Public", subtitle: c.publicKnown ? "\(share(c.total > 0 ? c.publicRM / c.total : 0)) · \(Num.kwh(c.publicKWh)) kWh\(rate(c.publicRM, c.publicKWh))" : "No data",
                    value: c.publicKnown ? rm(c.publicRM) : "–")
        }
    }
}

/// Menu › My Products › Home: the solar package, its instalments and progress.
struct SolarInstalmentPage: View {
    @AppStorage(SolarInstalment.packageKey) private var pkg = SolarInstalment.defaultPackage
    @AppStorage(SolarInstalment.amountKey) private var amount = SolarInstalment.defaultAmount
    @AppStorage(SolarInstalment.finalKey) private var finalPay = SolarInstalment.defaultFinal
    @AppStorage(SolarInstalment.firstKey) private var first = SolarInstalment.defaultFirst
    @AppStorage(SolarInstalment.lastKey) private var last = SolarInstalment.defaultLast
    @State private var editing = false

    var body: some View {
        let n = SolarInstalment.paidMonths(first: first, last: last)
        let paid = SolarInstalment.paid(first: first, last: last, monthly: amount, final: finalPay)
        let running = SolarInstalment.index(Date()) >= first && SolarInstalment.index(Date()) < last ? SolarInstalment.progress(Date()) : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ChargeCard {
                    ChargeCardRow(title: "Total package", subtitle: "\(n.of) months", value: rm(pkg))
                    Rectangle().fill(Color(white: 0.18)).frame(height: 1)
                    ChargeCardRow(title: "Monthly",
                                  subtitle: running.map { "\(rm(amount * Double($0.day) / Double($0.of))) so far · day \($0.day) of \($0.of)" } ?? "Every month but the last",
                                  value: rm(amount))
                    Rectangle().fill(Color(white: 0.18)).frame(height: 1)
                    ChargeCardRow(title: "Last payment", subtitle: SolarInstalment.label(last), value: rm(finalPay))
                    Rectangle().fill(Color(white: 0.18)).frame(height: 1)
                    ChargeCardRow(title: "Period", subtitle: "First to last month",
                                  value: SolarInstalment.label(first) + " – " + SolarInstalment.label(last))
                }
                .padding(.top, 16)
                Text("Progress").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 8)
                ChargeCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("\(n.done) of \(n.of) months").font(.app(size: 14))
                            Spacer()
                            Text("\(Int((Double(n.done) / Double(max(n.of, 1)) * 100).rounded()))%")
                                .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                        }
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(white: 0.18)).frame(height: 4)
                            Capsule().fill(Color(red: 0.49, green: 0.82, blue: 0.54)).frame(height: 4)
                                .scaleEffect(x: max(min(Double(n.done) / Double(max(n.of, 1)), 1), 0.001), y: 1, anchor: .leading)
                        }
                    }
                    .padding(14)
                    Rectangle().fill(Color(white: 0.18)).frame(height: 1)
                    ChargeCardRow(title: "Paid", subtitle: "Months counted so far", value: rm(paid))
                    Rectangle().fill(Color(white: 0.18)).frame(height: 1)
                    ChargeCardRow(title: "Remaining", subtitle: "Package − paid", value: rm(max(pkg - paid, 0)))
                }
            }
        }
        .teslaPage("Solar Instalment", black: true, trailing: AnyView(
            Button { editing = true } label: {
                Text("Edit").font(.app(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 62 / 255, green: 130 / 255, blue: 247 / 255))
                    .frame(minWidth: 44, minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        ))
        .sheet(isPresented: $editing) {
            InstalmentSheet(pkg: $pkg, amount: $amount, finalPay: $finalPay, first: $first, last: $last)
                .presentationDetents([.height(480)])
                .presentationDragIndicator(.visible)
        }
    }
}

private struct InstalmentSheet: View {
    @Binding var pkg: Double
    @Binding var amount: Double
    @Binding var finalPay: Double
    @Binding var first: Int
    @Binding var last: Int
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: String?
    @State private var pack = 0.0
    @State private var value = 0.0
    @State private var end = 0.0

    private func months(_ title: String, _ b: Binding<Int>) -> some View {
        HStack {
            Text(title).font(.app(size: 14))
            Spacer()
            Picker("Month", selection: Binding(get: { b.wrappedValue % 12 }, set: { b.wrappedValue = b.wrappedValue / 12 * 12 + $0 })) {
                ForEach(0..<12, id: \.self) { Text(Calendar.current.shortMonthSymbols[$0]).tag($0) }
            }
            Picker("Year", selection: Binding(get: { b.wrappedValue / 12 }, set: { b.wrappedValue = $0 * 12 + b.wrappedValue % 12 })) {
                ForEach(2024...2045, id: \.self) { Text(String($0)).tag($0) }
            }
        }
        .tint(.white)
    }

    private func field(_ title: String, _ v: Binding<Double>, _ key: String) -> some View {
        HStack {
            Text(title).font(.app(size: 14))
            Spacer()
            TValueField(value: v, unit: "RM", focus: $focus, key: key)
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("Solar Instalment").font(.app(size: 16, weight: .semibold)).padding(.top, 26)
            field("Total package", $pack, "package")
            field("Monthly", $value, "instalment")
            field("Last payment", $end, "final")
            months("First month", $first)
            months("Last month", $last)
            Button {
                focus = nil
                DispatchQueue.main.async { pkg = max(pack, 0); amount = max(value, 0); finalPay = max(end, 0); dismiss() }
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
        .onAppear { pack = pkg; value = amount; end = finalPay }
    }
}
