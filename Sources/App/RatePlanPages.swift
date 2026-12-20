import SwiftUI

/// A month's AFA rate and threshold, with the unit inside each field.
/// Settings → Utility Rate Plan, laid out like the Tesla app's rate plan "Summary".
struct UtilityRatePlanPage: View {
    let firstDay: Date?
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    private let green = Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)
    private let red = Color(red: 1, green: 59 / 255, blue: 59 / 255)

    var body: some View {
        let _ = tariffRev   // redraw when a rate changes
        let r = Tariff.rates()
        let month = Date().formatted(.dateTime.month(.wide).year().locale(Num.en))
        ScrollView {
            VStack(spacing: 0) {
                RateHeader(title: "Weekday Schedule") { EmptyView() }.padding(.top, 25)
                bar(peak: true).padding(.top, 19)
                legend(red, "Peak", "14:00 - 22:00").padding(.top, 8)
                legend(green, "Off-Peak", "22:00 - 14:00").padding(.top, 1)

                RateHeader(title: "Weekend & Holiday Schedule") {
                    NavigationLink { PublicHolidaysPage() } label: { RateEditLabel() }
                }
                .padding(.top, 27)
                bar(peak: false).padding(.top, 18)
                legend(green, "Off-Peak", "0:00 - 0:00").padding(.top, 9)

                RateHeader(title: "Pricing · \(month)") {
                    NavigationLink { MonthlyAFAPage(month: Date(), firstDay: firstDay, showPrevious: true) } label: { RateEditLabel() }
                }
                .padding(.top, 27)
                price(green, "Off-Peak", r.importOff, r.exportOff).padding(.top, 21)
                price(red, "Peak", r.importPeak, r.exportPeak).padding(.top, 15)
            }
            .padding(.horizontal, 30.3)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NavigationLink { RateComponentsPage() } label: {
                Text("Rate Components").font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(red: 44 / 255, green: 44 / 255, blue: 47 / 255), lineWidth: 1.7))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 30.3)
            .padding(.top, 8).padding(.bottom, 22)
            .background(TSurface.page)
        }
        .teslaPage("Summary", black: true, tesla: true)
    }

    /// 24-hour bar; the weekday peak is 14:00–22:00.
    private func bar(peak: Bool) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(green).frame(height: 8)
                if peak {
                    Rectangle().fill(red).frame(width: g.size.width * 8 / 24, height: 16)
                        .offset(x: g.size.width * 14 / 24)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .leading)
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }

    private func dot(_ c: Color) -> some View { Circle().fill(c).frame(width: 8, height: 8) }

    private func legend(_ c: Color, _ name: String, _ hours: String) -> some View {
        HStack(spacing: 8) {
            dot(c)
            Text(name)
            Spacer()
            Text(hours)
        }
        .font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
        .frame(height: 24)
    }

    private func price(_ c: Color, _ name: String, _ buy: Double, _ sell: Double) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) { dot(c); Text(name).font(.app(size: 12.7, weight: .medium)) }
            HStack {
                priceColumn("Buy Price", buy, .leading)
                Spacer()
                priceColumn("Sell Price", sell, .trailing)
            }
            .padding(.leading, 16)
        }
        .foregroundStyle(TeslaDark.rowLabel)
    }

    private func priceColumn(_ title: String, _ value: Double, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(title).font(.app(size: 10.3, weight: .medium))
            Text("RM \(String(format: "%.4f", value)) / kWh").font(.app(size: 12.7, weight: .medium))
        }
    }
}

private struct RateHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack {
            Text(title).font(.app(size: 12.7, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            trailing
        }
        .frame(height: 20)
    }
}

private struct RateEditLabel: View {
    var body: some View {
        Text("Edit").font(.app(size: 12.7, weight: .semibold))
            .foregroundStyle(Color(red: 54 / 255, green: 104 / 255, blue: 1))
            .padding(.trailing, 11)
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            .contentShape(Rectangle())
            .padding(.vertical, -12)
    }
}

/// One month's AFA rate and threshold, as a row that leads to its page.
private struct AFAMonthRow: View {
    let month: Date

    var body: some View {
        let saved = Tariff.recordedAFA(month)
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(AFAMonthRow.name(month)).font(.app(size: 12.7, weight: .medium)).foregroundStyle(.white)
                Text("Threshold \(Int(Tariff.threshold(month))) kWh"
                     + (saved == nil ? " · AFA using \(String(format: "%.2f", Tariff.afa(month)))" : AFAFeed.isAuto(month) ? " · AFA from Suruhanjaya Tenaga" : ""))
                    .font(.app(size: 10.3, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
            }
            Spacer()
            if let saved {
                Text("\(String(format: "%.2f", saved)) sen").font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
            } else {
                Text("Record").font(.app(size: 12.7, weight: .medium)).foregroundStyle(Color(red: 54 / 255, green: 104 / 255, blue: 1))
            }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
        }
        .frame(height: 44)
        .contentShape(Rectangle())
    }

    static func name(_ d: Date) -> String { d.formatted(.dateTime.month(.wide).year().locale(Num.en)) }
}

/// Summary → Pricing → Edit: one month's AFA rate and threshold.
struct MonthlyAFAPage: View {
    let month: Date
    let firstDay: Date?
    var showPrevious = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Tariff.revKey) private var tariffRev = 0
    @State private var text = ""
    @State private var limit = ""
    @State private var loaded = false
    @FocusState private var focus: Int?

    var body: some View {
        let _ = tariffRev
        let kWh = Int(Double(limit.trimmingCharacters(in: .whitespaces)) ?? Tariff.standardThreshold)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                RateHeader(title: AFAMonthRow.name(month)) { EmptyView() }.padding(.top, 25)
                label("AFA Rate").padding(.top, 15)
                field($text, unit: "sen/kWh", id: 0, keyboard: .numbersAndPunctuation, name: "AFA Rate")
                note("Positive is a surcharge, negative (−) is a rebate.")
                label("AFA Threshold").padding(.top, 14)
                field($limit, unit: "kWh", id: 1, keyboard: .numberPad, name: "AFA Threshold")
                note("Import of \(kWh) kWh or less in the month: no AFA, retail charge or service tax.")
                if showPrevious {
                    NavigationLink { PreviousMonthsPage(firstDay: firstDay) } label: {
                        HStack {
                            Text("Previous months").font(.app(size: 12.7, weight: .medium)).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                        }
                        .frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 24)
                }
            }
            .padding(.horizontal, 30.3)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: save) {
                Text("Save").font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(Color(red: 62 / 255, green: 106 / 255, blue: 225 / 255), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 30.3)
            .padding(.top, 8).padding(.bottom, 22)
            .background(TSurface.page)
        }
        .teslaPage("Monthly AFA", black: true, tesla: true)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .onAppear {
            guard !loaded else { return }   // keep typed values when coming back from Previous months
            loaded = true
            text = Tariff.recordedAFA(month).map { String(format: "%.2f", $0) } ?? ""
            limit = String(Int(Tariff.threshold(month)))
        }
    }

    private func save() {
        if let v = Double(text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
            .trimmingCharacters(in: .whitespaces)) {
            Tariff.setAFA(v, month)
        }
        let kWh = Double(limit.trimmingCharacters(in: .whitespaces))
        Tariff.setThreshold(kWh == Tariff.standardThreshold ? nil : kWh, month)
        focus = nil
        dismiss()
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel).padding(.bottom, 7)
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.app(size: 10.5, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 8.5)
    }

    private func field(_ value: Binding<String>, unit: String, id: Int, keyboard: UIKeyboardType, name: String) -> some View {
        HStack {
            TextField("", text: value).keyboardType(keyboard).focused($focus, equals: id)
                .font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                .accessibilityLabel(name)
            Text(unit).font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
        }
        .padding(.horizontal, 13).frame(height: 50)
        .overlay(RoundedRectangle(cornerRadius: 5)
            .strokeBorder(focus == id ? Color(red: 62 / 255, green: 106 / 255, blue: 225 / 255) : Color(white: 0.24), lineWidth: 1.3))
        .contentShape(Rectangle())
        .onTapGesture { focus = id }
    }
}

/// Monthly AFA → Previous months: every month before this one.
struct PreviousMonthsPage: View {
    let firstDay: Date?
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    /// Last month back to the first month with energy data (at least back to August 2026, the first seeded AFA).
    private var months: [Date] {
        let cal = Calendar.current
        let now = cal.dateInterval(of: .month, for: Date())?.start ?? Date()
        let seeded = cal.date(from: DateComponents(year: 2026, month: 8, day: 1)) ?? now
        let data = firstDay.flatMap { cal.dateInterval(of: .month, for: $0)?.start } ?? seeded
        let first = min(data, seeded)
        var out: [Date] = [], m = now
        while out.count < 240, let p = cal.date(byAdding: .month, value: -1, to: m), p >= first {
            out.append(p)
            m = p
        }
        return out
    }

    var body: some View {
        let _ = tariffRev
        ScrollView {
            VStack(spacing: 1) {
                ForEach(months, id: \.self) { m in
                    NavigationLink { MonthlyAFAPage(month: m, firstDay: firstDay) } label: { AFAMonthRow(month: m) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 30.3)
            .padding(.top, 25)
            .padding(.bottom, 40)
        }
        .teslaPage("Previous months", black: true, tesla: true)
    }
}

/// Utility Rate Plan → Public holidays: off-peak all day. Five are fixed; the rest are set each year.
struct PublicHolidaysPage: View {
    @AppStorage(Tariff.revKey) private var tariffRev = 0
    @State private var year = Calendar(identifier: .gregorian).component(.year, from: Date())
    @State private var editing: Holiday?
    @State private var picked = Date()
    private let cal = Calendar(identifier: .gregorian)
    private let blue = Color(red: 0.24, green: 0.55, blue: 1)

    private func short(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).locale(Num.en)) }
    private func arrow(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 12, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    /// Placed like a Charge Cost row: icon, name and the date under it. Fixed dates can't be changed.
    private func holidayRow(_ h: Holiday) -> some View {
        let d = Tariff.holidayDate(h, year)
        let fixed = h.fixed != nil
        return Button {
            guard !fixed else { return }
            var today = cal.dateComponents([.month, .day], from: Date())
            today.year = year
            picked = d ?? cal.date(from: today) ?? bounds(year).lowerBound
            editing = h
        } label: {
            HStack(spacing: 0) {
                Image(systemName: "calendar").font(.system(size: 20, weight: .semibold)).foregroundStyle(SettingsRow.grey)
                    .frame(width: 28).padding(.leading, 20)
                ZStack(alignment: .leading) {
                    Text(h.name).font(.app(size: 15, weight: .semibold)).foregroundStyle(Color(white: 0.95)).offset(y: -9.3)
                    Text(d.map { fixed ? "\(short($0)) · Fixed" : short($0) } ?? "Set date")
                        .font(.app(size: 12, weight: .semibold)).foregroundStyle(d == nil ? blue : SettingsRow.grey)
                        .offset(y: 10.7)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.leading, 15)
                Spacer(minLength: 12)
                BackChevron()
                    .stroke(Color(white: 0.23), style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                    .frame(width: 6.7, height: 12.7)
                    .scaleEffect(x: -1)
                    .padding(.trailing, 34.3)
                    .opacity(fixed ? 0 : 1)
            }
            .frame(height: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func bounds(_ y: Int) -> ClosedRange<Date> {
        let a = cal.date(from: DateComponents(year: y, month: 1, day: 1)) ?? Date()
        let b = cal.date(from: DateComponents(year: y, month: 12, day: 31)) ?? a
        return a...b
    }

    var body: some View {
        let _ = tariffRev
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                arrow("chevron.left") { year -= 1 }
                Spacer()
                Text(String(year)).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
                Spacer()
                arrow("chevron.right") { year += 1 }
            }
            .padding(.horizontal, 72)
            .frame(height: 52)
            .padding(.top, 14)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Holiday.allCases) { h in holidayRow(h) }
                }
                .padding(.top, 4)
                .padding(.bottom, 30)
            }
        }
        .teslaPage("Public Holidays", tesla: true)
        .sheet(item: $editing) { h in
            VStack(spacing: 8) {
                Text(h.name).font(.app(size: 17, weight: .semibold))
                HStack(spacing: 0) {
                    Picker("Day", selection: dayPart(.day)) {
                        ForEach(1...daysInPickedMonth, id: \.self) { Text(String($0)).tag($0) }
                    }
                    .frame(width: 90)
                    Picker("Month", selection: dayPart(.month)) {
                        ForEach(1...12, id: \.self) { Text(monthNames[$0 - 1]).tag($0) }
                    }
                    .frame(width: 180)
                }
                .pickerStyle(.wheel)
                .frame(height: 180)
                HStack(spacing: 12) {
                    if Tariff.holidayDate(h, year) != nil {
                        Button("Remove") { Tariff.setHoliday(h, year, nil); editing = nil }.foregroundStyle(Theme.rouge)
                    } else {
                        Button("Cancel") { editing = nil }.foregroundStyle(.white)
                    }
                    Spacer()
                    Button("Save") { Tariff.setHoliday(h, year, picked); editing = nil }.foregroundStyle(blue)
                }
                .font(.app(size: 16, weight: .semibold))
                .padding(.horizontal, 8)
            }
            .padding(20)
            .presentationDetents([.height(320)])
            .preferredColorScheme(.dark)
        }
    }

    private var monthNames: [String] {
        let f = DateFormatter()
        f.locale = Num.en
        return f.monthSymbols
    }
    private var daysInPickedMonth: Int { cal.range(of: .day, in: .month, for: picked)?.count ?? 31 }

    /// One wheel of the picked date (day or month); the year stays the page's year, and the day is kept within the month.
    private func dayPart(_ part: Calendar.Component) -> Binding<Int> {
        Binding(get: { cal.component(part, from: picked) }, set: { v in
            let month = part == .month ? v : cal.component(.month, from: picked)
            let first = cal.date(from: DateComponents(year: year, month: month, day: 1)) ?? picked
            let last = cal.range(of: .day, in: .month, for: first)?.count ?? 28
            let day = min(part == .day ? v : cal.component(.day, from: picked), last)
            picked = cal.date(from: DateComponents(year: year, month: month, day: day)) ?? picked
        })
    }
}

/// Utility Rate Plan → Rate components (read-only).
struct RateComponentsPage: View {
    @AppStorage(Tariff.revKey) private var tariffRev = 0

    var body: some View {
        let _ = tariffRev
        let now = Date()
        ScrollView {
            VStack(spacing: 0) {
                RateHeader(title: "Monthly AFA · \(AFAMonthRow.name(now))") { EmptyView() }.padding(.top, 25).padding(.bottom, 8)
                line("AFA Rate", "\(String(format: "%.2f", Tariff.afa(now))) sen/kWh")
                line("AFA Threshold", "\(Int(Tariff.threshold(now))) kWh")
                section("Energy")
                row("Peak", .energyPeak, "RM")
                row("Off-Peak", .energyOff, "RM")
                section("Other Charges")
                row("Capacity", .capacity, "RM")
                row("Network", .network, "RM")
                section("Taxes on Import")
                row("Service Tax", .st, "%")
                row("KWTBB", .kwtbb, "%")
                Text("Solar used is valued at the import rate. Export offsets the month's off-peak import at the off-peak export rate, then the rest at the peak export rate. Impact leaves out the energy efficiency incentive; Utility Bill (Energy page) includes it.")
                    .font(.app(size: 9.5)).foregroundStyle(TeslaDark.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 28)
            }
            .padding(.horizontal, 30.3)
            .padding(.bottom, 16)
        }
        .teslaPage("Rate Components", black: true, tesla: true)
    }

    private func section(_ title: String) -> some View {
        RateHeader(title: title) { EmptyView() }.padding(.top, 22).padding(.bottom, 8)
    }

    private func row(_ title: String, _ part: Tariff.Part, _ unit: String) -> some View {
        let v = Tariff.part(part).formatted(.number.grouping(.never).precision(.fractionLength(0...4)).locale(Num.en))
        return line(title, unit == "RM" ? "RM \(v)" : "\(v)%")
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
        }
        .font(.app(size: 12.7, weight: .medium)).foregroundStyle(TeslaDark.rowLabel)
        .frame(height: 25)
    }
}
