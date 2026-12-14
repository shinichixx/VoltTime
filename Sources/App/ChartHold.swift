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
        VStack(alignment: .leading, spacing: 7) {
            Text(summary).font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel)
            HStack(alignment: .bottom, spacing: 14) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    VStack(spacing: 4) {
                        Group {
                            switch it.icon {
                            case .sf(let n): Image(systemName: n).font(.system(size: 13, weight: .medium)).foregroundStyle(it.color)
                            case .house: FlowGlyph(kind: .home, color: it.color, height: 14, maxWidth: 18)
                            }
                        }
                        .frame(height: 15)
                        Text(it.text).font(.app(size: 12.5, weight: .semibold).monospacedDigit()).foregroundStyle(.white).fixedSize()
                    }
                    .frame(minWidth: 28)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(white: 0.21)))
    }
}
