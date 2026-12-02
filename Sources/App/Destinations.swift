import SwiftUI

/// Tomorrow's destinations (name + charge limit), edited in Main Menu › My Products › Ultra Rouge.
/// Kept in the "car." settings so backups carry them, and copied into Home Assistant so the phone
/// notification buttons and the 10 pm default use the same names and limits.
@MainActor
final class Destinations: ObservableObject {
    static let shared = Destinations()
    struct Preset: Equatable { var name: String; var limit: Double }
    static let maxName = 12

    @Published var presets: [Preset] {
        didSet { save() }
    }

    private static func key(_ i: Int, _ f: String) -> String { "car.dest.\(i).\(f)" }
    private static let defaults = [Preset(name: "GPS", limit: 73), Preset(name: "TSET", limit: 63)]

    private init() {
        let d = UserDefaults.standard
        presets = (0..<2).map { i in
            let n = d.string(forKey: Self.key(i, "name")) ?? ""
            let l = d.object(forKey: Self.key(i, "limit")) as? Double
            return Preset(name: n.isEmpty ? Self.defaults[i].name : n, limit: l ?? Self.defaults[i].limit)
        }
    }

    private func save() {
        let d = UserDefaults.standard
        for (i, p) in presets.enumerated() {
            d.set(p.name, forKey: Self.key(i, "name"))
            d.set(p.limit, forKey: Self.key(i, "limit"))
        }
    }

    func setName(_ i: Int, _ text: String) {
        let t = String(text.trimmingCharacters(in: .whitespaces).prefix(Self.maxName))
        presets[i].name = t.isEmpty ? Self.defaults[i].name : t
    }

    /// "GPS 73%": what a night without an answer gets at 10 pm.
    var defaultText: String { "\(presets[0].name) \(Int(presets[0].limit))%" }
    var summary: String { "\(defaultText) · \(presets[1].name) \(Int(presets[1].limit))% · Others" }

    func setLimit(_ i: Int, _ v: Double) { presets[i].limit = min(100, max(20, v.rounded())) }

    /// Index of the destination that a stored name such as "GPS" or "GPS (default)" belongs to.
    func index(ofDestination text: String) -> Int? {
        if text.isEmpty { return nil }
        if let i = presets.firstIndex(where: { text.hasPrefix($0.name) }) { return i }
        return text.hasPrefix("Others") ? 2 : nil
    }

    private static let nameEntities = [Entity.dest1Name, Entity.dest2Name]
    private static let limitEntities = [Entity.dest1Limit, Entity.dest2Limit]

    /// Entities to read along with the others, so only differences are written.
    static var entities: [String] { nameEntities + limitEntities }

    /// Writes what Home Assistant doesn't already hold (this app is the master copy).
    func sync(_ ha: HAClient, current s: [String: HAState]) async {
        for i in 0..<2 {
            if s[Self.nameEntities[i]]?.state != presets[i].name {
                try? await ha.setText(Self.nameEntities[i], presets[i].name)
            }
            if let v = s[Self.limitEntities[i]]?.number, abs(v - presets[i].limit) < 0.01 { continue }
            try? await ha.setNumber(Self.limitEntities[i], presets[i].limit)
        }
    }

    func push() async {
        guard let ha = HAClient.configured() else { return }
        await sync(ha, current: await ha.states(Self.entities))
    }
}

/// Main Menu › My Products › Ultra Rouge › Tomorrow's destination.
struct DestinationsPage: View {
    @ObservedObject private var dest = Destinations.shared
    @ObservedObject var home: HomeModel
    @FocusState private var focus: Int?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(0..<2, id: \.self) { i in
                    TCaption(text: "Destination \(i + 1)", trailing: "")
                    field(i)
                    stepper(i)
                }
                TCaption(text: "Always there", trailing: "")
                HStack {
                    Text("Others").font(.app(size: 15, weight: .semibold)).foregroundStyle(.white)
                    Spacer()
                    Text("Slider").font(.app(size: 15)).foregroundStyle(TeslaDark.rowLabel)
                }
                .padding(.horizontal, 20).frame(height: 50)
                Text("Shown on Vehicle Charging, the plug-in question and the phone notification. Choosing one still works out and sends the start time. Names stay within \(Destinations.maxName) letters.")
                    .font(.app(size: 11)).foregroundStyle(TeslaDark.dim)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30).padding(.top, 14)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Tomorrow's destination", black: true)
        .onDisappear { Task { await dest.push() } }
    }

    private func field(_ i: Int) -> some View {
        HStack {
            Text("Name").font(.app(size: 15, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            TextField("Name", text: Binding(get: { dest.presets[i].name }, set: { dest.presets[i].name = String($0.prefix(Destinations.maxName)) }))
                .focused($focus, equals: i)
                .multilineTextAlignment(.trailing)
                .font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                .submitLabel(.done)
                .onSubmit { dest.setName(i, dest.presets[i].name) }
                .frame(width: 140)
        }
        .padding(.horizontal, 20).frame(height: 50)
        .onChange(of: focus) { _, new in if new != i { dest.setName(i, dest.presets[i].name) } }
    }

    private func stepper(_ i: Int) -> some View {
        HStack {
            Text("Charge limit").font(.app(size: 15, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            HStack(spacing: 14) {
                Button { dest.setLimit(i, dest.presets[i].limit - 1) } label: { Image(systemName: "minus.circle").font(.system(size: 22)) }
                Text("\(Int(dest.presets[i].limit))%").font(.app(size: 17, weight: .medium)).frame(width: 52)
                Button { dest.setLimit(i, dest.presets[i].limit + 1) } label: { Image(systemName: "plus.circle").font(.system(size: 22)) }
            }
            .buttonStyle(.plain).foregroundStyle(.white)
        }
        .padding(.horizontal, 20).frame(height: 50)
    }
}
