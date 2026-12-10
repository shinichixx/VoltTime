import SwiftUI

// Solar Payback (Impact › Lifetime): what solar has saved on the TNB bill since it was installed, against the package
// price. Each month: the bill had there been no solar − the bill paid, with that month's AFA and threshold.
// Months before Home Assistant (General tariff, Dec 2025 – Aug 2026) come from the TNB bills and FusionSolar and can be
// edited in Utility Bill Calibration; they are kept under "tariff.", so backups carry them.

/// A General-tariff month before Home Assistant: TNB import, FusionSolar export and generation, and what TNB charged
/// (negative = NEM credit, carried to later months of the same year and lost on 31 December).
struct GeneralMonth {
    var imp = 0.0, exp = 0.0, gen = 0.0, amount = 0.0
    var selfUse: Double { max(gen - exp, 0) }
}

enum Payback {
    static let generalKey = "tariff.generalMonths"   // ["yyyy-MM": [import, export, generation, amount]]
    /// First month with Home Assistant history (and the ToU tariff): September 2026.
    static let haStart = 2026 * 12 + 8

    static var general: [String: [Double]] {
        UserDefaults.standard.dictionary(forKey: generalKey) as? [String: [Double]] ?? [:]
    }

    static func get(_ month: Date) -> GeneralMonth? {
        guard let v = general[Tariff.month(month)], v.count == 4 else { return nil }
        return GeneralMonth(imp: v[0], exp: v[1], gen: v[2], amount: v[3])
    }

    static func set(_ g: GeneralMonth, _ month: Date) {
        var a = UserDefaults.standard.dictionary(forKey: generalKey) as? [String: [Double]] ?? [:]
        a[Tariff.month(month)] = [g.imp, g.exp, g.gen, g.amount]
        UserDefaults.standard.set(a, forKey: generalKey)
        Tariff.reload()
    }

    static var first: Int { UserDefaults.standard.object(forKey: SolarInstalment.firstKey) as? Int ?? SolarInstalment.defaultFirst }

    static func date(_ i: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: i / 12, month: i % 12 + 1, day: 1)) ?? Date()
    }

    /// General-tariff months from the instalment's first month to August 2026, newest first.
    static var generalMonths: [Date] {
        let a = first, b = haStart - 1
        return a <= b ? (a...b).reversed().map(date) : []
    }

    /// The bill a General-tariff month would have had with no solar (all use from the grid, nothing exported).
    static func without(_ g: GeneralMonth, _ month: Date) -> Double {
        Bill.general(kWh: (g.imp + g.selfUse).rounded(), export: 0, afaSen: Tariff.afa(month),
                     threshold: Tariff.threshold(month), rates: Tariff.billRates).total
    }

    static func money(_ v: Double) -> String { (v < -0.5 ? "−" : "") + "RM " + Num.whole(abs(v)) }
    static func cents(_ v: Double) -> String { "RM " + abs(v).formatted(.number.locale(Num.en).precision(.fractionLength(2))) }
    static func pct(_ v: Double) -> String { Num.one(v * 100) + "%" }
    static func monthName(_ d: Date, short: Bool = false) -> String {
        d.formatted(.dateTime.month(short ? .abbreviated : .wide).year().locale(Num.en))
    }
}

struct PaybackMonth: Identifiable {
    let month: Date
    let without: Double
    let charged: Double      // the month's bill; negative = NEM credit
    let tnb: Bool            // figures from the TNB bill
    let running: Bool        // this month, so far
    var paid = 0.0           // after credit carried from earlier months of the same year
    var lostCredit = 0.0     // credit left on 31 December
    var id: Date { month }
    var saved: Double { without - paid }
}

struct PaybackResult {
    var months: [PaybackMonth] = []    // oldest first
    var saved = 0.0, price = 0.0, instalments = 0.0
    var perMonth: Double?              // average saving over the last finished months (up to 12)
    var counted = 0                    // how many finished months that average uses
    var paybackMonth: Date?
    var reached = false
    var elapsed = 0.0                  // months since the first one
    var firstLabel = "", lastLabel = ""
    var share: Double { price > 0 ? min(max(saved / price, 0), 1) : 0 }
    var perYear: Double? { perMonth.map { $0 * 12 / max(price, 1) } }
    var ahead: Double { saved - instalments }
}

@MainActor
private enum PaybackCache {
    static var key = ""
    static var value = PaybackResult()
}

extension EnergyStore {
    /// Every month since the solar was installed, worked out once per rate change, new data or quarter hour.
    func payback() -> PaybackResult {
        let d = UserDefaults.standard
        let price = d.object(forKey: SolarInstalment.packageKey) as? Double ?? SolarInstalment.defaultPackage
        let monthly = d.object(forKey: SolarInstalment.amountKey) as? Double ?? SolarInstalment.defaultAmount
        let final = d.object(forKey: SolarInstalment.finalKey) as? Double ?? SolarInstalment.defaultFinal
        let last = d.object(forKey: SolarInstalment.lastKey) as? Int ?? SolarInstalment.defaultLast
        let first = Payback.first
        let nowIndex = SolarInstalment.index(Date())
        let key = "\(d.integer(forKey: Tariff.revKey))|\(Tariff.stamp)|\(price)|\(monthly)|\(final)|\(first)|\(last)|\(curves.count)|\(loading)|\(Int(Date().timeIntervalSince1970 / 900))"
        if key == PaybackCache.key { return PaybackCache.value }

        let cal = Calendar.current
        var out = PaybackResult()
        out.price = price
        out.instalments = SolarInstalment.paid(first: first, last: last, monthly: monthly, final: final)
        out.firstLabel = SolarInstalment.label(first)
        out.lastLabel = SolarInstalment.label(last)
        guard first <= nowIndex else { PaybackCache.key = key; PaybackCache.value = out; return out }

        var months: [PaybackMonth] = []
        for i in first...nowIndex {
            let m = Payback.date(i)
            if i < Payback.haStart {
                guard let g = Payback.get(m) else { continue }
                months.append(PaybackMonth(month: m, without: Payback.without(g, m), charged: g.amount, tnb: true, running: false))
            } else {
                guard let iv = cal.dateInterval(of: .month, for: m) else { continue }
                let r = PeriodRange(start: iv.start, end: iv.end, label: "")
                let s = billSummary(.month, r, adjust: billAdjust(r))
                guard s.have > 0 else { continue }
                let running = i == nowIndex
                let tnb = running ? nil : tnbMonth(m)
                months.append(PaybackMonth(month: m, without: s.without.total, charged: tnb?.amount ?? s.bill.total,
                                           tnb: tnb != nil, running: running))
            }
        }

        // NEM credit: used by later months of the same year, gone on 31 December.
        var credit = 0.0
        for k in months.indices {
            if k > 0, cal.component(.year, from: months[k].month) != cal.component(.year, from: months[k - 1].month) {
                months[k - 1].lostCredit = credit
                credit = 0
            }
            let c = months[k].charged
            if c < 0 { credit -= c; months[k].paid = 0 } else { months[k].paid = max(c - credit, 0); credit = max(credit - c, 0) }
        }

        out.months = months
        out.saved = months.reduce(0) { $0 + $1.saved }
        let finished = months.filter { !$0.running }.suffix(12)
        out.counted = finished.count
        if !finished.isEmpty { out.perMonth = finished.reduce(0) { $0 + $1.saved } / Double(finished.count) }

        var cum = 0.0
        for m in months {
            cum += m.saved
            if cum >= price, price > 0 { out.paybackMonth = m.month; out.reached = true; break }
        }
        if !out.reached, let p = out.perMonth, p > 0 {
            out.paybackMonth = Payback.date(nowIndex + Int(ceil((price - out.saved) / p)))
        }
        let day = Double(cal.component(.day, from: Date()))
        let days = Double(cal.range(of: .day, in: .month, for: Date())?.count ?? 30)
        out.elapsed = Double(nowIndex - first) + day / days

        PaybackCache.key = key
        PaybackCache.value = out
        return out
    }
}

private let paybackGreen = Color(red: 76 / 255, green: 217 / 255, blue: 100 / 255)
private let paybackRed = Color(red: 1, green: 0.42, blue: 0.42)

/// Impact › Lifetime card.
struct SolarPaybackCard: View {
    @ObservedObject var model: EnergyStore
    var period: ImpactPeriod = .lifetime
    var range: PeriodRange? = nil
    @State private var showInfo = false

    var body: some View {
        let p = model.payback()
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                Text("Solar Payback").font(.app(size: 14, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Button { showInfo = true } label: { Image(systemName: "info.circle").font(.system(size: 16)) }
                    .buttonStyle(.plain).foregroundStyle(TeslaDark.labelGrey)
                NavigationLink { SolarPaybackPage(model: model) } label: {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
                }
                .buttonStyle(.plain)
            }
            NavigationLink { SolarPaybackPage(model: model) } label: {
                if period != .lifetime, let range { periodContent(p, range) } else { content(p) }
            }
                .buttonStyle(.plain)
            Color.clear.frame(height: 0).sheet(isPresented: $showInfo) {
                PaybackInfoSheet(model: model)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TeslaDark.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func content(_ p: PaybackResult) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(Int((p.share * 100).rounded()))%").font(.app(size: 38, weight: .medium)).foregroundStyle(.white)
                Text("paid back").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            }
            .padding(.top, 8)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(white: 0.17))
                    Capsule().fill(LinearGradient(colors: [Color(red: 47 / 255, green: 184 / 255, blue: 79 / 255), paybackGreen],
                                                  startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(g.size.width * p.share, p.share > 0 ? 10 : 0))
                }
            }
            .frame(height: 10)
            .padding(.top, 12)
            HStack {
                Text("\(Payback.money(p.saved)) saved")
                Spacer()
                Text(Payback.money(p.price))
            }
            .font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
            .padding(.top, 8)
            HStack(alignment: .top, spacing: 8) {
                stat(p.reached ? "Paid back" : "Payback", p.paybackMonth.map { Payback.monthName($0, short: true) } ?? "–", .white)
                stat("Return / year", p.perYear.map(Payback.pct) ?? "–", .white)
                after(p.ahead)
            }
            .padding(.top, 16)
        }
        .contentShape(Rectangle())
    }

    /// One period: what it saved, how much of the price that is, and how it compares with its share of the instalment.
    private func periodContent(_ p: PaybackResult, _ r: PeriodRange) -> some View {
        let now = Date()
        let saved = r.start < now ? model.saved(period, r) : 0
        // Total as at the period's end: the lifetime figure less whatever was saved after it.
        let later = r.end < now ? model.saved(.custom, PeriodRange(start: r.end, end: now, label: "")) : 0
        let total = max(p.saved - later, 0)
        let added = p.price > 0 ? saved / p.price : 0
        let share = p.price > 0 ? min(total / p.price, 1) : 0
        let part = p.price > 0 ? min(max(added, 0), share) : 0
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text((added < 0 ? "−" : "+") + String(format: abs(added) < 0.01 ? "%.2f%%" : "%.1f%%", abs(added) * 100))
                    .font(.app(size: 38, weight: .medium)).foregroundStyle(.white)
                Text("paid back").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            }
            .padding(.top, 8)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(white: 0.17))
                    Capsule().fill(paybackGreen)
                        .frame(width: max(g.size.width * share, share > 0 ? 10 : 0))
                    // The part before this period, darker, leaving this period's gain bright at the end.
                    Capsule().fill(Color(red: 42 / 255, green: 138 / 255, blue: 64 / 255))
                        .frame(width: max(g.size.width * (share - part) - (part > 0 ? 3 : 0), 0))
                }
            }
            .frame(height: 10)
            .padding(.top, 12)
            HStack {
                Text("\(Payback.cents(saved)) saved")
                Spacer()
                Text(Payback.money(p.price))
            }
            .font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
            .padding(.top, 8)
            HStack(alignment: .top, spacing: 8) {
                stat("Total paid back", Payback.pct(share), .white)
                after(saved - instalment(r))
            }
            .padding(.top, 16)
        }
        .contentShape(Rectangle())
    }

    /// The instalments that fall in a period, by the day, up to the end of today.
    private func instalment(_ r: PeriodRange) -> Double {
        let d = UserDefaults.standard
        let monthly = d.object(forKey: SolarInstalment.amountKey) as? Double ?? SolarInstalment.defaultAmount
        let final = d.object(forKey: SolarInstalment.finalKey) as? Double ?? SolarInstalment.defaultFinal
        let last = d.object(forKey: SolarInstalment.lastKey) as? Int ?? SolarInstalment.defaultLast
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
        let end = min(r.end, tomorrow)
        var total = 0.0
        for i in Payback.first...max(last, Payback.first) where i <= last {
            guard let iv = cal.dateInterval(of: .month, for: Payback.date(i)) else { continue }
            let a = max(iv.start, r.start), b = min(iv.end, end)
            if b > a {
                total += SolarInstalment.amount(for: i, monthly: monthly, final: final, last: last)
                    * b.timeIntervalSince(a) / iv.duration
            }
        }
        return total
    }

    private func after(_ v: Double) -> some View {
        let small = abs(v) < 100
        let money = small ? Payback.cents(v) : Payback.money(abs(v))
        return stat("After instalment", (v >= 0 ? "+" : "−") + money + (v >= 0 ? " extra" : " short"),
                    v >= 0 ? paybackGreen : paybackRed)
    }

    private func stat(_ label: String, _ value: String, _ colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
            Text(value).font(.app(size: 16)).foregroundStyle(colour).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tap the card: totals, instalment and every month.
struct SolarPaybackPage: View {
    @ObservedObject var model: EnergyStore
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    var body: some View {
        let _ = tariffRev
        let p = model.payback()
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                topCard(p)
                instalmentCard(p)
                Text("MONTHLY SAVING").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 6).padding(.horizontal, 4)
                VStack(spacing: 0) {
                    let rows = Array(p.months.reversed())
                    ForEach(rows.indices, id: \.self) { i in
                        if i > 0 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5) }
                        row(rows[i])
                    }
                    if rows.isEmpty {
                        Text("No months yet").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel).padding(.vertical, 14)
                    }
                }
                .padding(.horizontal, 16)
                .background(TeslaDark.card)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .teslaPage("Solar Payback", black: true, lowered: true)
    }

    private func topCard(_ p: PaybackResult) -> some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().stroke(Color(white: 0.17), lineWidth: 9)
                Circle().trim(from: 0, to: p.share)
                    .stroke(paybackGreen, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    Text("\(Int((p.share * 100).rounded()))%").font(.app(size: 28, weight: .medium))
                    Text("paid back").font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
            .frame(width: 118, height: 118)
            HStack(spacing: 5) {
                Text(Payback.money(p.saved))
                Text("of \(Payback.money(p.price))").foregroundStyle(TeslaDark.rowLabel)
            }
            .font(.app(size: 15)).padding(.top, 14)
            Text("Since \(p.firstLabel) · \(Num.one(p.elapsed)) months").font(.app(size: 12))
                .foregroundStyle(TeslaDark.rowLabel).padding(.top, 4)
            HStack(alignment: .top, spacing: 8) {
                stat(p.reached ? "Paid back" : "Payback est.", p.paybackMonth.map { Payback.monthName($0, short: true) } ?? "–",
                     p.reached ? "" : p.perMonth.map { "at \(Payback.money($0)) / month" } ?? "after the first full month")
                stat("Return / year", p.perYear.map(Payback.pct) ?? "–",
                     p.counted >= 12 ? "last 12 months" : "last \(p.counted) month\(p.counted == 1 ? "" : "s")")
            }
            .padding(.top, 16)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(TeslaDark.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func instalmentCard(_ p: PaybackResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("vs Instalment").font(.app(size: 14, weight: .semibold))
                Spacer()
                Text("\(p.firstLabel) – \(p.lastLabel)").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            }
            HStack(alignment: .top, spacing: 8) {
                stat("Saved", Payback.money(p.saved), nil)
                stat("Paid", Payback.money(p.instalments), nil)
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.ahead >= 0 ? "Ahead" : "Behind").font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
                    Text((p.ahead >= 0 ? "+" : "") + Payback.money(p.ahead)).font(.app(size: 17))
                        .foregroundStyle(p.ahead >= 0 ? paybackGreen : paybackRed).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .background(TeslaDark.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func stat(_ label: String, _ value: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
            Text(value).font(.app(size: 17)).lineLimit(1).minimumScaleFactor(0.7)
            if let note, !note.isEmpty { Text(note).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ m: PaybackMonth) -> some View {
        var sub = "\(Payback.money(m.without)) without · \(Payback.money(m.paid)) bill"
        if m.charged < 0 { sub += " · \(Payback.cents(m.charged)) credit" }
        if m.lostCredit > 0.005 { sub += " · \(Payback.cents(m.lostCredit)) lost 31 Dec" }
        if m.running { sub += " · so far" }
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(Payback.monthName(m.month)).font(.app(size: 15))
                    tag(m.running || !m.tnb ? "Est." : "TNB", estimate: m.running || !m.tnb)
                }
                Text(sub).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).lineLimit(2)
            }
            Spacer(minLength: 6)
            Text(Payback.money(m.saved)).font(.app(size: 15)).foregroundStyle(m.saved >= 0 ? paybackGreen : paybackRed)
        }
        .padding(.vertical, 11)
    }

    private func tag(_ t: String, estimate: Bool) -> some View {
        Text(t).font(.app(size: 10))
            .foregroundStyle(estimate ? Color(red: 1, green: 0.8, blue: 0.2) : Color(white: 0.67))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(estimate ? Color(red: 0.42, green: 0.35, blue: 0.1) : Color(white: 0.27), lineWidth: 1))
    }
}

/// Utility Bill Calibration › a General-tariff month (before Home Assistant).
struct GeneralMonthPage: View {
    let month: Date
    @Environment(\.dismiss) private var dismiss
    @State private var text = Array(repeating: "", count: 4)
    @FocusState private var focus: Int?

    private let labels = ["Import (TNB)", "Export (FusionSolar)", "Solar generation", "Bill amount"]
    private let border = Color(white: 0.24)

    private var values: [Double?] {
        text.map { Double($0.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")) }
    }
    private var complete: Bool { values.allSatisfy { $0 != nil } && values.prefix(3).allSatisfy { ($0 ?? -1) >= 0 } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(Calibration.name(month)).font(.app(size: 17, weight: .semibold))
                Text("General tariff · before Home Assistant").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                box {
                    ForEach(0..<4, id: \.self) { i in
                        if i > 0 { line }
                        HStack(spacing: 6) {
                            Text(labels[i]).font(.app(size: 14)).foregroundStyle(TeslaDark.rowLabel)
                            Spacer()
                            if i == 3 { Text("RM").font(.app(size: 14)).padding(.trailing, -2) }
                            TextField("0", text: $text[i])
                                .keyboardType(i == 3 ? .numbersAndPunctuation : .decimalPad).multilineTextAlignment(.trailing)
                                .font(.app(size: 14)).focused($focus, equals: i)
                                .frame(width: 90)
                            if i < 3 { Text("kWh").font(.app(size: 14)) }
                        }
                        .padding(.horizontal, 12).frame(height: 34)
                        .contentShape(Rectangle())
                        .onTapGesture { focus = i }
                    }
                }
                .padding(.top, 8)
                Text("Bill amount: what TNB charged that month; a NEM credit is negative (e.g. -15.75).")
                    .font(.app(size: 11.5)).foregroundStyle(TeslaDark.dim)
                if complete, let g = current {
                    box {
                        HStack {
                            Text("Bill without solar").font(.app(size: 14)).foregroundStyle(TeslaDark.rowLabel)
                            Spacer()
                            Text(Payback.cents(Payback.without(g, month))).font(.app(size: 14))
                        }
                        .padding(.horizontal, 12).frame(height: 34)
                    }
                    .padding(.top, 8)
                }
                Button(action: save) {
                    Text("Save").font(.app(size: 15, weight: .semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(complete ? 1 : 0.35)))
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 22).padding(.vertical, 10)
        }
        .scrollBounceBehavior(.always)
        .scrollDismissesKeyboard(.interactively)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
        .teslaPage("Bill Calibration", black: true, lowered: true)
        .onAppear {
            if let g = Payback.get(month) {
                text = [g.imp, g.exp, g.gen].map { $0 == $0.rounded() ? String(Int($0)) : String(format: "%.1f", $0) }
                    + [String(format: "%.2f", g.amount)]
            }
        }
    }

    private var current: GeneralMonth? {
        let v = values
        guard let a = v[0], let b = v[1], let c = v[2], let d = v[3] else { return nil }
        return GeneralMonth(imp: a, exp: b, gen: c, amount: d)
    }

    private func save() {
        guard complete, let g = current else { return }
        Payback.set(g, month)
        dismiss()
    }

    private var line: some View { Rectangle().fill(border).frame(height: 1) }
    private func box<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(border, lineWidth: 1))
    }
}

/// A row for a General-tariff month in the Utility Bill Calibration list.
struct GeneralMonthCard: View {
    let month: Date
    var body: some View {
        let g = Payback.get(month)
        HStack(spacing: 12) {
            Image(systemName: "sun.max").font(.system(size: 15, weight: .semibold)).foregroundStyle(.yellow)
                .frame(width: 38, height: 38).background(Circle().fill(Color.yellow.opacity(0.16)))
            VStack(alignment: .leading, spacing: 3) {
                Text(Calibration.name(month)).font(.app(size: 14, weight: .semibold))
                Text(g.map { "Import \(Num.whole($0.imp)) · Solar \(Num.whole($0.gen)) kWh" } ?? "Tap to enter TNB bill")
                    .font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if let g {
                Text(g.amount < 0 ? "Credit \(Payback.cents(g.amount))" : Payback.cents(g.amount)).font(.app(size: 13.5)).fixedSize()
            }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(TeslaDark.dim)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        .contentShape(Rectangle())
    }
}

/// Solar Payback's (i): a bottom sheet with small cards and live figures.
struct PaybackInfoSheet: View {
    @ObservedObject var model: EnergyStore
    @Environment(\.dismiss) private var dismiss

    private let section = Color(red: 0.165, green: 0.169, blue: 0.180)
    private let inner = Color(red: 0.125, green: 0.129, blue: 0.141)
    private let chip = Color(red: 0.212, green: 0.216, blue: 0.231)
    private let grey = Color(red: 161 / 255, green: 161 / 255, blue: 166 / 255)
    private let amber = Color(red: 1, green: 0.8, blue: 0.2)
    private let blue = Color(red: 90 / 255, green: 160 / 255, blue: 1)

    var body: some View {
        let p = model.payback()
        let last = p.months.last { !$0.running }
        VStack(spacing: 0) {
            HStack {
                Text("Solar Payback").font(.app(size: 19, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(Circle().fill(Color(white: 0.24)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("How much of the \(Payback.money(p.price)) package your solar has earned back on the TNB bill.")
                        .font(.app(size: 13)).foregroundStyle(grey).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
                    card("Saving each month", "equal", paybackGreen, tintBg: true) { equation(last) }
                    card("Bill without solar", "bolt.fill", .white) {
                        Text("The same month, as if every kWh came from TNB.").font(.app(size: 12.5)).foregroundStyle(grey)
                        VStack(alignment: .leading, spacing: 6) {
                            chips(["Home + vehicle from grid", "Nothing exported"])
                            chips(["Month's AFA & threshold", "Efficiency incentive"])
                            chips(["Service tax · KWTBB", "Higher rate above 1,500 kWh"])
                        }
                        .padding(.top, 4)
                    }
                    card("Bill paid", "doc.text", .white) {
                        tagRow("TNB", "From your bill in Utility Bill Calibration", estimate: false)
                        tagRow("Est.", "The app's estimate until the bill is entered", estimate: true)
                    }
                    card("NEM credit", "circle.circle", blue, tintBg: true) {
                        Text("A month's extra credit pays later bills in the same year. What's left on 31 December is lost.")
                            .font(.app(size: 12.5)).foregroundStyle(grey).fixedSize(horizontal: false, vertical: true)
                        timeline.padding(.top, 6)
                    }
                    card("Payback date", "timer", paybackGreen, tintBg: true) { paybackCalc(p) }
                    card("Return / year", "percent", .white) {
                        HStack {
                            Text(p.perMonth.map { "\(Payback.money($0)) × 12 ÷ \(Payback.money(p.price))" } ?? "After the first full month")
                                .font(.app(size: 12.5))
                            Spacer()
                            Text(p.perYear.map(Payback.pct) ?? "–").font(.app(size: 14, weight: .semibold)).foregroundStyle(paybackGreen)
                        }
                        .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(inner))
                    }
                    card("Where the figures come from", "sun.max.fill", amber, tintBg: true) {
                        HStack(alignment: .top, spacing: 8) {
                            source("Dec 2025 – Aug 2026", "TNB bills + FusionSolar", "General tariff")
                            source("From Sep 2026", "Home Assistant + TNB bills", "ToU tariff")
                        }
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .presentationBackground(Color(red: 0.125, green: 0.129, blue: 0.141))
        .preferredColorScheme(.dark)
    }

    // MARK: Parts

    private func card<C: View>(_ title: String, _ icon: String, _ tint: Color, tintBg: Bool = false,
                               @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tintBg ? tint.opacity(0.16) : Color(white: 0.23)))
                Text(title).font(.app(size: 14, weight: .semibold))
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(section))
    }

    private func equation(_ m: PaybackMonth?) -> some View {
        Group {
            if let m, m.without > 0 {
                let top = max(m.without, m.paid, m.saved, 1)
                VStack(spacing: 8) {
                    HStack(alignment: .bottom, spacing: 0) {
                        column(m.without, top, "Bill without\nsolar", Color(white: 0.36), .white)
                        sign("−")
                        column(m.paid, top, "Bill\npaid", Color(white: 0.56), .white)
                        sign("=")
                        column(m.saved, top, "Saved\n", paybackGreen, paybackGreen)
                    }
                    Text(Payback.monthName(m.month)).font(.app(size: 11)).foregroundStyle(grey)
                }
                .padding(.top, 6)
            } else {
                Text("Shown after the first full month.").font(.app(size: 12.5)).foregroundStyle(grey)
            }
        }
    }

    private func column(_ v: Double, _ top: Double, _ label: String, _ fill: Color, _ valueColour: Color) -> some View {
        VStack(spacing: 5) {
            UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 7)
                .fill(fill)
                .frame(width: 44, height: max(6, 84 * CGFloat(max(v, 0) / top)))
            Text(label).font(.app(size: 10.5)).foregroundStyle(TeslaDark.rowLabel).multilineTextAlignment(.center)
                .lineLimit(2).fixedSize()
            Text(Payback.money(v)).font(.app(size: 13, weight: .semibold)).foregroundStyle(valueColour)
        }
        .frame(maxWidth: .infinity)
    }

    private func sign(_ s: String) -> some View {
        Text(s).font(.app(size: 20)).foregroundStyle(TeslaDark.rowLabel).padding(.bottom, 52)
    }

    private func chips(_ items: [String]) -> some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.self) { t in
                Text(t).font(.app(size: 11)).foregroundStyle(TeslaDark.labelGrey).lineLimit(1)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Capsule().fill(chip))
            }
        }
    }

    private func tagRow(_ t: String, _ text: String, estimate: Bool) -> some View {
        HStack(spacing: 9) {
            Text(t).font(.app(size: 10))
                .foregroundStyle(estimate ? amber : Color(white: 0.73))
                .frame(minWidth: 34).padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(estimate ? Color(red: 0.42, green: 0.35, blue: 0.1) : Color(white: 0.33), lineWidth: 1))
            Text(text).font(.app(size: 12)).foregroundStyle(grey)
        }
    }

    private var timeline: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color(white: 0.23)).frame(width: w, height: 3).offset(y: 5)
                Capsule().fill(LinearGradient(colors: [paybackGreen, paybackGreen.opacity(0.35)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: w * 0.78, height: 3).offset(y: 5)
                Circle().fill(paybackGreen).frame(width: 13, height: 13)
                Circle().fill(paybackGreen.opacity(0.7)).frame(width: 13, height: 13).offset(x: w * 0.36)
                Circle().fill(Color(red: 1, green: 0.42, blue: 0.42)).frame(width: 13, height: 13).offset(x: w - 13)
                Text("Jan credit").offset(y: 18)
                Text("used Feb – Apr").offset(x: w * 0.36 - 24, y: 18)
                Text("lost 31 Dec").frame(width: w, alignment: .trailing).offset(y: 18)
            }
            .font(.app(size: 10)).foregroundStyle(TeslaDark.rowLabel)
        }
        .frame(height: 34)
    }

    private func paybackCalc(_ p: PaybackResult) -> some View {
        let left = max(p.price - p.saved, 0)
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(white: 0.23))
                    Capsule().fill(LinearGradient(colors: [Color(red: 47 / 255, green: 184 / 255, blue: 79 / 255), paybackGreen],
                                                  startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(g.size.width * p.share, p.share > 0 ? 10 : 0))
                }
            }
            .frame(height: 10)
            HStack {
                Text("\(Payback.money(p.saved)) saved")
                Spacer()
                Text(p.reached ? "Paid back" : "\(Payback.money(left)) to go")
            }
            .font(.app(size: 10.5)).foregroundStyle(TeslaDark.rowLabel)
            VStack(alignment: .leading, spacing: 4) {
                if p.reached {
                    Text("Paid back in ") .font(.app(size: 12.5))
                        + Text(p.paybackMonth.map { Payback.monthName($0, short: true) } ?? "–").font(.app(size: 13, weight: .semibold)).foregroundColor(paybackGreen)
                } else if let per = p.perMonth, per > 0 {
                    Text("\(Payback.money(left)) ÷ ").font(.app(size: 12.5))
                        + Text(Payback.money(per)).font(.app(size: 13, weight: .semibold))
                        + Text(" / month").font(.app(size: 12.5))
                    Text("≈ \(Int(ceil(left / per))) months → ").font(.app(size: 12.5)).foregroundColor(grey)
                        + Text(p.paybackMonth.map { Payback.monthName($0, short: true) } ?? "–").font(.app(size: 13, weight: .semibold)).foregroundColor(paybackGreen)
                } else {
                    Text("Shown after the first full month.").font(.app(size: 12.5)).foregroundStyle(grey)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(inner))
            if let per = p.perMonth, !p.reached {
                Text("\(Payback.money(per)) = average saving of the last \(p.counted >= 12 ? "12 months" : "\(p.counted) month\(p.counted == 1 ? "" : "s")"), so the date moves with AFA, use and charging.")
                    .font(.app(size: 12.5)).foregroundStyle(grey).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func source(_ when: String, _ what: String, _ tariff: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(when).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
            Text(what).font(.app(size: 12.5)).fixedSize(horizontal: false, vertical: true)
            Text(tariff).font(.app(size: 12.5)).foregroundStyle(TeslaDark.rowLabel)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(inner))
    }
}
