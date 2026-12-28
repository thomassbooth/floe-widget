import Foundation

public enum Status: String, Decodable, CaseIterable, Sendable {
    // In the order the widget lists them: what needs you comes first.
    // A quiet agent's screen has stopped changing, and floe cannot tell whether
    // it is done or waiting for an answer. One that asks its leader waits for
    // another agent, not for you.
    case blocked, failed, done, quiet, asksLeader = "asks leader", working, idle

    /// The ones worth counting.
    public static let counted = allCases.filter { $0 != .idle && $0 != .asksLeader }

    /// A status that only a newer floe knows must not cost the whole list. All
    /// that can be said of it is what quiet says: go and look.
    public init(from decoder: Decoder) throws {
        self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .quiet
    }

    var rank: Int { Status.allCases.firstIndex(of: self)! }

    /// The marks floe's own status bar uses.
    public var mark: String {
        switch self {
        case .blocked: return "?"
        case .failed: return "✗"
        case .done: return "✓"
        case .quiet: return "~"
        case .asksLeader: return "?"
        case .working: return "•"
        case .idle: return "–"
        }
    }
}

/// One entry of `floe agent list --json`.
public struct Agent: Decodable, Equatable, Identifiable, Sendable {
    public let target: String
    public let session: String
    public let window: Int
    public let pane: Int
    public let label: String
    /// The program it is, such as "claude" or "codex".
    public let kind: String
    public let status: Status
    public let since: Date?
    public let message: String
    // Older versions of floe leave these out.
    /// Where it works and that folder's git branch.
    public var dir: String?
    public var branch: String?
    /// What it says it is doing.
    public var description: String?
    public var subagents: [Subagent]?
    public var question: Question?

    public var id: Int { pane }
    public var name: String { label.isEmpty ? kind : label }
    /// Its kind, unless the name says so.
    public var detail: String? { kind.isEmpty || name == kind ? nil : kind }
    /// What it says it is doing, unless what it asks or why it failed matters
    /// more, or its name says the same.
    public var doing: String? {
        guard status != .blocked, status != .failed, let description, !description.isEmpty, description != name else { return nil }
        return description
    }
    /// Whether what is typed into it could answer a question. floe refuses to
    /// prompt it then.
    public var mayBeAsking: Bool { status == .blocked || status == .quiet || status == .asksLeader }

    public static func parse(_ json: Data) throws -> [Agent] {
        try floeDecoder().decode([Agent].self, from: json)
    }

    /// Most urgent first, and the longest waiting first among equals.
    public static func byUrgency(_ agents: [Agent]) -> [Agent] {
        agents.sorted { a, b in
            if a.status != b.status { return a.status.rank < b.status.rank }
            let (x, y) = (a.since ?? .distantPast, b.since ?? .distantPast)
            return x != y ? x < y : a.pane < b.pane
        }
    }

}

extension Status {
    /// Such as "? 1  ✓ 2  • 3", in the order of the list, without those that
    /// are not worth counting; "" if none is.
    public static func summary(_ statuses: [Status]) -> String {
        counted.compactMap { status in
            let n = statuses.filter { $0 == status }.count
            return n > 0 ? "\(status.mark) \(n)" : nil
        }.joined(separator: "  ")
    }
}

/// Reads what floe prints with --json.
func floeDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
        let text = try decoder.singleValueContainer().decode(String.self)
        // Go prints as many fractional digits as it needs, including
        // none, which no single Foundation format accepts.
        let whole = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        guard let date = ISO8601DateFormatter().date(from: whole) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad time \(text)"))
        }
        return date
    }
    return decoder
}

/// How long ago, roughly: now, 4m, 2h or 3d.
public func age(since: Date, now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(since) / 60)
    switch minutes {
    case ..<1: return "now"
    case ..<60: return "\(minutes)m"
    case ..<(24 * 60): return "\(minutes / 60)h"
    default: return "\(minutes / (24 * 60))d"
    }
}
