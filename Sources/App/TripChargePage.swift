import SwiftUI

/// Vehicle Charging → Trip charge: one-off "ready by" date and time, any night (see volttime.yaml).
struct TripChargePage: View {
    @ObservedObject var home: HomeModel
    @AppStorage("tripChargeOn") private var on = false   // last state Home Assistant confirmed
    @State private var ready = TripChargePage.tomorrow8()
    @State private var limit = 100.0
    @State private var start: Date?
    @State private var message: String?
    @State private var busy = false

    /// "06:00" today, otherwise "Sat 06:00".
    private var readyText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = Calendar.current.isDateInToday(ready) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: ready)
    }

    private static func tomorrow8() -> Date {
        let c = Calendar.current
        return c.nextDate(after: Date(), matching: DateComponents(hour: 8, minute: 0), matchingPolicy: .nextTime) ?? Date()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TRow("Trip charge", icon: "road.lanes",
                     subtitle: on ? (home.vehicleAway ? "Away · Trip charge ready " + readyText : "On") : "Off") {
                    Toggle("", isOn: Binding(get: { on }, set: { v in Task { await save(v) } }))
                        .labelsHidden().disabled(busy)
                }
                TRow("Ready by", icon: "clock") {
                    DatePicker("", selection: $ready, in: Date()...).labelsHidden().disabled(on || busy)
                }
                TRow("Charge limit", icon: "battery.100", subtitle: "\(Int(limit))%", last: true) {
                    Stepper("", value: $limit, in: 50...100, step: 5).labelsHidden().disabled(on || busy)
                }
                if on, let start {
                    VStack(spacing: 4) {
                        Text("Starts").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                        Text(start.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                            .font(.app(size: 28, weight: .light)).foregroundStyle(.white)
                    }
                    .padding(.top, 24)
                }
                Text(message ?? (on && home.vehicleAway ? "The vehicle is away. Trip charge waits until it is home and plugged in, then charges to \(Int(limit))% by \(readyText)."
                                : on ? "Sent to the vehicle when changed, and at 7:30 PM if needed. Keep the vehicle plugged in. Turn off to change."
                                    : "Set the time and limit, then turn on. Turns itself off at the ready time and restores your limit."))
                    .font(.app(size: 12))
                    .foregroundStyle(message == nil ? TeslaDark.rowLabel : TeslaDark.importing)
                    .multilineTextAlignment(.center)
                    .padding(20)
            }
            .padding(.top, 20)
        }
        .teslaPage("Trip charge", black: true, tesla: true)
        .task { await load() }
    }

    private func load() async {
        guard let ha = HAClient.configured() else { return }
        let s = await ha.states([Entity.trip, Entity.tripReady, Entity.tripStart, Entity.tripLimit])
        guard let t = s[Entity.trip] else { return }
        message = nil
        on = t.isOn
        if on {
            if let d = s[Entity.tripReady].flatMap({ HAClient.parseLocal($0.state) }) { ready = d }
            if let v = s[Entity.tripLimit]?.number { limit = v }
        }
        start = s[Entity.tripStart].flatMap { HAClient.parseLocal($0.state) }
    }

    private func save(_ v: Bool) async {
        guard let ha = HAClient.configured() else { return }
        busy = true
        defer { busy = false }
        do {
            if v {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd HH:mm:00"
                try await ha.call("input_datetime", "set_datetime", ["entity_id": Entity.tripReady, "datetime": f.string(from: ready)])
                try await ha.call("input_number", "set_value", ["entity_id": Entity.tripLimit, "value": limit])
            }
            try await ha.call("input_boolean", v ? "turn_on" : "turn_off", ["entity_id": Entity.trip])
            // Show the new state only once Home Assistant reports it.
            guard let t = await ha.states([Entity.trip])[Entity.trip] else { on = false; start = nil; return }
            on = t.isOn
            message = nil
            start = nil
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            await load()
            await home.refresh()
        } catch {
            message = "Couldn't reach Home Assistant: \(error.localizedDescription)"
        }
    }
}
