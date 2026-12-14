import SwiftUI
import Charts

// Build 297: "Home Load" on a home charge session: the whole home's grid amps (sensor.grid_current) and the cable
// temperature (main DB to Wall Connector) during the session, against the 63 A main fuse.

struct HomeLoadPoint: Equatable {
    let t: Date
    let amps: Double?
    let cable: Double?
}

struct HomeLoadData: Equatable {
    let id: String
    let a: Date
    let b: Date
    let top: Double        // amps axis top
    let lo: Double         // cable temperature range drawn over the same height
    let hi: Double
    let points: [HomeLoadPoint]
    let peakAt: Date?
    let peakA: Double?
    let cableSmooth: [(Date, Double)]   // the cable's whole-degree steps as a smooth ramp (drawing only)

    var showFuse: Bool { top >= GridLimit.mainDB }
    var showCableLimit: Bool { hi >= Self.cableLimit }
    static let cableLimit = 70.0
    static let cableWarn = 60.0
    static func color(_ c: Double) -> Color { c > cableLimit ? GridLimit.red : c > cableWarn ? GridLimit.orange : .white }

    /// A curve passes through the "63 A fuse limit" label (under the fuse line, right quarter of the time axis).
    var fuseLabelHit: Bool {
        let from = a.addingTimeInterval(b.timeIntervalSince(a) * 0.72)
        guard showFuse else { return false }
        let band = 63 - top / 15              // the label is about 1/15 of the height
        return points.contains { p in
            guard p.t >= from else { return false }
            if let x = p.amps, x >= band && x <= 63 + 1 { return true }
            if let c = p.cable {
                let y = (c - lo) / max(hi - lo, 1) * top
                return y >= band && y <= 63 + 1
            }
            return false
        }
    }

    /// The sensor reports whole degrees: one point in the middle of each level (plus the first and last reading),
    /// drawn with a smooth curve. Same method as the Charge Curve's battery temperature.
    private static func ramp(_ v: [(Date, Double)]) -> [(Date, Double)] {
        guard v.count > 2 else { return v }
        var out = [v[0]]
        var i = 0
        while i < v.count {
            var j = i
            while j + 1 < v.count && v[j + 1].1 == v[i].1 { j += 1 }
            if i > 0 && j < v.count - 1 {
                out.append((v[i].0.addingTimeInterval(v[j].0.timeIntervalSince(v[i].0) / 2), v[i].1))
            }
            i = j + 1
        }
        out.append(v[v.count - 1])
        return out
    }

    static func == (l: HomeLoadData, r: HomeLoadData) -> Bool { l.id == r.id }

    init?(_ s: ChargeSession) {
        guard let t = s.homeT, t.count >= 2 else { return nil }
        let amps = s.homeA ?? [], cable = s.cableC ?? []
        points = t.indices.map { i in
            HomeLoadPoint(t: Date(timeIntervalSince1970: s.start + Double(t[i])),
                          amps: i < amps.count && amps[i] > -9000 ? max(Double(amps[i]) / 10, 0) : nil,
                          cable: i < cable.count && cable[i] > -9000 ? Double(cable[i]) / 10 : nil)
        }
        let top = points.compactMap(\.amps).max() ?? 0
        let peak = points.filter { $0.amps != nil }.max { ($0.amps ?? 0) < ($1.amps ?? 0) }
        peakA = peak?.amps; peakAt = peak?.t
        // Flexible scales: each curve's peak sits at 3/4 of the height or higher (build 305: the top is the peak / 0.75
        // rounded DOWN to a whole number, never below peak + 1). A limit line is drawn only when it is inside the scale
        // (fuse from a ~47 A peak, cable limit from a ~60 °C peak).
        self.top = max(6, (top / 0.75).rounded(.down), top.rounded(.up) + 1)
        let c = points.compactMap(\.cable)
        let cmin = c.min() ?? 30, cmax = c.max() ?? 40
        lo = ((cmin - 2) / 5).rounded(.down) * 5
        hi = lo + max(10, ((cmax - lo) / 0.75).rounded(.down), (cmax - lo).rounded(.up) + 1)
        a = points[0].t; b = points[points.count - 1].t
        cableSmooth = Self.ramp(points.compactMap { p in p.cable.map { (p.t, $0) } })
        id = "\(s.start)|\(t.count)|\(top)"
    }
}

struct HomeLoadChart: View, Equatable {
    let data: HomeLoadData
    @ObservedObject var shared: ChartHold
    private var hold: HomeLoadPoint? {
        guard let t = shared.time, t >= data.a, t <= data.b else { return nil }
        return data.points.min { abs($0.t.timeIntervalSince(t)) < abs($1.t.timeIntervalSince(t)) }
    }

    private static let cableColor = EnergyColor.vehicle   // red, as Car on Energy
    private static let gridColor = EnergyColor.home       // blue, as Home on Energy
    private static let gridLine = Color(white: 0.17)
    private static let limitLine = Color(white: 0.55)   // limits in neutral grey: the curves keep the colours
    private static let limitText = Color(white: 0.7)
    static func == (l: HomeLoadChart, r: HomeLoadChart) -> Bool { l.data == r.data }

    private func y(_ a: Double) -> Double { a / data.top * 100 }
    private func yt(_ c: Double) -> Double { (c - data.lo) / max(data.hi - data.lo, 1) * 100 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            legend.frame(height: 26, alignment: .bottom).padding(.horizontal, 24)
            chart.frame(height: 210)
        }
    }

    @ViewBuilder private var legend: some View {
        if hold != nil {
            Color.clear   // build 307: the Solar-style box takes this space while holding
        } else {
            HStack(spacing: 14) {
                HStack(spacing: 5) { Capsule().fill(Self.gridColor).frame(width: 11, height: 3); Text("Grid A") }
                HStack(spacing: 5) {
                    HStack(spacing: 2) { ForEach(0..<2, id: \.self) { _ in Capsule().fill(Self.cableColor).frame(width: 4, height: 3) } }
                    Text("Cable °C")
                }
            }
            .font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
        }
    }

    private var ticks: [Date] {
        let span = data.b.timeIntervalSince(data.a)
        return [0, 1, 2, 3].map { data.a.addingTimeInterval(span * Double($0) / 3) }
    }

    private var chart: some View {
        let amps = data.points.compactMap { p in p.amps.map { (p.t, $0) } }
        let cable = data.cableSmooth
        return Chart {
            ForEach(Array(amps.enumerated()), id: \.offset) { _, p in
                AreaMark(x: .value("Time", p.0), yStart: .value("Lo", 0), yEnd: .value("Grid", y(p.1)), series: .value("S", "grid"))
                    .foregroundStyle(LinearGradient(colors: [Self.gridColor.opacity(0.28), Self.gridColor.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.stepEnd)
                LineMark(x: .value("Time", p.0), y: .value("Grid", y(p.1)), series: .value("S", "grid"))
                    .foregroundStyle(Self.gridColor).lineStyle(StrokeStyle(lineWidth: 1.8)).interpolationMethod(.stepEnd)
            }
            ForEach(Array(cable.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Time", p.0), y: .value("Cable", yt(p.1)), series: .value("S", "cable"))
                    .foregroundStyle(Self.cableColor).lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    .interpolationMethod(.monotone)
            }
            if data.showFuse {
            RuleMark(y: .value("Fuse", y(GridLimit.mainDB))).foregroundStyle(Self.limitLine)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                .annotation(position: .bottom, alignment: .trailing, spacing: 2) {
                    // Under the line; glows when a curve runs through the label (right quarter of the graph).
                    Text("63 A fuse limit").font(.app(size: 10.5, weight: .bold))
                        .foregroundStyle(data.fuseLabelHit ? Color.white : Self.limitText)
                        .shadow(color: data.fuseLabelHit ? .white.opacity(0.95) : .clear, radius: 4)
                        .shadow(color: data.fuseLabelHit ? .white.opacity(0.6) : .clear, radius: 8)
                        .padding(.trailing, 8)
                }
            }
            if data.showCableLimit {
            RuleMark(y: .value("Limit", yt(HomeLoadData.cableLimit))).foregroundStyle(Self.limitLine)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                .annotation(position: .bottom, alignment: .leading, spacing: 2) {
                    Text("70 °C cable limit").font(.app(size: 10.5, weight: .bold)).foregroundStyle(Self.limitText).padding(.leading, 8)
                }
            }
            if let t = data.peakAt, let a = data.peakA, hold == nil {
                PointMark(x: .value("Peak", t), y: .value("Peak", y(a))).foregroundStyle(GridLimit.color(a) == .white ? Color.orange : GridLimit.color(a)).symbolSize(55)
            }
            if let n = hold {
                RuleMark(x: .value("Hold", n.t)).foregroundStyle(.white).lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, alignment: .center, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        ChartReadingBox(summary: SharedFormat.date("HH:mm", locale: "en_US_POSIX").string(from: n.t), items:
                            (n.amps.map { [ChartReadingBox.Item(icon: .house, color: Self.gridColor, text: "\(Int($0.rounded())) A")] } ?? []) +
                            (n.cable.map { [ChartReadingBox.Item(icon: .sf("thermometer.medium"), color: Self.cableColor, text: "\(Num.one($0)) °C")] } ?? []))
                    }
                if let a = n.amps { PointMark(x: .value("Hold", n.t), y: .value("Grid", y(a))).foregroundStyle(Self.gridColor).symbolSize(45) }
                if let c = n.cable { PointMark(x: .value("Hold", n.t), y: .value("Cable", yt(c))).foregroundStyle(Self.cableColor).symbolSize(45) }
            }
        }
        .chartLegend(.hidden)
        .chartYScale(domain: 0...100)
        .chartXScale(domain: data.a...max(data.b, data.a.addingTimeInterval(60)))
        .chartYAxis {
            AxisMarks(values: [0, 25, 50, 75, 100]) { _ in AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Self.gridLine) }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .foregroundStyle(v.index == 0 || v.index == 3 ? .clear : Color(white: 0.25))
                AxisValueLabel(anchor: v.index == 0 ? .topLeading : v.index == 3 ? .topTrailing : .top) {
                    Text(v.as(Date.self).map { SharedFormat.date("HH:mm", locale: "en_US_POSIX").string(from: $0) } ?? "")
                        .font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { g in
                let plot = proxy.plotFrame.map { g[$0] } ?? .zero
                ZStack(alignment: .topLeading) {
                    ForEach(data.showFuse && data.showCableLimit ? [0, 50] : [0, 50, 100], id: \.self) { v in
                        let amps = Int((Double(v) / 100 * data.top).rounded())
                        let temp = Int((data.lo + Double(v) / 100 * (data.hi - data.lo)).rounded())
                        Text("\(amps) A · \(temp) °C")
                            .font(.app(size: 11)).foregroundStyle(TeslaDark.rowLabel)
                            .chartLabelGlow()   // build 305: a glow in the page colour, like the Energy graph, so the figures stand out over the curves
                            .frame(width: 110, alignment: .trailing)
                            .position(x: plot.maxX - 61, y: plot.minY + (proxy.position(forY: Double(v)) ?? 0) - 9)
                    }
                    Rectangle().fill(Color.clear).contentShape(Rectangle())
                        .holdToRead { x in
                            guard let x, let d: Date = proxy.value(atX: x - plot.minX) else { shared.time = nil; return }
                            shared.time = data.points.min { abs($0.t.timeIntervalSince(d)) < abs($1.t.timeIntervalSince(d)) }?.t
                        }
                }
            }
        }
    }
}
