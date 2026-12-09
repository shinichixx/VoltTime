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
    /// TNB bills (import, amount charged) and FusionSolar reports (export, generation).
    static let seed: [String: [Double]] = [
        "2025-12": [641, 645.0, 839.7, -25.55], "2026-01": [608, 701.2, 932.5, -15.75],
        "2026-02": [575, 680.5, 958.3, 3.25], "2026-03": [656, 932.1, 1240.8, 2.45],
        "2026-04": [724, 892.1, 1164.8, 15.95], "2026-05": [716, 783.9, 1056.7, 29.10],
        "2026-06": [780, 784.6, 1082.4, 42.25], "2026-07": [768, 783.1, 1039.1, 49.25],
        "2026-08": [767, 863.4, 1193.8, 50.80]]

    static var general: [String: [Double]] {
        seed.merging(UserDefaults.standard.dictionary(forKey: generalKey) as? [String: [Double]] ?? [:]) { $1 }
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
            NavigationLink { SolarPaybackPage(model: model) } label: { content(p) }
                .buttonStyle(.plain)
            Color.clear.frame(height: 0).infoSheet($showInfo, title: "Solar Payback", text: PaybackText.info)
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
                stat("vs Instalment", (p.ahead >= 0 ? "+" : "") + Payback.money(p.ahead), p.ahead >= 0 ? paybackGreen : paybackRed)
            }
            .padding(.top, 16)
        }
        .contentShape(Rectangle())
    }

    private func stat(_ label: String, _ value: String, _ colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
            Text(value).font(.app(size: 16)).foregroundStyle(colour).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum PaybackText {
    static let info = """
    Saving each month = TNB bill without solar − TNB bill paid.
    Without solar: all the home and vehicle use from the grid, nothing exported, with that month's AFA, threshold, \
    efficiency incentive, taxes and the higher rate above 1,500 kWh.
    Bill paid: the TNB bill from Utility Bill Calibration when entered, else the app's estimate. A NEM credit is used \
    by later months of the same year and lost on 31 December.
    Payback: the package price still to recover ÷ the average saving of the last 12 months, so it moves with AFA, \
    use and charging. Return / year = that saving × 12 ÷ the package price.
    Dec 2025 – Aug 2026 (General tariff, before Home Assistant) come from the TNB bills and FusionSolar.
    """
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
