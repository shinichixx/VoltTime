import SwiftUI

// Settings › Utility Bill Calibration: the TNB bill's figures against the CT clamp's, month by month. Months switched
// on correct future estimates (the "Calibrated" line of Utility Bill). Kept under "tariff.", so backups carry it.

struct CalibMonth {
    var inPeak = 0.0, inOff = 0.0, exPeak = 0.0, exOff = 0.0, amount = 0.0
    var apply = true
    var imp: Double { inPeak + inOff }
    var exp: Double { exPeak + exOff }
}

struct CalibFactors { var peak = 1.0, off = 1.0, exp = 1.0 }

enum Calibration {
    static let key = "tariff.calibration"   // ["yyyy-MM": [inPeak, inOff, exPeak, exOff, amount, apply]]

    /// From the TNB bills (Sep – Nov 2026); anything entered in the app wins. Export is the meter's own export
    /// (the bill's credited kWh less the NEM balance used), split as credited: peak first, the rest off-peak.
    /// September is not used for calibration: Home Assistant had only just been set up.
    static let seed: [String: [Double]] = [
        "2026-09": [173, 1012, 173, 399, 76.35, 0],
        "2026-10": [160, 1108, 160, 468, 265.80, 1],
        "2026-11": [173, 920, 173, 280, 335.95, 1]]

    static var all: [String: [Double]] {
        seed.merging(UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:]) { $1 }
    }

    static func get(_ month: Date) -> CalibMonth? {
        guard let v = all[Tariff.month(month)], v.count == 6 else { return nil }
        return CalibMonth(inPeak: v[0], inOff: v[1], exPeak: v[2], exOff: v[3], amount: v[4], apply: v[5] > 0)
    }

    static func set(_ m: CalibMonth, _ month: Date) {
        var a = all
        a[Tariff.month(month)] = [m.inPeak, m.inOff, m.exPeak, m.exOff, m.amount, m.apply ? 1 : 0]
        UserDefaults.standard.set(a, forKey: key)
        Tariff.reload()
    }

    /// Finished months from September 2026, newest first.
    static var months: [Date] {
        let cal = Calendar.current
        guard var m = cal.date(from: DateComponents(year: 2026, month: 9, day: 1)),
              let now = cal.dateInterval(of: .month, for: Date())?.start else { return [] }
        var out: [Date] = []
        while m < now {
            out.insert(m, at: 0)
            guard let n = cal.date(byAdding: .month, value: 1, to: m) else { break }
            m = n
        }
        return out
    }

    static func name(_ m: Date, short: Bool = false) -> String {
        m.formatted(.dateTime.month(short ? .abbreviated : .wide).year().locale(Num.en))
    }

    static func rm(_ v: Double) -> String { "RM " + v.formatted(.number.locale(Num.en).precision(.fractionLength(2))) }
    static func signedRM(_ v: Double) -> String { (v < -0.005 ? "−" : "+") + rm(abs(v)) }
}

extension EnergyStore {
    /// TNB ÷ CT clamp over the months switched on; nil when there is none. TNB's export split follows NEM
    /// offsetting, not the clock, so export is compared as one total.
    func calibrationFactors() -> CalibFactors? {
        var t = CalibMonth(), c = BillUse()
        for m in Calibration.months {
            guard let e = Calibration.get(m), e.apply else { continue }
            let u = wholeMonthUse(m)
            guard u.imp > 0 else { continue }
            t.inPeak += e.inPeak; t.inOff += e.inOff; t.exPeak += e.exPeak; t.exOff += e.exOff
            c = c + u
        }
        guard c.imp > 0 else { return nil }
        func k(_ a: Double, _ b: Double) -> Double { a > 0 && b > 0 ? a / b : 1 }
        return CalibFactors(peak: k(t.inPeak, c.peak), off: k(t.inOff, c.off), exp: k(t.exp, c.exp))
    }

    func wholeMonthUse(_ month: Date) -> BillUse {
        let cal = Calendar.current
        guard let iv = cal.dateInterval(of: .month, for: month) else { return BillUse() }
        var u = BillUse(), d = iv.start
        while d < iv.end, d <= Date() {
            if let x = billUse(d) { u = u + x }
            guard let n = cal.date(byAdding: .day, value: 1, to: d) else { break }
            d = n
        }
        return u
    }
}

/// Which figures a period shows beside the app's own: TNB's (every month recorded) or calibrated ones.
struct BillAdjust {
    var factors: CalibFactors?      // for months without a TNB record
    var allRecorded = false
    var name: String { allRecorded ? "TNB" : "Calibrated" }
}

extension EnergyStore {
    func billAdjust(_ r: PeriodRange) -> BillAdjust? {
        let cal = Calendar.current
        var m = cal.dateInterval(of: .month, for: r.start)?.start ?? r.start
        var recorded = 0, other = 0
        while m < r.end, m <= Date() {
            let isPast = !cal.isDate(m, equalTo: Date(), toGranularity: .month)
            if isPast, Calibration.get(m) != nil { recorded += 1 }
            else if wholeMonthUse(m).imp > 0 { other += 1 }
            guard let n = cal.date(byAdding: .month, value: 1, to: m) else { break }
            m = n
        }
        let f = calibrationFactors()
        guard recorded > 0 || f != nil else { return nil }
        return BillAdjust(factors: f, allRecorded: recorded > 0 && other == 0)
    }

    /// A recorded month: its own TNB ÷ CT clamp factors, and the amount TNB charged.
    func tnbMonth(_ month: Date) -> (factors: CalibFactors, amount: Double)? {
        guard !Calendar.current.isDate(month, equalTo: Date(), toGranularity: .month),
              let e = Calibration.get(month) else { return nil }
        let u = wholeMonthUse(month)
        func k(_ a: Double, _ b: Double) -> Double { a > 0 && b > 0 ? a / b : 1 }
        return (CalibFactors(peak: k(e.inPeak, u.peak), off: k(e.inOff, u.off), exp: k(e.exp, u.exp)), e.amount)
    }
}

extension BillSummary {
    /// The adjusted summary with TNB's own amounts as the totals.
    var settled: BillSummary {
        var s = self
        s.bill.total = billed
        s.car.total = billedCar
        return s
    }
}

/// The small App / TNB (or Calibrated) switch.
struct BillSwitch: View {
    let name: String
    @Binding var on: Bool
    var body: some View {
        HStack(spacing: 0) {
            part("App", !on) { on = false }
            part(name, on) { on = true }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.17)))
    }
    private func part(_ t: String, _ sel: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(t).font(.app(size: 12)).foregroundStyle(sel ? Color.white : TeslaDark.rowLabel)
                .padding(.horizontal, 10).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(sel ? Color(white: 0.34) : Color.clear))
        }
        .buttonStyle(.plain)
    }
}

extension BillUse {
    func calibrated(_ f: CalibFactors?) -> BillUse {
        guard let f else { return self }
        var u = self
        u.peak *= f.peak; u.carPeak *= f.peak
        u.off *= f.off; u.carOff *= f.off
        u.exp *= f.exp
        if carImp > 0 { u.carGrid *= u.carImp / carImp }
        if imp - carImp > 0 { u.homeGrid *= (u.imp - u.carImp) / (imp - carImp) }
        return u
    }
}

struct CalibrationListPage: View {
    @ObservedObject var energy: EnergyStore
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    var body: some View {
        let _ = tariffRev
        ScrollView {
            VStack(spacing: 8) {
                summary.padding(.vertical, 14)
                ForEach(Calibration.months, id: \.self) { m in
                    NavigationLink { CalibrationMonthPage(energy: energy, month: m) } label: { card(m) }
                        .buttonStyle(.plain)
                }
                if !Payback.generalMonths.isEmpty {
                    Text("BEFORE HOME ASSISTANT · GENERAL TARIFF").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 16).padding(.leading, 4)
                    ForEach(Payback.generalMonths, id: \.self) { m in
                        NavigationLink { GeneralMonthPage(month: m) } label: { GeneralMonthCard(month: m) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .teslaPage("Utility Bill Calibration", black: true, lowered: true)
    }

    /// TNB amount minus the app's estimate, when the month has both.
    private func drift(_ m: Date) -> (rm: Double, of: Double)? {
        guard let e = Calibration.get(m), e.amount > 0 else { return nil }
        let u = energy.wholeMonthUse(m)
        return u.imp > 0 ? (e.amount - u.bill(m).total, e.amount) : nil
    }

    private var summary: some View {
        let used = Calibration.months.filter { Calibration.get($0)?.apply == true }
        let d = used.compactMap { drift($0) }
        let avg = d.isEmpty ? nil : d.reduce(0) { $0 + abs($1.rm) / $1.of } / Double(d.count) * 100
        return VStack(spacing: 2) {
            Text(avg.map { Num.one($0) + "%" } ?? "–").font(.app(size: 32, weight: .semibold))
            Text("Average bill drift · \(used.count) month\(used.count == 1 ? "" : "s") used")
                .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
        }
    }

    private func card(_ m: Date) -> some View {
        let e = Calibration.get(m)
        let icon = e == nil ? "plus" : e?.apply == true ? "checkmark" : "pause"
        let tint: Color = e == nil ? .blue : e?.apply == true ? .green : .gray
        return HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 38, height: 38).background(Circle().fill(tint.opacity(0.18)))
            VStack(alignment: .leading, spacing: 3) {
                Text(Calibration.name(m)).font(.app(size: 14, weight: .semibold))
                Text(e.map { $0.apply ? "Used for calibration" : "Not used for calibration" } ?? "Tap to enter TNB bill")
                    .font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if let e {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(Calibration.rm(e.amount)).font(.app(size: 13.5))
                    if let d = drift(m) {
                        Text(Calibration.signedRM(d.rm)).font(.app(size: 11.5)).foregroundStyle(Color(red: 1, green: 0.42, blue: 0.42))
                    }
                }
                .fixedSize()
            }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(TeslaDark.dim)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        .contentShape(Rectangle())
    }
}

struct CalibrationMonthPage: View {
    @ObservedObject var energy: EnergyStore
    let month: Date
    @Environment(\.dismiss) private var dismiss
    @State private var text = Array(repeating: "", count: 5)
    @State private var apply = true
    @FocusState private var focus: Int?

    private let labels = ["Import peak", "Import off-peak", "Export peak", "Export off-peak", "Bill amount"]
    private let border = Color(white: 0.24)

    private var values: [Double?] { text.map { Double($0.replacingOccurrences(of: ",", with: ".")) } }
    private var complete: Bool { values.allSatisfy { ($0 ?? -1) >= 0 } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(Calibration.name(month)).font(.app(size: 17, weight: .semibold))
                heading("From TNB bill")
                box {
                    ForEach(0..<5, id: \.self) { i in
                        if i > 0 { line }
                        HStack(spacing: 6) {
                            Text(labels[i]).font(.app(size: 14)).foregroundStyle(TeslaDark.rowLabel)
                            Spacer()
                            if i == 4 { Text("RM").font(.app(size: 14)).padding(.trailing, -2) }
                            TextField("0", text: $text[i])
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                .font(.app(size: 14)).focused($focus, equals: i)
                                .fixedSize(horizontal: i == 4, vertical: false)
                                .frame(width: i == 4 ? nil : 90)
                            if i < 4 { Text("kWh").font(.app(size: 14)) }
                        }
                        .padding(.horizontal, 12).frame(height: 34)
                        .contentShape(Rectangle())
                        .onTapGesture { focus = i }
                    }
                }
                heading("CT clamp drift").padding(.top, 4)
                drift
                Toggle("Apply to future estimates", isOn: $apply).font(.app(size: 14)).tint(.green).padding(.vertical, 4)
                Button(action: save) {
                    Text("Save calibration").font(.app(size: 15, weight: .semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(complete ? 1 : 0.35)))
                }
                .buttonStyle(.plain)
                if !complete { Text("Fill in all five figures to save.").font(.app(size: 11.5)).foregroundStyle(TeslaDark.dim) }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 22).padding(.vertical, 10)
        }
        .scrollBounceBehavior(.always)
        .scrollDismissesKeyboard(.interactively)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } } }
        .teslaPage("Bill Calibration", black: true, lowered: true)
        .onAppear {
            if let e = Calibration.get(month) {
                text = [e.inPeak, e.inOff, e.exPeak, e.exOff, e.amount].map { $0 == $0.rounded() ? String(Int($0)) : String(format: "%.2f", $0) }
                apply = e.apply
            } else {
                apply = Calendar.current.component(.month, from: month) != 9   // September: Home Assistant just set up
            }
        }
    }

    private var drift: some View {
        let u = energy.wholeMonthUse(month)
        let v = values
        let imp = v[0].flatMap { a in v[1].map { a + $0 } }
        let exp = v[2].flatMap { a in v[3].map { a + $0 } }
        return box {
            columns("", "TNB", "CT / app", "Drift", TeslaDark.rowLabel, TeslaDark.rowLabel)
            line
            driftRow("Import kWh", tnb: imp, mine: u.imp.rounded(), money: false, has: u.imp > 0)
            line
            driftRow("Export kWh", tnb: exp, mine: u.exp.rounded(), money: false, has: u.imp > 0)
            line
            driftRow("Bill RM", tnb: v[4], mine: u.bill(month).total, money: true, has: u.imp > 0)
        }
    }

    /// One line of the drift table; the drift is how far the CT clamp (or app) is from TNB.
    private func driftRow(_ title: String, tnb: Double?, mine: Double, money: Bool, has: Bool) -> some View {
        func f(_ x: Double) -> String {
            money ? x.formatted(.number.locale(Num.en).precision(.fractionLength(2))) : Num.whole(x)
        }
        var note = "–"
        var colour = TeslaDark.rowLabel
        if has, let t = tnb, t > 0 {
            let d = mine - t
            if abs(d) < (money ? 0.005 : 0.5) { note = "0%"; colour = .green }
            else {
                note = (d < 0 ? "−" : "+") + Num.one(abs(d) / t * 100) + "%"
                colour = d < 0 ? Color(red: 1, green: 0.42, blue: 0.42) : Color(red: 1, green: 0.8, blue: 0.2)
            }
        }
        return columns(title, tnb.map(f) ?? "–", has ? f(mine) : "–", note, .white, colour)
    }

    private func columns(_ a: String, _ b: String, _ c: String, _ d: String, _ text: Color, _ last: Color) -> some View {
        HStack(spacing: 4) {
            Text(a).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).frame(width: 70, alignment: .trailing)
            Text(c).frame(width: 70, alignment: .trailing)
            Text(d).foregroundStyle(last).frame(width: 60, alignment: .trailing)
        }
        .foregroundStyle(text)
        .font(.app(size: 12.5)).lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, 12).frame(height: 34)
    }

    private func save() {
        guard complete else { return }
        let v = values.map { $0 ?? 0 }
        Calibration.set(CalibMonth(inPeak: v[0], inOff: v[1], exPeak: v[2], exOff: v[3], amount: v[4], apply: apply), month)
        dismiss()
    }

    private func heading(_ t: String) -> some View { Text(t).font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel) }
    private var line: some View { Rectangle().fill(border).frame(height: 1) }
    private func box<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(border, lineWidth: 1))
    }
}
