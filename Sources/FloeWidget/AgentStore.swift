import FloeWidgetCore
import Foundation

/// The agents as floe last listed them, with their jobs, kept current.
final class AgentStore: ObservableObject {
    @Published private(set) var groups: [AgentGroup] = []
    @Published private(set) var problem: String?

    var agents: [Agent] { groups.flatMap(\.agents) }
    /// What to count: the agents, and what of their jobs no agent shows.
    var statuses: [Status] { AgentStore.statuses(of: groups) }

    static func statuses(of groups: [AgentGroup]) -> [Status] {
        groups.flatMap(\.entries).flatMap(\.statuses)
    }

    let floe: Floe?
    /// Only for use on the queue.
    private let projects = ProjectFinder()
    private let proofs = Proofs()
    private let queue = DispatchQueue(label: "floe")
    private var events: Process?
    private var timer: Timer?
    private var refreshing = false
    private var stale = false

    init(floe: Floe?) {
        self.floe = floe
        guard floe != nil else {
            problem = "Cannot find the floe command"
            return
        }
        // Events do not cover renamed windows, jobs or a server that comes
        // back, so look again now and then as well.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    func stop() {
        timer?.invalidate()
        events?.terminate()
    }

    func refresh() {
        guard let floe else { return }
        if refreshing {
            stale = true
            return
        }
        refreshing = true
        queue.async { [projects, proofs] in
            let result = Result {
                let (agents, jobs) = (try floe.agents(), floe.jobs())
                let groups = projects.groups(of: agents, jobs: jobs, proofs: proofs.known)
                guard proofs.learn(of: groups.flatMap(\.entries), from: floe) else { return groups }
                return projects.groups(of: agents, jobs: jobs, proofs: proofs.known)
            }
            DispatchQueue.main.async { self.show(result) }
        }
    }

    private func show(_ result: Result<[AgentGroup], Error>) {
        refreshing = false
        switch result {
        case .success(let list):
            if list != groups { groups = list }
            if problem != nil { problem = nil }
            listen()
        case .failure(let error):
            groups = []
            problem = (error as? FloeError)?.message ?? "Cannot read floe's agent list"
        }
        if stale {
            stale = false
            refresh()
        }
    }

    private func listen() {
        guard let floe, events == nil else { return }
        let process = floe.events()
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            if handle.availableData.isEmpty {
                handle.readabilityHandler = nil
            } else {
                DispatchQueue.main.async { self?.refresh() }
            }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.events = nil
                self?.refresh()
            }
        }
        do {
            try process.run()
            events = process
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
        }
    }
}

/// What floe says of each finished job on the list, asked once. Only for use
/// on the store's queue.
private final class Proofs {
    private(set) var known: [Job.ID: String] = [:]

    /// Asks floe about the finished jobs among these that it has not said
    /// of yet, and says whether it learned of any. A job that is no longer
    /// finished, or gone, is forgotten: its proof may differ the next time.
    func learn(of entries: [Entry], from floe: Floe) -> Bool {
        let finished = entries.filter(\.hasHeading).compactMap(\.job).filter(\.isOver)
        known = known.filter { id, _ in finished.contains { $0.id == id } }
        var learned = false
        for job in finished where known[job.id] == nil {
            guard let proof = floe.proof(of: job) else { continue }
            known[job.id] = proof
            learned = true
        }
        return learned
    }
}
