import Foundation

/// An agent as its row shows it: as it is by itself, or as far as its task is
/// where that says more.
public struct Member: Equatable, Identifiable, Sendable {
    public let agent: Agent
    /// The task of its job that it is on, or the last one it did.
    public let task: JobTask?
    /// Whether it leads its job.
    public let leads: Bool
    /// What its mark shows and what it counts as.
    public let status: Status
    /// The same in words, such as "working", "checking" or "after api and css".
    public let state: String
    /// Since when, where that is worth saying.
    public let since: Date?
    /// What it waits for or why it cannot go on, in a line or two.
    public let wants: String

    public var id: Int { agent.id }

    /// Whether it rests with its task done, which wants nobody.
    public var isTicked: Bool { status == .idle && task?.status == .done }

    /// An agent in no job.
    public init(_ agent: Agent) {
        self.init(agent: agent, task: nil, leads: false, standing: Standing(agent))
    }

    /// An agent of a job. `waitsFor` names the tasks that its own comes
    /// after and that are not done, and `led` says whether the job's leader is
    /// there to hear of it.
    init(_ agent: Agent, task: JobTask?, leads: Bool = false, waitsFor: [String] = [], led: Bool = false) {
        let standing = task.map { Standing(agent, on: $0, waitsFor: waitsFor, led: led) } ?? Standing(agent)
        self.init(agent: agent, task: task, leads: leads, standing: standing)
    }

    private init(agent: Agent, task: JobTask?, leads: Bool, standing: Standing) {
        (self.agent, self.task, self.leads) = (agent, task, leads)
        (status, state, since, wants) = (standing.status, standing.state, standing.since, standing.wants)
    }

    private struct Standing {
        var status: Status
        var state: String
        var since: Date?
        var wants: String

        init(_ agent: Agent) {
            (status, state, since, wants) = (agent.status, agent.status.rawValue, agent.since, agent.wants)
        }

        init(_ agent: Agent, on task: JobTask, waitsFor: [String], led: Bool) {
            self.init(agent)
            // What it asks you comes before all that its task says.
            if agent.status == .blocked { return }
            let resting = agent.status == .idle || agent.status == .done
            switch task.status {
            case .needsYou:
                (status, state, since) = (.blocked, task.status.rawValue, task.since)
            case .stuck, .stopped:
                // The agent said why it is stuck when it said that it is.
                (status, state, since) = (.failed, task.status.rawValue, task.since)
                wants = task.status == .stuck ? task.report ?? "" : ""
            case .asksLeader:
                (status, state) = (.asksLeader, task.status.rawValue)
            case .retrying, .checking, .reviewing:
                // floe goes on with these by itself, also after a failed turn.
                (status, state, since, wants) = (.working, task.status.rawValue, task.since, "")
            case .working:
                // It rests for a moment before floe reminds it of its task.
                if resting { (status, state, since) = (.working, task.status.rawValue, task.since) }
            case .waiting:
                if resting { (status, state, since) = (.idle, waitsFor.isEmpty ? "waiting" : "after " + listed(waitsFor), nil) }
            case .done:
                // Its leader reads the report, so it is news only to a job
                // without one.
                if agent.status == .idle || agent.status == .done && led { (status, state, since) = (.idle, "done", nil) }
            case .quiet:
                if resting { (status, state) = (.quiet, task.status.rawValue) }
            case .failed:
                break
            }
        }
    }
}

/// What the list shows together: an agent by itself, or a job with those of
/// its agents that have a window.
public struct Entry: Equatable, Identifiable, Sendable {
    public let job: Job?
    /// A job's leader first, then its agents in the order of their tasks.
    public internal(set) var members: [Member]
    /// How much of a finished job floe saw for itself, once it has said.
    public var proof: String?

    public var id: String { job.map { "job \($0.id)" } ?? "agent \(members.first?.id ?? 0)" }

    /// Whether the job's name stands above its members.
    public var hasHeading: Bool { job?.hasHeading ?? false }

    /// What to count: its members, and what of the job no member shows.
    public var statuses: [Status] { members.map(\.status) + unshown }

    /// A failed check of the job, and tasks that cannot go on whose window has closed.
    private var unshown: [Status] {
        guard let job else { return [] }
        let targets = Set(members.map(\.agent.target))
        let lost = job.tasks.filter { ($0.status == .stuck || $0.status == .stopped) && !targets.contains($0.target ?? "") }
        return Array(repeating: .failed, count: lost.count + (job.status == .failed ? 1 : 0))
    }

    /// Whether any of it waits for you.
    public var needsYou: Bool { statuses.contains { $0 == .blocked || $0 == .failed || $0 == .quiet } }

    /// Whether a job with a heading lists its members before anyone says so.
    /// A finished one is a line, unless something in it needs you after all.
    public var opensByItself: Bool { job?.isOver != true || needsYou }

    /// How far the job is, such as "1 of 3", "2 of 3 · stuck" or "check failed".
    public var progress: String {
        guard let job else { return "" }
        let count = "\(job.done) of \(job.tasks.count)"
        switch job.status {
        case .failed: return "check failed"
        case .checking where job.done == job.tasks.count: return "checking"
        case .needsYou, .stuck, .stopped, .quiet: return count + " · " + job.status.rawValue
        default: return count
        }
    }

    /// What the color of the progress says, or nil for nothing in particular.
    public var progressStatus: Status? {
        switch job?.status {
        case .needsYou: return .blocked
        case .failed, .stuck, .stopped: return .failed
        case .quiet: return .quiet
        case .done: return .done
        default: return nil
        }
    }

    /// Where it works, for the project to list it under: where the job was
    /// applied, or where its first member is.
    var dir: String? { job?.dir ?? members.first?.agent.dir }

    /// The agents by themselves or with their jobs, most urgent first.
    public static func entries(of agents: [Agent], jobs: [Job] = []) -> [Entry] {
        // A finished job without a heading has nothing left to say: its
        // leader has heard of every task.
        let jobs = jobs.filter { !$0.isOver || $0.hasHeading }
        var crews: [Int: [(agent: Agent, task: JobTask?)]] = [:]
        var entries: [Entry] = []
        for agent in agents {
            if let job = job(of: agent, among: jobs) {
                crews[job.id, default: []].append((agent, task(of: agent, in: job)))
            } else {
                entries.append(Entry(job: nil, members: [Member(agent)]))
            }
        }
        for job in jobs {
            guard let crew = crews[job.id] else { continue }
            let led = crew.contains { $0.agent.target == job.leaderTarget }
            let members = crew.map { agent, task in
                Member(agent, task: task, leads: agent.target == job.leaderTarget,
                       waitsFor: task.map(job.unfinished(before:)) ?? [], led: led)
            }
            if job.hasHeading || led && members.count > 1 {
                entries.append(Entry(job: job, members: inOrder(members, of: job)))
            } else {
                // With neither a name nor a leader to stand above them, each
                // is by itself, and says how far its task is.
                entries += members.map { Entry(job: nil, members: [$0]) }
            }
        }
        return entries.sorted { $0.urgency < $1.urgency }
    }

    /// The job to list an agent under: one that it still has something to do
    /// for, before one that is not over, before the newest.
    private static func job(of agent: Agent, among jobs: [Job]) -> Job? {
        func rank(_ job: Job) -> Int {
            let busy = job.tasks.contains { $0.target == agent.target && $0.status != .done }
                || job.leaderTarget == agent.target && !job.isOver
            return busy ? 0 : job.isOver ? 2 : 1
        }
        return jobs
            .filter { job in job.leaderTarget == agent.target || job.tasks.contains { $0.target == agent.target } }
            .min { a, b in (rank(a), -a.id) < (rank(b), -b.id) }
    }

    /// An agent does its tasks one at a time, in the order they were given.
    private static func task(of agent: Agent, in job: Job) -> JobTask? {
        let own = job.tasks.filter { $0.target == agent.target }
        return own.first { $0.status != .done } ?? own.last
    }

    private static func inOrder(_ members: [Member], of job: Job) -> [Member] {
        func place(_ member: Member) -> Int {
            if member.leads { return -1 }
            return job.tasks.firstIndex { $0.id == member.task?.id } ?? .max
        }
        return members.sorted { (place($0), $0.agent.pane) < (place($1), $1.agent.pane) }
    }

    /// That of its most urgent member, as Agent.byUrgency has it: what needs
    /// you first, and the longest waiting first among equals.
    private var urgency: (Int, Date, Int) {
        let own = members.map { ($0.status.rank, $0.agent.since ?? .distantPast, $0.agent.pane) }
        let job = unshown.map { ($0.rank, Date.distantPast, 0) }
        return (own + job).min { $0 < $1 } ?? (Status.idle.rank, .distantPast, 0)
    }
}
