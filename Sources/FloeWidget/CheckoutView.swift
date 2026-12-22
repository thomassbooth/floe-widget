import FloeWidgetCore
import SwiftUI

/// An agent's branch, how much it has changed and its pull request.
struct CheckoutView: View {
    let agent: Agent
    let dir: String
    let agents: [Agent]
    let floe: Floe

    @ObservedObject private var store = CheckoutStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let work = store.work[dir] {
                branch(work.checkout.branch ?? "Detached at \(work.checkout.head.prefix(7))", work.checkout)
                if work.pullRequest != nil || work.checkout.hasChanges {
                    HStack(spacing: 6) {
                        if let pullRequest = work.pullRequest { PullRequestButton(pullRequest: pullRequest) }
                        if work.checkout.hasChanges { diff(work) }
                    }
                }
                if let worktree = Worktree(work.checkout, work.pullRequest) { merged(worktree, work.checkout) }
                if let problem = store.problems[dir] { note(problem, Status.blocked.color) }
            } else if let name = agent.branch, !store.looked.contains(dir) {
                branch(name, nil)
                note("Loading…").frame(height: 22)
            } else {
                // Takes no room, not even the spacing below it.
                Color.clear.frame(height: 0).padding(.bottom, -6).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: Change(dir: dir, status: agent.status, since: agent.since)) { await follow() }
        .onDisappear { store.problems[dir] = nil }
    }

    private struct Change: Equatable {
        let dir: String
        let status: Status
        let since: Date?
    }

    /// An agent that has just stopped may have opened a pull request, so look
    /// sooner then than while nothing happens.
    private func follow() async {
        await store.refresh(dir, pullRequestAfter: 15)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled, PeekView.panelIsVisible { await store.refresh(dir, pullRequestAfter: 60) }
        }
    }

    private func branch(_ name: String, _ checkout: Checkout?) -> some View {
        let uncommitted = checkout?.uncommitted ?? 0
        let unchanged = checkout.map { !$0.hasChanges } ?? false
        return HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.branch").frame(width: 14)
            Text(name)
                .truncationMode(.middle)
                .help(name)
                .frame(maxWidth: .infinity, alignment: .leading)
            if unchanged {
                Text("No changes").layoutPriority(1)
            } else if uncommitted > 0 {
                Text("\(uncommitted) uncommitted")
                    .monospacedDigit()
                    .layoutPriority(1)
                    .help("Files that are changed or new, but not committed")
            }
        }
        .lineLimit(1)
        .font(.system(size: 11))
        .foregroundStyle(Color.quiet)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Branch \(name)" + (uncommitted > 0 ? ", with \(filesNotCommitted(uncommitted))" : unchanged ? ", no changes" : ""))
    }

    private func diff(_ work: CheckoutStore.Work) -> some View {
        let checkout = work.checkout
        return Button {
            if let pullRequest = work.pullRequest {
                NSWorkspace.shared.open(pullRequest.files)
            } else {
                store.openDiff(of: checkout, for: agent, in: dir, floe: floe)
            }
        } label: {
            HStack(spacing: 5) {
                Text("+\(checkout.added)").foregroundStyle(Color.added)
                Text("-\(checkout.removed)").foregroundStyle(Color.deleted)
            }
            .monospacedDigit()
        }
        .buttonStyle(ChipButton())
        .help(work.pullRequest == nil ? "Open the diff in floe" : "Open the pull request's files")
        .accessibilityLabel("Open the diff, \(checkout.added) lines added, \(checkout.removed) removed")
    }

    private func merged(_ worktree: Worktree, _ checkout: Checkout) -> some View {
        let count = worktree.agents(among: agents).count
        return note(checkout.uncommitted > 0
            ? "Merged, but it has \(filesNotCommitted(checkout.uncommitted))"
            : "Merged. Once \(count > 1 ? "its \(count) agents exit, the" : "the agent exits, its") worktree can be removed below.")
    }

    private func note(_ text: String, _ color: Color = .quiet) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }
}

private struct PullRequestButton: View {
    let pullRequest: PullRequest

    var body: some View {
        Button { NSWorkspace.shared.open(pullRequest.url) } label: {
            HStack(spacing: 4) {
                Image(systemName: pullRequest.state == .merged ? "arrow.triangle.merge" : "arrow.triangle.pull")
                    .foregroundStyle(color)
                Text("#\(String(pullRequest.number)) \(pullRequest.state.rawValue.capitalized)")
                if let checks {
                    Image(systemName: checks.icon)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(checks.color)
                }
            }
        }
        .buttonStyle(ChipButton())
        .help("Open the pull request" + (checks.map { ", whose checks are \($0.rawValue)" } ?? ""))
        .accessibilityLabel("Open pull request \(String(pullRequest.number)), \(pullRequest.state.rawValue)"
            + (checks.map { ", checks \($0.rawValue)" } ?? ""))
    }

    /// Once it is merged or closed they no longer matter.
    private var checks: PullRequest.Checks? {
        [.open, .draft].contains(pullRequest.state) ? pullRequest.checks : nil
    }

    private var color: Color {
        switch pullRequest.state {
        case .open: return .added
        case .draft: return .quiet
        case .merged: return .merged
        case .closed: return .deleted
        }
    }
}

private extension PullRequest.Checks {
    var icon: String {
        switch self {
        case .passing: return "checkmark"
        case .failing: return "xmark"
        case .running: return "clock"
        }
    }

    var color: Color {
        switch self {
        case .passing: return .added
        case .failing: return .deleted
        case .running: return Status.blocked.color
        }
    }
}

/// The merged worktrees that their agents have left, to be removed.
struct MergedWorktrees: View {
    let floe: Floe
    let agents: [Agent]

    @ObservedObject private var store = CheckoutStore.shared
    @State private var confirming: Worktree.ID?

    /// Lines text up with the branch above it, past the icon.
    private static let indent: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !store.leftovers.isEmpty || store.notice != nil {
                Divider()
                Text("Merged worktrees")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.quiet)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(store.leftovers, content: row)
            if let notice = store.notice {
                HStack(alignment: .top, spacing: 6) {
                    text(notice)
                    Spacer(minLength: 0)
                    dismiss("Dismiss") { store.notice = nil }
                }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .padding(.top, store.leftovers.isEmpty && store.notice == nil ? -6 : 0)
        .onChange(of: agents, initial: true) { store.update(agents: agents) }
    }

    @ViewBuilder private func row(_ worktree: Worktree) -> some View {
        let removal = store.removals[worktree.id]
        let asking = confirming == worktree.id && removal != .removing
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.merge").foregroundStyle(Color.merged).frame(width: 14)
                Text(worktree.branch)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(worktree.root)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if removal == .removing {
                    ProgressView().controlSize(.mini)
                    text("Removing…").fixedSize()
                } else if !asking {
                    Button("Remove…") { confirming = worktree.id }
                        .buttonStyle(ChipButton())
                        .accessibilityLabel("Remove the worktree of \(worktree.branch)")
                    dismiss("Keep this worktree") { store.forget(worktree) }
                }
            }
            .frame(height: 22)
            if asking {
                text("Delete \((worktree.root as NSString).abbreviatingWithTildeInPath) and the local branch? "
                    + "Files that git ignores there go too.")
                    .textSelection(.enabled)
                    .padding(.leading, Self.indent)
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Button("Cancel") { confirming = nil }
                        .buttonStyle(ChipButton())
                    Button("Delete") {
                        confirming = nil
                        store.remove(worktree, floe: floe)
                    }
                    .buttonStyle(ChipButton(tint: .deleted))
                    .accessibilityLabel("Delete the worktree and branch \(worktree.branch)")
                }
            } else if case .failed(let reason) = removal {
                text("Not removed. \(reason)").foregroundStyle(Status.blocked.color)
                    .textSelection(.enabled)
                    .padding(.leading, Self.indent)
            }
        }
    }

    private func dismiss(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.quiet)
                .frame(width: 16, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func text(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ChipButton: ButtonStyle {
    var tint: Color?
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(tint ?? .primary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(.primary.opacity(configuration.isPressed ? 0.2 : hovering ? 0.14 : 0.09),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
            .fixedSize()
            .onHover { hovering = $0 }
    }
}

private extension Color {
    static let added = adaptive(light: (0.08, 0.5, 0.2), dark: (0.35, 0.85, 0.45))
    static let deleted = adaptive(light: (0.78, 0.15, 0.15), dark: (1, 0.5, 0.47))
    static let merged = adaptive(light: (0.45, 0.25, 0.8), dark: (0.76, 0.62, 1))

    /// The system's own colors are too faint for small text in light mode.
    static func adaptive(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let (r, g, b) = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        })
    }
}
