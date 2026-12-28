import FloeWidgetCore
import SwiftUI

/// An agent's subagents, a line each.
struct SubagentList: View {
    let subagents: [Subagent]
    let now: Date
    /// How many lines to take up whatever there is to show, so that the rows
    /// below stay where they are; nil for as many as it takes.
    let held: Int?

    private static let lineHeight: CGFloat = 16

    var body: some View {
        let lines = SubagentLines(subagents, limit: held ?? SubagentLines.most)
        let height = held ?? lines.count
        if height > 0 {
            VStack(alignment: .leading, spacing: 0) {
                // By place, as they may have no ID, or get one later.
                ForEach(Array(lines.shown.enumerated()), id: \.offset) { _, subagent in
                    SubagentLine(subagent: subagent, now: now).frame(height: Self.lineHeight)
                }
                if lines.more > 0 {
                    Text(lines.shown.isEmpty ? "\(lines.more) subagents" : "+\(lines.more) more")
                        .foregroundStyle(lines.moreBlocked ? Status.blocked.color : .quiet)
                        .padding(.leading, SubagentLine.indent)
                        .frame(height: Self.lineHeight)
                        .accessibilityLabel("\(lines.more) \(lines.shown.isEmpty ? "" : "more ")subagents" + (lines.moreBlocked ? ", some blocked" : ""))
                }
            }
            .font(.system(size: 11))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: CGFloat(height) * Self.lineHeight, alignment: .top)
            .padding(.top, 2)
        }
    }
}

private struct SubagentLine: View {
    let subagent: Subagent
    let now: Date

    private static let markWidth: CGFloat = 9
    private static let gap: CGFloat = 5
    static let indent = markWidth + gap

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            mark
                .foregroundStyle(subagent.status.color)
                .frame(width: Self.markWidth)
                .padding(.trailing, Self.gap)
            // The kind shows only where all of it fits.
            ViewThatFits(in: .horizontal) {
                if let detail = subagent.detail {
                    HStack(spacing: 0) {
                        title
                        Text(" · " + detail).foregroundStyle(Color.quiet)
                    }
                }
                title
            }
            Spacer(minLength: 8)
            if let since = subagent.since {
                Text(age(since: since, now: now))
                    .monospacedDigit()
                    .foregroundStyle(Color.quiet)
                    .layoutPriority(1)
            }
        }
        .help([subagent.title, subagent.detail, subagent.message].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var title: some View {
        Text(subagent.title).foregroundStyle(titleColor)
    }

    /// All of a blocked one's title is colored, so that it stands out among
    /// those at work.
    private var titleColor: Color {
        switch subagent.state {
        case .blocked: return Status.blocked.color
        case .idle, .asksLeader: return .quiet
        case .failed, .quiet, .working, .done: return .primary
        }
    }

    private var mark: Text {
        switch subagent.status {
        case .working: return Text("●").font(.system(size: 7)).baselineOffset(1)
        // Ticked off quietly, as it wants nobody.
        case .idle: return Text(Status.done.mark).font(.system(size: 10, weight: .semibold))
        case .blocked, .failed, .quiet, .asksLeader, .done: return Text(subagent.status.mark).font(.system(size: 11, weight: .bold))
        }
    }

    private var spoken: String {
        let state = subagent.status == .idle ? "finished" : subagent.status.rawValue
        let time = subagent.since.map { age(since: $0, now: now) }
        return (["Subagent " + subagent.title, subagent.detail, state, time] as [String?]).compactMap { $0 }.joined(separator: ", ")
    }
}
