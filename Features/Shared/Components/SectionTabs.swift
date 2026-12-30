import SwiftUI

/// Záložky requestu a odpovědi: název a za ním počet položek v podbarveném štítku, nebo tečka u vyplněného obsahu.
struct SectionTabs<Section: Hashable>: View {
    struct Item {
        let section: Section
        let title: String
        /// Nulový počet se neukazuje.
        var number = 0
        var filled = false
    }

    let items: [Item]
    let current: Section
    let select: (Section) -> Void
    @Environment(\.appFonts) private var fonts

    var body: some View {
        HStack(spacing: Metrics.xxs) {
            ForEach(items, id: \.section) { item in
                Button {
                    select(item.section)
                } label: {
                    label(item)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item.section == current ? .isSelected : [])
            }
        }
    }

    private func label(_ item: Item) -> some View {
        HStack(spacing: Metrics.sm) {
            Text(item.title).lineLimit(1)
            if item.number > 0 {
                Text(String(item.number))
                    .font(fonts.small.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, Metrics.sm).padding(.vertical, Metrics.xxs / 2)
                    .background(Color.accentColor.opacity(0.22), in: .capsule)
            } else if item.filled {
                Circle().fill(Color.accentColor).frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, Metrics.md).padding(.vertical, Metrics.sm)
        .background(
            item.section == current ? Color.primary.opacity(0.1) : .clear, in: .rect(cornerRadius: Metrics.radius))
        .contentShape(.rect)
    }
}
