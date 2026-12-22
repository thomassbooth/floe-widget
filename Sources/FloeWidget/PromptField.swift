import FloeWidgetCore
import SwiftUI

/// Types a prompt into an agent.
struct PromptField: View {
    let agent: Agent
    let floe: Floe
    @Binding var draft: String

    var body: some View { EmptyView() }
}
