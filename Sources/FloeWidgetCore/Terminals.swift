import Foundation

/// The processes running now, to find the terminal a floe client is in.
public struct ProcessTable {
    private struct Entry { let parent: pid_t; let tty: String? }
    private let entries: [pid_t: Entry]

    /// Reads what `ps -axo pid=,ppid=,tty=` prints.
    public init(ps text: String) {
        var entries: [pid_t: Entry] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: " ")
            guard f.count == 3, let pid = pid_t(f[0]), let parent = pid_t(f[1]) else { continue }
            entries[pid] = Entry(parent: parent, tty: f[2] == "??" ? nil : "/dev/\(f[2])")
        }
        self.entries = entries
    }

    public func tty(of pid: pid_t) -> String? { entries[pid]?.tty }

    /// The processes above pid, nearest first.
    public func ancestors(of pid: pid_t) -> [pid_t] {
        var out: [pid_t] = []
        var pid = pid
        while let parent = entries[pid]?.parent, parent > 1, !out.contains(parent) {
            out.append(parent)
            pid = parent
        }
        return out
    }
}

public enum WezTerm {
    public static let bundleID = "com.github.wez.wezterm"

    /// The pane on a tty, from what `wezterm cli list --format json` prints.
    public static func pane(on tty: String, in list: Data) throws -> Int? {
        struct Pane: Decodable {
            let id: Int
            let tty: String?
            enum CodingKeys: String, CodingKey { case id = "pane_id", tty = "tty_name" }
        }
        return try JSONDecoder().decode([Pane].self, from: list).first { $0.tty == tty }?.id
    }
}
