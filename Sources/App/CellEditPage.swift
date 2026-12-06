import SwiftUI

/// Battery › Cell Balance › Edit: a reading typed in by hand (imbalance and SoC, with date and time).
struct CellEditPage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var gap = ""
    @State private var soc = ""
    @State private var problem: String?
    @FocusState private var focus: Int?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { dismiss() }
                    .font(.app(size: 15)).foregroundStyle(TyreRanges.blue).buttonStyle(.plain)
                Spacer()
                Text("Cell Balance").font(.app(size: 17, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Text("Cancel").font(.app(size: 15)).opacity(0)
            }
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    caption("IMBALANCE").padding(.top, 16).padding(.bottom, 9)
                    field($gap, unit: "mV", id: 0)
                    caption("STATE OF CHARGE").padding(.top, 20).padding(.bottom, 9)
                    field($soc, unit: "%", id: 1)
                    caption("DATE AND TIME").padding(.top, 20)
                    DatePicker("Date and time", selection: $date, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "en_GB"))
                        .colorScheme(.dark)
                        .frame(maxWidth: .infinity)
                    if let p = problem {
                        Text(p).font(.app(size: 12)).foregroundStyle(CarColors.red).padding(.top, 10)
                    }
                    Text("Saved as a parked reading marked Manual. A reading from the Commander on the same day replaces it.")
                        .font(.app(size: 12)).foregroundStyle(TeslaDark.rowLabel).padding(.top, 14)
                }
                .padding(.horizontal, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            Button(action: save) {
                Text("Save").font(.app(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(TyreRanges.blue, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
        }
        .background(TSurface.page.ignoresSafeArea())
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .onAppear {
            guard gap.isEmpty, soc.isEmpty else { return }
            if let r = BatteryHistory.shared.latestParked {
                gap = String(Int(r.mv.rounded()))
                soc = r.soc.map { String(Int($0.rounded())) } ?? ""
            }
        }
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(TeslaDark.rowLabel)
    }

    private func field(_ text: Binding<String>, unit: String, id: Int) -> some View {
        HStack {
            TextField("", text: text).keyboardType(.decimalPad).focused($focus, equals: id)
                .font(.app(size: 15, weight: .medium)).foregroundStyle(.white)
                .accessibilityLabel(unit)
            Text(unit).font(.app(size: 15)).foregroundStyle(TeslaDark.rowLabel)
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 8).fill(TSurface.field))
        .contentShape(Rectangle())
        .onTapGesture { focus = id }
    }

    private func number(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    private func save() {
        guard let mv = number(gap), mv >= 0, mv <= 1000 else { problem = "Enter the imbalance in mV."; return }
        guard let s = number(soc), s >= 0, s <= 100 else { problem = "Enter the SoC between 0 and 100."; return }
        BatteryHistory.shared.addManual(mv: mv, soc: s, date: date)
        focus = nil
        dismiss()
    }
}
