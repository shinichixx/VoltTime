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

/// Main Menu › My Products › Ultra Rouge › Charge Destinations.
struct DestinationsPage: View {
    @ObservedObject private var dest = Destinations.shared
    @ObservedObject var home: HomeModel
    @FocusState private var focus: Int?

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("Pick where you're going tomorrow. Each sets the charge limit.")
                    .font(.app(size: 13)).foregroundStyle(TeslaDark.dim)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30).padding(.top, 2).padding(.bottom, 4)
                ForEach(0..<2, id: \.self) { i in card(i) }
                HStack {
                    Text("OTHERS").font(.app(size: 11, weight: .medium)).kerning(0.8).foregroundStyle(TeslaDark.rowLabel)
                    Spacer()
                    Text("Choose with the slider").font(.app(size: 13)).foregroundStyle(TeslaDark.dim)
                }
                .padding(16)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16)
                Text("Names up to \(Destinations.maxName) letters. Shown on Vehicle Charging, the plug-in question and the phone notification.")
                    .font(.app(size: 11)).foregroundStyle(TeslaDark.dim)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30).padding(.top, 4)
            }
            .padding(.top, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .teslaPage("Charge Destinations", black: true)
        .onDisappear { Task { await dest.push() } }
    }

    private func card(_ i: Int) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("DESTINATION \(i + 1)").font(.app(size: 11, weight: .medium)).kerning(0.8).foregroundStyle(TeslaDark.rowLabel)
                Spacer()
                HStack(spacing: 6) {
                    TextField("Name", text: Binding(get: { dest.presets[i].name },
                                                    set: { dest.presets[i].name = String($0.prefix(Destinations.maxName)) }))
                        .focused($focus, equals: i)
                        .multilineTextAlignment(.trailing)
                        .font(.app(size: 16, weight: .medium)).foregroundStyle(.white)
                        .submitLabel(.done)
                        .onSubmit { dest.setName(i, dest.presets[i].name) }
                        .fixedSize()
                    Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(TeslaDark.dim)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.white.opacity(0.1), in: Capsule())
                .onChange(of: focus) { _, new in if new != i { dest.setName(i, dest.presets[i].name) } }
            }
            HStack(alignment: .firstTextBaseline) {
                (Text("\(Int(dest.presets[i].limit))").font(.app(size: 40, weight: .light))
                 + Text("%").font(.app(size: 20)).foregroundColor(Color(white: 0.55)))
                    .foregroundStyle(.white)
                Spacer()
                HStack(spacing: 12) {
                    stepButton("minus") { dest.setLimit(i, dest.presets[i].limit - 1) }
                    stepButton("plus") { dest.setLimit(i, dest.presets[i].limit + 1) }
                }
            }
            .padding(.top, 14)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(Color(red: 0.18, green: 0.83, blue: 0.36))
                        .frame(width: g.size.width * dest.presets[i].limit / 100)
                }
            }
            .frame(height: 10).padding(.top, 14)
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
    }

    private func stepButton(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
    }
}
