import SwiftUI

/// Scrolls the rows once they are too tall, and until then is as tall as they
/// are. The last ones fade out while there are more below.
struct RowsScroller<Rows: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let rows: Rows

    @State private var height: CGFloat = 0
    @State private var hasMore = false

    var body: some View {
        ScrollView {
            rows.background(GeometryReader { g in
                let below = g.frame(in: .named("rows")).maxY - height
                Color.clear.onChange(of: below > 1, initial: true) { _, now in hasMore = now }
            })
        }
        .coordinateSpace(.named("rows"))
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { g in
            Color.clear.onChange(of: g.size.height, initial: true) { _, now in height = now }
        })
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: hasMore ? 28 : 0)
            }
        }
    }
}
