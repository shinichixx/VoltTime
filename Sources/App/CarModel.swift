import SwiftUI
import CoreLocation

/// Everything one quick-control button can do. Pairs (lock / unlock) are one button that follows the car.
enum CarControl: String, CaseIterable, Identifiable {
    case lock, climate, charge, precondition, gate, flash, honk
    case frunk, trunk, windows, keyless, wake
    case setTemp, defrost, seatCool, seatCoolPassenger, overheat, bioweapon, dogMode, campMode, keepMode
    case chargePort, chargeLimit80, amps5, amps32
    case boombox, sentry, valet, guest, lowPower, accessoryPower

    var id: String { rawValue }

    static let defaults: [CarControl] = [.lock, .climate, .charge, .precondition, .gate, .flash]

    enum Group: String, CaseIterable { case access = "Access", climate = "Climate", charging = "Charging", alerts = "Alerts", modes = "Modes" }

    var group: Group {
        switch self {
        case .lock, .frunk, .trunk, .windows, .gate, .keyless, .wake: return .access
        case .climate, .setTemp, .defrost, .seatCool, .seatCoolPassenger, .overheat, .bioweapon, .dogMode, .campMode, .keepMode: return .climate
        case .charge, .chargePort, .chargeLimit80, .amps5, .amps32, .precondition: return .charging
        case .flash, .honk, .boombox: return .alerts
        case .sentry, .valet, .guest, .lowPower, .accessoryPower: return .modes
        }
    }

    var title: String {
        switch self {
        case .lock: return "Lock / unlock"
        case .climate: return "Climate on / off"
        case .charge: return "Start / stop charging"
        case .precondition: return "Precondition battery"
        case .gate: return "Autogate (Home Assistant)"
        case .flash: return "Flash lights"
        case .honk: return "Honk"
        case .frunk: return "Front trunk"
        case .trunk: return "Rear trunk"
        case .windows: return "Vent / close windows"
        case .keyless: return "Keyless driving"
        case .wake: return "Wake vehicle"
        case .setTemp: return "Set cabin to 22°C"
        case .defrost: return "Defrost on / off"
        case .seatCool: return "Driver seat cooling"
        case .seatCoolPassenger: return "Passenger seat cooling"
        case .overheat: return "Cabin overheat protection"
        case .bioweapon: return "Bioweapon defence mode"
        case .dogMode: return "Pet mode"
        case .campMode: return "Camp mode"
        case .keepMode: return "Keep climate on"
        case .chargePort: return "Open / close charge port"
        case .chargeLimit80: return "Charge limit 80%"
        case .amps5: return "Charge at 5 A"
        case .amps32: return "Charge at 32 A"
        case .boombox: return "Boombox"
        case .sentry: return "Sentry on / off"
        case .valet: return "Valet on / off"
        case .guest: return "Guest mode on / off"
        case .lowPower: return "Low power mode"
        case .accessoryPower: return "Keep accessory power"
        }
    }

    var short: String {
        switch self {
        case .lock: return "Lock"
        case .climate: return "Climate"
        case .charge: return "Charge"
        case .precondition: return "Precondition"
        case .gate: return "Gate"
        case .flash: return "Flash"
        case .honk: return "Honk"
        case .frunk: return "Frunk"
        case .trunk: return "Trunk"
        case .windows: return "Windows"
        case .keyless: return "Keyless"
        case .wake: return "Wake"
        case .setTemp: return "22°C"
        case .defrost: return "Defrost"
        case .seatCool: return "Seat cool"
        case .seatCoolPassenger: return "Pass. cool"
        case .overheat: return "Overheat"
        case .bioweapon: return "Bioweapon"
        case .dogMode: return "Pet"
        case .campMode: return "Camp"
        case .keepMode: return "Keep"
        case .chargePort: return "Port"
        case .chargeLimit80: return "80%"
        case .amps5: return "5 A"
        case .amps32: return "32 A"
        case .boombox: return "Boombox"
        case .sentry: return "Sentry"
        case .valet: return "Valet"
        case .guest: return "Guest"
        case .lowPower: return "Low power"
        case .accessoryPower: return "Accessory"
        }
    }

    func icon(_ s: CarSnapshot) -> String {
        switch self {
        case .lock: return s.locked == false ? "lock.open" : "lock"
        case .climate: return s.climateOn ? "fanblades.fill" : "fanblades"
        case .charge: return s.charging ? "bolt.fill" : "bolt"
        case .precondition: return "heat.waves"
        case .gate: return "door.garage.open"
        case .flash: return "lightbulb"
        case .honk: return "speaker.wave.2"
        case .frunk: return "car.side.front.open"
        case .trunk: return "car.side.rear.open"
        case .windows: return "window.vertical.open"
        case .keyless: return "key"
        case .wake: return "sun.max"
        case .setTemp: return "thermometer.medium"
        case .defrost: return "windshield.front.and.heat.waves"
        case .seatCool: return "carseat.left.fan"
        case .seatCoolPassenger: return "carseat.right.fan"
        case .overheat: return "sun.max.trianglebadge.exclamationmark"
        case .bioweapon: return "aqi.medium"
        case .dogMode: return "pawprint"
        case .campMode: return "tent"
        case .keepMode: return "snowflake"
        case .chargePort: return "ev.plug.dc.ccs2"
        case .chargeLimit80: return "battery.75percent"
        case .amps5: return "gauge.with.dots.needle.0percent"
        case .amps32: return "gauge.with.dots.needle.100percent"
        case .boombox: return "music.note"
        case .sentry: return s.sentry ? "record.circle.fill" : "record.circle"
        case .valet: return "person.badge.key"
        case .guest: return "person.2"
        case .lowPower: return s.lowPower == true ? "leaf.fill" : "leaf"
        case .accessoryPower: return s.accessoryPower == true ? "powerplug.fill" : "powerplug"
        }
    }

    /// Asks before doing it (on by default for these; can be changed per button in Settings).
    var riskyByDefault: Bool {
        switch self {
        case .lock, .frunk, .trunk, .windows, .keyless, .valet, .precondition: return true
        default: return false
        }
    }

    /// The centred confirmation: a plain question, one line of what happens, and the button word.
    func question(_ s: CarSnapshot) -> (title: String, message: String, action: String) {
        switch self {
        case .gate: return ("Open or close the front gate?", "", "Yes")
        case .lock: return ("Unlock \(s.name)?", "", "Yes")   // only asked when unlocking
        case .climate: return ("Turn on the A/C?", "Low Power Mode will be turned off first.", "Yes")   // only asked when turning on
        case .frunk: return s.frunkOpen ? ("Close the frunk?", "Only vehicles with a powered frunk can close it remotely.", "Yes")
                                        : ("Open the frunk?", "It can only be closed by hand.", "Yes")
        case .trunk: return s.trunkOpen ? ("Close the rear trunk?", "Make sure nothing is in the way.", "Close")
                                        : ("Open the rear trunk?", "It opens straight away.", "Open")
        case .windows: return s.anyWindowOpen ? ("Close the windows?", "Make sure nothing is in the way.", "Yes")
                                              : ("Vent the windows?", "All 4 windows open a little.", "Yes")
        case .keyless: return ("Start keyless driving?", "You can drive without the phone key for the next 2 minutes.", "Start")
        case .sentry: return s.sentry ? ("Turn off Sentry mode?", "", "Yes")
                                      : ("Turn on Sentry mode?", "Low Power Mode will be turned off first.", "Yes")
        case .valet: return s.valet ? ("Turn off valet mode?", "The vehicle goes back to your normal settings.", "Turn off")
                                    : ("Turn on valet mode?", "Speed is limited and the glovebox locks.", "Turn on")
        case .precondition: return s.preconditioning ? ("Stop preconditioning?", "The A/C turns off.", "Stop")
                                                     : ("Precondition the battery?", "A/C on, cabin set to 19°C.", "Start")
        case .chargePort: return s.portOpen ? ("Close the charge port?", "Unplug the cable first.", "Close")
                                            : ("Open the charge port?", "The port door opens and unlocks the cable.", "Open")
        default: return ("\(title)?", "", short)
        }
    }

    static func load() -> [CarControl] {
        let s = UserDefaults.standard.string(forKey: "car.controls") ?? ""
        let list = s.split(separator: ",").compactMap { CarControl(rawValue: String($0)) }
        return list.count == 6 ? list : defaults
    }

    static func save(_ list: [CarControl]) {
        UserDefaults.standard.set(list.map(\.rawValue).joined(separator: ","), forKey: "car.controls")
    }

    static func asks(_ c: CarControl) -> Bool {
        let d = UserDefaults.standard
        let key = "car.confirm." + c.rawValue
        if c == .gate { return d.object(forKey: "car.gate.ask") == nil ? true : d.bool(forKey: "car.gate.ask") }
        return d.object(forKey: key) == nil ? c.riskyByDefault : d.bool(forKey: key)
    }
}

enum CarColors {
    static let amber = Color(red: 1, green: 179 / 255, blue: 64 / 255)       // #FFB340
    static let red = Color(red: 1, green: 69 / 255, blue: 58 / 255)          // #FF453A
    static let orange = Color(red: 1, green: 159 / 255, blue: 10 / 255)      // #FF9F0A
    static let blue = Color(red: 127 / 255, green: 184 / 255, blue: 1)       // #7FB8FF
    static let line = Color(red: 42 / 255, green: 42 / 255, blue: 46 / 255)  // #2A2A2E
    static let muted = Color(red: 142 / 255, green: 142 / 255, blue: 147 / 255)
}

@MainActor
final class CarModel: ObservableObject {
    /// Tessie's names for the driver's and passenger's seats (right-hand drive).
    static let seatIDs = ["front_right", "front_left"]
    @Published var car = CarSnapshot() {
        didSet {
            // While driving you're in the car: the phone's position replaces Tessie's slower one.
            let d = ["D", "R", "N"].contains(car.gear)
            if d != drivePhone.on {
                d ? drivePhone.start() : drivePhone.stop()
                if !d { mismatches = 0; phoneSpeed = nil; if car.phoneAway == true { car.phoneAway = false } }
            }
            guard d else { return }
            checkPhoneIsWithCar()
            if car.phoneAway != true, let f = drivePhone.fix { overlay(f) }
        }
    }
    private lazy var drivePhone: DrivePhone = {
        let p = DrivePhone()
        p.onFix = { [weak self] f in
            guard let self, self.driving, self.car.phoneAway != true else { return }
            // Fixes come every second while My Car shows the speed: move the map only every 100 m, as before.
            if let la = self.car.lat, let lo = self.car.lon, f.distance(from: CLLocation(latitude: la, longitude: lo)) < 100 { return }
            var c = self.car; c.lat = f.coordinate.latitude; c.lon = f.coordinate.longitude
            if f.course >= 0 { c.heading = f.course }
            self.car = c
        }
        p.onTown = { [weak self] t in self?.phoneTown = t }
        p.onSpeed = { [weak self] v in
            let r = v.map { $0.rounded() }
            if self?.phoneSpeed != r { self?.phoneSpeed = r }
        }
        return p
    }()
    /// The phone's GPS speed (km/h), only while My Car is on screen in Drive.
    @Published var phoneSpeed: Double?
    func trackSpeed(_ on: Bool) { drivePhone.speedMode(on); if !on { phoneSpeed = nil } }
    /// Speed for the status line: the phone's, else Tessie's.
    var shownSpeed: Double { (car.phoneAway == true ? nil : phoneSpeed) ?? car.speedKmh ?? 0 }

    private var checkedAt = 0.0
    private var mismatches = 0
    /// Tessie lags, so compare its position with where the phone was at that same moment.
    /// Two readings in a row more than 2 km apart: the phone isn't with the car. One match brings it back.
    private func checkPhoneIsWithCar() {
        guard let at = car.tessieAt, at != checkedAt, let la = car.tessieLat, let lo = car.tessieLon,
              let p = drivePhone.position(at: Date(timeIntervalSince1970: at)) else { return }
        checkedAt = at
        mismatches = p.distance(from: CLLocation(latitude: la, longitude: lo)) > 2000 ? mismatches + 1 : 0
        let away = mismatches >= 2
        guard away != (car.phoneAway == true) else { return }
        var c = car
        c.phoneAway = away
        if away { c.lat = la; c.lon = lo }
        car = c
    }
    @Published var phoneTown: String?
    private func overlay(_ f: CLLocation) {
        guard car.lat != f.coordinate.latitude || car.lon != f.coordinate.longitude else { return }
        // One assignment: setting lat, lon and heading one by one re-entered didSet before lon was updated (endless recursion).
        var c = car
        c.lat = f.coordinate.latitude; c.lon = f.coordinate.longitude
        if f.course >= 0 { c.heading = f.course }
        car = c
    }
    @Published var health = BatteryHealth()
    @Published var loaded = false
    @Published var refreshing = false
    @Published var error: String?
    @Published var busy: CarControl?
    @Published var toast: Banner?
    /// When remote start runs out: 2 minutes after the vehicle confirmed it.
    @Published var startedUntil: Date?
    @Published var controls = CarControl.load()
    @Published var confirming: CarControl?
    /// Low Power Mode: Tesla doesn't report it, so Teslar shows what it last set (for 3 hours), else "Unknown".
    struct LowPowerNote: Codable, Equatable { var on: Bool; var at: Date }
    @Published var lowPowerNote: LowPowerNote? = {
        guard let d = UserDefaults.standard.data(forKey: "car.lowPowerNote") else { return nil }
        return try? JSONDecoder().decode(LowPowerNote.self, from: d)
    }()
    @Published var choosingLowPower = false
    var lowPowerKnown: Bool? {
        guard let n = lowPowerNote, Date().timeIntervalSince(n.at) < 3 * 3600 else { return nil }
        return n.on
    }
    func noteLowPower(_ on: Bool) {
        let n = LowPowerNote(on: on, at: Date())
        lowPowerNote = n
        if let d = try? JSONEncoder().encode(n) { UserDefaults.standard.set(d, forKey: "car.lowPowerNote") }
        var c = car; c.lowPower = on; car = c
    }
    func setLowPower(_ on: Bool) async {
        choosingLowPower = false
        guard let t = TessieClient.configured(), let vin else { show(.failed("Set up Tessie in My Vehicle settings first")); return }
        busy = .lowPower
        defer { busy = nil }
        show(Banner(title: on ? "Turning on Low Power Mode…" : "Turning off Low Power Mode…", icon: "leaf", tint: CarColors.muted, spinning: true))
        do {
            try await t.command(vin, on ? "enable_low_power_mode" : "disable_low_power_mode")
            noteLowPower(on)
            show(Banner(title: on ? "Low Power Mode on" : "Low Power Mode off", icon: "leaf.fill", tint: on ? TSurface.green : CarColors.muted))
        } catch {
            show(.failed(error))
        }
    }
    /// Cabin overheat protection: 0 off, 1 fan only, 2 with A/C. Turning it on switches Low Power Mode off first,
    /// but only above 20% battery. At 20% or lower (or unknown) nothing is sent unless Low Power Mode is known to be off.
    func setOverheat(_ i: Int) async {
        guard let t = TessieClient.configured(), let vin else { show(.failed("Set up Tessie in My Vehicle settings first")); return }
        let charged = (car.soc ?? 0) > 20
        if i > 0 && !charged && lowPowerKnown != false {
            show(Banner(title: "Battery 20% or lower", detail: "Low Power Mode stays on. Protection not sent.",
                        icon: "exclamationmark", tint: CarColors.orange))
            return
        }
        if i > 0 && charged {
            do {
                show(Banner(title: "Turning off Low Power Mode…", icon: "leaf", tint: CarColors.muted, spinning: true))
                try await t.command(vin, "disable_low_power_mode")
                noteLowPower(false)
            } catch {
                show(.failed(error))
                return
            }
        }
        let params = i == 0 ? ["on": "false"] : ["on": "true", "fan_only": i == 1 ? "true" : "false"]
        await send("set_cabin_overheat_protection", params, done: "Overheat protection " + ["off", "on, no A/C", "on"][i]) {
            $0.overheat = ["Off", "FanOnly", "On"][i]
        }
    }

    @Published var pendingLimit: Double?
    @Published var pendingAmps: Int?              // tapped on the amps bar, not yet confirmed by the car
    private var ampsDelay: Task<Void, Never>?
    private var ampsSending = false
    private var ampsDue = false
    private var confirmedAmps: (value: Double, at: Date)?   // outranks older cached readings
    @Published var gateSent = false      // top-row gate icon shows radio waves for a few seconds

    private var liveUntil: Date?          // straight after a command: read the car itself, not Tessie's cache
    private var liveTask: Task<Void, Never>?
    // One Tessie loop however many pages are open (My Car, Controls, Climate, the detail pages).
    private var pollUsers = 0
    private var pollTask: Task<Void, Never>?
    /// Detail pages open now (Battery reads /battery and Location /location on every poll).
    private var openDetails: [CarDetail] = []
    private var batteryReadAt: Date?
    private var locatedAt: CLLocation?
    private var toastTask: Task<Void, Never>?
    private var limitTask: Task<Void, Never>?

    static let recommendedBar = 2.9
    static let unitKey = "car.tyre.unit"

    /// Tyre pressure bands (bar, read to one decimal), as set in Tyres › Settings.
    enum TyreLevel { case ok, low, flat, high }
    static func tyreLevel(_ bar: Double?) -> TyreLevel {
        guard let b = bar else { return .ok }
        let v = (b * 10).rounded() / 10
        let r = TyreRanges.current
        if v <= r.veryLow + 0.001 { return .flat }
        if v < r.from - 0.001 { return .low }
        if v <= r.to + 0.001 { return .ok }
        return .high
    }
    /// Colour for a reading; `normal` is what an OK tyre uses (grey on My Car, white on the Tyres page).
    static func tyreColor(_ bar: Double?, normal: Color) -> Color {
        switch tyreLevel(bar) {
        case .ok: return normal
        case .low, .high: return CarColors.orange
        case .flat: return CarColors.red
        }
    }

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("car-state.json")
    }

    init() {
        if let d = try? Data(contentsOf: Self.cacheURL),
           let c = try? JSONDecoder().decode(Cached.self, from: d) {
            car = c.car
            health = c.health
            loaded = true
        }
    }

    private struct Cached: Codable { var car: CarSnapshot; var health: BatteryHealth }

    var configured: Bool { TessieClient.configured() != nil && vin != nil }
    var vin: String? { UserDefaults.standard.string(forKey: TessieClient.vinKey).flatMap { $0.isEmpty ? nil : $0 } }

    func reloadControls() { controls = CarControl.load() }

    /// How often the page reads the car: 15 s just after a command, 20 s while charging,
    /// 5 min while it sleeps (nothing changes; Tessie's copy is read, the car is never woken), else 60 s.
    var pollInterval: Double {
        if let u = liveUntil, u > Date() { return 15 }
        if car.charging { return 20 }
        return car.state == "asleep" ? 300 : 60
    }

    /// Keeps the car's readings coming until the calling task is cancelled. `detail`: the page asking.
    func keepPolling(_ detail: CarDetail? = nil) async {
        pollUsers += 1
        if let detail { openDetails.append(detail) }
        if pollTask == nil {
            pollTask = Task { [weak self] in await self?.pollLoop() }
        } else if detail == .battery || detail == .location {
            await refresh()   // that page's extra reading straight away
        }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        if let detail, let i = openDetails.firstIndex(of: detail) { openDetails.remove(at: i) }
        pollUsers -= 1
        if pollUsers == 0 { pollTask?.cancel(); pollTask = nil }
    }

    private func pollLoop() async {
        var backoff = RetryBackoff()
        while !Task.isCancelled {
            await refresh()
            if error != nil { backoff.failed() } else { backoff.succeeded() }
            try? await Task.sleep(for: .seconds(backoff.seconds(normal: pollInterval)))
        }
    }

    /// /battery (pack temperature, voltage, energy left): on the Battery page, while charging or warming
    /// the pack, else every 5 min.
    private var needsBattery: Bool {
        openDetails.contains(.battery) || car.charging || car.preconditioning
            || (batteryReadAt.map { Date().timeIntervalSince($0) > 300 } ?? true)
    }

    /// /location (street address, saved place): on the Location page, while driving, once the car has
    /// moved 150 m since the last one, else every 10 min.
    private func needsLocation(_ c: CarSnapshot) -> Bool {
        if openDetails.contains(.location) || ["D", "R", "N"].contains(c.gear) { return true }
        if let la = c.lat, let lo = c.lon, let at = locatedAt,
           CLLocation(latitude: la, longitude: lo).distance(from: at) > 150 { return true }
        return c.located.map { Date().timeIntervalSince($0) > 600 } ?? true
    }

    func refresh(live: Bool = false) async {
        if homeZone == nil { Task { _ = await loadZone() } }   // for "at home" (Home-Outer zone)
        let useLive = live || (liveUntil.map { $0 > Date() } ?? false)
        guard let t = TessieClient.configured(), let vin else {
            error = "Add your Tessie token: ☰ › Connection › Tessie"
            return
        }
        refreshing = true
        defer { refreshing = false }
        let started = Date()
        do {
            let wantBattery = needsBattery
            let batteryRead: Task<[String: Any]?, Never>? = wantBattery ? Task { try? await t.battery(vin) } : nil
            var c = car
            c.apply(state: try await t.state(vin, live: useLive))
            if let b = (await batteryRead?.value) ?? nil { c.apply(battery: b); batteryReadAt = Date() }
            if needsLocation(c), let l = try? await t.location(vin) {
                c.apply(location: l)
                if let la = c.lat, let lo = c.lon { locatedAt = CLLocation(latitude: la, longitude: lo) }
            }
            // A cached (or earlier) reading must not undo amps the car has just confirmed.
            if let k = confirmedAmps, Date().timeIntervalSince(k.at) < 90, !useLive || started < k.at {
                c.chargeAmps = k.value
            }
            car = c
            error = nil
            loaded = true
            if !(SyncMark.get("health").map(Calendar.current.isDateInToday) ?? false), let h = try? await t.batteryHealth(vin) {
                health = BatteryHealth(h)
                SyncMark.set("health", Date())
                BatteryHistory.shared.addHealth(health)   // one point a day for the health graph
            }
            save()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var savedCopy: (car: CarSnapshot, health: BatteryHealth, at: Date)?

    /// Writes the cache only when something changed (or every 10 min), not on every read (build 253).
    private func save() {
        var key = car
        key.updated = nil
        if let s = savedCopy, s.car == key, s.health == health, Date().timeIntervalSince(s.at) < 600 { return }
        if let d = try? JSONEncoder().encode(Cached(car: car, health: health)) {
            try? d.write(to: Self.cacheURL, options: .atomic)
            savedCopy = (key, health, Date())
        }
    }

    func show(_ text: String) { show(.ok(text)) }

    /// Shows a banner; it slides away after 2.5 s (a "sending…" one stays until the answer replaces it).
    func show(_ b: Banner) {
        toastTask?.cancel()
        toast = b
        guard !b.spinning else { return }
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(b.tint == CarColors.red ? 3.5 : 2.5))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    func dismissBanner() { toastTask?.cancel(); toast = nil }

    // MARK: Buttons

    func tap(_ c: CarControl) {
        if c == .gate { Task { await tapGate() }; return }
        // Unlock and A/C on always ask; lock and A/C off go straight away.
        if c == .lock { if car.locked == false { Task { await run(c) } } else { confirming = c }; return }
        if c == .climate { if car.climateOn { Task { await run(c) } } else { confirming = c }; return }
        if c == .frunk { confirming = c; return }   // always asks
        if CarControl.asks(c) { confirming = c } else { Task { await run(c) } }
    }

    /// The confirmation for a button; the gate's changes when the car is away from home.
    func question(_ c: CarControl) -> (title: String, message: String, action: String, destructive: Bool) {
        if c == .gate, let away = gateAway {
            if let m = away.meters {
                let dist = m < 1000 ? "\(Int((m / 10).rounded() * 10)) m" : String(format: "%.1f km", m / 1000)
                return ("You're not at home", "You're \(dist) from home.\nOpen the front gate anyway?", "Open Gate", true)
            }
            return ("Open the front gate?", "Couldn't check where you are.", "Yes", false)
        }
        let q = c.question(car)
        return (q.title, q.message, q.action, false)
    }

    // MARK: Gate: check the car is inside the home zone first

    struct GateAway: Equatable { var meters: Double? }   // nil meters = couldn't tell
    @Published var gateAway: GateAway?

    static let zoneKey = "car.gate.zone"
    static var zoneEntity: String {
        UserDefaults.standard.string(forKey: zoneKey).flatMap { $0.isEmpty ? nil : $0 } ?? "zone.home_outer"
    }

    struct HomeZone: Equatable { var name: String; var lat: Double; var lon: Double; var radius: Double }
    @Published var homeZone: HomeZone?

    func loadZone() async -> HomeZone? {
        guard let ha = HAClient.configured(), let z = try? await ha.state(Self.zoneEntity) else { return homeZone }
        func n(_ k: String) -> Double? { (z.attributes[k] as? Double) ?? (z.attributes[k] as? Int).map(Double.init) }
        guard let la = n("latitude"), let lo = n("longitude") else { return homeZone }
        let zone = HomeZone(name: (z.attributes["friendly_name"] as? String) ?? "Home", lat: la, lon: lo, radius: n("radius") ?? 100)
        homeZone = zone
        return zone
    }

    private func tapGate() async {
        busy = .gate
        // The phone's own position (you drive the car); Tessie only if the phone can't tell.
        async let phoneFix = PhoneFix.current()
        let zone = await loadZone()
        var here = await phoneFix
        if here == nil {
            let fresh = car.located.map { Date().timeIntervalSince($0) < 120 } ?? false
            if !fresh, let t = TessieClient.configured(), let vin, let l = try? await t.location(vin) {
                var c = car; c.apply(location: l); car = c
            }
            if let la = car.lat, let lo = car.lon { here = CLLocation(latitude: la, longitude: lo) }
        }
        busy = nil
        if let zone, let here {
            let m = here.distance(from: CLLocation(latitude: zone.lat, longitude: zone.lon))
            gateAway = m > zone.radius ? GateAway(meters: m) : nil
        } else {
            gateAway = GateAway(meters: nil)
        }
        if gateAway != nil || CarControl.asks(.gate) { confirming = .gate } else { await run(.gate) }
    }

    func run(_ c: CarControl) async {
        confirming = nil
        if c == .gate { gateAway = nil; await openGate(); return }
        guard let t = TessieClient.configured(), let vin else { show(.failed("Set up Tessie in My Vehicle settings first")); return }
        busy = c
        defer { busy = nil }
        let s = car
        show(.sending(sendingText(c, s)))
        do {
            switch c {
            case .lock: try await t.command(vin, s.locked == false ? "lock" : "unlock")
            case .climate:
                if s.climateOn {
                    // Seat cooling off first (a seat command can switch the climate back on), A/C off last.
                    seatWake = nil
                    for (i, id) in Self.seatIDs.enumerated() where (s.seatCool?[i] ?? 1) > 0 {
                        // A failed seat command must not stop the A/C from turning off.
                        if (try? await t.command(vin, "set_seat_cool", ["seat": id, "level": "0"])) != nil {
                            var a = car.seatCool ?? [0, 0]; a[i] = 0; car.seatCool = a
                        }
                    }
                    try await t.command(vin, "stop_climate")
                } else {
                    // Low Power Mode off first (always: Tessie doesn't say whether it's on), then the A/C.
                    show(Banner(title: "Turning off Low Power Mode…", icon: "leaf", tint: CarColors.muted, spinning: true))
                    try await t.command(vin, "disable_low_power_mode")
                    noteLowPower(false)
                    show(Banner(title: "Turning on the A/C…", icon: "fanblades", tint: CarColors.muted, spinning: true))
                    try await t.command(vin, "start_climate")
                }
            case .charge: try await t.command(vin, s.charging ? "stop_charging" : "start_charging")
            case .precondition:
                // Preconditioning, the Sexy Commander way: A/C on, cabin at 19°C. Again turns it off.
                if s.preconditioning {
                    try await t.command(vin, "stop_climate")
                } else {
                    try await t.command(vin, "start_climate")
                    try await t.command(vin, "set_temperatures", ["temperature": "19"])
                }
            case .flash: try await t.command(vin, "flash")
            case .honk: try await t.command(vin, "honk")
            case .frunk: try await t.command(vin, "activate_front_trunk")
            case .trunk: try await t.command(vin, "activate_rear_trunk")
            case .windows: try await t.command(vin, s.anyWindowOpen ? "close_windows" : "vent_windows")
            case .keyless: try await t.command(vin, "remote_start")
            case .wake: try await t.wake(vin)
            case .setTemp: try await t.command(vin, "set_temperatures", ["temperature": "22"])
            case .defrost: try await t.command(vin, s.defrost == true ? "stop_defrost" : "start_defrost")
            case .seatCool:
                let on = (s.seatCool?[0] ?? 0) > 0
                if !on { try await wakeForSeatCooling(t, vin) }
                try await t.command(vin, "set_seat_cool", ["seat": Self.seatIDs[0], "level": on ? "0" : "3"])
            case .seatCoolPassenger:
                let on = (s.seatCool?[1] ?? 0) > 0
                if !on { try await wakeForSeatCooling(t, vin) }
                try await t.command(vin, "set_seat_cool", ["seat": Self.seatIDs[1], "level": on ? "0" : "3"])
            case .overheat: try await t.command(vin, "set_cabin_overheat_protection", ["on": "true", "fan_only": "false"])
            case .bioweapon: try await t.command(vin, "set_bioweapon_mode", ["on": "true"])
            case .dogMode: try await t.command(vin, "set_climate_keeper_mode", ["mode": s.keeperMode == "dog" ? "0" : "2"])
            case .campMode: try await t.command(vin, "set_climate_keeper_mode", ["mode": s.keeperMode == "camp" ? "0" : "3"])
            case .keepMode: try await t.command(vin, "set_climate_keeper_mode", ["mode": s.keeperMode == "on" ? "0" : "1"])
            case .chargePort: try await t.command(vin, s.portOpen ? "close_charge_port" : "open_charge_port")
            case .chargeLimit80: try await t.command(vin, "set_charge_limit", ["percent": "80"])
            case .amps5: confirmedAmps = nil; try await t.command(vin, "set_charging_amps", ["amps": "5"])
            case .amps32: confirmedAmps = nil; try await t.command(vin, "set_charging_amps", ["amps": "32"])
            case .boombox: try await t.command(vin, "remote_boombox")
            case .sentry:
                if s.sentry {
                    try await t.command(vin, "disable_sentry")
                } else {
                    // Low Power Mode off first, then Sentry (same as the A/C).
                    show(Banner(title: "Turning off Low Power Mode…", icon: "leaf", tint: CarColors.muted, spinning: true))
                    try await t.command(vin, "disable_low_power_mode")
                    noteLowPower(false)
                    show(Banner(title: "Turning Sentry on…", icon: "record.circle", tint: CarColors.muted, spinning: true))
                    try await t.command(vin, "enable_sentry")
                }
            case .valet: try await t.command(vin, s.valet ? "disable_valet" : "enable_valet")
            case .guest: try await t.command(vin, s.guest == true ? "disable_guest" : "enable_guest")
            case .lowPower: try await t.command(vin, lowPowerKnown == true ? "disable_low_power_mode" : "enable_low_power_mode")
            case .accessoryPower: try await t.command(vin, s.accessoryPower == true ? "disable_keep_accessory_power_mode" : "enable_keep_accessory_power_mode")
            case .gate: break
            }
            if c == .keyless { startedUntil = Date().addingTimeInterval(120) }
            show(doneBanner(c, s))
            var n = car; Self.optimistic(c, s, &n); car = n
            save()
            followUp()
        } catch {
            show(.failed(error))
        }
    }

    /// After a command: read the car itself in 2 s, and keep reading it directly for 90 s.
    private func followUp() {
        liveUntil = Date().addingTimeInterval(90)
        liveTask?.cancel()
        liveTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await refresh(live: true)
        }
    }

    /// What the car will look like once the command is done, so the icons change straight away.
    static func optimistic(_ c: CarControl, _ s: CarSnapshot, _ n: inout CarSnapshot) {
        switch c {
        case .lock: n.locked = s.locked == false
        case .climate: n.climateOn = !s.climateOn; if s.climateOn { n.batteryHeater = false }
        case .charge: n.chargingState = s.charging ? "Stopped" : "Charging"
        case .precondition:
            if s.preconditioning { n.climateOn = false; n.batteryHeater = false } else { n.climateOn = true; n.setTempC = 19 }
        case .setTemp: n.setTempC = 22
        case .defrost: n.defrost = !(s.defrost == true)
        case .seatCool: var a = s.seatCool ?? [0, 0]; a[0] = a[0] > 0 ? 0 : 3; n.seatCool = a
        case .seatCoolPassenger: var a = s.seatCool ?? [0, 0]; a[1] = a[1] > 0 ? 0 : 3; n.seatCool = a
        case .dogMode: n.keeperMode = s.keeperMode == "dog" ? "off" : "dog"
        case .campMode: n.keeperMode = s.keeperMode == "camp" ? "off" : "camp"
        case .keepMode: n.keeperMode = s.keeperMode == "on" ? "off" : "on"
        case .chargePort: n.portOpen = !s.portOpen
        case .chargeLimit80: n.limit = 80
        case .amps5, .amps32: break   // the amps reading waits for the car
        case .sentry: n.sentry = !s.sentry
        case .valet: n.valet = !s.valet
        case .guest: n.guest = !(s.guest == true)
        case .lowPower: n.lowPower = !(s.lowPower == true)
        case .accessoryPower: n.accessoryPower = !(s.accessoryPower == true)
        case .frunk: n.frunkOpen = !s.frunkOpen
        case .trunk: n.trunkOpen = !s.trunkOpen
        case .windows: n.windowsOpen = Array(repeating: !s.anyWindowOpen, count: 4)
        default: break
        }
    }

    private func sendingText(_ c: CarControl, _ s: CarSnapshot) -> String {
        switch c {
        case .lock: return s.locked == false ? "Locking…" : "Unlocking…"
        case .climate: return s.climateOn ? "Turning climate off…" : "Turning climate on…"
        case .charge: return s.charging ? "Stopping charging…" : "Starting charging…"
        case .precondition: return s.preconditioning ? "Stopping preconditioning…" : "Starting preconditioning…"
        case .sentry: return s.sentry ? "Turning Sentry off…" : "Turning Sentry on…"
        case .valet: return s.valet ? "Turning valet off…" : "Turning valet on…"
        case .wake: return "Waking the vehicle…"
        default: return "Sending to the vehicle…"
        }
    }

    /// What actually happened, said plainly.
    private func doneBanner(_ c: CarControl, _ s: CarSnapshot) -> Banner {
        let grey = CarColors.muted
        switch c {
        case .lock:
            return s.locked == false ? Banner(title: "Locked", icon: "lock.fill", tint: grey)
                                     : Banner(title: "Unlocked", icon: "lock.open.fill", tint: CarColors.amber)
        case .climate:
            return s.climateOn ? Banner(title: "Climate off", icon: "fanblades", tint: grey)
                               : Banner(title: "Climate on", detail: s.setTempC.map { String(format: "Cooling to %.0f°C", $0) },
                                        icon: "fanblades.fill", tint: Color(red: 10 / 255, green: 132 / 255, blue: 1))
        case .charge:
            if s.charging {
                return Banner(title: "Charging stopped", detail: s.soc.map { "Stays at \(Int($0))%" }, icon: "bolt.fill", tint: grey)
            }
            let amps = s.chargeAmps.map { "\(Int($0)) A · " } ?? ""
            return Banner(title: "Charging started", detail: amps + "charging to \(Int(s.limit ?? 80))%", icon: "bolt.fill", tint: TSurface.green)
        case .precondition:
            return s.preconditioning ? Banner(title: "Preconditioning stopped", detail: "A/C off", icon: "heat.waves", tint: grey)
                                     : Banner(title: "Preconditioning", detail: "A/C on at 19°C", icon: "heat.waves", tint: CarColors.red)
        case .sentry:
            return Banner(title: s.sentry ? "Sentry off" : "Sentry on", icon: "record.circle", tint: s.sentry ? grey : CarColors.red)
        case .valet:
            return Banner(title: s.valet ? "Valet off" : "Valet on", icon: "person.badge.key.fill", tint: s.valet ? grey : CarColors.amber)
        case .flash: return Banner(title: "Lights flashed", icon: "lightbulb.fill", tint: CarColors.amber)
        case .honk: return Banner(title: "Horn sounded", icon: "speaker.wave.2.fill", tint: grey)
        case .frunk: return .ok(s.frunkOpen ? "Front trunk closing" : "Front trunk open")
        case .trunk: return .ok(s.trunkOpen ? "Rear trunk closing" : "Rear trunk open")
        case .windows: return .ok(s.anyWindowOpen ? "Windows closing" : "Windows vented")
        case .wake: return .ok("Vehicle is awake")
        case .lowPower:
            return Banner(title: s.lowPower == true ? "Low Power Mode off" : "Low Power Mode on", icon: "leaf.fill",
                          tint: s.lowPower == true ? grey : TSurface.green)
        case .accessoryPower:
            return Banner(title: s.accessoryPower == true ? "Accessory Power off" : "Accessory Power on",
                          detail: s.accessoryPower == true ? nil : "USB and 12 V stay on after you leave",
                          icon: "powerplug.fill", tint: s.accessoryPower == true ? grey : TSurface.green)
        default: return .ok(c.title, "Done")
        }
    }

    private func openGate() async {
        guard let ha = HAClient.configured() else { show(.failed("Set up Home Assistant in My Home settings first")); return }
        let entity = UserDefaults.standard.string(forKey: "car.gate.entity").flatMap { $0.isEmpty ? nil : $0 }
            ?? "switch.porch_rf_controller_switch_1"
        busy = .gate
        defer { busy = nil }
        do {
            // Same pulse as the autogate script: on, 1 s, off.
            try await ha.call("switch", "turn_on", ["entity_id": entity])
            try? await Task.sleep(for: .seconds(1))
            try await ha.call("switch", "turn_off", ["entity_id": entity])
            show(Banner(title: "Gate signal sent", detail: "Opening or closing", icon: "checkmark", tint: TSurface.green))
            gateSent = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                gateSent = false
            }
        } catch {
            show(Banner(title: "Gate signal not sent", detail: error.localizedDescription, icon: "exclamationmark", tint: CarColors.red))
        }
    }

    /// One Tessie command from the Controls pages. `update` adjusts what the page shows once the car has done it.
    /// Low Power Mode off before the first seat starts cooling. Seats tapped together share the one command.
    private var seatWake: Task<Void, Error>?
    private func wakeForSeatCooling(_ t: TessieClient, _ vin: String) async throws {
        if car.seatCool?.contains(where: { $0 > 0 }) == true { return }
        if let task = seatWake { return try await task.value }
        let task = Task { @MainActor in
            show(Banner(title: "Turning off Low Power Mode…", icon: "leaf", tint: CarColors.muted, spinning: true))
            try await t.command(vin, "disable_low_power_mode")
            noteLowPower(false)
        }
        seatWake = task
        // Kept until the seat levels have had time to land, so the second seat doesn't send it again.
        defer { Task { @MainActor in try? await Task.sleep(for: .seconds(15)); if seatWake == task { seatWake = nil } } }
        do { try await task.value } catch { seatWake = nil; throw error }
    }

    /// One seat's cooling level (0 is off).
    func setSeatCool(_ seat: Int, _ level: Int, done: String) async {
        guard let t = TessieClient.configured(), let vin else { show(.failed("Set up Tessie in My Vehicle settings first")); return }
        if level > 0 {
            do { try await wakeForSeatCooling(t, vin) } catch { show(.failed(error)); return }
        }
        await send("set_seat_cool", ["seat": Self.seatIDs[seat], "level": String(level)], done: done) {
            var s = $0.seatCool ?? [0, 0]; s[seat] = level; $0.seatCool = s
        }
    }

    func send(_ name: String, _ params: [String: String] = [:], done: String, update: ((inout CarSnapshot) -> Void)? = nil) async {
        guard let t = TessieClient.configured(), let vin else { show(.failed("Set up Tessie in My Vehicle settings first")); return }
        do {
            show(.sending("Sending to the vehicle…"))
            try await t.command(vin, name, params)
            if let update { var c = car; update(&c); car = c; save() }
            show(.ok(done))
            followUp()
        } catch {
            show(.failed(error))
        }
    }

    // MARK: Charging

    /// Drag on the ring or slider: shows straight away, sends once you let go.
    func setLimit(_ pct: Double) {
        let p = min(max(pct.rounded(), 50), 100)
        limitTask?.cancel()
        if let now = car.limit, abs(p - now) < 0.5 {
            // Same as the car already has: nothing to send.
            pendingLimit = nil
            show(Banner(title: "Already at \(Int(p))%", detail: "Same as the vehicle · nothing sent", icon: "equal", tint: CarColors.muted))
            return
        }
        pendingLimit = p
        limitTask = Task { @MainActor in
            guard let t = TessieClient.configured(), let vin else { return }
            do {
                try await t.command(vin, "set_charge_limit", ["percent": String(Int(p))])
                car.limit = p
                show("Charge limit set to \(Int(p))%")
            } catch {
                show(.failed(error))
            }
            pendingLimit = nil
        }
    }

    /// Amps bar: shows straight away; only the latest value is sent, 1 s after the last tap.
    /// The "7/32A" reading changes once the car has done it.
    func setAmps(_ a: Int) {
        pendingAmps = min(max(a, 5), max(car.ampsCap, Int(car.chargeAmps ?? 5)))
        ampsDue = false
        ampsDelay?.cancel()
        ampsDelay = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            ampsDue = true
            if !ampsSending { Task { await sendAmps() } }   // one command at a time
        }
    }

    private func sendAmps() async {
        ampsSending = true
        defer { ampsSending = false }
        while ampsDue, let want = pendingAmps {
            ampsDue = false
            if car.chargeAmps == Double(want) { pendingAmps = nil; return }
            guard let t = TessieClient.configured(), let vin else { pendingAmps = nil; return }
            do {
                try await t.command(vin, "set_charging_amps", ["amps": String(want)])
                confirmedAmps = (Double(want), Date())
                car.chargeAmps = Double(want)
                followUp()   // then read the car itself
            } catch {
                show(.failed(error))
            }
            if pendingAmps == want { pendingAmps = nil }
        }
    }

    // MARK: Text

    var statusWord: String {
        if car.speedKmh ?? 0 > 0 || ["D", "R", "N"].contains(car.gear) { return "Driving" }
        switch car.state {
        case "online": return "Awake"
        case "asleep": return "Asleep"
        case "offline": return "Offline"
        default: return "—"
        }
    }

    var driving: Bool { ["D", "R", "N"].contains(car.gear) }

    /// At home: inside the Home-Outer zone from Home Assistant when known, otherwise Tessie's saved place.
    var isHome: Bool {
        if let z = homeZone, let la = car.lat, let lo = car.lon {
            return CLLocation(latitude: la, longitude: lo).distance(from: CLLocation(latitude: z.lat, longitude: z.lon)) <= z.radius
        }
        return car.atHome
    }

    /// Outside the home zone; nil until the vehicle's location is known.
    var away: Bool? { car.lat == nil ? nil : !isHome }

    /// Straight-line distance from home in km, when away and the home zone is known.
    var kmFromHome: Double? {
        guard away == true, let z = homeZone, let la = car.lat, let lo = car.lon else { return nil }
        return CLLocation(latitude: la, longitude: lo).distance(from: CLLocation(latitude: z.lat, longitude: z.lon)) / 1000
    }

    /// "290 km", "4.2 km" under 10 km.
    static func kmText(_ km: Double) -> String { km < 10 ? String(format: "%.1f km", km) : "\(Int(km.rounded())) km" }

    /// Town the car is in, from Tessie's address ("Kemaman, Terengganu, Malaysia" → "Kemaman").
    var townWord: String? {
        if driving, car.phoneAway != true, let t = phoneTown { return t }
        guard let a = car.address, let first = a.split(separator: ",").first else { return nil }
        let t = first.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    /// Home · Tessie's saved place while parked there · the town while driving (or when Tessie has no name).
    var placeWord: String {
        if isHome && !driving { return "Home" }
        if !driving, let s = car.savedLocation, !s.isEmpty, !s.localizedCaseInsensitiveContains("home") { return s }
        return townWord ?? "Away"
    }

    /// Line under the car name: "Parked at home", "Parked · PGB TSET", "Driving · Kemaman".
    var whereLine: String {
        if driving { return townWord.map { "Driving · " + $0 } ?? "Driving" }
        if isHome { return "Parked at home" }
        return "Parked · " + placeWord
    }

    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }

    var updatedText: String {
        guard let u = car.updated else { return "Not updated yet" }
        return "Updated \(u.formatted(date: .omitted, time: .shortened)) via Tessie"
    }

    static var versionLine: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return "Version \(v) (\(b))"
    }

    static var releaseLine: String {
        let s = Bundle.main.object(forInfoDictionaryKey: "VTReleaseDate") as? String ?? ""
        return s.isEmpty ? "" : "Released \(s)"
    }
}


/// One quick position fix from the phone (≤ 6 s); nil if location is off or denied.
@MainActor final class PhoneFix: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var cont: CheckedContinuation<CLLocation?, Never>?
    private static var live: PhoneFix?

    static func current() async -> CLLocation? {
        let f = PhoneFix(); live = f
        defer { live = nil }
        return await f.fetch()
    }

    private func fetch() async -> CLLocation? {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        if let l = manager.location, Date().timeIntervalSince(l.timestamp) < 15, l.horizontalAccuracy < 100 { return l }
        return await withCheckedContinuation { c in
            cont = c
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .denied, .restricted: finish(nil); return
            default: manager.requestLocation()
            }
            Task { @MainActor in try? await Task.sleep(for: .seconds(6)); self.finish(self.manager.location) }
        }
    }

    private func finish(_ l: CLLocation?) { cont?.resume(returning: l); cont = nil }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            switch m.authorizationStatus {
            case .denied, .restricted: finish(nil)
            case .authorizedWhenInUse, .authorizedAlways: if cont != nil { m.requestLocation() }
            default: break
            }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        Task { @MainActor in finish(l.last) }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {
        Task { @MainActor in finish(m.location) }
    }
}


/// The phone's position while the car is driving; the town is looked up every 1 km.
@MainActor final class DrivePhone: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var lastTownAt: CLLocation?
    private(set) var on = false
    var fix: CLLocation? { manager.location.flatMap { Date().timeIntervalSince($0.timestamp) < 15 ? $0 : nil } }
    var onFix: (CLLocation) -> Void = { _ in }
    var onTown: (String?) -> Void = { _ in }
    var onSpeed: (Double?) -> Void = { _ in }
    private var trail: [CLLocation] = []   // last 15 min, to match against Tessie's older position
    private var speedExpiry: Task<Void, Never>?
    /// Where the phone was at `t` (a fix within 15 s of it), else nil.
    func position(at t: Date) -> CLLocation? {
        let near = trail.min { abs($0.timestamp.timeIntervalSince(t)) < abs($1.timestamp.timeIntervalSince(t)) }
        return near.flatMap { abs($0.timestamp.timeIntervalSince(t)) <= 15 ? $0 : nil }
    }
    /// Every GPS fix while the speed is on screen; the lighter 100 m steps otherwise.
    func speedMode(_ on: Bool) {
        manager.desiredAccuracy = on ? kCLLocationAccuracyBest : kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = on ? kCLDistanceFilterNone : 100
        if !on { speedExpiry?.cancel() }
    }

    override init() {
        super.init()
        manager.delegate = self
        // ~10 m fixes every 100 m: plenty for the map pin, the town and chargers within 5 km (build 253).
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 100
        manager.activityType = .automotiveNavigation
    }
    func start() {
        on = true
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }
    func stop() { on = false; manager.stopUpdatingLocation(); speedExpiry?.cancel(); trail = []; lastTownAt = nil; onTown(nil) }

    private func got(_ l: CLLocation) {
        guard on, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 100 else { return }
        trail.append(l)
        trail.removeAll { l.timestamp.timeIntervalSince($0.timestamp) > 900 }
        if l.speed >= 0, l.speedAccuracy >= 0, l.speedAccuracy < 5 {
            onSpeed(l.speed < 0.6 ? 0 : l.speed * 3.6)   // GPS jitter at a red light
            speedExpiry?.cancel()
            speedExpiry = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { self?.onSpeed(nil) }   // signal lost: fall back to Tessie
            }
        }
        onFix(l)
        if let a = lastTownAt, l.distance(from: a) < 1000 { return }
        lastTownAt = l
        geocoder.reverseGeocodeLocation(l) { @Sendable [weak self] p, _ in
            let t = p?.first.flatMap { $0.locality ?? $0.subAdministrativeArea }
            Task { @MainActor in if let t, self?.on == true { self?.onTown(t) } }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard let last = l.last else { return }
        Task { @MainActor in self.got(last) }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in if self.on { m.startUpdatingLocation() } }
    }
}
