import FloeWidgetCore
import SwiftUI

/// Names the project of the rows below it.
struct GroupHeading: View {
    let title: String
    let path: String?
    let isFirst: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.quiet)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, isFirst ? 2 : 10)
            .padding(.bottom, 2)
            .help(path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "")
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Says when the pointer comes over the view, and when it has left it or
    /// not moved for a while. A pointer left lying there does not count.
    func whilePointing(_ changed: @escaping (Bool) -> Void) -> some View {
        modifier(WhilePointing(changed: changed))
    }
}

private struct WhilePointing: ViewModifier {
    let changed: (Bool) -> Void

    @State private var isPointing = false
    @State private var moves = 0

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    moves += 1
                    set(true)
                case .ended:
                    set(false)
                }
            }
            .task(id: moves) {
                guard isPointing, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
                set(false)
            }
    }

    private func set(_ now: Bool) {
        guard now != isPointing else { return }
        isPointing = now
        changed(now)
    }
}
