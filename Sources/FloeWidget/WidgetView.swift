import FloeWidgetCore
import SwiftUI

extension Status {
    var color: Color {
        switch self {
        case .blocked: return .orange
        case .failed: return Color(red: 1, green: 0.45, blue: 0.4)
        case .done: return .green
        case .quiet: return .yellow
        // Lighter than .blue, which sinks into a mid-toned wallpaper.
        case .working: return Color(red: 0.4, green: 0.75, blue: 1)
        case .idle: return .quiet
        }
    }
}

struct WidgetView: View {
    static let width: CGFloat = 280
    /// How tall the rows get before they scroll, and what an opened row adds.
    private static let rowsHeight: CGFloat = 440
    private static let openedHeight: CGFloat = 300

    @ObservedObject var store: AgentStore
    let open: (Agent) -> Void
    let resized: (CGSize) -> Void

    @State private var expanded: Agent.ID?
    @State private var starting = false
    // Kept here so that a half-written prompt survives closing its row.
    @State private var drafts: [Agent.ID: String] = [:]
    /// The groups as they were when the pointer came over the rows, whose
    /// places they keep until it leaves or rests.
    @State private var places: [AgentGroup]?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if starting, let floe = store.floe {
                StartForm(floe: floe, agents: store.agents) { starting = false }
                    .padding(.horizontal, 14)
            }
            if let problem = store.problem {
                note(problem)
            } else if store.agents.isEmpty {
                note("No agents running")
            } else {
                // Also when there is nothing to scroll, as a prompt's field
                // would lose the keyboard if this came and went.
                RowsScroller(maxHeight: Self.rowsHeight + (hasOpened ? Self.openedHeight : 0)) {
                    rows.whilePointing { places = $0 ? store.groups : nil }
                }
            }
            if store.problem == nil, let floe = store.floe { MergedWorktrees(floe: floe, agents: store.agents) }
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
            ForEach(Status.counted, id: \.self) { status in
                let n = store.agents.filter { $0.status == status }.count
                if n > 0 {
                    Text("\(status.mark) \(n)")
                        .foregroundStyle(status.color)
                        .monospacedDigit()
                        .accessibilityLabel("\(n) \(status.rawValue)")
                }
            }
            if store.floe != nil {
                Button { starting.toggle() } label: {
                    Image(systemName: starting ? "xmark" : "plus")
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(starting ? "Cancel" : "Start an agent")
                .accessibilityLabel(starting ? "Cancel" : "Start an agent")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 14)
    }

    private var groups: [AgentGroup] {
        places.map { AgentGroup.keepingPlaces(of: $0, in: store.groups) } ?? store.groups
    }

    /// How many lines the agent's subagents have to keep to for now, if any.
    private func heldLines(of agent: Agent) -> Int? {
        places?.flatMap(\.agents).first { $0.id == agent.id }.map { SubagentLines($0.subagents ?? []).count }
    }

    private var hasOpened: Bool { store.agents.contains { $0.id == expanded } }

    private var rows: some View {
        TimelineView(.periodic(from: .now, by: 15)) { timeline in
            let groups = groups
            VStack(spacing: 0) {
                ForEach(groups.flatMap(\.agents)) { agent in
                    if groups.count > 1, let group = groups.first(where: { $0.agents.first?.id == agent.id }) {
                        GroupHeading(title: group.title, path: group.project?.path, isFirst: group.id == groups.first?.id)
                    }
                    HStack(alignment: .top, spacing: 0) {
                        Button { open(agent) } label: {
                            AgentRow(agent: agent, now: timeline.date, subagentLines: heldLines(of: agent), isOpen: expanded == agent.id)
                        }
                            .buttonStyle(RowStyle())
                            .help(help(agent))
                        disclosure(agent)
                    }
                    if expanded == agent.id, let floe = store.floe {
                        VStack(alignment: .leading, spacing: 6) {
                            if let question = agent.asked {
                                AnswerView(agent: agent, question: question, floe: floe, refresh: store.refresh)
                            }
                            if let dir = agent.dir {
                                CheckoutView(agent: agent, dir: dir, agents: store.agents, floe: floe)
                            }
                            // While it asks, its screen would only repeat the question.
                            if agent.asked == nil {
                                PeekView(agent: agent, floe: floe)
                            }
                            if agent.asked == nil || drafts[agent.id] != nil {
                                PromptField(agent: agent, floe: floe, draft: draft(for: agent))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                    } else if agent.asked != nil {
                        AnswerButton(agent: agent) { expanded = agent.id }
                    }
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private func help(_ agent: Agent) -> String {
        // The row has room for only some of what it says it is doing.
        ["Go to \(agent.target)",
         agent.status == .quiet ? "It has gone quiet: done, or waiting for an answer" : nil,
         agent.doing].compactMap { $0 }.joined(separator: "\n")
    }

    private func disclosure(_ agent: Agent) -> some View {
        let isOpen = expanded == agent.id
        return Button { expanded = isOpen ? nil : agent.id } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .foregroundStyle(Color.quiet)
                .frame(width: 20, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isOpen ? "Hide its screen" : "Peek at its screen")
        .accessibilityLabel(isOpen ? "Hide \(agent.name)" : "Peek at \(agent.name)")
    }

    private func draft(for agent: Agent) -> Binding<String> {
        Binding(get: { drafts[agent.id] ?? "" }, set: { drafts[agent.id] = $0.isEmpty ? nil : $0 })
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
    let subagentLines: Int?
    /// Whether its question, if it has one, is open below.
    let isOpen: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            mark
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(agent.status.color)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                // Where not all of it fits, the status goes, which the mark
                // shows too. After that the name is cut off.
                ViewThatFits(in: .horizontal) {
                    title(status)
                    title(agent.since.map { age(since: $0, now: now) } ?? "")
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([agent.name, agent.detail, status].compactMap { $0 }.joined(separator: ", "))
                if !isOpen || agent.asked == nil, !agent.wants.isEmpty {
                    Text(agent.wants)
                        .font(.system(size: 11))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.top, 2)
                } else if let doing = agent.doing {
                    Text(doing)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.quiet)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.top, 2)
                }
                SubagentList(subagents: agent.subagents ?? [], now: now, held: subagentLines)
            }
            .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private func title(_ status: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(agent.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(agent.status == .idle ? Color.quiet : .primary)
            if let kind = agent.detail {
                Text(" · " + kind)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.quiet)
                    .layoutPriority(1)
            }
            Spacer(minLength: 8)
            Text(status)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(agent.status.color)
                .layoutPriority(1)
        }
    }

    private var mark: Text {
        // The bullet is too faint beside the other marks.
        agent.status == .working
            ? Text("●").font(.system(size: 9)).baselineOffset(1.5)
            : Text(agent.status.mark)
    }

    private var status: String {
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
