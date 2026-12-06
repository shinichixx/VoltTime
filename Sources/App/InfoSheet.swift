import SwiftUI

/// Every (i) explanation in Teslar: a bottom sheet that slides up (medium height, drag up for full),
/// the same as "How tonight's charge works".
struct InfoSheet: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.app(size: 17, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color(white: 0.24)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 14)
            ScrollView {
                Text(text)
                    .font(.app(size: 15)).foregroundStyle(TeslaDark.rowLabel)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .presentationBackground(Color(red: 0.133, green: 0.137, blue: 0.149))
        .preferredColorScheme(.dark)
    }
}

extension View {
    func infoSheet(_ isPresented: Binding<Bool>, title: String, text: String) -> some View {
        sheet(isPresented: isPresented) {
            InfoSheet(title: title, text: text)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}
