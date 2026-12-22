import FloeWidgetCore
import SwiftUI

/// The last lines on an agent's screen.
struct PeekView: View {
    let agent: Agent
    let floe: Floe

    private static let height: CGFloat = 160

    @State private var screen: String?
    @State private var problem: String?
    @State private var atBottom = true
    /// Whether to go to the bottom of the text that comes next.
    @State private var following = true
    // One call at a time, also when a change of status restarts the task
    // while a call is still running.
    @State private var queue = DispatchQueue(label: "peek", qos: .userInitiated)

    var body: some View {
        // Always the same height, so that the widget does not jump.
        content
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .background(.primary.opacity(0.07), in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.08)))
            .task(id: Change(target: agent.target, status: agent.status, since: agent.since)) { await follow() }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    @ViewBuilder private var content: some View {
        if let problem {
            note(problem)
        } else if let screen {
            if screen.isEmpty {
                note("Its screen is empty")
            } else {
                scroller(screen)
            }
        } else {
            note("Loading…")
        }
    }

    /// Starts at the newest text and stays there, unless scrolled up.
    /// defaultScrollAnchor would do, but it goes back to the bottom whenever
    /// the text changes height, wherever it was scrolled to.
    private func scroller(_ screen: String) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                Text(screen)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.9))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(GeometryReader { g in
                        let hidden = g.frame(in: .named("peek")).maxY - Self.height
                        Color.clear.onChange(of: hidden < 10, initial: true) { _, now in atBottom = now }
                    })
                    .id("text")
            }
            // With a mouse, macOS keeps scroll bars in view. One would narrow
            // the text once it is there, and leave it short of the bottom.
            .scrollIndicators(.never)
            .coordinateSpace(.named("peek"))
            .onAppear { reader.scrollTo("text", anchor: .bottom) }
            .onChange(of: screen) { if following { reader.scrollTo("text", anchor: .bottom) } }
            .accessibilityLabel("Screen of \(agent.name)")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.quiet)
            .multilineTextAlignment(.center)
            .padding(8)
    }

    private struct Change: Equatable {
        let target: String
        let status: Status
        let since: Date?
    }

    /// Reads the screen now and then every 2 seconds, until cancelled.
    @MainActor private func follow() async {
        var failed = false
        await refresh(&failed)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            // This goes on while the panel is hidden or covered, when there
            // is no one to read for.
            if !Task.isCancelled, Self.panelIsVisible { await refresh(&failed) }
        }
    }

    @MainActor private func refresh(_ failed: inout Bool) async {
        let result = await read()
        if Task.isCancelled { return }
        switch result {
        case .success(let text):
            failed = false
            if text != screen {
                // Now, as longer text moves the bottom away by itself.
                following = atBottom
                screen = text
            }
            if problem != nil { problem = nil }
        case .failure(let error):
            // One failure may be a passing one, so keep the old text then.
            if failed || screen == nil {
                let message = (error as? FloeError)?.message ?? ""
                let shown = message.isEmpty ? "Cannot read its screen" : message
                if shown != problem { problem = shown }
            }
            failed = true
        }
    }

    private func read() async -> Result<String, Error> {
        await withCheckedContinuation { done in
            queue.async { [floe, agent] in done.resume(returning: Result { try floe.screen(of: agent) }) }
        }
    }

    @MainActor private static var panelIsVisible: Bool {
        NSApp.windows.contains { $0 is WidgetPanel && $0.occlusionState.contains(.visible) }
    }
}
