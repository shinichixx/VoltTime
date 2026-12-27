import SwiftUI

// Energy Value (Impact): what solar saved on the TNB bill = the bill without solar − the bill with it, worked out
// by the same maths as Utility Bill (Energy page). Hours and days are shares of that figure.

/// TNB Domestic ToU: rates worked out from the monthly AFA (same maths as the Home Charging TOU Excel).
enum Tariff {
    static let afaKey = "tariff.afa"     // ["yyyy-MM": sen/kWh]
    static let partsKey = "tariff.parts"
    static let thresholdKey = "tariff.threshold"   // ["yyyy-MM": kWh]
    static let holidayKey = "tariff.holidays"      // ["yyyy-<holiday>": "yyyy-MM-dd"]
    static let standardThreshold = 600.0
    static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static let revKey = "tariff.rev"     // bumped on every change so open pages redraw

    /// Components other than AFA, RM/kWh (taxes in %).
    enum Part: String, CaseIterable {
        case energyPeak, energyOff, capacity, network, st, kwtbb
        var standard: Double {
            switch self {
            case .energyPeak: return 0.2852
            case .energyOff: return 0.2443
            case .capacity: return 0.0455
            case .network: return 0.1285
            case .st: return 8
            case .kwtbb: return 1.6
            }
        }
    }

    struct Rates { let importPeak, importOff, exportPeak, exportOff: Double }

    private struct Book {
        let afa: [String: Double]
        let parts: [String: Double]
        let thresholds: [String: Double]
        let holidays: [String: String]
        let offDays: Set<String>
        let stamp: String
        init() {
            let d = UserDefaults.standard
            afa = d.dictionary(forKey: Tariff.afaKey) as? [String: Double] ?? [:]
            parts = d.dictionary(forKey: Tariff.partsKey) as? [String: Double] ?? [:]
            thresholds = d.dictionary(forKey: Tariff.thresholdKey) as? [String: Double] ?? [:]
            holidays = d.dictionary(forKey: Tariff.holidayKey) as? [String: String] ?? [:]
            offDays = Set(holidays.values)
            let extra = thresholds.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
                + "|" + offDays.sorted().joined(separator: ",")
            stamp = extra + "|" + afa.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
                + "|" + Part.allCases.map { [parts] p in "\(parts[p.rawValue] ?? p.standard)" }.joined(separator: ",")
        }
    }

    private static var book = Book()
    static var stamp: String { book.stamp }

    static func reload() {
        book = Book()
        let d = UserDefaults.standard
        d.set(d.integer(forKey: revKey) + 1, forKey: revKey)
        Task { @MainActor in ElectricityShare.settingsChanged() }
    }

    static func month(_ day: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: day)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    static func recordedAFA(_ day: Date) -> Double? { book.afa[month(day)] }
    /// The month's own AFA, else the latest recorded one.
    static func afa(_ day: Date) -> Double { recordedAFA(day) ?? book.afa.max { $0.key < $1.key }?.value ?? 0 }
    static func part(_ p: Part) -> Double { book.parts[p.rawValue] ?? p.standard }

    static func setAFA(_ sen: Double, _ day: Date) {
        var a = book.afa
        a[month(day)] = sen
        UserDefaults.standard.set(a, forKey: afaKey)
        var auto = UserDefaults.standard.dictionary(forKey: AFAFeed.autoKey) as? [String: Bool] ?? [:]
        if auto.removeValue(forKey: month(day)) != nil { UserDefaults.standard.set(auto, forKey: AFAFeed.autoKey) }   // typed by hand: the feed leaves it alone
        reload()
    }

    static func threshold(_ day: Date) -> Double { book.thresholds[month(day)] ?? standardThreshold }

    static func setThreshold(_ kWh: Double?, _ day: Date) {
        var all = book.thresholds
        all[month(day)] = kWh
        UserDefaults.standard.set(all, forKey: thresholdKey)
        reload()
    }

    static func holidayDate(_ h: Holiday, _ year: Int) -> Date? {
        let cal = Calendar(identifier: .gregorian)
        if let f = h.fixed { return cal.date(from: DateComponents(year: year, month: f.month, day: f.day)) }
        return book.holidays["\(year)-\(h.rawValue)"].flatMap { Tariff.dayKey.date(from: $0) }
    }

    static func setHoliday(_ h: Holiday, _ year: Int, _ date: Date?) {
        var all = book.holidays
        all["\(year)-\(h.rawValue)"] = date.map { dayKey.string(from: $0) }
        UserDefaults.standard.set(all, forKey: holidayKey)
        reload()
    }

    static func isHoliday(_ day: Date) -> Bool {
        let c = Calendar(identifier: .gregorian).dateComponents([.month, .day], from: day)
        if Holiday.allCases.contains(where: { $0.fixed?.month == c.month && $0.fixed?.day == c.day }) { return true }
        return book.offDays.contains(dayKey.string(from: day))
    }

    static var billRates: BillRates {
        BillRates(energyPeak: part(.energyPeak), energyOff: part(.energyOff), capacity: part(.capacity),
                  network: part(.network), servicePct: part(.st), kwtbbPct: part(.kwtbb))
    }

    /// Import: (energy + AFA + capacity + network) + ST, plus KWTBB on everything but AFA. Export: no AFA, no taxes.
    static func rates(_ day: Date = Date()) -> Rates {
        let base = part(.capacity) + part(.network)
        let peak = part(.energyPeak) + base, off = part(.energyOff) + base
        let a = afa(day) / 100, st = part(.st) / 100, k = part(.kwtbb) / 100
        return Rates(importPeak: (peak + a) * (1 + st) + peak * k, importOff: (off + a) * (1 + st) + off * k,
                     exportPeak: peak, exportOff: off)
    }

    /// Off-peak all day: Saturday, Sunday (whatever the phone's region calls the weekend) and public holidays.
    static func isWeekend(_ day: Date) -> Bool {
        let wd = Calendar.current.component(.weekday, from: day)
        return wd == 1 || wd == 7 || isHoliday(day)
    }

    /// Peak is Mon–Fri 14:00–22:00; `minute` counts from midnight.
    static func isPeak(minute: Int, weekend: Bool) -> Bool {
        !weekend && minute >= 14 * 60 && minute < 22 * 60
    }
}

/// The 15 public holidays TNB charges as off-peak. Five fall on the same date every year.
enum Holiday: String, CaseIterable, Identifiable {
    case newYear, cny1, cny2, raya1, raya2, labour, wesak, agong, haji, muharram, merdeka, malaysia, maulid, deepavali, christmas
    var id: String { rawValue }
    var name: String {
        switch self {
        case .newYear: return "New Year’s Day"
        case .cny1: return "Chinese New Year (day 1)"
        case .cny2: return "Chinese New Year (day 2)"
        case .raya1: return "Hari Raya Aidilfitri (day 1)"
        case .raya2: return "Hari Raya Aidilfitri (day 2)"
        case .labour: return "Labour Day"
        case .wesak: return "Wesak Day"
        case .agong: return "Agong’s Birthday"
        case .haji: return "Hari Raya Aidiladha"
        case .muharram: return "Awal Muharram"
        case .merdeka: return "Hari Merdeka"
        case .malaysia: return "Hari Malaysia"
        case .maulid: return "Maulidur Rasul"
        case .deepavali: return "Deepavali"
        case .christmas: return "Christmas"
        }
    }
    var fixed: (month: Int, day: Int)? {
        switch self {
        case .newYear: return (1, 1)
        case .labour: return (5, 1)
        case .merdeka: return (8, 31)
        case .malaysia: return (9, 16)
        case .christmas: return (12, 25)
        default: return nil
        }
    }
}

/// One day's weight per hour: what its solar was roughly worth, used to spread the day's saving over the hours.
struct DayValue {
    var hours = [Double](repeating: 0, count: 24)
}

@MainActor
enum ValueBook {
    static var days: [String: DayValue] = [:]
    private static var stamp = ""

    /// Everything saved under older rates is dropped.
    static func use(_ rates: String) {
        guard rates != stamp else { return }
        stamp = rates
        days = [:]
    }

    /// A re-downloaded or restored day is worked out again.
    static func forget(_ day: String) {
        days = days.filter { !$0.key.hasPrefix(day + "|") }
    }
}

extension EnergyStore {
    func dayValue(_ day: Date) -> DayValue? {
        guard let c = curve(day) else { return nil }
        let cal = Calendar.current
        let today = cal.isDateInToday(day)
        ValueBook.use(Tariff.stamp)
        let ck = "\(Self.keyFormatter.string(from: day))|\(c.minutes)|\(Tariff.stamp)"
        if let v = today ? liveDays[ck] : ValueBook.days[ck] { return v }
        var v = DayValue()
        let start = cal.startOfDay(for: day)
        let rate = Tariff.rates(start)
        let weekend = Tariff.isWeekend(start)
        let fs = c.flows
        for i in 0..<c.count {
            let isPeak = Tariff.isPeak(minute: i * c.minutes, weekend: weekend)
            let f = fs[i]
            let h = min(23, i * c.minutes / 60)
            v.hours[h] += (f.carSolar + f.homeSolar) * (isPeak ? rate.importPeak : rate.importOff) + f.exp * rate.exportPeak
        }
        if today { liveDays[ck] = v } else { ValueBook.days[ck] = v }
        return v
    }

    /// RM saved: the Utility Bill's "Savings from solar" (home, vehicle and grid export together).
    func saved(_ period: ImpactPeriod, _ r: PeriodRange) -> Double {
        // Before September 2026 (General tariff, FusionSolar days): Solar Payback's month saving, shared by solar.
        guard let cut = Self.keyFormatter.date(from: HistoricEnergy.endKey) else { return 0 }
        var v = r.start < cut ? generalSaved(from: r.start, to: min(r.end, cut)) : 0
        if r.end > cut {
            let tou = r.start < cut ? PeriodRange(start: cut, end: r.end, label: r.label) : r
            let s = billSummary(period, tou)
            v += s.homeSaved + s.carSaved + s.bill.credit
        }
        return v
    }

    /// General-tariff months: each day gets its month's saving (bill without solar − bill paid) by its solar share.
    private func generalSaved(from start: Date, to end: Date) -> Double {
        let cal = Calendar.current
        let months = Dictionary(payback().months.filter { !$0.running }.map { (Tariff.month($0.month), $0.saved) }) { a, _ in a }
        var total = 0.0
        var m = cal.dateInterval(of: .month, for: start)?.start ?? start
        while m < end {
            guard let iv = cal.dateInterval(of: .month, for: m) else { break }
            if let rm = months[Tariff.month(m)] {
                let monthSolar = flowTotal(from: iv.start, to: iv.end).solar
                let part = flowTotal(from: max(start, iv.start), to: min(end, iv.end)).solar
                if monthSolar > 0 { total += rm * part / monthSolar }
            }
            m = iv.end
        }
        return total
    }

    /// A FusionSolar day (before Home Assistant): its value as a total, since it has no hourly figures.
    func dayOnlyValue(_ day: Date) -> Double? {
        guard dayValue(day) == nil, HistoricEnergy.days[Self.keyFormatter.string(from: day)] != nil else { return nil }
        return saved(day: day)
    }

    /// True when the whole period is before September 2026 (General tariff).
    func isGeneralTariff(_ r: PeriodRange) -> Bool {
        guard let cut = Self.keyFormatter.date(from: HistoricEnergy.endKey) else { return false }
        return r.end <= cut
    }

    /// One day's share of its month's bills.
    private func saved(day: Date) -> Double {
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return 0 }
        return saved(.day, PeriodRange(start: start, end: end, label: ""))
    }

    /// The days of [start, end) up to now, each with its share of the saving.
    private func savedDays(from start: Date, to end: Date) -> (days: [Date], values: [Double]) {
        let cal = Calendar.current
        var days: [Date] = [], vals: [Double] = []
        var d = cal.startOfDay(for: start)
        while d < end {
            days.append(d)
            vals.append(d <= Date() ? saved(day: d) : 0)
            guard let n = cal.date(byAdding: .day, value: 1, to: d) else { break }
            d = n
        }
        return (days, vals)
    }

    /// `parts` resized so that they add up to `total`.
    private func spread(_ total: Double, over parts: [Double]) -> [Double] {
        let sum = parts.reduce(0, +)
        return sum > 0 ? parts.map { $0 * total / sum } : parts
    }

    /// Bars for the Energy Value card: hours (Day), days (Week, Month), months (Year, Lifetime).
    func valueBars(_ period: ImpactPeriod, _ r: PeriodRange) -> (values: [Double], labels: [String?]) {
        let cal = Calendar.current
        switch period {
        case .day:
            guard let v = dayValue(r.start) else { return (Array(repeating: 0, count: 24), Self.hourLabels) }
            return (spread(saved(day: r.start), over: v.hours), Self.hourLabels)
        case .week, .month:
            var vals = savedDays(from: r.start, to: r.end).values
            // A month adds up to its own bill, as on the Energy page.
            if period == .month { vals = spread(saved(.month, r), over: vals) }
            let n = vals.count
            if period == .week {
                return (vals, (0..<n).map { i in
                    let day = cal.date(byAdding: .day, value: i, to: r.start) ?? r.start
                    return String(day.formatted(.dateTime.weekday(.abbreviated)))
                })
            }
            return (vals, (0..<n).map { i in
                i == 0 ? "1st" : i == 14 ? "15th" : i == n - 1 ? Self.ordinal(n) : nil
            })
        case .custom:
            let (days, vals) = savedDays(from: r.start, to: r.end)
            let n = vals.count
            return (vals, days.enumerated().map { i, d in
                i == 0 || i == n - 1 || (n > 4 && i == n / 2) ? d.formatted(.dateTime.day().month(.abbreviated)) : nil
            })
        case .year, .lifetime:
            var vals: [Double] = [], starts: [Date] = []
            var m = cal.dateInterval(of: .month, for: r.start)?.start ?? r.start
            while m < r.end {
                let next = cal.date(byAdding: .month, value: 1, to: m) ?? r.end
                vals.append(saved(.month, PeriodRange(start: m, end: min(next, r.end), label: "")))
                starts.append(m)
                m = next
            }
            let n = vals.count
            return (vals, starts.enumerated().map { i, d in
                if n <= 12 { return d.formatted(.dateTime.month(.abbreviated)) }
                return i == 0 || i == n - 1 || i == n / 2 ? d.formatted(.dateTime.month(.abbreviated).year(.twoDigits)) : nil
            })
        }
    }

    private static let hourLabels: [String?] = (0..<24).map { $0 == 0 ? "12 AM" : $0 == 12 ? "12 PM" : $0 == 23 ? "11 PM" : nil }

    private static func ordinal(_ n: Int) -> String {
        switch n % 10 {
        case 1 where n != 11: return "\(n)st"
        case 2 where n != 12: return "\(n)nd"
        case 3 where n != 13: return "\(n)rd"
        default: return "\(n)th"
        }
    }
}

enum RM {
    static func text(_ v: Double) -> String {
        v < 100 ? "RM " + v.formatted(.number.locale(Num.en).precision(.fractionLength(2))) : "RM " + Num.whole(v)
    }
}

/// Thin green bars with a line at the tallest one (Tesla app's Energy Value).
struct ValueBarsView: View {
    let values: [Double]
    let labels: [String?]
    static let green = Color(red: 94 / 255, green: 214 / 255, blue: 140 / 255)

    var body: some View {
        let mx = values.max() ?? 0
        VStack(alignment: .leading, spacing: 2) {
            Text(RM.text(mx)).font(.app(size: 10)).foregroundStyle(TeslaDark.rowLabel)
            GeometryReader { g in
                let n = max(values.count, 1)
                let step = g.size.width / CGFloat(n)
                let bw = n > 14 ? max(2, min(3.5, step * 0.45)) : min(step * 0.15, 4.5)
                let peakI = values.firstIndex(of: mx) ?? 0
                ZStack(alignment: .topLeading) {
                    if mx > 0 {
                        Rectangle().fill(Color(white: 0.42))
                            .frame(width: step * (CGFloat(peakI) + 0.5) + bw / 2, height: 1)
                    }
                    ForEach(values.indices, id: \.self) { i in
                        let h = mx > 0 ? g.size.height * CGFloat(values[i] / mx) : 0
                        if values[i] <= 0 && (n <= 12 || (n > 14 && n <= 31)) {
                            let dot: CGFloat = n > 14 ? 3 : 4
                            Circle().fill(Self.green.opacity(0.3)).frame(width: dot, height: dot)
                                .position(x: step * (CGFloat(i) + 0.5), y: g.size.height - dot / 2)
                        } else if values[i] > 0 {
                            RoundedRectangle(cornerRadius: min(bw / 2, 2.5), style: .continuous)
                                .fill(Self.green)
                                .frame(width: bw, height: max(h, 2))
                                .position(x: step * (CGFloat(i) + 0.5), y: g.size.height - max(h, 2) / 2)
                        }
                    }
                }
            }
            .frame(height: 120)
            GeometryReader { g in
                let n = max(values.count, 1)
                let step = g.size.width / CGFloat(n)
                ForEach(labels.indices, id: \.self) { i in
                    if let l = labels[i] {
                        let first = i == 0, last = i == labels.count - 1, every = labels.allSatisfy { $0 != nil }
                        Text(l).font(.app(size: 10))
                            .foregroundStyle(every && values[i] <= 0 ? TeslaDark.rowLabel.opacity(0.45) : TeslaDark.rowLabel)
                            .lineLimit(1).fixedSize()
                            .frame(width: every ? step : 60, alignment: every ? .center : first ? .leading : last ? .trailing : .center)
                            .position(x: every ? step * (CGFloat(i) + 0.5) : first ? 30 : last ? g.size.width - 30 : step * (CGFloat(i) + 0.5),
                                      y: 7)
                    }
                }
            }
            .frame(height: 14)
        }
    }
}

// Time-of-Use (Impact): where home use (house + car) came from, split by TNB peak / off-peak.
struct TouSplit {
    var peak = EnergyFlow()
    var off = EnergyFlow()
}

extension EnergyStore {
    /// Sums the saved slots of each day in [start, end) into peak and off-peak, by each slot's own time.
    func touSplit(from start: Date, to end: Date) -> TouSplit {
        let cal = Calendar.current
        var out = TouSplit()
        var d = cal.startOfDay(for: start)
        while d < end {
            if let c = curve(d) {
                let weekend = Tariff.isWeekend(d)
                let fs = c.flows
                for i in 0..<c.count {
                    if Tariff.isPeak(minute: i * c.minutes, weekend: weekend) { out.peak = out.peak + fs[i] } else { out.off = out.off + fs[i] }
                }
            }
            guard let n = cal.date(byAdding: .day, value: 1, to: d) else { break }
            d = n
        }
        return out
    }
}

/// Everything the Impact cards add up for one period.
struct ImpactNumbers {
    let total: DaySummary
    let coverage: Coverage
    let tou: TouSplit
    let bars: (values: [Double], labels: [String?])
}

extension EnergyStore {
    /// Added up once per period; redrawing the page (scrolling to a card, a tab, an (i)) reuses it.
    func impactNumbers(_ period: ImpactPeriod, _ r: PeriodRange) -> ImpactNumbers {
        let today = Self.keyFormatter.string(from: Date())
        let k = "\(period.rawValue)|\(r.start.timeIntervalSince1970)|\(r.end.timeIntervalSince1970)|\(Tariff.stamp)|\(today)|\(UserDefaults.standard.integer(forKey: Tariff.revKey))"
        if let n = numberCache[k] { return n }
        let n = ImpactNumbers(total: total(from: r.start, to: r.end), coverage: coverage(r),
                              tou: touSplit(from: r.start, to: r.end), bars: valueBars(period, r))
        numberCache[k] = n
        return n
    }
}
