import Foundation

/// An agent that another agent started. It has no name of its own that could
/// tell it apart: floe leaves out the ID until it knows it.
public struct Subagent: Decodable, Equatable, Sendable {
    public let kind: String?
    public let description: String?
    /// Idle once it has finished.
    public let state: Status
    public let since: Date?
    public let message: String?
    /// Whether it finished by failing. Older versions of floe leave this out.
    public var failed: Bool?

    public var status: Status { failed == true ? .failed : state }

    public var isFinished: Bool { state == .idle }

    public var title: String { description ?? kind ?? "subagent" }

    /// What kind it is, unless the title says so.
    public var detail: String? { description == nil ? nil : kind }
}

/// The lines below an agent that list its subagents.
public struct SubagentLines: Equatable, Sendable {
    public static let most = 4

    /// Oldest first, as floe lists them.
    public let shown: [Subagent]
    /// How many are left out. The last line says so.
    public let more: Int
    /// Whether one of those left out is blocked.
    public let moreBlocked: Bool

    public var count: Int { shown.count + (more > 0 ? 1 : 0) }

    /// When there are more than fit, those that need you stay, then those at
    /// work, then the ones that finished last.
    public init(_ subagents: [Subagent], limit: Int = most) {
        guard subagents.count > limit else {
            (shown, more, moreBlocked) = (subagents, 0, false)
            return
        }
        func rank(_ subagent: Subagent) -> Int { subagent.state == .blocked ? 0 : subagent.isFinished ? 2 : 1 }
        let wanted = subagents.indices.sorted { a, b in
            let (x, y) = (subagents[a], subagents[b])
            if rank(x) != rank(y) { return rank(x) < rank(y) }
            if x.isFinished, x.since != y.since { return (x.since ?? .distantPast) > (y.since ?? .distantPast) }
            return a < b
        }
        let kept = max(limit - 1, 0)
        shown = wanted.prefix(kept).sorted().map { subagents[$0] }
        // With no line to say so, no more are counted.
        more = limit > 0 ? subagents.count - kept : 0
        moreBlocked = more > 0 && wanted.dropFirst(kept).contains { subagents[$0].state == .blocked }
    }
}
