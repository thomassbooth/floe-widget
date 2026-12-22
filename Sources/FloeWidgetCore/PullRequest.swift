import Foundation

public struct PullRequest: Equatable, Sendable {
    public enum State: String, Sendable { case open, draft, merged, closed }
    public enum Checks: String, Sendable { case passing, failing, running }

    public let number: Int
    public let state: State
    /// Nil if it has none.
    public let checks: Checks?
    public let url: URL
    /// The last commit in it.
    let head: String

    public var files: URL { url.appendingPathComponent("files") }

    /// Whether what is checked out is just what was merged.
    public func merged(_ checkout: Checkout) -> Bool { state == .merged && head == checkout.head }
}

extension Git {
    /// The branch's pull request, or nil if it has none, gh is missing or
    /// origin is not on a server.
    public func pullRequest(for checkout: Checkout) throws -> PullRequest? {
        guard let gh, let branch = checkout.branch, !checkout.isDefault, checkout.owner != nil else { return nil }
        let fields = "number,state,isDraft,url,headRefOid,headRepositoryOwner,closedAt,statusCheckRollup"
        let result = try gh.run(["pr", "list", "--head=\(branch)", "--state=all", "--limit=10", "--json=\(fields)"],
                                in: checkout.root, timeout: 20)
        guard result.status == 0 else { throw FloeError(message: "gh could not look up the pull request") }
        return try PullRequest.pick(from: result.output, for: checkout)
    }
}

extension PullRequest {
    private struct Entry: Decodable {
        struct Owner: Decodable { let login: String }
        /// A check has a status and, once completed, a conclusion. What older
        /// services report has only a state.
        struct Check: Decodable {
            let status: String?
            let conclusion: String?
            let state: String?
        }
        let number: Int
        let state: String
        let isDraft: Bool
        let url: URL
        let headRefOid: String
        let headRepositoryOwner: Owner?
        let closedAt: Date?
        let statusCheckRollup: [Check]?
    }

    /// gh finds pull requests by the name of their branch alone. That can also
    /// be the name of someone else's branch, or of an older one.
    static func pick(from json: Data, for checkout: Checkout) throws -> PullRequest? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let own = try decoder.decode([Entry].self, from: json).filter { entry in
            if entry.headRefOid == checkout.head { return true }
            guard let owner = checkout.owner, let login = entry.headRepositoryOwner?.login,
                  login.caseInsensitiveCompare(owner) == .orderedSame else { return false }
            guard let closed = entry.closedAt, let branched = checkout.branched else { return true }
            return closed > branched
        }
        let newest = own.sorted { $0.number > $1.number }
        guard let entry = newest.first(where: { $0.state == "OPEN" }) ?? newest.first,
              // It is opened in the browser, so nothing but a web page.
              entry.url.scheme == "https",
              let state = State(rawValue: entry.state.lowercased()) else { return nil }
        return PullRequest(number: entry.number, state: state == .open && entry.isDraft ? .draft : state,
                           checks: checks(entry.statusCheckRollup ?? []), url: entry.url, head: entry.headRefOid)
    }

    private static func checks(_ all: [Entry.Check]) -> Checks? {
        let results = all.map { check -> Checks in
            switch (check.conclusion.flatMap { $0.isEmpty ? nil : $0 } ?? check.state ?? "").uppercased() {
            case "SUCCESS", "NEUTRAL", "SKIPPED": return .passing
            case "", "PENDING", "EXPECTED": return .running
            default: return .failing
            }
        }
        return [.failing, .running, .passing].first(where: results.contains)
    }
}

/// Remembers when each branch's pull request was last looked up.
public struct PullRequestSchedule {
    private struct Key: Hashable {
        let repository: String
        let branch: String?
        let head: String
    }
    private var asked: [Key: Date] = [:]

    public init() {}

    /// Whether to look it up now, which is then taken as done. A new commit
    /// makes it due at once, and a failure does not.
    public mutating func isDue(_ checkout: Checkout, now: Date = Date(), after interval: TimeInterval) -> Bool {
        let key = Key(repository: checkout.repository, branch: checkout.branch, head: checkout.head)
        if let last = asked[key], now.timeIntervalSince(last) < interval { return false }
        asked[key] = now
        return true
    }
}
