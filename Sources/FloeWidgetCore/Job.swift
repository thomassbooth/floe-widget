import Foundation

/// How far a task is, in floe's words. A job's is that of the task that most
/// needs someone, or how its own check goes once all of them are done.
public enum TaskStatus: String, Decodable, Sendable {
    case needsYou = "needs you", stuck, stopped, quiet, asksLeader = "asks leader", retrying
    case working, checking, reviewing, waiting, done
    /// Only a job's: its check did not pass.
    case failed

    /// One that only a newer floe knows must not cost the whole list. All
    /// that can be said of it is what quiet says: go and look.
    public init(from decoder: Decoder) throws {
        self = TaskStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .quiet
    }
}

/// A task of a job, as `floe job list --json` has it.
public struct JobTask: Decodable, Equatable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let status: TaskStatus
    /// The window of its agent, until that closes.
    public var target: String?
    /// The tasks that have to be done before it starts.
    public var after: [String]?
    public var since: Date?
    /// What its agent said when it was done or stuck.
    public var report: String?
}

/// One entry of `floe job list --json`: a goal that several agents work
/// towards, each on a task of its own.
public struct Job: Decodable, Equatable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let status: TaskStatus
    public var goal: String?
    /// Where the file that describes it was applied. The tasks that an agent
    /// gives others by itself make up a job too, which has none.
    public var dir: String?
    /// The agent that hears how its tasks get on, and its window until that closes.
    public var leader: String?
    public var leaderTarget: String?
    public let tasks: [JobTask]

    enum CodingKeys: String, CodingKey {
        case id, name, status, goal, dir, leader, leaderTarget = "leader_target", tasks
    }

    /// Whether all of it is done, and its check passed if it has one.
    public var isOver: Bool { status == .done }

    /// Whether it has a name of its own to show. One without a file goes by
    /// the name of its leader's window, which is listed anyway.
    public var hasHeading: Bool { dir != nil }

    public var done: Int { tasks.filter { $0.status == .done }.count }

    /// The names of the tasks that one still waits for.
    func unfinished(before task: JobTask) -> [String] {
        (task.after ?? []).filter { name in tasks.contains { $0.name == name && $0.status != .done } }
    }

    /// An older floe lists tasks under this command, which have no tasks of
    /// their own, so this throws for it.
    public static func parse(_ json: Data) throws -> [Job] {
        try floeDecoder().decode([Job].self, from: json)
    }
}

/// Such as "api", "api and css" or "api, css and docs".
func listed(_ names: [String]) -> String {
    guard names.count > 1 else { return names.first ?? "" }
    return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
}
