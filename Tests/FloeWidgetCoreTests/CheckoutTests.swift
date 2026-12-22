import Foundation
import Testing
@testable import FloeWidgetCore

/// A repository with a remote of its own, both in a temporary folder.
private final class Sandbox {
    let dir: String
    let git: Git
    var clone: String { dir + "/clone" }
    var tree: String { dir + "/tree" }
    /// What the fake gh prints, and where it notes how it was called.
    private var answer: String { dir + "/answer" }
    private var calls: String { dir + "/calls" }

    init() throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("floe-widget-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: made + "/bin", withIntermediateDirectories: true)
        // As git prints it, without links.
        let real = realpath(made, nil)!
        dir = String(cString: real)
        free(real)
        // The fake ssh finds the remote's folder at every address.
        for (name, script) in [("gh", "printf '%s\\n' \"$@\" >> '\(dir)/calls'; cat '\(dir)/answer'"),
                               ("ssh", "exec git upload-pack '\(dir)/remote.git'")] {
            try "#!/bin/sh\n\(script)\n".write(toFile: "\(dir)/bin/\(name)", atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: "\(dir)/bin/\(name)")
        }
        git = Git(environment: [
            "PATH": dir + "/bin:/usr/bin:/bin", "HOME": dir, "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "a", "GIT_AUTHOR_EMAIL": "a@b", "GIT_COMMITTER_NAME": "a", "GIT_COMMITTER_EMAIL": "a@b",
            "GIT_SSH": dir + "/bin/ssh", "GIT_SSH_VARIANT": "simple",
            // Commits would leave this running in the folder for a moment.
            "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "maintenance.auto", "GIT_CONFIG_VALUE_0": "false",
        ])!
        try run(["init", "-q", "--bare", "-b", "main", dir + "/remote.git"], in: dir)
        try run(["clone", "-q", dir + "/remote.git", clone], in: dir)
        try run(["checkout", "-q", "-B", "main"])
        try write("a\nb\nc\n", to: clone + "/file")
        try write("ignored\n", to: clone + "/.gitignore")
        try commit("First", in: clone)
        try run(["push", "-q", "-u", "origin", "main"])
        try run(["remote", "set-head", "origin", "main"])
        try answer([])
    }

    deinit { try? FileManager.default.removeItem(atPath: dir) }

    @discardableResult func run(_ arguments: [String], in folder: String? = nil) throws -> String {
        try git.run(arguments, in: folder ?? clone)
    }

    func write(_ text: String, to file: String) throws { try text.write(toFile: file, atomically: true, encoding: .utf8) }

    func commit(_ message: String, in folder: String) throws {
        try run(["add", "-A"], in: folder)
        try run(["commit", "-q", "-m", message], in: folder)
    }

    /// A linked worktree of a new branch.
    func addTree(_ branch: String = "fix", commit made: Bool = true) throws {
        try run(["worktree", "add", "-q", "-b", branch, tree, "main"])
        guard made else { return }
        try write("a\nB\nc\n", to: tree + "/file")
        try commit("Fix it", in: tree)
    }

    /// Merges into the remote's main, which the clone does not hear of.
    func merge(_ branch: String = "fix", _ flags: [String] = ["--no-ff"]) throws {
        try run(["push", "-q", "origin", branch])
        try run(["clone", "-q", dir + "/remote.git", dir + "/other"], in: dir)
        try run(["merge", "-q"] + flags + ["origin/" + branch], in: dir + "/other")
        if flags == ["--squash"] { try run(["commit", "-q", "-m", "Squashed"], in: dir + "/other") }
        try run(["push", "-q", "origin", "main"], in: dir + "/other")
    }

    /// Has origin look like GitHub's, but still reach the folder.
    func pretendGitHub() throws {
        try run(["remote", "set-url", "origin", "git@github.com:Me/repo.git"])
    }

    func answer(_ entries: [String]) throws { try write("[" + entries.joined(separator: ",") + "]", to: answer) }

    var called: String { (try? String(contentsOfFile: calls, encoding: .utf8)) ?? "" }

    func checkout(_ folder: String? = nil) throws -> Checkout { try #require(try git.checkout(in: folder ?? tree)) }

    var hasTree: Bool { FileManager.default.fileExists(atPath: tree) }
    func hasBranch(_ branch: String = "fix") throws -> Bool {
        try git.ask(["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"], in: clone) != nil
    }
}

private func entry(_ number: Int, _ state: String, head: String, owner: String = "me", draft: Bool = false,
                   closed: String? = nil, checks: String = "") -> String {
    """
    {"number":\(number),"state":"\(state)","isDraft":\(draft),"url":"https://github.com/me/repo/pull/\(number)",
     "headRefOid":"\(head)","headRepositoryOwner":{"login":"\(owner)"},
     "closedAt":\(closed.map { "\"\($0)\"" } ?? "null"),"statusCheckRollup":[\(checks)]}
    """
}

private func checkout(root: String = "/w", branch: String? = "fix", head: String = "h", linked: Bool = true,
                      main: Bool = false, landed: Bool = false, owner: String? = "Me", branched: Date? = nil) -> Checkout {
    Checkout(root: root, branch: branch, head: head, base: "b", isLinked: linked, isDefault: main, added: 0, removed: 0,
             uncommitted: 0, hasLanded: landed, repository: "/r/.git", owner: owner, branched: branched)
}

private func pick(_ entries: String..., for checkout: Checkout) throws -> PullRequest? {
    try PullRequest.pick(from: Data("[\(entries.joined(separator: ","))]".utf8), for: checkout)
}

private func agent(in dir: String?, pane: Int = 1) throws -> Agent {
    let place = dir.map { "\"dir\":\"\($0)\"," } ?? ""
    return try Agent.parse(Data("""
    [{"target":"main:\(pane)","session":"main","window":\(pane),"pane":\(pane),"label":"","kind":"claude",\(place)
      "status":"idle","message":""}]
    """.utf8))[0]
}

// MARK: - Agents

@Test func anOlderFloeDoesNotSayWhereAgentsAre() throws {
    #expect(try agent(in: nil).dir == nil)
    let new = try Agent.parse(Data(#"[{"target":"a:1","session":"a","window":1,"pane":1,"label":"","kind":"claude","status":"idle","message":"","dir":"/w","branch":"fix"}]"#.utf8))
    #expect(new[0].dir == "/w" && new[0].branch == "fix")
}

@Test func agentsBelowAFolderAreInIt() throws {
    let s = try Sandbox()
    try FileManager.default.createDirectory(atPath: s.dir + "/one/two", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: s.dir + "/one-more", withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: s.dir + "/link", withDestinationPath: s.dir + "/one/two")
    for (folder, want) in [("/one", true), ("/one/two", true), ("/link", true), ("/one/gone", true), ("/one-more", false), ("", false)] {
        #expect(isFolder(s.dir + folder, within: s.dir + "/one") == want, "\(folder)")
    }
    // /tmp and /var are links on a Mac.
    #expect(isFolder("/tmp", within: "/private/tmp"))
}

// MARK: - What a checkout holds

@Test func aFolderOutsideGitHasNoCheckout() throws {
    let s = try Sandbox()
    #expect(try s.git.checkout(in: s.dir) == nil)
    #expect(try s.git.checkout(in: s.dir + "/gone") == nil)
}

@Test func linesAreCountedSinceTheBranchLeftMain() throws {
    let s = try Sandbox()
    try s.addTree("feature/long-name")
    // Someone else's work on main is not the branch's.
    try s.write("x\n", to: s.clone + "/theirs")
    try s.commit("Theirs", in: s.clone)
    try s.run(["push", "-q", "origin", "main"])

    var c = try s.checkout()
    #expect(c.branch == "feature/long-name" && c.isLinked && !c.isDefault && c.root == s.tree)
    #expect((c.added, c.removed, c.uncommitted) == (1, 1, 0))

    // Staged, unstaged and new files count, once each; ignored ones do not.
    try s.write("a\nB\nc\nd\n", to: s.tree + "/file")
    try s.write("1\n2\n", to: s.tree + "/staged")
    try s.run(["add", "staged"], in: s.tree)
    try FileManager.default.createDirectory(atPath: s.tree + "/new é", withIntermediateDirectories: true)
    try s.write("1\n2\n3", to: s.tree + "/new é/a b")
    try Data([0, 10, 10]).write(to: URL(fileURLWithPath: s.tree + "/binary"))
    try s.write("1\n", to: s.tree + "/ignored")
    c = try s.checkout(s.tree + "/new é")
    #expect(c.root == s.tree)
    #expect((c.added, c.removed, c.uncommitted) == (1 + 1 + 2 + 3, 1, 4))
}

@Test func theMainCheckoutIsNotLinked() throws {
    let s = try Sandbox()
    let c = try s.checkout(s.clone)
    #expect(!c.isLinked && c.isDefault && c.owner == nil)
    #expect(Worktree(c, nil) == nil)
}

@Test func aRepositoryWithoutARemoteShowsWhatIsNotCommitted() throws {
    let s = try Sandbox()
    try s.run(["remote", "remove", "origin"])
    try s.write("a\n", to: s.clone + "/file")
    let c = try s.checkout(s.clone)
    #expect((c.added, c.removed, c.uncommitted, c.hasLanded) == (0, 2, 1, false))
}

@Test func aDetachedCheckoutHasNoBranch() throws {
    let s = try Sandbox()
    try s.run(["worktree", "add", "-q", "--detach", s.tree])
    let c = try s.checkout()
    #expect(c.branch == nil && c.isLinked && Worktree(c, nil) == nil)
}

@Test func looksWithoutTouchingTheIndex() throws {
    let s = try Sandbox()
    let index = s.clone + "/.git/index"
    try s.write("a\nb\nc\n", to: s.clone + "/file")
    let before = try FileManager.default.attributesOfItem(atPath: index)[.modificationDate] as? Date
    _ = try s.checkout(s.clone)
    #expect(try FileManager.default.attributesOfItem(atPath: index)[.modificationDate] as? Date == before)
}

// MARK: - Merged or not

@Test func aNewBranchHasNotLanded() throws {
    let s = try Sandbox()
    try s.addTree(commit: false)
    #expect(try !s.checkout().hasLanded)
    // Nor has one that only followed main.
    try s.write("x\n", to: s.clone + "/more")
    try s.commit("More", in: s.clone)
    try s.run(["push", "-q", "origin", "main"])
    try s.run(["merge", "-q", "--ff-only", "main"], in: s.tree)
    #expect(try !s.checkout().hasLanded)
}

@Test(arguments: [["--no-ff"], ["--ff-only"]]) func commitsInMainHaveLanded(how: [String]) throws {
    let s = try Sandbox()
    try s.addTree()
    #expect(try !s.checkout().hasLanded)
    try s.merge("fix", how)
    try s.run(["fetch", "-q"])
    #expect(try s.checkout().hasLanded)
    try s.write("more\n", to: s.tree + "/more")
    try s.commit("More", in: s.tree)
    #expect(try !s.checkout().hasLanded)
}

@Test func onlyAMergedPullRequestOfTheSameCommitMakesItMerged() throws {
    let merged = try pick(entry(3, "MERGED", head: "h"), for: checkout())
    #expect(Worktree(checkout(), merged)?.number == 3)
    #expect(Worktree(checkout(head: "later"), merged) == nil)
    #expect(Worktree(checkout(linked: false), merged) == nil)
    #expect(Worktree(checkout(main: true), merged) == nil)
    #expect(Worktree(checkout(), try pick(entry(3, "CLOSED", head: "h"), for: checkout())) == nil)
    #expect(Worktree(checkout(), nil) == nil)
    #expect(Worktree(checkout(landed: true), nil)?.number == nil)
}

// MARK: - Pull requests

@Test func theOwnerComesFromAnyKindOfRemote() {
    for (url, want) in [
        ("git@github.com:me/repo.git", "me"), ("ssh://git@github.com:22/me/repo", "me"), ("https://github.com/me/repo.git", "me"),
        ("work:me/repo.git", "me"), ("/tmp/me/repo.git", nil), ("../me/repo.git", nil), ("file:///tmp/me/repo", nil), ("", nil),
    ] {
        #expect(Git.owner(ofRemote: url) == want, "\(url)")
    }
}

@Test func anOpenPullRequestComesBeforeNewerClosedOnes() throws {
    let open = entry(3, "OPEN", head: "x", draft: true)
    let closed = entry(9, "CLOSED", head: "x", closed: "2026-12-23T10:00:00Z")
    let found = try pick(closed, open, for: checkout())
    #expect(found?.number == 3 && found?.state == .draft)
    #expect(found?.files.absoluteString == "https://github.com/me/repo/pull/3/files")
}

@Test func otherBranchesOfTheSameNameAreNotIts() throws {
    let made = ISO8601DateFormatter().date(from: "2026-12-20T00:00:00Z")
    let c = checkout(branched: made)
    #expect(try pick(entry(1, "OPEN", head: "x", owner: "stranger"), for: c) == nil)
    #expect(try pick(entry(1, "MERGED", head: "x", closed: "2026-12-19T00:00:00Z"), for: c) == nil)
    #expect(try pick(entry(1, "MERGED", head: "x", closed: "2026-12-21T00:00:00Z"), for: c)?.state == .merged)
    #expect(try pick(entry(1, "MERGED", head: "h", closed: "2026-12-19T00:00:00Z"), for: c)?.state == .merged)
}

@Test func oneFailedCheckIsEnough() throws {
    let good = #"{"status":"COMPLETED","conclusion":"SUCCESS"}"#, skipped = #"{"status":"COMPLETED","conclusion":"SKIPPED"}"#
    let running = #"{"status":"IN_PROGRESS","conclusion":""}"#, bad = #"{"state":"FAILURE"}"#
    for (checks, want) in [("", nil), ("\(good),\(skipped)", .passing), ("\(good),\(running)", .running),
                           ("\(running),\(bad),\(good)", .failing)] as [(String, PullRequest.Checks?)] {
        #expect(try pick(entry(1, "OPEN", head: "h", checks: checks), for: checkout())?.checks == want)
    }
}

@Test func ghIsGivenTheBranchAsItIs() throws {
    let s = try Sandbox()
    let branch = "it's-$(id)-;&"
    try s.addTree(branch)
    // Not asked about a remote that is not on a server.
    #expect(try s.git.pullRequest(for: s.checkout()) == nil)
    #expect(s.called == "")
    try s.pretendGitHub()
    let c = try s.checkout()
    try s.answer([entry(12, "OPEN", head: c.head)])
    #expect(try s.git.pullRequest(for: c)?.number == 12)
    #expect(s.called.contains("--head=\(branch)\n"))
}

@Test func ghThatFailsOrIsMissingIsNoTrouble() throws {
    let s = try Sandbox()
    try s.addTree()
    try s.pretendGitHub()
    try s.write("not json", to: s.dir + "/answer")
    #expect(throws: (any Error).self) { try s.git.pullRequest(for: s.checkout()) }
    let without = try #require(Git(environment: ["PATH": "/usr/bin:/bin", "HOME": s.dir]))
    #expect(try without.pullRequest(for: s.checkout()) == nil)
}

@Test func pullRequestsAreLookedUpNowAndThen() {
    var schedule = PullRequestSchedule()
    let now = Date()
    let due = [("h", 0.0), ("h", 59), ("new", 59), ("h", 61)].map { head, later in
        schedule.isDue(checkout(head: head), now: now.addingTimeInterval(later), after: 60)
    }
    #expect(due == [true, false, true, true])
}

@Test func aCommandThatHangsIsStopped() throws {
    let sh = try #require(Command("sh", environment: ["PATH": "/bin:/usr/bin"]))
    let began = Date()
    #expect(throws: FloeError(message: "sh took too long")) { try sh.run(["-c", "sleep 30"], in: "/", timeout: 0.3) }
    #expect(Date().timeIntervalSince(began) < 5)
    // More than a pipe holds, on both sides, and something left running.
    let loud = try sh.run(["-c", "sleep 5 & head -c 300000 /dev/zero; head -c 300000 /dev/zero >&2"], in: "/", timeout: 10)
    #expect(loud.output.count == 300_000)
    #expect(Date().timeIntervalSince(began) < 5)
}

// MARK: - Removing

private func merged(_ s: Sandbox) throws -> Worktree {
    try s.addTree()
    try s.merge()
    try s.run(["fetch", "-q"])
    return try #require(Worktree(try s.checkout(), nil))
}

/// Refused, with everything left in place.
private func refuses(_ s: Sandbox, _ worktree: Worktree, _ reason: String, agents: @escaping () throws -> [Agent] = { [] }) throws {
    #expect(throws: FloeError(message: reason)) { try s.git.remove(worktree, agents: agents) }
    #expect(s.hasTree)
    #expect(try s.hasBranch())
}

@Test func removesAMergedWorktreeAndItsBranch() throws {
    let s = try Sandbox()
    let worktree = try merged(s)
    try s.write("built\n", to: s.tree + "/ignored")
    try s.run(["config", "branch.fix.description", "x"])
    #expect(try s.git.remove(worktree) { [try agent(in: s.clone)] } == nil)
    #expect(!s.hasTree)
    #expect(try !s.hasBranch())
    #expect(try s.git.ask(["config", "branch.fix.description"], in: s.clone) == nil)
    // The remote keeps its branch, and the main checkout is as it was.
    #expect(try s.run(["ls-remote", "origin", "refs/heads/fix"]).contains(worktree.head))
    #expect(try s.checkout(s.clone).uncommitted == 0)
}

@Test func removesWhatASquashedPullRequestMerged() throws {
    let s = try Sandbox()
    try s.addTree()
    try s.merge("fix", ["--squash"])
    try s.pretendGitHub()
    let checkout = try s.checkout()
    try s.answer([entry(5, "MERGED", head: checkout.head)])
    let worktree = try #require(Worktree(checkout, try s.git.pullRequest(for: checkout)))
    #expect(!checkout.hasLanded && worktree.number == 5)

    // What gh said earlier is not enough.
    for other in [entry(5, "OPEN", head: checkout.head), entry(5, "MERGED", head: "0"), ""] {
        try s.answer(other.isEmpty ? [] : [other])
        try refuses(s, worktree, "fix is not merged")
    }
    try s.write("not json", to: s.dir + "/answer")
    #expect(throws: (any Error).self) { try s.git.remove(worktree) { [] } }
    #expect(s.hasTree)

    try s.answer([entry(5, "MERGED", head: checkout.head)])
    #expect(try s.git.remove(worktree) { [] } == nil)
    #expect(!s.hasTree)
    #expect(try !s.hasBranch())
}

@Test func refusesWhileAnyAgentIsInIt() throws {
    let s = try Sandbox()
    let worktree = try merged(s)
    try FileManager.default.createDirectory(atPath: s.tree + "/ignored", withIntermediateDirectories: true)
    try refuses(s, worktree, "claude is running in it") { [try agent(in: s.tree)] }
    try refuses(s, worktree, "claude is running in it") { [try agent(in: s.clone), try agent(in: s.tree + "/ignored", pane: 2)] }
    try refuses(s, worktree, "Cannot tell which folder claude (main:1) is running in") { [try agent(in: nil)] }
    try refuses(s, worktree, "floe is not running") { throw FloeError(message: "floe is not running") }
    // One that comes while origin is being asked.
    var asked = 0
    try refuses(s, worktree, "claude is running in it") {
        asked += 1
        return asked > 1 ? [try agent(in: s.tree)] : []
    }
}

@Test func refusesWhileAProgramIsInItThatFloeHasNotNoticed() throws {
    let s = try Sandbox()
    let worktree = try merged(s)
    #expect(program(in: s.tree) == nil)
    // Its parent is gone, so it is not one of the widget's own commands.
    let sh = try #require(Command("sh", environment: ["PATH": "/bin:/usr/bin"]))
    let pid = try sh.run(["-c", "sleep 60 >/dev/null 2>&1 & echo $!"], in: s.tree, timeout: 5).text
    defer { kill(pid_t(pid)!, SIGKILL) }
    // For a moment it is still a copy of the shell.
    for _ in 0..<100 where program(in: s.tree) != "sleep" { usleep(20_000) }
    try refuses(s, worktree, "sleep is running in it")
}

@Test func refusesToLoseWorkThatIsNotCommitted() throws {
    let s = try Sandbox()
    let worktree = try merged(s)
    try s.write("new\n", to: s.tree + "/new")
    // Even if git is set not to mention new files.
    try s.run(["config", "status.showUntrackedFiles", "no"])
    try refuses(s, worktree, "It has a file that is not committed")
    try FileManager.default.removeItem(atPath: s.tree + "/new")
    try s.run(["update-index", "--assume-unchanged", "file"], in: s.tree)
    try s.write("changed\n", to: s.tree + "/file")
    try refuses(s, worktree, "git is set to ignore changes to file")
}

@Test func refusesOnceTheBranchHasMoved() throws {
    let s = try Sandbox()
    let worktree = try merged(s)
    try s.write("new\n", to: s.tree + "/new")
    try s.commit("More", in: s.tree)
    try refuses(s, worktree, "It has changed since it was merged")
    try s.run(["reset", "-q", "--hard", worktree.head], in: s.tree)
    try s.run(["checkout", "-q", "-b", "next"], in: s.tree)
    try refuses(s, worktree, "It has changed since it was merged")
}

@Test func refusesWhatOriginDoesNotHaveAnymore() throws {
    let s = try Sandbox()
    let worktree = try merged(s)
    // The merge was undone by force, which only a fetch shows.
    let first = try s.run(["rev-parse", "main"])
    try s.run(["push", "-q", "--force", "origin", "\(first):refs/heads/main"], in: s.dir + "/other")
    try refuses(s, worktree, "fix is not merged")
    try FileManager.default.removeItem(atPath: s.dir + "/remote.git")
    #expect(throws: FloeError.self) { try s.git.remove(worktree) { [] } }
    #expect(s.hasTree)
}

@Test func refusesTheDefaultBranchAndTheMainCheckout() throws {
    let s = try Sandbox()
    let worktree = try merged(s)
    // The remote's default branch changed, which the clone does not know.
    try s.run(["--git-dir", s.dir + "/remote.git", "symbolic-ref", "HEAD", "refs/heads/fix"], in: s.dir)
    try refuses(s, worktree, "It has changed since it was merged")

    try s.run(["worktree", "remove", s.tree])
    try s.run(["checkout", "-q", "fix"])
    let faked = try JSONDecoder().decode(Worktree.self, from: Data(#"{"root":"\#(s.clone)","branch":"fix","head":"\#(worktree.head)"}"#.utf8))
    #expect(throws: FloeError(message: "It has changed since it was merged")) { try s.git.remove(faked) { [] } }
    #expect(FileManager.default.fileExists(atPath: s.clone + "/file"))
}

@Test func refusesALockedWorktree() throws {
    let s = try Sandbox()
    let worktree = try merged(s)
    try s.run(["worktree", "lock", s.tree])
    #expect(throws: FloeError.self) { try s.git.remove(worktree) { [] } }
    #expect(s.hasTree)
    #expect(try s.hasBranch())
}

@Test func keepsABranchThatAnotherWorktreeIsOn() throws {
    let s = try Sandbox()
    let worktree = try merged(s)
    try s.run(["worktree", "add", "-q", "--force", s.dir + "/twin", "fix"])
    #expect(try s.git.remove(worktree) { [] } == "Kept fix, as another worktree is on it")
    #expect(!s.hasTree)
    #expect(try s.hasBranch())
}

@Test func theDiffOpensInTheAgentsSession() throws {
    let s = try Sandbox()
    try s.addTree()
    let floe = s.dir + "/bin/floe"
    try s.write("#!/bin/sh\nprintf '%s\\n' \"$@\" \"$GIT_PAGER\" > '\(s.dir)/args'\necho main:7\n", to: floe)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: floe)
    let c = try s.checkout()
    #expect(try Floe(path: floe).openDiff(of: c, for: agent(in: s.tree), with: s.git) == "main:7")
    #expect(try String(contentsOfFile: s.dir + "/args", encoding: .utf8).split(separator: "\n").map(String.init)
        == ["new-window", "-t", "main:1", "-c", s.tree, "--name", "diff", "git", "diff", c.base, "--", "less -R -+F"])
}
