import Foundation
import Testing
@testable import FloeWidgetCore

private let start = Date(timeIntervalSince1970: 1_797_948_000)

private func agent(_ pane: Int, _ status: Status, dir: String?, minutes: Double = 4) -> Agent {
    Agent(target: "main:\(pane)", session: "main", window: pane, pane: pane, label: "", kind: "claude", status: status,
          since: start.addingTimeInterval(-minutes * 60), message: "", dir: dir)
}

private func groups(_ agents: Agent...) -> [AgentGroup] {
    AgentGroup.groups(of: agents, project: Project.init(path:))
}

@Test func olderFloeSaysNoDirectory() throws {
    let json = """
        [{"target":"main:1","session":"main","window":1,"pane":1,"label":"","kind":"claude","state":"idle","status":"idle",
          "since":"2026-12-22T18:00:00+04:00","message":""}]
        """
    #expect(try Agent.parse(Data(json.utf8))[0].dir == nil)
    let with = json.replacingOccurrences(of: #""message""#, with: #""dir":"/work/api","message""#)
    #expect(try Agent.parse(Data(with.utf8))[0].dir == "/work/api")
}

@Test func groupsAndTheirAgentsAreInOrderOfUrgency() {
    let list = groups(
        agent(1, .idle, dir: "/a"), agent(2, .working, dir: "/b"), agent(3, .blocked, dir: "/a"),
        agent(4, .done, dir: "/b"), agent(5, .blocked, dir: "/c", minutes: 9))
    #expect(list.map(\.title) == ["c", "a", "b"])
    #expect(list.map { $0.agents.map(\.pane) } == [[5], [3, 1], [4, 2]])
}

@Test func agentsWithoutADirectoryStandApartOnlyFromSeveralProjects() {
    #expect(groups().isEmpty)
    let none = groups(agent(1, .idle, dir: nil), agent(2, .blocked, dir: ""))
    #expect(none.map { $0.agents.map(\.pane) } == [[2, 1]])
    let one = groups(agent(1, .working, dir: nil), agent(2, .idle, dir: "/a"), agent(3, .blocked, dir: "/a"))
    #expect(one.map { $0.agents.map(\.pane) } == [[3, 1, 2]])

    let two = groups(agent(1, .working, dir: nil), agent(2, .idle, dir: "/a"), agent(3, .blocked, dir: "/b"))
    #expect(two.map(\.project) == [nil, Project(path: "/b"), Project(path: "/a")])
    // Below a heading they would seem to be in its project.
    let before = groups(agent(2, .idle, dir: "/a"), agent(3, .blocked, dir: "/b"))
    #expect(AgentGroup.keepingPlaces(of: before, in: two)[0].project == nil)
}

@Test func projectsWithTheSameNameShowWhereTheyAre() {
    func titles(_ paths: String...) -> [String] {
        let projects = paths.map(Project.init(path:))
        let titles = AgentGroup.titles(of: projects)
        return projects.map { titles[$0]! }
    }
    #expect(titles("/work/api", "/oss/api", "/work/web") == ["work/api", "oss/api", "web"])
    #expect(titles("/x/work/api", "/y/work/api") == ["x/work/api", "y/work/api"])
    #expect(titles("/api", "/work/api") == ["api", "work/api"])
    #expect(titles("/") == ["/"])
}

@Test func heldPlacesKeepTheOldOrderWithNewAgentsLast() {
    let old = groups(agent(1, .blocked, dir: "/a"), agent(2, .working, dir: "/a"), agent(3, .idle, dir: "/b"),
                     agent(6, .idle, dir: "/gone"))
    let new = groups(agent(1, .idle, dir: "/a"), agent(2, .working, dir: "/a"), agent(3, .blocked, dir: "/b"),
                     agent(4, .blocked, dir: "/a"), agent(5, .blocked, dir: "/c", minutes: 9))
    #expect(new.map(\.title) == ["c", "b", "a"])
    let held = AgentGroup.keepingPlaces(of: old, in: new)
    #expect(held.map(\.title) == ["a", "b", "c"])
    #expect(held.map { $0.agents.map(\.pane) } == [[1, 2, 4], [3], [5]])
    #expect(held[1].agents[0].status == .blocked)
}

/// A directory of its own for a test, without symbolic links in its path.
private func scratch() throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("floe-widget-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let real = realpath(dir.path, nil)!
    defer { free(real) }
    return String(cString: real)
}

private func git(_ arguments: String..., at dir: String) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = ["-C", dir, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "protocol.file.allow=always",
                   "-c", "commit.gpgsign=false"] + arguments
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    #expect(p.terminationStatus == 0, "git \(arguments)")
}

private func makeFolder(_ path: String) throws {
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
}

private func makeRepository(_ path: String) throws {
    try makeFolder(path)
    try git("init", at: path)
    try git("commit", "--allow-empty", "-m", "one", at: path)
}

@Test func worktreesBelongToTheirMainRepository() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let repo = root + "/repo"
    try makeRepository(repo)
    try git("worktree", "add", root + "/elsewhere/fix", at: repo)
    try git("worktree", "add", "-b", "inside", repo + "/.trees/inside", at: repo)
    for dir in [repo + "/src/deep", root + "/elsewhere/fix/src"] { try makeFolder(dir) }
    try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: repo + "/src")

    let finder = ProjectFinder()
    for dir in ["/repo", "/repo/", "/repo/src/deep", "/elsewhere/fix", "/elsewhere/fix/src", "/repo/.trees/inside", "/link"] {
        #expect(finder.project(of: root + dir) == Project(path: repo), "\(dir)")
    }
}

@Test func bareRepositoriesAndSubmodulesAreProjects() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(atPath: root) }
    try makeRepository(root + "/lib")
    try git("clone", "--bare", root + "/lib", root + "/bare.git", at: root)
    try git("worktree", "add", "-b", "one", root + "/trees/one", at: root + "/bare.git")
    try git("clone", "--bare", root + "/lib", root + "/app/.bare", at: root)
    try git("worktree", "add", "-b", "two", root + "/app/two", at: root + "/app/.bare")
    try makeRepository(root + "/super")
    try git("submodule", "add", root + "/lib", "sub", at: root + "/super")
    try git("worktree", "add", "-b", "three", root + "/trees/three", at: root + "/super/sub")

    let finder = ProjectFinder()
    #expect(finder.project(of: root + "/trees/one") == Project(path: root + "/bare.git"))
    #expect(finder.project(of: root + "/app/two") == Project(path: root + "/app"))
    let sub = finder.project(of: root + "/super/sub")
    #expect(sub != finder.project(of: root + "/super"))
    #expect(sub == finder.project(of: root + "/trees/three"))
    #expect(sub.title(1) == "sub")
}

@Test func aDirectoryOutsideGitIsItsOwnProject() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let plain = root + "/plain"
    try makeFolder(plain + "/.git") // empty, so not a repository
    let finder = ProjectFinder()
    #expect(finder.project(of: plain) == Project(path: plain))
    #expect(finder.project(of: root + "/gone") == Project(path: root + "/gone"))

    try FileManager.default.removeItem(atPath: plain + "/.git")
    try makeRepository(plain)
    try makeFolder(plain + "/src")
    #expect(finder.project(of: plain + "/src") == Project(path: plain))

    // A worktree whose repository is gone.
    let orphan = root + "/orphan"
    try makeFolder(orphan)
    try Data("gitdir: \(root)/gone/.git/worktrees/orphan\n".utf8).write(to: URL(fileURLWithPath: orphan + "/.git"))
    #expect(finder.project(of: orphan) == Project(path: orphan))
}
