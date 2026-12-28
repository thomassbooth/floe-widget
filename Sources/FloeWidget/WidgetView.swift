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
        // Its question is another agent's to answer.
        case .asksLeader, .idle: return .quiet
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
    /// The jobs whose members someone chose to show or hide.
    @State private var opened: [Entry.ID: Bool] = [:]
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
                let n = store.statuses.filter { $0 == status }.count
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
                ForEach(groups) { group in
                    if groups.count > 1 {
                        GroupHeading(title: group.title, path: group.project?.path, isFirst: group.id == groups.first?.id)
                    }
                    ForEach(group.entries) { entry in
                        if entry.hasHeading {
                            Button { opened[entry.id] = !isOpen(entry) } label: {
                                JobHeading(entry: entry, isOpen: isOpen(entry))
                            }
                            .buttonStyle(RowStyle())
                        }
                        if isOpen(entry) {
                            ForEach(entry.members) { member in
                                rows(of: member, in: entry, now: timeline.date)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 6)
        }
    }

    /// A job without a heading always lists its members.
    private func isOpen(_ entry: Entry) -> Bool {
        !entry.hasHeading || opened[entry.id] ?? entry.opensByItself
    }

    @ViewBuilder
    private func rows(of member: Member, in entry: Entry, now: Date) -> some View {
        let agent = member.agent
        // Below the name of its job, or the leader that stands for it.
        let isUnder = entry.job != nil && (entry.hasHeading || !member.leads)
        HStack(alignment: .top, spacing: 0) {
            Button { open(agent) } label: {
                AgentRow(member: member, now: now, subagentLines: heldLines(of: agent), isOpen: expanded == agent.id)
            }
                .buttonStyle(RowStyle())
                .help(help(member))
            disclosure(agent)
        }
        .modifier(UnderJob(isUnder: isUnder))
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
                .padding(.leading, isUnder ? UnderJob.indent : 0)
        }
    }

    private func help(_ member: Member) -> String {
        let agent = member.agent
        // The row has room for only some of what it says it is doing.
        return ["Go to \(agent.target)",
                member.status == .quiet ? "It has gone quiet: done, or waiting for an answer" : nil,
                member.status == .asksLeader ? "It asks the agent that leads it" : nil,
                member.leads ? "It leads the job" : nil,
                member.task.map { "Its task is \($0.name)" },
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

/// Sets the rows of a job's agents in from the edge, along a line that
/// holds them together.
private struct UnderJob: ViewModifier {
    static let indent: CGFloat = 10
    let isUnder: Bool

    func body(content: Content) -> some View {
        if isUnder {
            content
                .padding(.leading, Self.indent)
                .background(alignment: .leading) {
                    Rectangle().fill(.primary.opacity(0.2)).frame(width: 1.5).padding(.leading, 3)
                }
        } else {
            content
        }
    }
}

private struct AgentRow: View {
    let member: Member
    let now: Date
    let subagentLines: Int?
    /// Whether its question, if it has one, is open below.
    let isOpen: Bool

    private var agent: Agent { member.agent }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            mark
                .font(.system(size: 13, weight: .bold))
                // A task that is done has a green tick, though it wants nobody.
                .foregroundStyle(member.isTicked ? Status.done.color : member.status.color)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                // Where not all of it fits, the status goes, which the mark
                // shows too. After that the name is cut off.
                ViewThatFits(in: .horizontal) {
                    title(status)
                    title(brief)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([agent.name, detail, status].compactMap { $0 }.joined(separator: ", "))
                if !isOpen || agent.asked == nil, !member.wants.isEmpty {
                    Text(member.wants)
                        .font(.system(size: 11))
                        // What it asks its leader is not for you to answer.
                        .foregroundStyle(member.status == .asksLeader ? Color.quiet : .primary)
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
                .foregroundStyle(member.status == .idle ? Color.quiet : .primary)
            if let detail {
                Text(" · " + detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.quiet)
                    .layoutPriority(1)
            }
            Spacer(minLength: 8)
            Text(status)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(member.status.color)
                .layoutPriority(1)
        }
    }

    /// Its kind, and that it leads its job.
    private var detail: String? {
        let parts = [agent.detail, member.leads ? "leads" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var mark: Text {
        // The bullet is too faint beside the other marks.
        if member.status == .working { return Text("●").font(.system(size: 9)).baselineOffset(1.5) }
        return Text(member.isTicked ? Status.done.mark : member.status.mark)
    }

    private var status: String {
        guard let since = member.since else { return member.state }
        return "\(member.state) · \(age(since: since, now: now))"
    }

    /// The status where not all of it fits: for how long, or else in a word.
    private var brief: String {
        if let since = member.since { return age(since: since, now: now) }
        return member.task?.status == .waiting ? "waiting" : member.state
    }
}

struct RowStyle: ButtonStyle {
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
