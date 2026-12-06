import SwiftUI

// My Car › Tyres: the car and its pressures over a bottom window with Highest / Lowest / Difference; swiped up
// it shows the last air top-up, the last low readings and the colour ranges.

struct TyresPage: View {
    @ObservedObject var model: CarModel
    @ObservedObject private var log = TyreLog.shared
    @AppStorage(CarModel.unitKey) private var unit = "bar"
    @AppStorage(TyreRanges.revKey) private var rangesRev = 0
    @State private var coldInfo = false
    @AppStorage(TyreLog.coldEndKey) private var coldEnd = 9
    private var c: CarSnapshot { model.car }
    private static let names = ["Front left", "Front right", "Rear left", "Rear right"]

    var body: some View {
        let _ = rangesRev   // redraw when the ranges change
        GeometryReader { g in
            let k = g.size.width / 393
            ZStack(alignment: .top) {
                car(k)
                // Closed, only the handle and Highest / Lowest / Difference show; swipe up for the rest.
                SwipeSheet(low: g.size.height - 107 * k, high: 0, height: g.size.height, unit: g.size.width / 1179,
                           clearsShade: true, fade: true, extra: 130 * k) {
                    VStack(spacing: 0) {
                        Capsule().fill(Color(white: 0.29)).frame(width: 100 * k, height: 4 * k)
                            .padding(.top, 12 * k)
                        summary.padding(.top, 8 * k).padding(.bottom, 45 * k)
                        topUp
                        lastCold
                        lastReadings
                        settings
                    }
                    .frame(width: g.size.width)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
        }
        .ignoresSafeArea(edges: .bottom)
        // Stays put under the title.
        .safeAreaInset(edge: .top, spacing: 0) {
            Text("Recommended Cold Pressure: \(fmt(CarModel.recommendedBar)) \(unit)")
                .font(.app(size: 10.4, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                .frame(height: 14)
                .frame(maxWidth: .infinity)
                .offset(y: -1)
                .background(TSurface.page)
        }
        .task { await log.refresh(model) }
    }

    /// The car from above (the Controls photo, unplugged) with each pressure beside its wheel.
    /// Each block is centred on its wheel, midway between the body (mirrors aside) and the screen edge.
    /// Points on a 393 pt wide screen, measured from the bottom of the header.
    private func car(_ k: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let img = UIImage(named: "controls_car.jpg") {
                Image(uiImage: img).resizable()
                    .frame(width: 393 * k, height: 1850.0 / 3 * k)
                    .offset(y: 6 * k)
            }
            ForEach(0..<4, id: \.self) { i in
                block(i, k).position(x: (i % 2 == 0 ? 41.5 : 351.5) * k, y: (i < 2 ? 134 : 481) * k)
            }
        }
        .frame(width: 393 * k, height: 623 * k)
    }

    private func block(_ i: Int, _ k: CGFloat) -> some View {
        let v = c.tyres[i]
        return VStack(spacing: 3 * k) {
            Text(v.map { "\(fmt($0)) \(unit)" } ?? "–")
                .font(.app(size: 16 * k, weight: .semibold))
                .foregroundStyle(CarModel.tyreColor(v, normal: .white))
            Text(age).font(.app(size: 10 * k, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(width: 70 * k)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(["Front left", "Front right", "Rear left", "Rear right"][i])
        .accessibilityValue(v.map { "\(fmt($0)) \(unit), \(age)" } ?? "No reading")
    }

    /// How long ago the pressures were read.
    private var age: String {
        guard let d = c.tyresRead ?? c.updated else { return "" }
        let m = Int(max(0, -d.timeIntervalSinceNow) / 60)
        if m < 1 { return "Just now" }
        if m < 60 { return "\(m) min ago" }
        let h = m / 60
        if h < 24 { return h == 1 ? "1 hour ago" : "\(h) hours ago" }
        return h < 48 ? "1 day ago" : "\(h / 24) days ago"
    }

    private var summary: some View {
        let vals = c.tyres.compactMap { $0 }
        let hi = vals.max(), lo = vals.min()
        let spread = (hi != nil && lo != nil) ? hi! - lo! : nil
        let warnSpread = (spread ?? 0) >= 0.3
        return HStack(spacing: 0) {
            stat(hi.map { fmt($0) } ?? "–", "Highest", CarModel.tyreColor(hi, normal: .white))
            stat(lo.map { fmt($0) } ?? "–", "Lowest", CarModel.tyreColor(lo, normal: .white))
            stat(spread.map { fmt($0) } ?? "–", "Difference", warnSpread ? CarColors.amber : .white)
        }
        .padding(.horizontal, 20)
    }

    private func stat(_ v: String, _ cap: String, _ col: Color) -> some View {
        VStack(spacing: 0) {
            Text(v).font(.app(size: 28, weight: .light)).foregroundStyle(col)
            Text(cap).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: In the window

    private var topUp: some View {
        section("Air Top-Up", edit: { TyreTopUpPage(model: model) }) {
            let t = log.data.topUp
            let sub = t.map { t -> String in
                let who = t.manual ? "Manual" : t.tyres.count == 4 ? "All tyres" : t.tyres.map { Self.names[$0] }.joined(separator: ", ")
                return TyreLog.day(t.date) + " · " + who
            }
            let value = t.map { t -> String in
                (t.from.map { fmt($0) + " → " } ?? "") + (t.to.map { fmt($0) + " " + unit } ?? "–")
            }
            TyreRow(dot: TyreRanges.blue, title: "Last Top-Up", subtitle: sub ?? "Not recorded yet", value: value ?? "–")
        }
    }

    /// The pressure in the morning, before the car is driven (first report of a cold drive start).
    private var lastCold: some View {
        let info = Button { coldInfo = true } label: {
            Image(systemName: "info.circle").font(.system(size: 17)).foregroundStyle(TeslaDark.rowLabel)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About Last Cold Pressure")
        let edit = NavigationLink { TyreColdPage() } label: {
            Text("Edit").font(.app(size: 13, weight: .semibold)).foregroundStyle(TyreRanges.blue)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit Last Cold Pressure")
        let r = log.data.coldRead
        let value = r.map { $0.bars.map { $0.map { fmt($0) } ?? "–" }.joined(separator: " · ") + " " + unit } ?? "–"
        return sectionBox("Last Cold Pressure", trailing: HStack(spacing: 4) { edit; info },
                          rows: TyreRow(dot: Color(white: 0.56), title: "Cold reading",
                                        subtitle: r.map { TyreLog.dayTime($0.date) + ($0.temp.map { " · Outside \(Int($0.rounded()))°C" } ?? "") } ?? log.data.coldWhy ?? "Not recorded yet", value: value))
            .infoSheet($coldInfo, title: "Last Cold Pressure",
                       text: "The first reading within 20 minutes of a drive starting, once the car has been parked 3 hours or more. Only drives starting between 9 PM and \(coldEnd == 12 ? "12 PM" : "\(coldEnd) AM") count, so sun-heated tyres are never taken as cold (change the end time with Edit). The outside temperature is saved with it for reference. When a drive does not count, the reason shows here.")
    }

    private var lastReadings: some View {
        section("Last Readings") {
            reading(CarColors.orange, "Low", log.data.low)
            reading(CarColors.red, "Very Low", log.data.veryLow)
        }
    }

    private func reading(_ col: Color, _ name: String, _ r: TyreLog.Reading?) -> some View {
        TyreRow(dot: col, title: name,
                subtitle: r.map { TyreLog.dayTime($0.date) + " · " + Self.names[$0.tyre] } ?? "Not recorded yet",
                value: r.map { fmt($0.bar) + " " + unit } ?? "–")
    }

    private var settings: some View {
        let r = TyreRanges.current
        return section("Settings", edit: { TyreRangesPage() }) {
            TyreRow(dot: CarColors.red, title: "Very Low", value: "≤ \(fmt(r.veryLow)) \(unit)")
            TyreRow(dot: CarColors.orange, title: "Low", value: r.hasLow ? range(r.veryLow + 0.1, r.from - 0.1) : "–")
            TyreRow(dot: Color(white: 0.56), title: "Normal", value: range(r.from, r.to))
            TyreRow(dot: CarColors.orange, title: "High", value: "≥ \(fmt(r.to + 0.1)) \(unit)")
            HStack(spacing: 0) {
                Image(systemName: "ruler").font(.system(size: 17)).foregroundStyle(TeslaDark.rowLabel)
                    .frame(width: 60).padding(.leading, 9)
                Text("Unit").font(.app(size: 15, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                TSegment(items: ["bar", "psi"], selected: unit == "psi" ? 1 : 0) { unit = $0 == 1 ? "psi" : "bar" }
                    .frame(width: 104)
            }
            .frame(height: 50)
            .padding(.trailing, 24)
        }
    }

    /// An edge-to-edge line, a grey capital title (with a blue Edit) and its rows.
    private func section<C: View>(_ title: String, @ViewBuilder rows: () -> C) -> some View {
        sectionBox(title, trailing: EmptyView(), rows: rows())
    }

    private func section<D: View, C: View>(_ title: String, @ViewBuilder edit: @escaping () -> D, @ViewBuilder rows: () -> C) -> some View {
        let link = NavigationLink { edit() } label: {
            Text("Edit").font(.app(size: 13, weight: .semibold)).foregroundStyle(TyreRanges.blue)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit " + title)
        return sectionBox(title, trailing: link, rows: rows())
    }

    private func sectionBox<T: View, C: View>(_ title: String, trailing: T, rows: C) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color(white: 0.2)).frame(height: 1)
            HStack {
                Text(title.uppercased()).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                Spacer()
                trailing
            }
            .frame(height: 44)
            .padding(.horizontal, 21)
            .padding(.top, 8)
            rows
        }
        .padding(.bottom, 8)
    }

    private func range(_ a: Double, _ b: Double) -> String { fmt(a) + " – " + fmt(b) + " " + unit }

    /// Pressure in the chosen unit (bar with one decimal, psi whole numbers).
    private func fmt(_ bar: Double) -> String { TyreRanges.text(bar, unit) }
}

/// Placed like a Battery page row: coloured dot in the icon column, title (+ date line), grey value.
private struct TyreRow: View {
    let dot: Color
    let title: String
    var subtitle: String? = nil
    let value: String

    var body: some View {
        HStack(spacing: 0) {
            Circle().fill(dot).frame(width: 11, height: 11).frame(width: 60).padding(.leading, 9)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.app(size: 15, weight: .semibold)).foregroundStyle(.white)
                if let subtitle {
                    Text(subtitle).font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 8)
            Text(value).font(.app(size: 15, weight: .medium)).foregroundStyle(TeslaDark.rowLabel).lineLimit(1).fixedSize()
        }
        .frame(height: 50)
        .padding(.trailing, 24)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Colour ranges

/// The three limits (bar, one decimal): very low at or below, normal from, normal up to.
struct TyreRanges: Equatable {
    var veryLow = 1.9
    var from = 2.9
    var to = 3.3

    static let revKey = "car.tyre.rangesRev"
    static let blue = Color(red: 54 / 255, green: 104 / 255, blue: 1)
    var hasLow: Bool { from - veryLow > 0.15 }

    static var current: TyreRanges {
        let d = UserDefaults.standard
        var r = TyreRanges()
        if let v = d.object(forKey: "car.tyre.veryLow") as? Double { r.veryLow = v }
        if let v = d.object(forKey: "car.tyre.from") as? Double { r.from = v }
        if let v = d.object(forKey: "car.tyre.to") as? Double { r.to = v }
        return r
    }

    func save() {
        let d = UserDefaults.standard
        d.set(veryLow, forKey: "car.tyre.veryLow")
        d.set(from, forKey: "car.tyre.from")
        d.set(to, forKey: "car.tyre.to")
        d.set(d.integer(forKey: Self.revKey) + 1, forKey: Self.revKey)
    }

    static func text(_ bar: Double, _ unit: String) -> String {
        unit == "psi" ? String(format: "%.0f", bar * 14.5038) : String(format: "%.1f", bar)
    }

    /// A typed pressure back to bar (one decimal).
    static func bar(_ text: String, _ unit: String) -> Double? {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)), v > 0 else { return nil }
        return ((unit == "psi" ? v / 14.5038 : v) * 10).rounded() / 10
    }
}

/// A grey field with the unit after it.
private struct TyreField: View {
    @Binding var text: String
    let unit: String
    let name: String
    var focus: FocusState<Int?>.Binding
    let id: Int

    var body: some View {
        HStack {
            TextField("", text: $text).keyboardType(.decimalPad).focused(focus, equals: id)
                .font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                .accessibilityLabel(name)
            Text(unit).font(.app(size: 15)).foregroundStyle(TeslaDark.rowLabel)
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 8).fill(TSurface.field))
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = id }
    }
}

private struct TyreSaveBar: View {
    let save: () -> Void
    var body: some View {
        Button(action: save) {
            Text("Save").font(.app(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(TyreRanges.blue, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
        .background(TSurface.page)
    }
}

/// Tyres › Settings › Edit.
struct TyreRangesPage: View {
    @AppStorage(CarModel.unitKey) private var unit = "bar"
    @Environment(\.dismiss) private var dismiss
    @State private var texts = ["", "", ""]
    @State private var shown = ["", "", ""]
    @State private var problem: String?
    @FocusState private var focus: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                item(CarColors.red, "Very low – at or below", 0)
                item(Color(white: 0.56), "Normal – from", 1)
                item(Color(white: 0.56), "Normal – up to", 2)
                note(problem ?? orange, problem == nil ? CarColors.orange : CarColors.red).padding(.top, 14)
                Button("Reset to default") { fill(TyreRanges()); problem = nil }
                    .font(.app(size: 14, weight: .semibold)).foregroundStyle(TyreRanges.blue)
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .padding(.top, 10)
            }
            .padding(.horizontal, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { TyreSaveBar(save: save) }
        .teslaPage("Colour Ranges", black: true, tesla: true)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .onAppear {
            fill(TyreRanges.current)
            shown = texts
        }
    }

    /// The ranges as typed; an untouched field keeps its exact value (no psi rounding drift).
    private var typed: TyreRanges? {
        let old = TyreRanges.current
        let was = [old.veryLow, old.from, old.to]
        let v = (0..<3).map { texts[$0] == shown[$0] ? was[$0] : TyreRanges.bar(texts[$0], unit) }
        guard let a = v[0], let b = v[1], let c = v[2] else { return nil }
        return TyreRanges(veryLow: a, from: b, to: c)
    }

    private var orange: String {
        guard let r = typed, r.veryLow < r.from, r.from <= r.to else { return "Orange fills the rest." }
        let f = { TyreRanges.text($0, unit) }
        let low = r.hasLow ? "\(f(r.veryLow + 0.1)) – \(f(r.from - 0.1)) low, " : ""
        return "Orange fills the rest: \(low)\(f(r.to + 0.1)) and above high."
    }

    private func fill(_ r: TyreRanges) {
        texts = [r.veryLow, r.from, r.to].map { TyreRanges.text($0, unit) }
    }

    private func save() {
        guard let r = typed, r.veryLow < r.from - 0.05, r.from <= r.to + 0.001 else {
            problem = "Very low must be below Normal, and \u{201C}from\u{201D} not above \u{201C}up to\u{201D}."
            return
        }
        r.save()
        focus = nil
        dismiss()
    }

    private func item(_ col: Color, _ title: String, _ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Circle().fill(col).frame(width: 8, height: 8)
                Text(title).font(.app(size: 14)).foregroundStyle(.white)
            }
            TyreField(text: $texts[i], unit: unit, name: title, focus: $focus, id: i)
        }
        .padding(.top, 22)
    }

    private func note(_ s: String, _ col: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle().fill(col).frame(width: 8, height: 8)
            Text(s).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Tyres › Last Cold Pressure › Edit: until what hour of the morning a drive can give a cold reading.
struct TyreColdPage: View {
    @AppStorage(TyreLog.coldEndKey) private var end = 9

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("DRIVES COUNT UNTIL").font(.app(size: 12.5, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 25)
                Picker("Until", selection: $end) {
                    ForEach(6...12, id: \.self) { h in Text(h == 12 ? "12 PM" : "\(h) AM").tag(h) }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
                .colorScheme(.dark)
                .frame(maxWidth: .infinity)
                Text("A drive starting from 9 PM until this hour can give the cold reading, once the car has been parked 3 hours or more. Later in the morning the sun can already warm the tyres. A new end time applies to drives from now on; Re-download History checks the older ones again.")
                    .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 10)
            }
            .padding(.horizontal, 20)
        }
        .teslaPage("Last Cold Pressure", black: true, tesla: true)
    }
}

/// Tyres › Air Top-Up › Edit: your own date and pressure.
struct TyreTopUpPage: View {
    @ObservedObject var model: CarModel
    @AppStorage(CarModel.unitKey) private var unit = "bar"
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var text = ""
    @State private var loaded = false
    @State private var missing = false
    @FocusState private var focus: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                caption("DATE").padding(.top, 25)
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "en_GB"))
                    .colorScheme(.dark)
                    .frame(maxWidth: .infinity)
                caption("AIR PRESSURE").padding(.top, 20).padding(.bottom, 9)
                TyreField(text: $text, unit: unit, name: "Air pressure", focus: $focus, id: 0)
                if missing {
                    Text("Enter the air pressure.").font(.app(size: 12)).foregroundStyle(CarColors.red).padding(.top, 10)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { TyreSaveBar(save: save) }
        .teslaPage("Last Top-Up", black: true, tesla: true)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let t = TyreLog.shared.data.topUp
            date = t?.date ?? Date()
            text = TyreRanges.text(t?.to ?? CarModel.recommendedBar, unit)
        }
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
    }

    private func save() {
        guard let bar = TyreRanges.bar(text, unit) else { missing = true; return }
        TyreLog.shared.setManual(date, bar)
        focus = nil
        dismiss()
    }
}
