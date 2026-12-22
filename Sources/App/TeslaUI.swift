import SwiftUI

// Tesla-app style building blocks: pure black page, small captions, rows with a thin icon column,
// slim grey segmented switches, big light numbers. Used by Settings, Charge details and Simulation.

enum TSurface {
    static let page = Color(red: 22 / 255, green: 23 / 255, blue: 24 / 255)   // #161718, Tesla app
    static let field = Color(white: 0.15)      // #26272a
    static let selected = Color(white: 0.245)  // #3d3e41
    static let line = Color(white: 0.185)      // #2e2f31
    static let icon = Color(white: 0.78)       // #c7c7cc
    static let green = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)  // #30d158
}

/// Small grey caption above a group of rows.
struct TCaption: View {
    let text: String
    var trailing: String = ""
    var info: (() -> Void)? = nil   // shows an (i) after the trailing text

    var body: some View {
        HStack {
            Text(text.uppercased()).kerning(0.8)
            Spacer()
            if !trailing.isEmpty { Text(trailing) }
            if let info {
                Button(action: info) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)     // comfortable tap target…
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -9)                   // …without making the caption row taller
                .padding(.trailing, -7)
                .accessibilityLabel("How it works")
            }
        }
        .font(.app(size: 11, weight: .medium))
        .foregroundStyle(TeslaDark.rowLabel)
        .padding(.horizontal, 20)
        .padding(.top, 26)
        .padding(.bottom, 6)
    }
}

/// One list row: fixed icon column, title (+ subtitle), trailing view, optional content underneath.
/// Thin line above the text (starts at the text, not under the icon); `last` adds the closing line.
struct TRow<Trailing: View, Below: View>: View {
    let title: String
    let icon: String?
    let subtitle: String?
    let dot: Color?
    let badge: AnyView?
    let last: Bool
    let trailing: Trailing
    let below: Below
    var iconView: AnyView? = nil

    init(_ title: String, icon: String? = nil, iconView: AnyView? = nil, subtitle: String? = nil, dot: Color? = nil, badge: AnyView? = nil,
         last: Bool = false, @ViewBuilder trailing: () -> Trailing, @ViewBuilder below: () -> Below) {
        self.iconView = iconView
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.dot = dot
        self.badge = badge
        self.last = last
        self.trailing = trailing()
        self.below = below()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                if let iconView {
                    iconView
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(TSurface.icon)
                }
            }
            .frame(width: 24)

            VStack(spacing: 0) {
                Rectangle().fill(TSurface.line).frame(height: 0.5)
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 7) {
                                Text(title).font(.app(size: 15)).foregroundStyle(.white).lineLimit(1)
                                if let badge { badge }
                            }
                            if let subtitle {
                                HStack(spacing: 5) {
                                    if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                                    Text(subtitle).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        trailing.fixedSize()
                    }
                    below
                }
                .padding(.vertical, 12)
                if last { Rectangle().fill(TSurface.line).frame(height: 0.5) }
            }
        }
        .padding(.horizontal, 20)
        .contentShape(Rectangle())
    }
}

extension TRow where Below == EmptyView {
    init(_ title: String, icon: String? = nil, iconView: AnyView? = nil, subtitle: String? = nil, dot: Color? = nil, badge: AnyView? = nil,
         last: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.init(title, icon: icon, iconView: iconView, subtitle: subtitle, dot: dot, badge: badge, last: last, trailing: trailing, below: { EmptyView() })
    }
}

/// Row that opens another page.
struct TNavRow: View {
    let title: String
    let icon: String
    var subtitle: String? = nil
    var dot: Color? = nil
    var last = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TRow(title, icon: icon, subtitle: subtitle, dot: dot, last: last) {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(TeslaDark.dim)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Three big light numbers side by side, separated by hairlines.
struct TStat {
    let value: String
    var unit: String = ""
    let caption: String
    var color: Color = .white
}

struct TStats: View {
    let items: [TStat]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                if i > 0 { Rectangle().fill(TSurface.line).frame(width: 0.5, height: 36) }
                VStack(spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(items[i].value).font(.app(size: 25, weight: .light)).foregroundStyle(items[i].color)
                        if !items[i].unit.isEmpty {
                            Text(items[i].unit).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    Text(items[i].caption).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 20)
    }
}

/// Slim grey segmented switch, selected segment lighter.
struct TSegment: View {
    let items: [String]
    var subs: [String]? = nil
    let selected: Int?
    var disabled = false
    let pick: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let on = i == selected
                Button { pick(i) } label: {
                    VStack(spacing: 1) {
                        Text(items[i]).font(.app(size: 13, weight: .medium))
                        if let subs, subs.indices.contains(i) {
                            Text(subs[i]).font(.app(size: 10.5))
                                .foregroundStyle(on ? TeslaDark.labelGrey : TeslaDark.dim)
                        }
                    }
                    .foregroundStyle(on ? Color.white : TeslaDark.rowLabel)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, subs == nil ? 6 : 7)
                    .background(RoundedRectangle(cornerRadius: 7).fill(on ? TSurface.selected : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9).fill(TSurface.field))
        .disabled(disabled)
        .opacity(disabled ? 0.6 : 1)
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

/// Compact − / + pill. A tap moves one step; press and hold repeats, slowly at first, then faster.
struct TStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    @State private var repeater: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 0) {
            button("minus", -step, enabled: value > range.lowerBound)
            Rectangle().fill(TSurface.selected).frame(width: 0.5, height: 18)
            button("plus", step, enabled: value < range.upperBound)
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(TSurface.field))
        .onDisappear { repeater?.cancel() }
    }

    private func bump(_ d: Int) {
        value = min(max(value + d, range.lowerBound), range.upperBound)
    }

    private func button(_ symbol: String, _ d: Int, enabled: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            .foregroundStyle(enabled ? Color.white : TeslaDark.dim)
            .frame(width: 38, height: 30)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 60, maximumDistance: 40, perform: {}, onPressingChanged: { pressing in
                repeater?.cancel()
                guard pressing else { repeater = nil; return }
                bump(d)
                repeater = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    var n = 0
                    while !Task.isCancelled {
                        bump(d)
                        n += 1
                        try? await Task.sleep(for: .milliseconds(n < 8 ? 140 : 60))
                    }
                }
            })
    }
}

/// Number field in a grey pill, unit after it.
struct TNumberField: View {
    @Binding var text: String
    let unit: String
    var focus: FocusState<String?>.Binding
    let key: String

    var body: some View {
        HStack(spacing: 5) {
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.app(size: 15))
                .foregroundStyle(.white)
                .frame(width: 58)
                .focused(focus, equals: key)
            Text(unit).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(TSurface.field))
    }
}

struct TValueField: View {
    @Binding var value: Double
    let unit: String
    var focus: FocusState<String?>.Binding
    let key: String
    var width: CGFloat = 64

    var body: some View {
        HStack(spacing: 5) {
            if unit == "RM" { Text(unit).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel) }
            TextField("0", value: $value, format: .number.locale(Num.en).grouping(.automatic).precision(.fractionLength(0...4)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.app(size: 15))
                .foregroundStyle(.white)
                .frame(width: width)
                .focused(focus, equals: key)
            if unit != "RM" { Text(unit).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(TSurface.field))
    }
}

/// Value with a small grey unit, for trailing positions.
struct TValue: View {
    let value: String
    var unit: String = ""
    var color: Color = .white
    var size: CGFloat = 15

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.app(size: size, weight: size > 17 ? .light : .regular)).foregroundStyle(color)
            if !unit.isEmpty { Text(unit).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel) }
        }
        .lineLimit(1)
    }
}

/// Grey footnote under a group, aligned with the row text.
struct TFootnote: View {
    let text: String
    var color: Color = TeslaDark.dim

    var body: some View {
        Text(text)
            .font(.app(size: 11))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 58)
            .padding(.trailing, 20)
            .padding(.top, 8)
    }
}

/// Tesla-style battery: green = now, stripes = what this charge adds, white marker = limit.
struct TBatteryBar: View {
    let now: Double
    let limit: Double
    /// When set, dragging along the bar sets the limit (like Tesla's charge-limit slider).
    var range: ClosedRange<Double> = 1...100
    var onDrag: ((Double) -> Void)? = nil
    @State private var armed = false

    private struct Stripes: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            var x = -r.height
            while x < r.width {
                p.move(to: CGPoint(x: x, y: r.height))
                p.addLine(to: CGPoint(x: x + r.height, y: 0))
                x += 6
            }
            return p
        }
    }

    var body: some View {
        GeometryReader { g in
            let inner = max(1, g.size.width - 6)
            let n = min(1, max(0, now / 100))
            let l = min(1, max(0, limit / 100))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color(white: 0.30), lineWidth: 1.5)
                HStack(spacing: 0) {
                    Rectangle().fill(TSurface.green).frame(width: inner * n)
                    ZStack {
                        TSurface.green.opacity(0.12)
                        Stripes().stroke(TSurface.green.opacity(0.5), lineWidth: 1.6)
                    }
                    .frame(width: inner * max(0, l - n))
                    .clipped()
                    Spacer(minLength: 0)
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .padding(3)
                Capsule().fill(.white)
                    .frame(width: 2.5, height: g.size.height + 8)
                    .offset(x: 3 + inner * l - 1.25)
            }
            .overlay(alignment: .trailing) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color(white: 0.30))
                    .frame(width: 3.5, height: 11)
                    .offset(x: 5)
            }
            .coordinateSpace(name: "tbar")
            // Only the white handle takes the touch: press and hold it half a second, then drag. Everywhere else
            // on the bar the touch falls through, so a sideways swipe over the bar still changes the page.
            .overlay(alignment: .leading) {
                if onDrag != nil {
                    Color.clear
                        .frame(width: 40, height: g.size.height + 8)
                        .contentShape(Rectangle())
                        .offset(x: 3 + inner * l - 20)
                        .gesture(
                            LongPressGesture(minimumDuration: 0.5)
                                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("tbar")))
                                .onChanged { v in
                                    guard let onDrag, case .second(true, let drag) = v else { return }
                                    if !armed { armed = true; UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                                    if let drag {
                                        let pct = ((drag.location.x - 3) / inner * 100).rounded()
                                        onDrag(min(max(pct, range.lowerBound), range.upperBound))
                                    }
                                }
                                .onEnded { _ in armed = false }
                        )
                }
            }
            .scaleEffect(y: armed ? 1.08 : 1)
        }
        .frame(height: 30)
        .padding(.trailing, 6)
        .animation(onDrag == nil ? .easeOut(duration: 0.3) : nil, value: limit)
    }
}

/// Swipe a row left to show a red Delete button: an iOS sideways scroll that snaps open or shut and bounces.
struct SwipeToDelete: ViewModifier {
    let enabled: Bool
    let onDelete: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    content.containerRelativeFrame(.horizontal)
                    Button(action: onDelete) {
                        Text("Delete").font(.app(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: SwipeSnap.width)
                            .frame(maxHeight: .infinity)
                            .background(Theme.rouge)
                    }
                    .buttonStyle(.plain)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(SwipeSnap())
            .scrollBounceBehavior(.always, axes: .horizontal)
        } else {
            content
        }
    }
}

private struct SwipeSnap: ScrollTargetBehavior {
    static let width: CGFloat = 86

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let x = target.rect.origin.x
        if x > 0 && x < Self.width { target.rect.origin.x = x > Self.width / 2 ? Self.width : 0 }
    }
}

/// "1:13 PM" → ("1:13", "PM"); 24-hour clocks give no suffix.
func splitClock(_ s: String) -> (time: String, suffix: String) {
    let parts = s.split(whereSeparator: { $0.isWhitespace })
    if parts.count >= 2, let last = parts.last, last.allSatisfy({ $0.isLetter || $0 == "." }) {
        return (parts.dropLast().joined(separator: " "), String(last))
    }
    return (s, "")
}
