import SwiftUI

/// Previous / next period with iOS paging: the page follows the finger, snaps, and bounces at both ends.
struct PeriodPager<Page: View>: View {
    let period: ImpactPeriod
    var stored = ""
    let firstDay: Date?
    @Binding var offset: Int
    /// A graph is being read: the finger moves the line, not the page.
    var held = false
    @ViewBuilder let page: (Int, PeriodRange) -> Page

    /// The offset of the first recorded period (0 = nothing earlier to swipe to).
    private var oldest: Int {
        guard let c = period.component, let firstDay else { return 0 }
        let cal = Calendar.current
        guard let a = cal.dateInterval(of: c, for: firstDay)?.start,
              let b = cal.dateInterval(of: c, for: Date())?.start else { return 0 }
        return -max(cal.dateComponents([c], from: a, to: b).value(for: c) ?? 0, 0)
    }

    var body: some View {
        let first = period.steps ? min(offset, oldest) : offset
        let last = period.steps ? 0 : offset
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(Array(first...last), id: \.self) { o in
                        page(o, PeriodRange.make(period, offset: o, firstDay: firstDay, stored: stored))
                            .containerRelativeFrame(.horizontal)
                            .id(o)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: Binding(get: { offset }, set: { if let v = $0, v != offset { offset = v } }))
            .defaultScrollAnchor(.trailing)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.always, axes: .horizontal)
            .scrollDisabled(held)
            .onAppear { proxy.scrollTo(offset, anchor: .center) }
        }
        .id("\(period.rawValue)|\(stored)|\(first)")
    }
}
