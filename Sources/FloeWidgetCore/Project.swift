import Foundation

/// What agents are working on: a repository, which every worktree of it
/// belongs to, or a directory outside any.
public struct Project: Hashable, Sendable {
    /// Its main working directory, or a bare repository's own directory.
    public let path: String

    public init(path: String) { self.path = path }

    /// Its last `count` directories, such as "work/api" for 2.
    func title(_ count: Int) -> String {
        if path == Project.home { return "~" }
        let parts = path.split(separator: "/")
        return parts.isEmpty ? path : parts.suffix(count).joined(separator: "/")
    }

    var depth: Int { path == Project.home ? 1 : path.split(separator: "/").count }

    private static let home = resolved(NSHomeDirectory())
}

/// The agents of one project.
public struct AgentGroup: Equatable, Identifiable, Sendable {
    /// Nil for agents whose directory floe does not say, or not yet.
    public let project: Project?
    public let title: String
    /// Its agents, each by itself or with its job.
    public internal(set) var entries: [Entry]

    public var id: String { project?.path ?? "" }
    public var members: [Member] { entries.flatMap(\.members) }
    public var agents: [Agent] { members.map(\.agent) }

    static func groups(of agents: [Agent], project: (String) -> Project) -> [AgentGroup] {
        groups(of: Entry.entries(of: agents), project: project)
    }

    /// Groups in the order of their most urgent entry, which the entries are
    /// in already. Agents without a directory only stand apart when there are
    /// projects to tell apart.
    static func groups(of entries: [Entry], project: (String) -> Project) -> [AgentGroup] {
        var order: [Project?] = []
        var members: [Project?: [Entry]] = [:]
        for entry in entries {
            let key = entry.dir.flatMap { $0.hasPrefix("/") ? project($0) : nil }
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(entry)
        }
        let projects = order.compactMap { $0 }
        let titles = titles(of: projects)
        guard projects.count > 1 else {
            guard !entries.isEmpty else { return [] }
            let title = projects.first.flatMap { titles[$0] } ?? ""
            return [AgentGroup(project: projects.first, title: title, entries: entries)]
        }
        return order.map { project in
            AgentGroup(project: project, title: project.flatMap { titles[$0] } ?? "Other", entries: members[project]!)
        }
    }

    /// Their names, with as many of the directories above as it takes to tell
    /// apart those with the same name.
    static func titles(of projects: [Project]) -> [Project: String] {
        var titles: [Project: String] = [:]
        for same in Dictionary(grouping: projects, by: { $0.title(1) }).values {
            let deepest = same.map(\.depth).max() ?? 1
            let count = (1...max(deepest, 1)).first { n in Set(same.map { $0.title(n) }).count == same.count } ?? deepest
            for project in same { titles[project] = project.title(count) }
        }
        return titles
    }

    /// The new groups, with those that were there before, their entries and
    /// the members of those, still in their old order. Any others follow them.
    public static func keepingPlaces(of old: [AgentGroup], in new: [AgentGroup]) -> [AgentGroup] {
        var groups = inPlace(new, of: old)
        let (entries, members) = (old.flatMap(\.entries), old.flatMap(\.members))
        for i in groups.indices {
            groups[i].entries = inPlace(groups[i].entries, of: entries)
            for j in groups[i].entries.indices {
                groups[i].entries[j].members = inPlace(groups[i].entries[j].members, of: members)
            }
        }
        return groups
    }

    private static func inPlace<T: Identifiable>(_ new: [T], of old: [T]) -> [T] {
        let places = Dictionary(old.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        return new.enumerated().sorted { a, b in
            (places[a.element.id] ?? .max, a.offset) < (places[b.element.id] ?? .max, b.offset)
        }.map(\.element)
    }
}

/// Finds the projects that directories belong to by reading what git leaves
/// in them, which takes no process. It still reads the disk, so keep it off
/// the main thread, and use it from one thread at a time.
public final class ProjectFinder {
    private var known: [String: Project] = [:]

    public init() {}

    /// `proofs` has what floe says of finished jobs, by their ID.
    public func groups(of agents: [Agent], jobs: [Job] = [], proofs: [Job.ID: String] = [:]) -> [AgentGroup] {
        var entries = Entry.entries(of: agents, jobs: jobs)
        for i in entries.indices { entries[i].proof = entries[i].job.flatMap { proofs[$0.id] } }
        let dirs = Set(entries.compactMap(\.dir))
        known = known.filter { dirs.contains($0.key) }
        return AgentGroup.groups(of: entries, project: project(of:))
    }

    func project(of dir: String) -> Project {
        if let project = known[dir] { return project }
        let start = resolved(dir)
        var place = start
        while true {
            if let repository = repository(at: place) {
                let project = Project(path: repository)
                // Only these are kept, as a directory outside git may yet
                // become a repository.
                known[dir] = project
                return project
            }
            if place == "/" || place.isEmpty { return Project(path: start) }
            place = (place as NSString).deletingLastPathComponent
        }
    }

    /// The repository checked out at a directory, if one is.
    private func repository(at dir: String) -> String? {
        let git = join(dir, ".git")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: git, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue {
            return FileManager.default.fileExists(atPath: join(git, "HEAD")) ? dir : nil
        }
        // In a linked worktree or a submodule it is a file that says where
        // the real one is. A worktree's says in turn where the one shared by
        // all worktrees is.
        guard let link = firstLine(of: git), link.hasPrefix("gitdir:") else { return dir }
        let own = join(dir, link.dropFirst(7).trimmingCharacters(in: .whitespaces))
        guard FileManager.default.fileExists(atPath: own) else { return dir }
        let shared = resolved(firstLine(of: join(own, "commondir")).map { join(own, $0) } ?? own)
        // Such as .git, or the .bare that some keep beside their worktrees.
        let name = (shared as NSString).lastPathComponent
        return name.hasPrefix(".") ? (shared as NSString).deletingLastPathComponent : shared
    }

    private func firstLine(of file: String) -> String? {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return nil }
        return text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func join(_ dir: String, _ path: String) -> String {
        path.hasPrefix("/") ? path : (dir as NSString).appendingPathComponent(path)
    }
}

/// The path without symbolic links, so that each place has one path.
private func resolved(_ path: String) -> String {
    guard let real = realpath(path, nil) else { return (path as NSString).standardizingPath }
    defer { free(real) }
    return String(cString: real)
}
