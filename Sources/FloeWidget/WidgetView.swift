import FloeWidgetCore
import SwiftUI

extension Status {
    var color: Color {
        switch self {
        case .blocked: return .orange
        case .done: return .green
        // Lighter than .blue, which sinks into a mid-toned wallpaper.
        case .working: return Color(red: 0.4, green: 0.75, blue: 1)
        case .idle: return .quiet
        }
    }
}

struct WidgetView: View {
    static let width: CGFloat = 280
    private static let rowsBeforeScrolling = 10

    @ObservedObject var store: AgentStore
    let open: (Agent) -> Void
    let resized: (CGSize) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if let problem = store.problem {
                note(problem)
            } else if store.agents.isEmpty {
                note("No agents running")
            } else if store.agents.count > Self.rowsBeforeScrolling {
                ScrollView { rows }.frame(height: 440)
            } else {
                rows
            }
        }
        .padding(.vertical, 12)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(Frosted())
        .background(GeometryReader { g in
            Color.clear.onChange(of: g.size, initial: true) { _, size in resized(size) }
        })
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("floe").fontWeight(.semibold)
            Spacer()
            ForEach([Status.blocked, .done, .working], id: \.self) { status in
                let n = store.agents.filter { $0.status == status }.count
                if n > 0 {
                    Text("\(status.mark) \(n)")
                        .foregroundStyle(status.color)
                        .monospacedDigit()
                        .accessibilityLabel("\(n) \(status.rawValue)")
                }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 14)
    }

    private var rows: some View {
        TimelineView(.periodic(from: .now, by: 15)) { timeline in
            VStack(spacing: 0) {
                ForEach(store.agents) { agent in
                    Button { open(agent) } label: { AgentRow(agent: agent, now: timeline.date) }
                        .buttonStyle(RowStyle())
                        .help("Go to \(agent.target)")
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Color.quiet)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.bottom, 2)
    }
}

/// The frosted background used before macOS 26, which has Liquid Glass.
private struct Frosted: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content
        } else {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.12)))
        }
    }
}

extension Color {
    /// Brighter than .secondary, which is hard to read over a wallpaper.
    static let quiet = Color.primary.opacity(0.75)
}

private struct AgentRow: View {
    let agent: Agent
    let now: Date

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            mark
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(agent.status.color)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(agent.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(agent.status == .idle ? Color.quiet : .primary)
                    Spacer(minLength: 8)
                    Text(detail)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(agent.status.color)
                        .layoutPriority(1)
                }
                Text(agent.session)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.quiet)
                if !agent.message.isEmpty {
                    Text(agent.message)
                        .font(.system(size: 11))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.top, 2)
                }
            }
            .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private var mark: Text {
        // The bullet is too faint beside the other marks.
        agent.status == .working
            ? Text("●").font(.system(size: 9)).baselineOffset(1.5)
            : Text(agent.status.mark)
    }

    private var detail: String {
        guard let since = agent.since else { return agent.status.rawValue }
        return "\(agent.status.rawValue) · \(age(since: since, now: now))"
    }
}

private struct RowStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                .primary.opacity(configuration.isPressed ? 0.14 : hovering ? 0.07 : 0),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .onHover { hovering = $0 }
    }
}
