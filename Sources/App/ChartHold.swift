import SwiftUI

// Build 307: tap and hold on the Charge Curve or the Home Load graph reads BOTH graphs at the same moment:
// one shared time, a vertical line and a Solar-style box on each.

final class ChartHold: ObservableObject {
    @Published var time: Date?
}

/// The Solar graph's box (Energy day view): a summary line, then each reading as icon over value.
struct ChartReadingBox: View {
    enum Icon { case sf(String), house }
    struct Item { let icon: Icon; let color: Color; let text: String }
    let summary: String
    let items: [Item]

    var body: some View {
        // Build 308: one compact pill: time, then each reading as a small icon beside its value.
        HStack(spacing: 10) {
            Text(summary).font(.app(size: 12.5).monospacedDigit()).foregroundStyle(TeslaDark.rowLabel)
            Capsule().fill(Color.white.opacity(0.18)).frame(width: 1, height: 14)
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                HStack(spacing: 4) {
                    switch it.icon {
                    case .sf(let n): Image(systemName: n).font(.system(size: 12, weight: .medium)).foregroundStyle(it.color)
                    case .house: FlowGlyph(kind: .home, color: it.color, height: 12, maxWidth: 16)
                    }
                    Text(it.text).font(.app(size: 12.5, weight: .semibold).monospacedDigit()).foregroundStyle(.white).fixedSize()
                }
            }
        }
        .fixedSize()
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color(white: 0.21)))
    }
}
