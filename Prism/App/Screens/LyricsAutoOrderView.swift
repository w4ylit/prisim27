import SwiftUI

/// The rows of Settings > Lyrics that set the order Auto asks its sources in.
struct AutoOrderList: View {
    @ObservedObject private var autoOrder = LyricsAutoOrder.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("When the provider is Auto, these are asked in turn. The first one with lyrics wins.")
                .font(Theme.body(13))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            ForEach(autoOrder.order.indices, id: \.self) { index in
                let provider = autoOrder.order[index]
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textTertiary)
                        .frame(width: 20, alignment: .leading)
                    Text(provider.title)
                        .font(Theme.title(15))
                        .foregroundColor(Theme.textPrimary)
                    Spacer(minLength: 0)
                    Button(action: { autoOrder.move(provider, by: -1) }) {
                        Image(systemName: "chevron.up")
                            .foregroundColor(Theme.textSecondary)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .disabled(index == 0)
                    Button(action: { autoOrder.move(provider, by: 1) }) {
                        Image(systemName: "chevron.down")
                            .foregroundColor(Theme.textSecondary)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .disabled(index == autoOrder.order.count - 1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }
}
