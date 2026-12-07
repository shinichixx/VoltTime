import SwiftUI

// MARK: - Vehicle Charging
struct VehicleChargingPage: View {
    @ObservedObject var home: HomeModel
    @ObservedObject var myHome: MyHomeModel
    @ObservedObject var energy: EnergyStore
    @ObservedObject var car: CarModel
    @ObservedObject private var dest = Destinations.shared
    @Binding var path: [Route]
    @State private var showHow = false
    private var routine: Bool { (myHome.mode ?? "Routine") == "Routine" }
    /// The vehicle is somewhere else (a hotel, say): the modes wait until it is home again.
    private var away: Bool { car.car.lat != nil && !car.isHome && (myHome.mode ?? "Routine") != "Off" }
    /// Away in any mode: the page shows only what applies wherever the vehicle is.
    private var vehicleAway: Bool { car.away == true }
    @State private var awayLimit: Double?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Vehicle charging mode")
                    .padding(.top, 0)            // close under the slim top bar
                modeTiles
                    .padding(.horizontal, 20)
                Text(away ? "Away · " + (myHome.mode ?? "Routine") + " resumes at home"
                     : routine && home.activeTrip != nil ? "Trip charge on · night plan paused"
                     : ChargingMode.named(myHome.pendingMode ?? myHome.mode ?? "Routine").detail)
                    .font(.app(size: 12))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
                    .padding(.horizontal, 20)
                if let msg = myHome.message ?? home.message {
                    Text(msg).font(.app(size: 12)).foregroundStyle(TeslaDark.importing)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 6)
                }

                if vehicleAway {
                    awaySection
                } else {
                if routine {
                    TNavRow(title: "Trip charge", icon: "road.lanes",
                            subtitle: home.activeTrip.map { "On · Ready \(tripTime($0.ready)) · \(Int($0.limit.rounded()))%" }
                                ?? "Be ready on time, any night") { path.append(.tripCharge) }
                        .padding(.top, 8)
                }

                // Tonight's charge only in Routine; other modes just keep Charge details (charger settings apply to all).
                if routine {
                    if home.activeTrip != nil {
                        TCaption(text: "Trip charge")
                    } else {
                        TCaption(text: "Tonight's charge", trailing: "Sat–Wed", info: { showHow = true })
                    }
                    tonight
                } else {
                    Rectangle().fill(Color.clear).frame(height: 20)
                    TNavRow(title: "Charge details", icon: "list.bullet.rectangle",
                            subtitle: "Reminders, safety buffer, charger settings", last: true) {
                        path.append(.chargeDetails)
                    }
                }
                }

                Spacer(minLength: 12)
            }
        }
        .teslaPage("Vehicle Charging", black: true, tesla: true)
        .sheet(isPresented: $showHow) {
            ChargeHowSheet()
                .presentationDetents([.height(390), .large])
                .presentationDragIndicator(.visible)
        }
        .task {
            await home.refresh()
            await myHome.refresh()
        }
    }

    // MARK: Away

    /// The vehicle is away from home (a hotel, say): no night plan, just its level, the limit and any charging there.
    private var awaySection: some View {
        let c = car.car
        let soc = c.soc ?? home.liveSoc ?? 0
        let limit = awayLimit ?? car.pendingLimit ?? c.limit ?? home.limit
        return VStack(spacing: 0) {
            if routine {
                TNavRow(title: "Trip charge", icon: "road.lanes",
                        subtitle: home.activeTrip.map { "Away · Trip charge ready \(tripTime($0.ready))" }
                            ?? "Be ready on time, any night") { path.append(.tripCharge) }
            }
            TCaption(text: "Away" + (car.townWord.map { " · " + $0 } ?? ""), trailing: c.charging ? "Charging" : "Parked")
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(soc.rounded()))%").font(.app(size: 28, weight: .light)).foregroundStyle(.white)
                    Text("now").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Spacer()
                    Text("Limit").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Text("\(Int(limit.rounded()))%").font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                }
                TBatteryBar(now: soc, limit: limit)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)

            if c.charging {
                TRow("Charging here", icon: "bolt.fill",
                     subtitle: c.minutesToLimit.flatMap { $0 > 0 ? Fmt.longDuration(Int($0)) + " to limit" : nil }) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(c.chargerPowerKW.map { String(format: "%.0f kW", $0) } ?? "—")
                            .font(.app(size: 22, weight: .light)).foregroundStyle(TSurface.green)
                        if let e = c.energyAddedKWh {
                            Text(String(format: "+%.1f kWh", e)).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Charge limit").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Spacer()
                    Text("\(Int(limit.rounded()))%").font(.app(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
                Slider(value: Binding(get: { limit }, set: { awayLimit = $0.rounded() }), in: 50...100, step: 1, onEditingChanged: { editing in
                    if !editing, let v = awayLimit {
                        car.setLimit(v)
                        awayLimit = nil
                    }
                })
                .tint(.white)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            TRow("Ready by", icon: "clock", subtitle: "Applies when you're home") {
                Text(String(format: "%02d:%02d", home.readyMinutes / 60, home.readyMinutes % 60))
                    .font(.app(size: 15)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(TSurface.field))
            }
            TNavRow(title: "Charge details", icon: "list.bullet.rectangle",
                    subtitle: "Reminders, safety buffer, charger settings", last: true) {
                path.append(.chargeDetails)
            }
        }
        .padding(.top, 8)
    }

    // MARK: Mode tiles

    private var modeTiles: some View {
        HStack(spacing: 8) {
            ForEach(myHome.modeOptions, id: \.self) { option in
                let mode = ChargingMode.named(option)
                let selected = (myHome.pendingMode ?? myHome.mode) == option
                let emoji = mode.title.split(separator: " ").last.map(String.init) ?? ""
                Button {
                    Task { await myHome.setMode(option) }
                } label: {
                    VStack(spacing: 5) {
                        ZStack {
                            Text(emoji).font(.app(size: 22)).opacity(myHome.pendingMode == option ? 0.25 : 1)
                            if myHome.pendingMode == option { ProgressView().tint(.white).scaleEffect(0.7) }
                        }
                        Text(option == "Excess Solar" ? "Solar" : option)
                            .font(.app(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : TeslaDark.rowLabel)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 13).fill(selected ? Color(white: 0.17) : TSurface.field))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? Color.white : Color.clear, lineWidth: 1.2))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(myHome.pendingMode != nil)
            }
        }
        .animation(.easeOut(duration: 0.15), value: myHome.mode)
    }

    // MARK: Tonight's charge

    /// Routine on a Thursday or Friday night: nothing is scheduled.
    private var noNight: Bool { routine && HomeMath.isNoChargeNight(Date(), calendar: .current) }

    private var nowSoc: Double { home.liveSoc ?? home.startSoc }

    private var shownLimit: Double { home.activeTrip?.limit ?? home.limit }

    /// "08:00" today, otherwise "Sat 08:00".
    private func tripTime(_ d: Date) -> String {
        SharedFormat.date(Calendar.current.isDateInToday(d) ? "HH:mm" : "EEE HH:mm", locale: "en_GB").string(from: d)
    }

    private var tonight: some View {
        let r = home.result
        return VStack(spacing: 0) {
            if !routine {
                Label("Used in Routine mode only. Now on \(myHome.mode ?? "another mode"), so no night schedule is set.",
                      systemImage: "pause.circle")
                    .font(.app(size: 12))
                    .foregroundStyle(Theme.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }

            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(nowSoc.rounded()))%").font(.app(size: 28, weight: .light)).foregroundStyle(.white)
                    Text("now").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Spacer()
                    Text("Limit").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                    Text("\(Int(shownLimit.rounded()))%").font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                }
                TBatteryBar(now: nowSoc, limit: shownLimit)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)

            if let t = home.activeTrip {
                TRow("Ready by", icon: "clock") {
                    Text(tripTime(t.ready)).font(.app(size: 17, weight: .light)).foregroundStyle(.white)
                }
                TRow("Starts charging", icon: "powerplug", subtitle: home.charging == true ? "Charging now" : "Set by Trip charge") {
                    if home.charging == true {
                        Text("Charging").font(.app(size: 22, weight: .light)).foregroundStyle(TSurface.green)
                    } else {
                        // An already passed start time isn't shown.
                        Text(t.start.flatMap { $0 > Date() && $0 < t.ready ? tripTime($0) : nil } ?? "—")
                            .font(.app(size: 17, weight: .light)).foregroundStyle(.white)
                    }
                }
            } else {
            TSegment(items: [dest.presets[0].name, dest.presets[1].name, "Others"],
                     subs: ["\(Int(dest.presets[0].limit))%", "\(Int(dest.presets[1].limit))%", "Slider"],
                     selected: tripIndex, disabled: home.settingLimit) { i in
                    guard !home.settingLimit else { return }
                switch i {
                case 0: Task { await home.chooseTrip(dest.presets[0].name, limit: dest.presets[0].limit) }
                case 1: Task { await home.chooseTrip(dest.presets[1].name, limit: dest.presets[1].limit) }
                default: home.showLimitSheet = true
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(CarColors.amber, lineWidth: 1.2)
                .opacity(unsent ? 1 : 0))
            .padding(.horizontal, 20)
            Text(unsent ? "Tap tomorrow's trip to send \(Fmt.clock(home.plannedStart(), calendar: .current)) to the vehicle"
                        : "Where you're going tomorrow")
                .font(.app(size: 11)).foregroundStyle(unsent ? CarColors.amber : TeslaDark.dim)
                .padding(.top, 7)
                .padding(.bottom, 14)

            if noNight && home.charging != true {
                TRow("No night charge tonight", icon: "moon", subtitle: "Charges from excess solar by day") { EmptyView() }
            } else {
                TRow("Ready by", icon: "clock") {
                    DatePicker("", selection: readyBinding, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                TRow("Starts charging", icon: "powerplug", subtitle: statusText) {
                    startTime(r)
                } below: {
                    syncTag.padding(.top, -4)
                }
            }
            }
            TNavRow(title: "Charge details", icon: "list.bullet.rectangle",
                    subtitle: r.minutes == 0 || noNight || home.activeTrip != nil ? "Reminders, safety buffer, charger settings"
                        : "\(Fmt.longDuration(r.minutes)) · +\(Int(r.deltaPct.rounded()))% · \(String(format: "%.1f kWh", r.packKWh))",
                    last: true) {
                path.append(.chargeDetails)
            }
        }
    }

    @ViewBuilder private func startTime(_ r: HomeResult) -> some View {
        if home.charging == true {
            // Charging now: show that and the current, not a start time that has already passed.
            VStack(alignment: .trailing, spacing: 1) {
                Text("Charging").font(.app(size: 22, weight: .light)).foregroundStyle(TSurface.green)
                if let a = myHome.currentNow ?? myHome.chargeAmps {
                    Text("\(Int(a.rounded())) A").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
        } else if r.minutes == 0 {
            Text("Not needed").font(.app(size: 17, weight: .light)).foregroundStyle(TeslaDark.labelGrey)
        } else {
            // The time actually set in the car wins over the app's own estimate, unless an edit is waiting to be sent.
            let start = (home.active && home.startSync == .live ? home.scheduledStart : nil) ?? home.plannedStart()
            let c = splitClock(Fmt.clock(start, calendar: .current))
            VStack(alignment: .trailing, spacing: 1) {
                Text(c.time).font(.app(size: 28, weight: .light)).foregroundStyle(.white)
                if !c.suffix.isEmpty {
                    Text(c.suffix).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
        }
    }

    private var statusText: String {
        let r = home.result
        if home.charging == true {
            let mode = myHome.mode ?? "Routine"
            return mode == "Routine" ? "Charging now" : "Charging now in \(mode == "Excess Solar" ? "Solar" : mode) mode"
        }
        if r.minutes == 0 {
            return "Already at \(Int(nowSoc.rounded()))%, limit \(Int(home.limit.rounded()))%. Nothing to add tonight."
        }
        if !routine { return "Night plan paused" }
        if home.active && home.startSync != .live {
            let b = home.bufferMinutes
            return "\(dayLabel(home.plannedStart()))" + (b > 0 ? " · \(b) min buffer" : "")
        }
        if home.active, let st = home.scheduledStart {
            return "\(dayLabel(st)) · set in the vehicle"
        }
        return "\(dayLabel(home.plannedStart())). Set in the vehicle when you plug in after 7pm"
    }

    private var unsent: Bool {
        home.startSync == .pending && routine && !noNight && home.charging != true && home.result.minutes > 0
    }

    /// Not sent yet → Checking in car… → Live, under the Starts charging line.
    @ViewBuilder private var syncTag: some View {
        if routine && home.active && home.charging != true && home.result.minutes > 0 {
            let (text, col): (String, Color) = switch home.startSync {
                case .pending: ("Not sent yet", CarColors.amber)
                case .checking: ("Checking in vehicle…", TeslaDark.labelGrey)
                case .live: ("Live", TSurface.green)
            }
            HStack(spacing: 5) {
                Circle().fill(col).frame(width: 6, height: 6)
                Text(text).font(.app(size: 10.5, weight: .medium)).foregroundStyle(col)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(col.opacity(0.16)))
        }
    }

    private var tripIndex: Int? {
        if !home.destination.isEmpty { return dest.index(ofDestination: home.destination) }
        if abs(home.limit - dest.presets[0].limit) < 0.5 { return 0 }
        if abs(home.limit - dest.presets[1].limit) < 0.5 { return 1 }
        return nil
    }

    private var readyBinding: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: home.readyMinutes / 60, minute: home.readyMinutes % 60, second: 0, of: Date()) ?? Date() },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                home.readyMinutes = (c.hour ?? 5) * 60 + (c.minute ?? 45)
            }
        )
    }
}

func dayLabel(_ d: Date) -> String {
    let cal = Calendar.current
    let h = cal.component(.hour, from: d)
    if cal.isDateInToday(d) { return h >= 17 ? "Tonight" : "Today" }
    if cal.isDateInTomorrow(d) { return h < 12 ? "After midnight" : "Tomorrow" }
    return d.formatted(.dateTime.weekday(.abbreviated))
}

// MARK: - Charge details (level 2)

struct ChargeDetailsPage: View {
    @ObservedObject var model: HomeModel

    var body: some View {
        let r = model.result
        ScrollView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("CHARGE TIME").kerning(0.8)
                        Spacer()
                        Text("COST").kerning(0.8)
                    }
                    .font(.app(size: 11, weight: .medium))
                    .foregroundStyle(TeslaDark.rowLabel)
                    .padding(.top, 20)
                    .padding(.bottom, 4)
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.minutes == 0 ? "Not needed" : Fmt.longDuration(r.minutes))
                            .font(.app(size: r.minutes == 0 ? 30 : 42, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Spacer()
                        Text(Fmt.rm(r.cost)).font(.app(size: 28, weight: .bold)).foregroundStyle(TSurface.green)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Text(r.minutes == 0
                         ? "Already at \(Int(model.startSoc))%, limit \(Int(model.limit.rounded()))%"
                         : "+\(Int(r.deltaPct.rounded()))% (\(Int(model.startSoc))% → \(Int(model.limit.rounded()))%) · \(String(format: "%.1f", r.packKWh)) kWh into battery")
                        .font(.app(size: 13))
                        .foregroundStyle(TeslaDark.rowLabel)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)

                NavigationLink { RemindersPage(model: model) } label: {
                    TRow("Reminders", icon: "bell") {
                        HStack(spacing: 8) {
                            Text(reminderSummary).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
                        }
                    }
                }
                .buttonStyle(.plain)
                TRow("Safety buffer", icon: "shield") {
                    HStack(spacing: 10) {
                        TValue(value: "\(model.bufferMinutes)", unit: "min")
                        TStepper(value: $model.bufferMinutes, range: 0...60, step: 5)
                    }
                }
                NavigationLink { ChargerBatteryPage(model: model) } label: {
                    TRow("Charger & battery", icon: "bolt", last: true) {
                        HStack(spacing: 8) {
                            Text("\(Int(model.amps))A · \(Int(model.volts))V · \(model.efficiency.plain)%")
                                .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
                        }
                    }
                }
                .buttonStyle(.plain)

                Text("Finishes \(model.bufferMinutes) min before your ready time. Saved to Home Assistant, which re-plans tonight's start when these change.")
                    .font(.app(size: 11)).foregroundStyle(TeslaDark.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                Spacer(minLength: 40)
            }
        }
        .teslaPage("Charge details", black: true, tesla: true)
    }

    private var reminderSummary: String {
        if !model.remindersAvailable { return "Update HA package" }
        if !model.remindersOn { return "Off" }
        return model.reminderTimes.sorted().map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }.joined(separator: " · ")
    }
}

/// Charge details → Reminders.
struct RemindersPage: View {
    @ObservedObject var model: HomeModel

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer().frame(height: 12)
                TRow("Ask where I'm going", icon: "bell", last: !model.remindersOn) {
                    Toggle("", isOn: Binding(get: { model.remindersOn }, set: { model.setRemindersOn($0) })).tint(TSurface.green)
                        .labelsHidden()
                        .tint(TSurface.green)
                }
                if model.remindersOn {
                    ForEach(Array(model.reminderTimes.enumerated()), id: \.offset) { i, t in
                        TRow(ordinal(i + 1) + " reminder", icon: nil) {
                            DatePicker("", selection: timeBinding(i, t), in: eveningRange, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                        }
                        .modifier(SwipeToDelete(enabled: model.reminderTimes.count > 1) { model.removeReminder(at: i) })
                        .id("\(i)|\(model.reminderTimes.count)")   // shut again after a delete
                    }
                    if model.reminderTimes.count < 6 {
                        Button { model.addReminder() } label: {
                            TRow("Add reminder", icon: "plus", last: true) { EmptyView() }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Rectangle().fill(TSurface.line).frame(height: 0.5).padding(.leading, 58).padding(.trailing, 20)
                    }
                }
                TFootnote(text: model.remindersAvailable
                          ? "Sent by Home Assistant Sat–Wed, only while Ultra Rouge is plugged in at home and you haven't answered. Between 5 pm and 9:59 pm. No answer by 10 pm = \(Destinations.shared.defaultText)."
                            + (model.remindersOn && model.reminderTimes.count > 1 ? " Swipe left on a reminder to delete it." : "")
                          : "Update Teslar's Home Assistant package (volttime.yaml) to use reminders.",
                          color: model.remindersAvailable ? TeslaDark.dim : TeslaDark.importing)
                Spacer(minLength: 40)
            }
        }
        .teslaPage("Reminders", black: true, tesla: true)
    }

    private func ordinal(_ n: Int) -> String {
        switch n {
        case 1: return "1st"
        case 2: return "2nd"
        case 3: return "3rd"
        default: return "\(n)th"
        }
    }

    private var eveningRange: ClosedRange<Date> {
        let cal = Calendar.current
        let a = cal.date(bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date()
        let b = cal.date(bySettingHour: 21, minute: 59, second: 0, of: Date()) ?? Date()
        return a...b
    }

    private func timeBinding(_ i: Int, _ minutes: Int) -> Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                model.setReminder(at: i, minutes: (c.hour ?? 19) * 60 + (c.minute ?? 0))
            }
        )
    }
}

/// Charge details → Charger & battery: start charge, charger settings and the worked-out numbers.
struct ChargerBatteryPage: View {
    @ObservedObject var model: HomeModel
    @FocusState private var focus: String?

    var body: some View {
        let r = model.result
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Battery")
                TRow("Start charge", icon: "battery.50percent", badge: socBadge, last: true) {
                    TValue(value: "\(Int(model.startSoc))%")
                } below: {
                    Slider(value: $model.startSoc, in: 0...99, step: 1).tint(.white)
                }

                TCaption(text: "Settings")
                TRow("Current") { TValueField(value: $model.amps, unit: "A", focus: $focus, key: "amps") }
                TRow("Voltage") { TValueField(value: $model.volts, unit: "V", focus: $focus, key: "volts") }
                TRow("Efficiency") { TValueField(value: $model.efficiency, unit: "%", focus: $focus, key: "eff") }
                TRow("Capacity") { TValueField(value: $model.capacity, unit: "kWh", focus: $focus, key: "cap") }
                TRow("Tariff", subtitle: "Off-peak, from Utility Rate Plan", last: true) {
                    TValue(value: String(format: "%.4f", model.tariff), unit: "RM/kWh")
                }

                TCaption(text: "Numbers")
                TRow("From the wall") { TValue(value: String(format: "%.2f", r.wallKWh), unit: "kWh") }
                TRow("Power", subtitle: "From the wall → into the battery") {
                    TValue(value: String(format: "%.2f → %.2f", r.grossKW, r.netKW), unit: "kW")
                }
                TRow("Pace", last: true) {
                    TValue(value: "\(r.secondsPerPct / 60)m \(String(format: "%02d", r.secondsPerPct % 60))s", unit: "per 1%")
                }

                Button("Reset to defaults") { model.resetDefaults() }
                    .font(.app(size: 14)).foregroundStyle(Theme.rouge)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20)
                Spacer(minLength: 40)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Charger & battery", black: true, tesla: true)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
    }

    private var socBadge: AnyView? {
        if model.socIsLive { return AnyView(Badge(text: "LIVE", color: TSurface.green)) }
        if let live = model.liveSoc {
            return AnyView(
                Button("Use vehicle \(Int(live.rounded()))%") { model.startSoc = live.rounded() }
                    .font(.app(size: 12, weight: .medium)).foregroundStyle(TeslaDark.labelGrey)
                    .buttonStyle(.plain)
            )
        }
        return nil
    }
}

// MARK: - "Others" limit sheet

struct LimitSheet: View {
    @ObservedObject var model: HomeModel
    @Environment(\.dismiss) private var dismiss
    @State private var value: Double = 80

    private static let picks = [60, 70, 80, 90, 100]

    var body: some View {
        let now = model.liveSoc ?? model.startSoc
        VStack(spacing: 0) {
            Text("Charge limit for tomorrow").font(.app(size: 16, weight: .semibold)).foregroundStyle(.white)
                .padding(.top, 28)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(Int(value))").font(.app(size: 60, weight: .light))
                Text("%").font(.app(size: 24, weight: .light)).foregroundStyle(TeslaDark.rowLabel)
            }
            .foregroundStyle(.white)
            .padding(.top, 8)
            Text("Drag the battery to set").font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                .padding(.bottom, 20)

            TBatteryBar(now: now, limit: max(value, now), range: 50...100) { value = $0 }
                .padding(.horizontal, 20)
            HStack {
                (Text("\(Int(now.rounded()))%").foregroundStyle(.white) + Text(" now"))
                Spacer()
                Text(value > now ? "+\(Int((value - now).rounded()))%" : "No charge needed")
            }
            .font(.app(size: 13))
            .foregroundStyle(TeslaDark.rowLabel)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 18)

            TSegment(items: Self.picks.map { "\($0)%" }, selected: Self.picks.firstIndex(of: Int(value))) {
                value = Double(Self.picks[$0])
            }
            .padding(.horizontal, 20)

            Button {
                let v = value
                Task { await model.chooseTrip("Others", limit: v) }
                dismiss()
            } label: {
                Text("Set limit").font(.app(size: 16, weight: .medium)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(TSurface.selected))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 31 / 255, green: 32 / 255, blue: 34 / 255).ignoresSafeArea())
        .onAppear { value = (model.liveLimit ?? model.limit).rounded() }
        .preferredColorScheme(.dark)
    }
}
