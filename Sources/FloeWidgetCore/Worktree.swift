import Foundation

/// A git worktree whose branch was seen to be merged.
public struct Worktree: Codable, Equatable, Identifiable, Sendable {
    public let root: String
    public let branch: String
    /// The branch's last commit, which is what was merged.
    public let head: String
    /// Of the pull request that merged it, if one did.
    public let number: Int?

    public var id: String { root }

    /// Nil unless it is a linked worktree of a merged branch. That still says
    /// nothing about whether it can go now, which `Git.remove` checks.
    public init?(_ checkout: Checkout, _ pullRequest: PullRequest?) {
        let merged = pullRequest.flatMap { $0.merged(checkout) ? $0.number : nil }
        guard checkout.isLinked, let branch = checkout.branch, !checkout.isDefault,
              checkout.hasLanded || merged != nil else { return nil }
        root = checkout.root
        self.branch = branch
        head = checkout.head
        number = merged
    }

    /// Whether the checkout is still what was merged.
    public func matches(_ checkout: Checkout) -> Bool {
        checkout.root == root && checkout.branch == branch && checkout.head == head && checkout.isLinked && !checkout.isDefault
    }

    /// The agents that work in it or in a folder below it.
    public func agents(among all: [Agent]) -> [Agent] {
        all.filter { $0.dir.map { isFolder($0, within: root) } ?? false }
    }
}

/// The name of a program that has its working directory in the folder now,
/// other than the commands that the widget itself is running there.
func program(in root: String) -> String? {
    var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
    let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    for pid in pids.prefix(Int(max(count, 0))) where pid > 0 {
        var places = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &places, size) == size else { continue }
        let folder = withUnsafeBytes(of: places.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard !folder.isEmpty, isFolder(folder, within: root) else { continue }
        var info = proc_bsdinfo()
        let known = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0
        if known, info.pbi_ppid == UInt32(getpid()) { continue }
        var name = [UInt8](repeating: 0, count: 256)
        let length = proc_name(pid, &name, UInt32(name.count))
        return length > 0 ? String(decoding: name.prefix(Int(length)), as: UTF8.self) : "Process \(pid)"
    }
    return nil
}

/// Compares the folders themselves, as one can have several paths: through
/// links, or in other letter case.
func isFolder(_ folder: String, within root: String) -> Bool {
    func identity(_ path: String) -> [UInt64]? {
        var info = stat()
        return stat(path, &info) == 0 ? [UInt64(UInt32(bitPattern: info.st_dev)), info.st_ino] : nil
    }
    let real = realpath(folder, nil).map { path in
        defer { free(path) }
        return String(cString: path)
    }
    var path = (real ?? folder) as NSString
    let wanted = identity(root)
    while true {
        if path as String == root || (wanted != nil && identity(path as String) == wanted) { return true }
        guard path.length > 1 else { return false }
        path = path.deletingLastPathComponent as NSString
    }
}

extension Git {
    /// Removes a merged worktree and its local branch, after checking anew
    /// that this loses nothing. Returns why the branch was kept, if it was.
    public func remove(_ worktree: Worktree, agents: () throws -> [Agent]) throws -> String? {
        try checkUnused(worktree, agents)
        _ = try unchanged(worktree, defaultBranch: nil)

        let main = try fetchDefaultBranch(in: worktree.root)
        let checkout = try unchanged(worktree, defaultBranch: main)
        if !checkout.hasLanded {
            guard let pullRequest = try pullRequest(for: checkout), pullRequest.merged(checkout) else {
                throw FloeError(message: "\(worktree.branch) is not merged")
            }
        }

        // The network can be slow, so look at what is here once more.
        _ = try unchanged(worktree, defaultBranch: main)
        try checkNothingHidden(in: worktree.root)
        try checkUnused(worktree, agents)
        // Without --force git refuses too if there are changes or a lock.
        // Killing it halfway would leave half a worktree, so give it time.
        _ = try run(["worktree", "remove", "--", worktree.root], in: checkout.repository, timeout: 600)
        return deleteBranch(worktree, in: checkout.repository)
    }

    private func checkUnused(_ worktree: Worktree, _ agents: () throws -> [Agent]) throws {
        let all = try agents()
        if let agent = worktree.agents(among: all).first { throw FloeError(message: "\(agent.name) is running in it") }
        if let agent = all.first(where: { $0.dir == nil }) {
            throw FloeError(message: "Cannot tell which folder \(agent.name) (\(agent.target)) is running in")
        }
        // floe looks where its agents are only every 10 seconds, so one may
        // have just come here. This also finds shells and servers.
        if let program = program(in: worktree.root) { throw FloeError(message: "\(program) is running in it") }
    }

    private func unchanged(_ worktree: Worktree, defaultBranch: String?) throws -> Checkout {
        guard let checkout = try checkout(in: worktree.root, defaultBranch: defaultBranch) else {
            throw FloeError(message: "It is not a git worktree anymore")
        }
        guard worktree.matches(checkout) else { throw FloeError(message: "It has changed since it was merged") }
        guard checkout.uncommitted == 0 else { throw FloeError(message: "It has \(filesNotCommitted(checkout.uncommitted))") }
        return checkout
    }

    /// Fetches origin's default branch, whose name it asks for as well: what
    /// the clone remembers can be out of date.
    private func fetchDefaultBranch(in root: String) throws -> String {
        do {
            let answer = try run(["ls-remote", "--symref", "origin", "HEAD"], in: root, timeout: 30)
            guard let name = answer.split(separator: "\n").first?.split(separator: "\t").first.map(String.init)?
                .dropping("ref: refs/heads/") else { throw FloeError(message: "it has no default branch") }
            _ = try run(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "--no-recurse-submodules", "--no-auto-maintenance",
                         "origin", "+refs/heads/\(name):refs/remotes/origin/\(name)"], in: root, timeout: 60)
            return name
        } catch let error as FloeError {
            throw FloeError(message: "Cannot check it against origin: \(error.message)")
        }
    }

    /// git can be told to look past changes to a file, and then does so when
    /// it removes a worktree as well.
    private func checkNothingHidden(in root: String) throws {
        for entry in try run(["ls-files", "-v", "-z"], in: root).split(separator: "\0") {
            guard let tag = entry.first, tag.isLowercase || tag == "S" else { continue }
            let file = String(entry.dropFirst(2))
            // A sparse checkout marks the files that it leaves out.
            if FileManager.default.fileExists(atPath: "\(root)/\(file)") {
                throw FloeError(message: "git is set to ignore changes to \(file)")
            }
        }
    }

    private func deleteBranch(_ worktree: Worktree, in repository: String) -> String? {
        let ref = "refs/heads/\(worktree.branch)"
        do {
            if try run(["worktree", "list", "--porcelain"], in: repository).split(separator: "\n").contains("branch \(ref)") {
                return "Kept \(worktree.branch), as another worktree is on it"
            }
            // Only if it is still at the commit that was checked.
            _ = try run(["update-ref", "--no-deref", "-d", ref, worktree.head], in: repository)
        } catch {
            return "Removed the worktree, but could not delete \(worktree.branch)"
        }
        // Its settings, which `git branch -d` deletes too. Not all have any.
        _ = try? ask(["config", "--local", "--remove-section", "branch.\(worktree.branch)"], in: repository)
        return nil
    }
}

/// Such as "2 files that are not committed".
public func filesNotCommitted(_ count: Int) -> String {
    count == 1 ? "a file that is not committed" : "\(count) files that are not committed"
}

extension Floe {
    /// Opens a window in the agent's session that shows its work, committed
    /// or not, and returns the window's target.
    public func openDiff(of checkout: Checkout, for agent: Agent, with git: Git) throws -> String {
        var environment = git.environment
        // git's own choice of flags has less quit, and its window close, when
        // the text fits on the screen.
        environment["GIT_PAGER"] = "less -R -+F"
        for name in ["LC_ALL", "GIT_OPTIONAL_LOCKS"] { environment[name] = nil }
        let data = try run(["new-window", "-t", agent.target, "-c", checkout.root, "--name", "diff",
                            "git", "diff", checkout.base, "--"], environment: environment)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
