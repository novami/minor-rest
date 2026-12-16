import AppKit
import SwiftUI

/// Svislý split request / odpověď s tažitelným děličem; výška spodního panelu je `height`
/// (ukládá se do workspace – `VSplitView` uloženou výšku neuplatní). `collapsed` = spodní panel jen
/// jako úzký pruh `bottom` bez děliče k tažení.
struct ResponseSplit<Top: View, Bottom: View>: View {
    @Binding var height: CGFloat
    var minHeight: CGFloat = 120
    var collapsed = false
    @ViewBuilder var top: Top
    @ViewBuilder var bottom: Bottom
    @State private var dragStart: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let maxHeight = max(minHeight, geo.size.height - minHeight - Self.divider)
            let hdr = min(max(height, minHeight), maxHeight)
            VStack(spacing: 0) {
                top.frame(maxWidth: .infinity, maxHeight: .infinity)
                if collapsed {
                    Divider()
                    bottom.frame(maxWidth: .infinity)
                } else {
                    handle(height: hdr, maxHeight: maxHeight)
                    bottom.frame(maxWidth: .infinity).frame(height: hdr)
                }
            }
        }
    }

    private func handle(height hdr: CGFloat, maxHeight: CGFloat) -> some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
            .padding(.vertical, (Self.divider - 1) / 2)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { grp in
                        let start = dragStart ?? hdr
                        dragStart = start
                        height = min(max(start - grp.translation.height, minHeight), maxHeight).rounded()
                    }
                    .onEnded { _ in dragStart = nil })
    }

    static var divider: CGFloat { 5 }
}
