import SwiftUI
import Charts

// Build 54: one solar forecast a day, kept forever, to set against what the inverter actually made.

/// Each day's solar forecast (kWh): Solcast (Forecast.Solar before), as it stood before sunrise that day.
@MainActor
final class SolarForecastLog: ObservableObject {
    static let shared = SolarForecastLog()
    nonisolated static var file: URL { AppData.support.appendingPathComponent("solar-forecast.json") }
    static var todaySensor: String { SolarSensors.current.today }
    private static let solcastKey = "forecastLog.solcastSince"

    /// First day whose forecast comes from Solcast (Forecast.Solar before it).
    var solcastSince: Date? { UserDefaults.standard.object(forKey: Self.solcastKey) as? Date }

    func noteSolcast() {
        let d = UserDefaults.standard
        guard d.object(forKey: Self.solcastKey) == nil else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        // Today already saved from Forecast.Solar? Then Solcast starts tomorrow.
        let start = days[EnergyStore.keyFormatter.string(from: today)] != nil ? (cal.date(byAdding: .day, value: 1, to: today) ?? today) : today
        d.set(start, forKey: Self.solcastKey)
        d.removeObject(forKey: Self.checkedKey)
    }
    private static let checkedKey = "forecastLog.checked"
    /// No day on an 8.85 kWp roof makes this much: a bigger figure is a unit mix-up.
    static let maxDay = 150.0

    @Published private(set) var days: [String: Double] = [:]

    private init() {
        if let d = try? Data(contentsOf: Self.file), let v = try? JSONDecoder().decode([String: Double].self, from: d) { days = v }
        // Build 54 read the wrong moment of the day: start again (Home Assistant still has the last 10 days).
        let ud = UserDefaults.standard
        if !ud.bool(forKey: "forecastLog.v55") {
            days = [:]
            try? FileManager.default.removeItem(at: Self.file)
            ud.removeObject(forKey: Self.checkedKey)
            ud.set(true, forKey: "forecastLog.v55")
        }
        // Build 65 saved Solcast's Wh figure as kWh: drop anything impossible for the roof.
        let bad = days.filter { $0.value >= Self.maxDay }.map(\.key)
        if !bad.isEmpty {
            bad.forEach { days[$0] = nil }
            save()
            ud.removeObject(forKey: Self.checkedKey)
        }
    }

    var firstDay: Date? { days.keys.min().flatMap { EnergyStore.keyFormatter.date(from: $0) } }

    func forecast(_ day: Date) -> Double? { days[EnergyStore.keyFormatter.string(from: day)] }

    /// When Solcast made the saved read (its first after sunrise), per day.
    private var readTimes: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: "forecastLog.readTimes") as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "forecastLog.readTimes") }
    }
    func readTime(_ day: Date) -> Date? { readTimes[EnergyStore.keyFormatter.string(from: day)].map { Date(timeIntervalSince1970: $0) } }
    func isSolcast(_ day: Date) -> Bool { solcastSince.map { day >= $0 } ?? false }

    private func save() {
        try? FileManager.default.createDirectory(at: AppData.support, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(days) { try? d.write(to: Self.file, options: .atomic) }
    }

    /// For each of the last 10 days not yet recorded, asks Home Assistant for the forecast as it stood at 06:00
    /// (one small history request per day: the first value returned is the state at that moment).
    /// At most once an hour.
    func update(_ ha: HAClient) async {
        let d = UserDefaults.standard
        if let last = d.object(forKey: Self.checkedKey) as? Date, Date().timeIntervalSince(last) < 1800 { return }
        d.set(Date(), forKey: Self.checkedKey)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var changed = false
        for back in 0...10 {
            guard let day = cal.date(byAdding: .day, value: -back, to: today) else { continue }
            let k = EnergyStore.keyFormatter.string(from: day)
            let six = day.addingTimeInterval(6 * 3600)
            if SolarSensors.current.isSolcast, let since = solcastSince, day >= since {
                // Solcast reads 5 times a day from sunrise (the times move with sunrise). Save its first read of
                // the day: the first change after 05:00. None by 10:00? Then the value it had at 05:00.
                let five = day.addingTimeInterval(5 * 3600), ten = day.addingTimeInterval(10 * 3600)
                guard days[k] == nil, Date() > five else { continue }
                guard let h = try? await ha.history([Self.todaySensor], since: five, until: min(Date(), ten)),
                      let pts = h[Self.todaySensor], !pts.isEmpty else { continue }
                let pick: (Date, Double)?
                if let first = pts.first(where: { $0.0 > five.addingTimeInterval(30) }) { pick = first }
                else if Date() > ten { pick = (pts[0].0, pts[0].1) } else { pick = nil }
                guard let pick else { continue }
                let (t, raw) = pick
                let v = raw * SolarSensors.current.scale
                guard v > 0, v < Self.maxDay else { continue }
                days[k] = v
                if t > five.addingTimeInterval(30) { readTimes[k] = t.timeIntervalSince1970 }
                changed = true
                continue
            }
            guard days[k] == nil, Date() > six else { continue }
            guard let h = try? await ha.history([Self.todaySensor], since: six, until: six.addingTimeInterval(60)),
                  let raw = h[Self.todaySensor]?.first?.1 else { continue }
            let v = raw * SolarSensors.current.scale
            guard v > 0, v < Self.maxDay else { continue }
            days[k] = v
            changed = true
        }
        if changed { save() }
    }

    /// The live figure, if nothing was saved for today yet (e.g. history is unavailable).
    func noteToday(_ v: Double) {
        let k = EnergyStore.keyFormatter.string(from: Date())
        guard !SolarSensors.current.isSolcast,   // Solcast days come from its first read after sunrise (update)
              v > 0, v < Self.maxDay, days[k] == nil else { return }
        days[k] = v
        save()
    }

    // Build 284: each day's forecast curve (48 half-hour kW), saved the first time it is seen, never fetched again.
    nonisolated static var curveFile: URL { AppData.support.appendingPathComponent("solar-forecast-curves.json") }
    private lazy var curves: [String: [Float]] = (try? Data(contentsOf: Self.curveFile))
        .flatMap { try? JSONDecoder().decode([String: [Float]].self, from: $0) } ?? [:]

    private func saveCurves() {
        try? FileManager.default.createDirectory(at: AppData.support, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(curves) { try? d.write(to: Self.curveFile, options: .atomic) }
    }

    func noteCurve(_ pts: [ForecastPoint]) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let k = EnergyStore.keyFormatter.string(from: today)
        let mine = pts.filter { cal.isDate($0.time, inSameDayAs: today) }
        guard curves[k] == nil, mine.count > 3 else { return }
        var slots = [Float](repeating: 0, count: 48)
        for p in mine {
            let i = min(max(Int(p.time.timeIntervalSince(today) / 1800), 0), 47)
            slots[i] = (Float(p.kw) * 100).rounded() / 100
        }
        curves[k] = slots
        saveCurves()
    }

    func curve(_ day: Date) -> [ForecastPoint] {
        let start = Calendar.current.startOfDay(for: day)
        return (curves[EnergyStore.keyFormatter.string(from: day)] ?? []).enumerated().map {
            ForecastPoint(time: start.addingTimeInterval(Double($0.offset) * 1800 + 900), kw: Double($0.element))
        }
    }

    func mergeCurves(_ data: Data) {
        guard let v = try? JSONDecoder().decode([String: [Float]].self, from: data) else { return }
        curves.merge(v) { mine, _ in mine }
        saveCurves()
    }

    /// Restore: adds days the app doesn't have.
    func merge(_ data: Data) -> Int {
        guard let v = try? JSONDecoder().decode([String: Double].self, from: data) else { return 0 }
        var n = 0
        for (k, x) in v where days[k] == nil { days[k] = x; n += 1 }
        if n > 0 { save() }
        return n
    }
}

// MARK: - Solar Forecast card (Impact)

struct FBucket: Identifiable {
    let date: Date
    let forecast: Double?      // sum over days with a forecast
    let actual: Double?        // sum over every day
    var matchedActual: Double? = nil   // actual over the days that have a forecast
    var isToday = false
    var id: Date { date }
    var diff: Double? {
        guard let f = forecast, let a = matchedActual, f > 0 else { return nil }
        return (a - f) / f * 100
    }
}

/// A period's bars and totals, added up once and kept until the saved energy or forecasts change.
struct ForecastNumbers {
    var buckets: [FBucket] = []
    var typicalMiss: Double? = nil   // average size of the daily difference (finished days only)
    var average: Double? = nil       // actual per finished day
}

/// Grey within ±10 %, green when the sun beat the forecast, amber 10–30 % short, red beyond.
func forecastDiffColor(_ p: Double) -> Color {
    if abs(p) <= 10 { return TeslaDark.rowLabel }
    if p > 0 { return TeslaDark.exporting }
    return p < -30 ? CarColors.red : CarColors.amber
}

extension EnergyStore {
    /// One bucket per day (Week, Month) or per month (Year, Lifetime).
    func forecastNumbers(_ r: PeriodRange, byMonth: Bool) -> ForecastNumbers {
        let cal = Calendar.current
        let log = SolarForecastLog.shared
        let todayStart = cal.startOfDay(for: Date())
        let key = "\(byMonth)|\(r.start.timeIntervalSince1970)|\(r.end.timeIntervalSince1970)|\(todayStart.timeIntervalSince1970)|\(log.days.count)"
        if let n = forecastCache[key] { return n }
        var out = ForecastNumbers()
        var miss = 0.0, missDays = 0
        var total = 0.0, totalDays = 0
        let todayEnd = cal.date(byAdding: .day, value: 1, to: todayStart) ?? Date()
        var d = byMonth ? (cal.dateInterval(of: .month, for: r.start)?.start ?? r.start) : r.start
        while d < r.end {
            guard let next = cal.date(byAdding: byMonth ? .month : .day, value: 1, to: d) else { break }
            var f = 0.0, a = 0.0, m = 0.0, anyF = false, anyA = false
            var x = max(d, cal.startOfDay(for: r.start))
            while x < min(next, r.end, todayEnd) {
                let ax = flow(x)?.solar
                if let ax { a += ax; anyA = true; if x < todayStart { total += ax; totalDays += 1 } }
                if let fx = log.forecast(x) {
                    f += fx; m += ax ?? 0; anyF = true
                    if x < todayStart, fx > 0, let ax { miss += abs(ax - fx) / fx * 100; missDays += 1 }
                }
                guard let n = cal.date(byAdding: .day, value: 1, to: x) else { break }
                x = n
            }
            var b = FBucket(date: d, forecast: anyF ? f : nil, actual: anyA ? a : nil)
            b.matchedActual = anyF ? m : nil
            b.isToday = !byMonth && cal.isDate(d, inSameDayAs: todayStart)
            out.buckets.append(b)
            d = next
        }
        out.typicalMiss = missDays > 0 ? miss / Double(missDays) : nil
        out.average = totalDays > 0 ? total / Double(totalDays) : nil
        forecastCache[key] = out
        return out
    }
}

/// Follows the Impact page's period: today shows the forecast curve, a past day two bars, longer periods
/// the actual bars with white forecast marks.
struct SolarForecastCard: View {
    @ObservedObject var model: EnergyStore
    let period: ImpactPeriod
    let range: PeriodRange
    @ObservedObject private var log = SolarForecastLog.shared
    @State private var picked: Int?
    @State private var showInfo = false
    @State private var showTomorrow = false   // Today view: Today / Tomorrow switch

    private let cal = Calendar.current
    private static let yellow = Color(red: 1, green: 0.8, blue: 0.2)

    private var singleDay: Bool {
        period == .day || (period == .custom && range.end.timeIntervalSince(range.start) <= 90_000)
    }
    private var byMonth: Bool {
        period == .year || period == .lifetime || (period == .custom && range.end.timeIntervalSince(range.start) > 62 * 86_400)
    }
    private var isToday: Bool { singleDay && cal.isDateInToday(range.start) }

    private var source: String {
        let solcastNow = SolarSensors.current.isSolcast
        if isToday { return solcastNow ? "Solcast" : "Forecast.Solar" }
        guard let since = log.solcastSince else { return "Forecast.Solar" }
        return (singleDay ? range.start >= since : range.end > since) ? "Solcast" : "Forecast.Solar"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Solar Forecast").font(.app(size: 14, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text(source).font(.app(size: 10, weight: .medium)).foregroundStyle(Color(white: 0.8))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill(Color(white: 0.22)))
                Spacer(minLength: 0)
                if isToday { daySwitch }
                Button { showInfo = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 16))
                }
                .buttonStyle(.plain).foregroundStyle(TeslaDark.labelGrey)
            }
            .frame(height: 24)   // same with or without the Today / Tomorrow switch
            if isToday { if showTomorrow { tomorrow } else { today } }
            else if singleDay { pastDay(range.start) }
            else { longer }
            Color.clear.frame(height: 0).infoSheet($showInfo, title: "Solar Forecast",
                text: "Forecast from Solcast (older days: Forecast.Solar).\nActual = solar your inverter generated (today: one bar per hour).\n% = (actual − forecast) ÷ forecast.")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TeslaDark.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: Today / Tomorrow

    private var daySwitch: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { t in
                Button { showTomorrow = t } label: {
                    Text(t ? "Tomorrow" : "Today")
                        .font(.app(size: 10, weight: showTomorrow == t ? .semibold : .medium))
                        .foregroundStyle(showTomorrow == t ? Color.white : TeslaDark.rowLabel)
                        .frame(width: 62, height: 22)
                        .background(Capsule().fill(showTomorrow == t ? Color(white: 0.29) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(1)
        .background(Capsule().fill(Color(white: 0.1)))
        .fixedSize()
    }

    /// Today's solar made in each clock hour (kWh, so the same height as the forecast's kW).
    private var hourlyActual: [Double] {
        var out = [Double](repeating: 0, count: 24)
        guard let c = model.curve(range.start) else { return out }
        for i in 0..<c.count { out[min(i * c.minutes / 60, 23)] += Double(c.solar[i]) }
        return out
    }

    private func curveView(tomorrow: Bool, bars: [Double]) -> some View {
        ForecastCurveView(today: model.forecastCurveToday, tomorrow: model.forecastCurveTomorrow,
                          todayKWh: model.forecastToday, tomorrowKWh: model.forecastTomorrow,
                          peakToday: model.peakToday, peakTomorrow: model.peakTomorrow,
                          showTomorrow: tomorrow, bars: bars)
    }

    private func legend(actual: Bool, line: Bool, note: String? = nil) -> some View {
        HStack(spacing: 16) {
            if actual {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5).fill(ForecastCurveView.barColor).frame(width: 8, height: 9)
                    Text("Actual")
                }
            }
            if line {
                HStack(spacing: 6) {
                    Capsule().fill(Self.yellow).frame(width: 14, height: 2)
                    Text("Forecast")
                }
            }
            if let note { Text(note) }
        }
    }

    private typealias Row = (name: String, note: String?, value: String)

    /// Every view of the card is built from the same parts, so they are all the same height.
    private func layout<C: View, L: View>(_ big: Double?, _ sub: String, _ first: Row, _ second: Row,
                                          @ViewBuilder chart: () -> C, @ViewBuilder legend: () -> L) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            bigNumber(big.map { k($0) } ?? "—").padding(.top, 8)
            Text(sub.isEmpty ? " " : sub).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.top, 2)
            chart().frame(height: 150).padding(.top, 14)
            legend()
                .font(.app(size: 9)).foregroundStyle(TeslaDark.rowLabel)
                .frame(maxWidth: .infinity).frame(height: 12)
                .padding(.top, 10)
            divider.padding(.top, 14)
            footRow(first)
            divider.padding(.top, 12)
            footRow(second)
        }
    }

    private func footRow(_ r: Row) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.name).font(.app(size: 12))
                Text(r.note ?? " ").font(.app(size: 10)).foregroundStyle(TeslaDark.rowLabel)
            }
            .lineLimit(1)
            Spacer()
            Text(r.value).font(.app(size: 13, weight: .semibold)).lineLimit(1)
        }
        .padding(.top, 12)
    }

    private func kwh(_ v: Double?) -> String { v.map { k($0) + " kWh" } ?? "—" }

    private var today: some View {
        let morning = log.forecast(range.start)
        let made = model.flow(range.start)?.solar
        let share: String? = made.flatMap { a in
            model.forecastToday.flatMap { f in f > 0 ? String(format: "%.0f%% of forecast", a / f * 100) : nil }
        }
        let set = morning == nil ? "Not saved yet" : (log.isSolcast(range.start) ? log.readTime(range.start).map { "Set \(hm($0))" } : nil)
        return layout(model.forecastToday, SolarSensors.current.isSolcast ? readLine : "",
                      ("Morning forecast", set, kwh(morning)), ("Actual so far", share, kwh(made))) {
            curveView(tomorrow: false, bars: hourlyActual)
        } legend: {
            legend(actual: true, line: true)
        }
    }

    /// First and last time tomorrow's curve is at 3 kW or more.
    private var strongSun: String {
        let cal = Calendar.current
        let p = model.forecastCurveTomorrow.filter { cal.isDateInTomorrow($0.time) && $0.kw >= 3 }
        guard let a = p.first, let b = p.last else { return "—" }
        return "\(hm(a.time.addingTimeInterval(-900))) – \(hm(b.time.addingTimeInterval(900)))"
    }

    private var tomorrow: some View {
        let t = model.forecastTomorrow
        let diff = t.flatMap { x in model.forecastToday.map { x - $0 } }
        return layout(t, model.peakTomorrow.map { "Peak \(hm($0))" } ?? "",
                      ("Compared with today", model.forecastToday.map { "Today \(k($0)) kWh" },
                       diff.map { ($0 < 0 ? "−" : "+") + k(abs($0)) + " kWh" } ?? "—"),
                      ("Strong sun", "3 kW or more", strongSun)) {
            curveView(tomorrow: true, bars: [])
        } legend: {
            legend(actual: false, line: true)
        }
    }

    private var readLine: String {
        var parts: [String] = []
        if let r = model.forecastReadAt { parts.append("Read \(hm(r))") }
        if let n = model.forecastNextRead { parts.append("next \(hm(n))") }
        return parts.joined(separator: " · ")
    }

    // MARK: A past day

    private func pastDay(_ day: Date) -> some View {
        let f = log.forecast(day)
        let a = model.flow(day)?.solar
        let pts = log.curve(day)
        let hours = hourlyActual
        let best = hours.indices.max { hours[$0] < hours[$1] }.flatMap { hours[$0] > 0 ? $0 : nil }
        let line: String
        if let f, let a, f > 0 {
            let p = (a - f) / f * 100
            line = "Actual \(k(a)) kWh · \(String(format: "%.0f", abs(p)))% \(p < 0 ? "lower" : "higher") than forecast"
        } else {
            line = (a.map { "Actual \(k($0)) kWh · " } ?? "") + (f == nil ? "No forecast saved" : "")
        }
        let set = f != nil && log.isSolcast(day) ? log.readTime(day).map { hm($0) } : nil
        return layout(f, line,
                      ("Forecast set", log.isSolcast(day) ? "Solcast" : "Forecast.Solar", set ?? "—"),
                      ("Best hour", best.map { String(format: "%02d:00", $0) }, kwh(best.map { hours[$0] }))) {
            ForecastCurveView(today: pts, tomorrow: [], todayKWh: nil, tomorrowKWh: nil,
                              peakToday: nil, peakTomorrow: nil, bars: hours, day: day)
        } legend: {
            legend(actual: true, line: !pts.isEmpty)
        }
    }

    // MARK: Week, Month, Year, Lifetime

    private var longer: some View {
        let n = model.forecastNumbers(range, byMonth: byMonth)
        let bs = n.buckets
        let sel = picked.flatMap { bs.indices.contains($0) ? bs[$0] : nil }
        let f = bs.compactMap(\.forecast).reduce(0, +)
        let a = bs.compactMap(\.actual).reduce(0, +)
        let m = bs.compactMap(\.matchedActual).reduce(0, +)
        let anyActual = bs.contains { $0.actual != nil }
        let big: Double? = sel.map { $0.forecast } ?? (f > 0 ? f : nil)
        let line: String
        if let s = sel {
            let name = byMonth ? s.date.formatted(.dateTime.month(.abbreviated).year())
                : (s.isToday ? "Today" : s.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
            let diff = s.isToday
                ? (s.forecast.flatMap { x in s.actual.map { String(format: "%.0f%% so far", $0 / max(x, 0.01) * 100) } })
                : s.diff.map { String(format: "%+.0f%%", $0) }
            line = [name, s.actual.map { "Actual \(k($0)) kWh" }, diff].compactMap { $0 }.joined(separator: " · ")
        } else if f > 0 {
            let p = (m - f) / f * 100
            line = "Actual \(k(a)) kWh · \(String(format: "%.0f", abs(p)))% \(p < 0 ? "lower" : "higher") than forecast"
        } else {
            line = (anyActual ? "Actual \(k(a)) kWh · " : "") + "No forecast saved"
        }
        let best = bs.filter { $0.actual != nil }.max { $0.actual! < $1.actual! }
        let bestDate = best.map {
            byMonth ? $0.date.formatted(.dateTime.month(.wide).year())
                    : $0.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
        return layout(big, line,
                      (byMonth ? "Best month" : "Best day", bestDate, kwh(best?.actual)),
                      ("Average per day", "Actual", kwh(n.average))) {
            ForecastBars(buckets: bs, labels: labels(bs), picked: picked)
                .equatable()
                .overlay {
                    GeometryReader { g in
                        Color.clear.contentShape(Rectangle())
                            .holdToRead { x in
                                guard let x, !bs.isEmpty else { picked = nil; return }
                                let i = min(max(Int(x / max(g.size.width, 1) * CGFloat(bs.count)), 0), bs.count - 1)
                                if picked != i { picked = i }
                            }
                    }
                }
        } legend: {
            legend(actual: true, line: true, note: n.typicalMiss.map { "Typical miss ±\(String(format: "%.0f", $0))%" })
        }
    }

    /// Which bars are named underneath.
    private func labels(_ bs: [FBucket]) -> [String?] {
        let n = bs.count
        return bs.enumerated().map { i, b in
            if byMonth {
                if n <= 12 { return String(b.date.formatted(.dateTime.month(.narrow))) }
                return i % max(n / 4, 1) == 0 ? b.date.formatted(.dateTime.month(.abbreviated).year(.twoDigits)) : nil
            }
            if period == .week { return String(b.date.formatted(.dateTime.weekday(.narrow))) }
            return n <= 7 || i % 7 == 0 ? "\(cal.component(.day, from: b.date))" : nil
        }
    }

    // MARK: Pieces

    private func k(_ v: Double) -> String { Num.kwh(v, whole: v >= 100) }
    private func hm(_ d: Date) -> String { d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }
    private var divider: some View { Rectangle().fill(Color.white.opacity(0.09)).frame(height: 0.5) }

    private func bigNumber(_ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(value).font(.app(size: 38, weight: .medium)).foregroundStyle(Self.yellow)
            Text("kWh").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
        }
    }
}

/// Actual as yellow bars, the forecast as a white mark over each; drawn in one pass so scrolling stays light.
private struct ForecastBars: View, Equatable {
    let buckets: [FBucket]
    let labels: [String?]
    let picked: Int?

    static func == (a: Self, b: Self) -> Bool {
        a.picked == b.picked && a.labels == b.labels && a.buckets.count == b.buckets.count
            && zip(a.buckets, b.buckets).allSatisfy { $0.date == $1.date && $0.actual == $1.actual && $0.forecast == $1.forecast }
    }

    var body: some View {
        Canvas { ctx, size in
            let n = buckets.count
            guard n > 0 else { return }
            let top = buckets.map { max($0.actual ?? 0, $0.forecast ?? 0) }.max() ?? 0
            let scale = EnergyScale(lo: 0, hi: top)
            let lo = scale.domain.lowerBound, hi = scale.domain.upperBound
            let plotH = size.height - 18
            func y(_ v: Double) -> CGFloat { plotH * CGFloat(1 - (v - lo) / max(hi - lo, 0.0001)) + 1 }
            var v = lo
            while v <= hi + 0.0001 {
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y(v))); $0.addLine(to: CGPoint(x: size.width, y: y(v))) },
                           with: .color(Color.white.opacity(0.09)), lineWidth: 0.7)
                v += scale.step
            }
            let slot = size.width / CGFloat(n)
            let w = min(slot * 0.66, 26)
            for (i, b) in buckets.enumerated() {
                let x = slot * (CGFloat(i) + 0.5)
                let dim = picked != nil && picked != i
                if let a = b.actual, a > 0 {
                    let h = max(y(lo) - y(a), 1.5)
                    ctx.fill(Path(roundedRect: CGRect(x: x - w / 2, y: y(lo) - h, width: w, height: h), cornerRadius: min(w / 2, 3)),
                             with: .color(Color(red: 1, green: 0.8, blue: 0.2).opacity(dim ? 0.35 : 1)))
                }
                if let f = b.forecast {
                    let fw = min(slot * 0.86, 34)
                    ctx.fill(Path(CGRect(x: x - fw / 2, y: y(f) - 1.25, width: fw, height: 2.5)),
                             with: .color(.white.opacity(dim ? 0.4 : 1)))
                }
                if i < labels.count, let l = labels[i] {
                    let t = ctx.resolve(Text(l).font(.app(size: 10)).foregroundColor(TeslaDark.rowLabel))
                    let half = t.measure(in: size).width / 2
                    ctx.draw(t, at: CGPoint(x: min(max(x, half), size.width - half), y: plotH + 6), anchor: .top)
                }
            }
            v = lo + scale.step
            while v <= hi + 0.0001 {
                let t = ctx.resolve(Text(scale.label(v, top: v + scale.step > hi + 0.0001, unit: "kWh"))
                    .font(.app(size: 9.5)).foregroundColor(TeslaDark.rowLabel))
                ctx.drawGlowing(t, at: CGPoint(x: size.width - 2, y: y(v) + 2), anchor: .topTrailing)
                v += scale.step
            }
        }
    }
}
