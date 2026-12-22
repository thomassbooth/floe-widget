import Foundation

/// What a folder's git working tree holds.
public struct Checkout: Equatable, Sendable {
    /// The top folder of the working tree.
    public let root: String
    /// Nil when no branch is checked out.
    public let branch: String?
    public let head: String
    /// What its work is measured against: where it left the remote's default
    /// branch or, without one, its last commit.
    public let base: String
    /// Made by `git worktree add`, so not the repository's main checkout.
    public let isLinked: Bool
    /// On the default branch, or one with the name of one.
    public let isDefault: Bool
    /// Lines changed since the base, committed or not.
    public let added: Int
    public let removed: Int
    /// How many files are changed but not committed, or new to git.
    public let uncommitted: Int
    public var hasChanges: Bool { added + removed + uncommitted > 0 }
    /// Commits made on this branch are in the remote's default branch, as far
    /// as was last fetched, and nothing else is.
    public let hasLanded: Bool

    /// The .git folder that all worktrees of the repository share.
    let repository: String
    /// Whose repository origin is; nil if it is not on a server.
    let owner: String?
    /// When the branch was made here, as far as git still knows.
    let branched: Date?
}

/// Runs git and gh. Their calls block, so keep them off the main thread.
public struct Git: Sendable {
    let environment: [String: String]
    private let git: Command
    let gh: Command?

    /// Nil if there is no git. This asks the login shell for its environment,
    /// which can take a while: apps opened from Finder have neither the PATH
    /// nor the likes of GH_TOKEN and SSH_AUTH_SOCK.
    public static func find() -> Git? { Git(environment: Floe.shellEnvironment()) }

    init?(environment: [String: String]) {
        var environment = Floe.outsideFloe(environment)
        // These would point git and gh at some other repository, or make
        // their output fit for a terminal.
        for name in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY",
                     "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_NAMESPACE", "GIT_PREFIX", "GIT_CEILING_DIRECTORIES",
                     "GH_REPO", "GH_FORCE_TTY", "CLICOLOR_FORCE"] { environment[name] = nil }
        environment["LC_ALL"] = "C"
        // Looking must not take the lock that the agent's own git needs.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["SSH_ASKPASS_REQUIRE"] = "never"
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_NO_UPDATE_NOTIFIER"] = "1"
        guard let git = Command("git", environment: environment) else { return nil }
        self.environment = environment
        self.git = git
        gh = Command("gh", environment: environment)
    }

    /// Nil if the folder is not in a git working tree with a commit. The
    /// default branch is the one origin had when cloned, unless given.
    public func checkout(in folder: String, defaultBranch: String? = nil) throws -> Checkout? {
        // A folder that is gone is no working tree either.
        guard FileManager.default.fileExists(atPath: folder),
              let places = try ask(["rev-parse", "--path-format=absolute", "--show-toplevel", "--absolute-git-dir", "--git-common-dir"], in: folder)?
                .components(separatedBy: "\n"), places.count == 3,
              let head = try ask(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], in: folder)
        else { return nil }
        let root = places[0]
        let branch = try ask(["symbolic-ref", "--quiet", "HEAD"], in: root).flatMap { $0.dropping("refs/heads/") }

        let target = try defaultBranch ?? self.defaultBranch(in: root)
        let remote = target.map { "refs/remotes/origin/\($0)" }
        let base = try remote.flatMap { try ask(["merge-base", $0, "HEAD"], in: root) } ?? head
        let changes = try self.changes(since: base, in: root)
        let history = try branch.map { try self.history(of: $0, in: root) } ?? []
        // A branch without commits of its own is in the default branch too.
        let hasLanded = try remote.map { remote in
            try isAncestor(head, of: remote, in: root)
                && history.filter(\.isCommit).prefix(20).contains { try isAncestor($0.commit, of: head, in: root) }
        } ?? false

        return Checkout(
            root: root, branch: branch, head: head, base: base,
            isLinked: places[1] != places[2],
            isDefault: branch.map { [target, "main", "master"].contains($0) } ?? false,
            added: changes.added, removed: changes.removed, uncommitted: changes.uncommitted,
            hasLanded: hasLanded, repository: places[2],
            owner: try ask(["remote", "get-url", "origin"], in: root).flatMap(Git.owner),
            branched: history.last?.date)
    }

    private func defaultBranch(in root: String) throws -> String? {
        if let head = try ask(["symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"], in: root) {
            return head.dropping("refs/remotes/origin/")
        }
        // Only a clone sets that.
        return try ["main", "master"].first {
            try ask(["rev-parse", "--verify", "--quiet", "refs/remotes/origin/\($0)"], in: root) != nil
        }
    }

    private func changes(since base: String, in root: String) throws -> (added: Int, removed: Int, uncommitted: Int) {
        var (added, removed) = (0, 0)
        // Against the working tree, so this counts what is not committed too.
        for line in try run(["diff", "--numstat", "--no-ext-diff", "--no-textconv", base, "--"], in: root).split(separator: "\n") {
            // Binary files have a "-" in place of the numbers.
            let fields = line.split(separator: "\t", maxSplits: 2)
            guard fields.count == 3 else { continue }
            added += Int(fields[0]) ?? 0
            removed += Int(fields[1]) ?? 0
        }
        let files = try status(in: root)
        // git counts no lines for files it does not track.
        for file in files.filter({ $0.hasPrefix("?? ") }).prefix(500) { added += Git.lines(in: "\(root)/\(file.dropFirst(3))") }
        return (added, removed, files.count)
    }

    /// Each changed file with git's two letters for it and a space in front.
    /// The flags override settings that leave files out.
    private func status(in root: String) throws -> [String] {
        try run(["status", "--porcelain", "-z", "--no-renames", "--untracked-files=all", "--ignore-submodules=none"], in: root)
            .split(separator: "\0").map(String.init)
    }

    /// The lines in a text file, or 0 if it is binary or very large.
    private static func lines(in file: String) -> Int {
        var info = stat()
        guard lstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 1 << 20,
              let data = FileManager.default.contents(atPath: file), !data.prefix(8000).contains(0) else { return 0 }
        let ended = data.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
        return data.isEmpty || data.last == 10 ? ended : ended + 1
    }

    private struct Step {
        let commit: String
        let date: Date?
        /// A commit made there, not one that the branch was moved to.
        let isCommit: Bool
    }

    /// Where the branch has been in this repository, newest first.
    private func history(of branch: String, in root: String) throws -> [Step] {
        let log = try ask(["log", "--walk-reflogs", "--date=unix", "--format=%H%x09%gd%x09%gs", "refs/heads/\(branch)", "--"], in: root)
        return (log ?? "").split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { return nil }
            let seconds = fields[1].split(separator: "{").last.flatMap { TimeInterval($0.dropLast()) }
            return Step(commit: String(fields[0]), date: seconds.map(Date.init(timeIntervalSince1970:)),
                        isCommit: ["commit", "cherry-pick", "revert"].contains(where: fields[2].hasPrefix))
        }
    }

    private func isAncestor(_ commit: String, of other: String, in root: String) throws -> Bool {
        try ask(["merge-base", "--is-ancestor", commit, other], in: root) != nil
    }

    /// The owner in the likes of git@github.com:owner/name.git.
    static func owner(ofRemote url: String) -> String? {
        let path: Substring
        if let scheme = url.range(of: "://") {
            guard !url.hasPrefix("file:"), let slash = url[scheme.upperBound...].firstIndex(of: "/") else { return nil }
            path = url[slash...]
        } else {
            // A path on this Mac has no colon before its first slash.
            guard let colon = url.firstIndex(of: ":"), !url[..<colon].contains("/") else { return nil }
            path = url[url.index(after: colon)...]
        }
        return path.split(separator: "/").dropLast().last.map(String.init)
    }

    /// What git prints. It throws if git fails.
    func run(_ arguments: [String], in folder: String, timeout: TimeInterval = 15) throws -> String {
        let result = try finish(arguments, in: folder, timeout: timeout)
        guard result.status == 0 else {
            let said = result.complaint.split(separator: "\n").map(String.init)
            let reason = said.last { $0.hasPrefix("fatal: ") || $0.hasPrefix("error: ") } ?? said.last ?? "git failed"
            throw FloeError(message: reason.dropping("fatal: ") ?? reason.dropping("error: ") ?? reason)
        }
        return result.text
    }

    /// What git prints, or nil if its answer is no.
    func ask(_ arguments: [String], in folder: String) throws -> String? {
        let result = try finish(arguments, in: folder, timeout: 15)
        return result.status == 0 ? result.text : nil
    }

    private func finish(_ arguments: [String], in folder: String, timeout: TimeInterval) throws -> Command.Result {
        // The monitor would be a new process that stays after this, and diff
        // takes the lock that it was told not to.
        try git.run(["-c", "core.fsmonitor=false", "-c", "diff.autoRefreshIndex=false"] + arguments, in: folder, timeout: timeout)
    }
}

extension String {
    /// The rest after a prefix, or nil without it.
    func dropping(_ prefix: String) -> String? { hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil }
}
