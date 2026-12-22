import FloeWidgetCore
import SwiftUI

/// Starts an agent in a folder, or in a worktree of a branch.
struct StartForm: View {
    let floe: Floe
    let agents: [Agent]
    let close: () -> Void

    var body: some View { EmptyView() }
}
