import FloeWidgetCore
import SwiftUI

/// Types a prompt into an agent.
struct PromptField: View {
    let agent: Agent
    let floe: Floe
    @Binding var draft: String

    @ObservedObject private var outbox = Outbox.shared
    @FocusState private var focused: Bool

    /// floe would refuse a prompt.
    private var held: Bool { agent.mayBeAsking }
    private var sending: Bool { outbox.sending.contains(agent.id) }
    private var canSend: Bool { !held && !sending && Floe.promptText(draft) != nil }

    private var reason: String {
        if agent.status == .quiet { return "It may be waiting for an answer, so prompt it in its window" }
        return agent.asked == nil ? "Answer its question in its window first" : "Answer its question first"
    }

    /// The field would wrap a long name rather than truncate it.
    private var placeholder: String {
        let name = agent.name
        return "Prompt " + (name.count > 24 ? name.prefix(23).trimmingCharacters(in: .whitespaces) + "…" : name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // A draft for an agent that takes none now stays in sight, to send later.
            if !held || !draft.isEmpty { field }
            if held {
                note(reason)
            } else if let failure = outbox.failures[agent.id] {
                note(failure)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: draft) { outbox.failures[agent.id] = nil }
        .onChange(of: held) { outbox.failures[agent.id] = nil }
        .onDisappear { outbox.failures[agent.id] = nil }
    }

    private var field: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(alignment: .bottom, spacing: 4) {
            TextField(placeholder, text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .lineLimit(1...4)
                .focused($focused)
                .accessibilityLabel("Prompt \(agent.name)")
                .onSubmit(send)
                // Option+Return adds a line by itself; Shift+Return would send.
                .onKeyPress(keys: [.return]) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                    return .handled
                }
                .disabled(held || sending)
                .padding(.vertical, 5)
            Button(action: send) {
                Group {
                    if sending {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.primary.opacity(canSend ? 0.9 : 0.3))
                    }
                }
                .frame(width: 20, height: 25)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help("Send")
            .accessibilityLabel(sending ? "Sending" : "Send")
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .background(.primary.opacity(0.08), in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(focused ? 0.35 : 0.12)))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.quiet)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
    }

    private func send() {
        guard canSend else { return }
        outbox.send($draft, to: agent, floe: floe) { focused = true }
    }
}

/// The prompts on their way. Closing a row destroys its field, so this
/// outlives it: opening the row again must not allow sending twice.
private final class Outbox: ObservableObject {
    static let shared = Outbox()

    @Published private(set) var sending: Set<Agent.ID> = []
    @Published var failures: [Agent.ID: String] = [:]

    func send(_ draft: Binding<String>, to agent: Agent, floe: Floe, done: @escaping () -> Void) {
        let sent = draft.wrappedValue
        guard let text = Floe.promptText(sent), sending.insert(agent.id).inserted else { return }
        failures[agent.id] = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try floe.prompt(agent, text) }
            DispatchQueue.main.async {
                self.sending.remove(agent.id)
                switch result {
                case .success:
                    if draft.wrappedValue == sent { draft.wrappedValue = "" }
                case .failure(let error):
                    let message = (error as? FloeError)?.message ?? ""
                    self.failures[agent.id] = message.isEmpty ? "Could not send the prompt" : message
                }
                // Disabling the field took the keyboard from it. Give it back
                // once SwiftUI has enabled it again.
                DispatchQueue.main.async(execute: done)
            }
        }
    }
}
