import FloeWidgetCore
import Foundation

/// What agents have done in their folders. It outlives the opened rows, so
/// that opening one again shows it at once, and so that a merged worktree can
/// be removed after its agent is gone.
@MainActor final class CheckoutStore: ObservableObject {
    static let shared = CheckoutStore()

    struct Work: Equatable {
        var checkout: Checkout
        var pullRequest: PullRequest?
    }

    enum Removal: Equatable {
        case removing
        case failed(String)
    }

    /// By folder. A folder that is in no repository has none.
    @Published private(set) var work: [String: Work] = [:]
    @Published private(set) var looked: Set<String> = []
    /// Why a diff did not open, by folder.
    @Published var problems: [String: String] = [:]
    /// The merged worktrees that no agent is in anymore.
    @Published private(set) var leftovers: [Worktree] = []
    @Published private(set) var removals: [Worktree.ID: Removal] = [:]
    /// What to say about the last removal, if there is anything.
    @Published var notice: String?

    /// Those seen in an opened row, kept for when the widget starts again.
    private var merged: [Worktree] {
        didSet {
            guard merged != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(merged), forKey: Self.key)
        }
    }
    private var agents: [Agent] = []
    private var schedule = PullRequestSchedule()
    private let defaults = UserDefaults.standard
    private static let key = "mergedWorktrees"

    // Looking up a pull request can take long, which must not hold up git.
    private let local = DispatchQueue(label: "git", qos: .userInitiated)
    private let network = DispatchQueue(label: "gh", qos: .utility)
    // Found on first use, as this asks the login shell.
    private nonisolated static let git = Git.find()

    private init() {
        merged = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Worktree].self, from: $0) } ?? []
    }

    /// Looks at a folder, and at its pull request if that was not done for as
    /// long as given. What cannot be read stays as it was.
    func refresh(_ dir: String, pullRequestAfter interval: TimeInterval) async {
        let result = await run(on: local) { try Self.git?.checkout(in: dir) }
        guard case .success(let found) = result else {
            looked.insert(dir)
            return
        }
        guard let checkout = found else {
            looked.insert(dir)
            work[dir] = nil
            return
        }
        // It may have a new commit, but another branch has its own.
        let known = work[dir].flatMap { $0.checkout.branch == checkout.branch ? $0.pullRequest : nil }
        show(Work(checkout: checkout, pullRequest: known), in: dir)
        looked.insert(dir)

        guard schedule.isDue(checkout, after: interval),
              case .success(let pullRequest) = await run(on: network, { try Self.git?.pullRequest(for: checkout) }),
              // Git may have been read again in the meantime.
              let now = work[dir]?.checkout, now.branch == checkout.branch else { return }
        show(Work(checkout: now, pullRequest: pullRequest), in: dir)
    }

    private func show(_ new: Work, in dir: String) {
        if work[dir] != new { work[dir] = new }
        if let worktree = Worktree(new.checkout, new.pullRequest) {
            if !merged.contains(worktree) { merged = merged.filter { $0.id != worktree.id } + [worktree] }
        } else {
            // Until gh has answered, what was seen earlier still holds.
            merged.removeAll { $0.root == new.checkout.root && !$0.matches(new.checkout) }
        }
    }

    /// Offers the merged worktrees that these agents are not in.
    func update(agents: [Agent]) {
        self.agents = agents
        let left = merged.filter { $0.agents(among: agents).isEmpty }
        leftovers.removeAll { !left.contains($0) }
        for worktree in left where !leftovers.contains(worktree) {
            Task {
                // The agent may have gone on working after its row was closed.
                let result = await run(on: local) { try Self.git?.checkout(in: worktree.root) }
                guard case .success(let checkout) = result else { return }
                guard let checkout, worktree.matches(checkout) else { return forget(worktree) }
                if merged.contains(worktree), !leftovers.contains(worktree), worktree.agents(among: self.agents).isEmpty {
                    leftovers.append(worktree)
                }
            }
        }
    }

    /// Stops offering a worktree, which stays as it is.
    func forget(_ worktree: Worktree) {
        merged.removeAll { $0 == worktree }
        leftovers.removeAll { $0 == worktree }
        removals[worktree.id] = nil
    }

    func remove(_ worktree: Worktree, floe: Floe) {
        guard removals[worktree.id] != .removing else { return }
        removals[worktree.id] = .removing
        notice = nil
        Task {
            // Not on the queue for git, which this would hold up.
            let result = await run(on: .global(qos: .userInitiated)) {
                guard let git = Self.git else { throw FloeError(message: "Cannot find git") }
                return try git.remove(worktree) { try floe.agents() }
            }
            switch result {
            case .success(let kept):
                forget(worktree)
                notice = kept
            case .failure(let error):
                removals[worktree.id] = .failed(Self.message(error))
            }
        }
    }

    func openDiff(of checkout: Checkout, for agent: Agent, in dir: String, floe: Floe) {
        problems[dir] = nil
        Task {
            let result = await run(on: .global(qos: .userInitiated)) {
                guard let git = Self.git else { throw FloeError(message: "Cannot find git") }
                let target = try floe.openDiff(of: checkout, for: agent, with: git)
                try Terminal.show(target: target, session: agent.session, floe: floe)
            }
            if case .failure(let error) = result { problems[dir] = Self.message(error) }
        }
    }

    private static func message(_ error: Error) -> String {
        (error as? FloeError)?.message ?? error.localizedDescription
    }

    private func run<T>(on queue: DispatchQueue, _ work: @escaping () throws -> T) async -> Result<T, Error> {
        await withCheckedContinuation { done in queue.async { done.resume(returning: Result { try work() }) } }
    }
}
