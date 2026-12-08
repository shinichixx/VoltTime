import SwiftUI

// Build 259: grid current against the main DB's 63 A. My Home's GRID shows the amps from 40 A (MyHomeView);
// Energy › Grid shows the period's peak import and export from Home Assistant's long-term statistics of
// sensor.grid_current (Huawei meter; import +, export −). Build 260: a finished period is read once and kept for good
// (GridPeakStore, in backups); only the running period is read again, at most once a minute while it is viewed.

enum GridLimit {
    static let mainDB = 63.0
    static let warn = 50.0
    static let danger = 60.0
    static let orange = Color(red: 1, green: 159 / 255, blue: 10 / 255)
    static let red = Color(red: 1, green: 69 / 255, blue: 58 / 255)

    static func color(_ a: Double) -> Color { a > danger ? red : a > warn ? orange : .white }
}

struct GridPeaks: Codable {
    var importA: Double?
    var importAt: Date?
    var exportA: Double?
    var exportAt: Date?
    var step: String   // statistics period the times come from
}

/// Peaks of finished periods, kept for good. A settings key ("gridPeaks." prefix), so it goes into backups.
enum GridPeakStore {
    static let key = "gridPeaks.saved"

    private static func all() -> [String: GridPeaks] {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: GridPeaks].self, from: d)) ?? [:]
    }

    static func get(_ k: String) -> GridPeaks? { all()[k] }

    static func put(_ k: String, _ p: GridPeaks) {
        var a = all()
        a[k] = p
        if let d = try? JSONEncoder().encode(a) { UserDefaults.standard.set(d, forKey: key) }
    }

    /// Re-download History (Home Energy): read again from Home Assistant.
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

struct GridCurrentSection: View {
    @ObservedObject var store: EnergyStore
    let period: ImpactPeriod
    let range: PeriodRange
    @State private var peaks: GridPeaks?
    @State private var failed = false
    @State private var showInfo = false

    /// The running period, read again at most once a minute.
    @MainActor private static var running: [String: (GridPeaks, Date)] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                .padding(.horizontal, -20).padding(.top, 23)
            HStack(spacing: 18) {
                Text("Grid Current").font(.app(size: 14, weight: .semibold))
                Spacer()
                Button { showInfo = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 15, weight: .medium)).frame(width: 26, height: 26)
                }
                .accessibilityLabel("About grid current")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.top, 15)
            if let p = peaks {
                card(p).padding(.top, 12)
            } else {
                Text(failed ? "Home Assistant couldn't be reached." : "Reading from Home Assistant…")
                    .font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 10)
            }
        }
        .task(id: "\(period.rawValue)|\(range.start.timeIntervalSince1970)") { await load() }
        .infoSheet($showInfo, title: "Grid current",
                   text: "From the Huawei meter on the incoming supply (Grid Current in Home Assistant).\n\nPeak import is the highest current drawn from the grid in this period; peak export the highest sent back. The main DB is rated 63 A: GRID on My Home shows the amps from 40 A, orange above 50 A and red above 60 A.\n\nTimes come from Home Assistant's statistics: to the 5 minutes for the last 10 days, to the hour before that.")
    }

    private func card(_ p: GridPeaks) -> some View {
        let border = Color(white: 0.24)
        return VStack(spacing: 0) {
            row(icon: "arrow.down", tint: TeslaDark.rowLabel, title: "Peak import", sub: when(p.importAt, p.step, note: chargingNote(p.importAt)),
                value: p.importA, color: p.importA.map(GridLimit.color) ?? .white)
            Rectangle().fill(Color(white: 0.17)).frame(height: 1)
            row(icon: "arrow.up", tint: Color(red: 0.37, green: 0.83, blue: 0.48), title: "Peak export", sub: when(p.exportAt, p.step, note: nil),
                value: p.exportA, color: .white)
            Rectangle().fill(Color(white: 0.17)).frame(height: 1)
            limit(p.importA ?? 0)
        }
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    private func row(icon: String, tint: Color, title: String, sub: String?, value: Double?, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.app(size: 13))
                if let sub { Text(sub).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel) }
            }
            Spacer()
            Text(value.map { "\(Int($0.rounded())) A" } ?? "–").font(.app(size: 14, weight: .semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private func limit(_ peak: Double) -> some View {
        let share = min(max(peak / GridLimit.mainDB, 0), 1)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Main DB").font(.app(size: 13))
                Spacer()
                Text("\(Int(GridLimit.mainDB)) A").font(.app(size: 14, weight: .semibold))
            }
            Text("Peak import used \(Int((share * 100).rounded()))% of the limit")
                .font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 6)
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(white: 0.17))
                    Capsule().fill(LinearGradient(colors: [Color(white: 0.56), Color(white: 0.56), GridLimit.color(peak)],
                                                  startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(w * share, 8))
                    Rectangle().fill(Color(white: 0.35)).frame(width: 1.5, height: 14).offset(x: w * GridLimit.warn / GridLimit.mainDB)
                    Rectangle().fill(GridLimit.red).frame(width: 1.5, height: 14).offset(x: w * GridLimit.danger / GridLimit.mainDB)
                }
                .frame(height: 7)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 14)
            .padding(.top, 10)
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .topLeading) {
                    Text("0 A")
                    Text("50").position(x: w * GridLimit.warn / GridLimit.mainDB, y: 6)
                    Text("60 A").position(x: w * GridLimit.danger / GridLimit.mainDB, y: 6)
                }
            }
            .font(.app(size: 10)).foregroundStyle(TeslaDark.rowLabel)
            .frame(height: 14)
            .padding(.top, 3)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 12)
    }

    // MARK: Figures

    private func when(_ t: Date?, _ step: String, note: String?) -> String? {
        guard let t else { return nil }
        let f: (String) -> String = { SharedFormat.date($0).string(from: t) }
        let s: String
        switch step {
        case "5minute": s = f("HH:mm")
        case "hour": s = period == .day ? "\(f("HH")):00–\(SharedFormat.date("HH").string(from: t.addingTimeInterval(3600))):00"
                                        : "\(f("EEE d MMM")) · \(f("HH")):00"
        case "day": s = f("EEE d MMM")
        default: s = f("MMMM")
        }
        return note.map { s + " · " + $0 } ?? s
    }

    /// "vehicle charging" when the saved energy shows the Wall Connector drawing at the peak.
    private func chargingNote(_ t: Date?) -> String? {
        guard let t, let c = store.curve(Calendar.current.startOfDay(for: t)), c.minutes > 0 else { return nil }
        let i = Int(t.timeIntervalSince(Calendar.current.startOfDay(for: t)) / 60) / c.minutes
        guard i >= 0, i < c.count else { return nil }
        let kw = Double(c.car[i]) / (Double(c.minutes) / 60)
        return kw > 1 ? "vehicle charging" : nil
    }

    @MainActor private func load() async {
        let key = "\(period.rawValue)|\(range.start.timeIntervalSince1970)"
        // Finished once Home Assistant has compiled its statistics (2 h after the period ends): read once, kept for good.
        let finished = range.end < Date().addingTimeInterval(-7200)
        if finished, let p = GridPeakStore.get(key) { peaks = p; return }
        if !finished, let c = Self.running[key], Date().timeIntervalSince(c.1) < 60 { peaks = c.0; return }
        peaks = nil
        failed = false
        guard let ha = HAClient.configured(), let ws = try? await HAWebSocket.connect(ha) else { failed = true; return }
        defer { ws.close() }
        let end = min(range.end, Date())
        // Finest step Home Assistant keeps for the period: 5 minutes (last 10 days), else hourly / daily / monthly.
        var steps: [String]
        switch period {
        case .day: steps = ["5minute", "hour"]
        case .week, .custom: steps = ["hour"]
        case .month: steps = ["day"]
        case .year, .lifetime: steps = ["month"]
        }
        for step in steps {
            guard let rows = try? await ws.extremes(Entity.gridCurrent, start: range.start, end: end, period: step) else { continue }
            guard !rows.isEmpty else { continue }
            var p = GridPeaks(step: step)
            if let top = rows.filter({ ($0.max ?? 0) > 0 }).max(by: { ($0.max ?? 0) < ($1.max ?? 0) }) {
                p.importA = top.max; p.importAt = top.start
            }
            if let low = rows.filter({ ($0.min ?? 0) < 0 }).min(by: { ($0.min ?? 0) < ($1.min ?? 0) }) {
                p.exportA = low.min.map(abs); p.exportAt = low.start
            }
            if p.importA == nil { p.importA = 0 }
            if finished { GridPeakStore.put(key, p) } else { Self.running[key] = (p, Date()) }
            peaks = p
            return
        }
        failed = true
    }
}
