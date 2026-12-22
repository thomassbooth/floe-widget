import Foundation

/// An agent to start.
public struct Start: Equatable {
    public var folder: String
    /// Runs it in a worktree of this branch, unless empty.
    public var branch: String
    public var prompt: String
    public var command: String
    /// Nil is the session used last.
    public var session: String?

    public init(folder: String, branch: String = "", prompt: String = "", command: String, session: String? = nil) {
        self.folder = folder
        self.branch = branch
        self.prompt = prompt
        self.command = command
        self.session = session
    }

    func arguments() throws -> [String] {
        let words = try Start.words(command)
        guard let program = words.first, !program.isEmpty else { throw FloeError(message: "Name a command to run") }
        // Starting from the desktop leaves the focused window alone; the new
        // agent shows up in the list.
        var arguments = ["agent", "start", "--no-focus", "--dir", folder]
        if let session { arguments += ["--session", session] }
        let branch = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        if !branch.isEmpty { arguments += ["--worktree", branch] }
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prompt.isEmpty { arguments += ["--prompt", prompt] }
        return arguments + ["--"] + words
    }

    /// Splits a command at spaces, as a shell does, but nothing more: quotes
    /// and backslashes work, while $, ~, * and the rest are plain text.
    static func words(_ command: String) throws -> [String] {
        var words: [String] = []
        // Nil between words, so that "" is still a word.
        var word: String?
        var quote: Character?
        var rest = command[...]
        while let c = rest.popFirst() {
            if let open = quote {
                if c == open {
                    quote = nil
                } else if c == "\\", open == "\"", let next = rest.first, next == "\"" || next == "\\" {
                    word?.append(rest.removeFirst())
                } else {
                    word?.append(c)
                }
            } else if c == "'" || c == "\"" {
                quote = c
                word = word ?? ""
            } else if c.isWhitespace {
                if let done = word { words.append(done) }
                word = nil
            } else if c == "\\", let next = rest.popFirst() {
                word = (word ?? "") + String(next)
            } else {
                word = (word ?? "") + String(c)
            }
        }
        if let quote { throw FloeError(message: "The command has a \(quote) that is never closed") }
        if let word { words.append(word) }
        return words
    }

    /// The folders used last, newest first.
    public static func recent(_ folders: [String], adding folder: String) -> [String] {
        Array(([folder] + folders.filter { $0 != folder }).prefix(8))
    }
}

public enum Started: Equatable {
    case ready
    /// The agent runs, but did not get its prompt.
    case unprompted(target: String, reason: String)
}

extension Floe {
    public func sessions() throws -> [String] {
        struct Session: Decodable { let name: String }
        return try JSONDecoder().decode([Session].self, from: run(["ls", "--json"])).map(\.name)
    }

    /// Starts an agent. With a prompt this waits for it to be ready, which
    /// floe gives a minute.
    public func start(_ start: Start) throws -> Started {
        try self.start(start, environment: Floe.shellEnvironment())
    }

    func start(_ start: Start, environment: [String: String]) throws -> Started {
        let arguments = try start.arguments()
        do {
            _ = try run(arguments, environment: environment)
            return .ready
        } catch let error as FloeError {
            // It may first say that it made a worktree.
            var reason = error.message.replacingOccurrences(of: "\nfloe: ", with: "\n")
            // floe prints the new window's target once it is open, so what
            // fails after that is the prompt.
            let target = error.output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { throw FloeError(message: reason) }
            reason = reason.components(separatedBy: "\n").last ?? reason
            if reason.hasPrefix(target + ": ") { reason.removeFirst(target.count + 2) }
            // Nothing is left running, so this one can be started again.
            if reason == "the window closed" {
                throw FloeError(message: "The command exited before it could be prompted")
            }
            return .unprompted(target: target, reason: reason)
        }
    }

    /// The environment a new terminal would have. floe looks for the command
    /// on the PATH it is given and runs the agent with the rest, and an app
    /// opened from Finder has next to nothing of either.
    static func shellEnvironment(
        shell: String = loginShell(),
        inheriting own: [String: String] = ProcessInfo.processInfo.environment,
        timeout: TimeInterval = 10
    ) -> [String: String] {
        // Many people set their PATH in files that only an interactive shell
        // reads. But those can also hang or run something else instead.
        guard var found = ask(shell, ["-l", "-i", "-c"], own, timeout) ?? ask(shell, ["-l", "-c"], own, timeout) else {
            // Better than nothing, for a shell that takes no such flags.
            var own = own
            own["PATH"] = ([own["PATH"] ?? "/usr/bin:/bin"] + usualPlaces).joined(separator: ":")
            return own
        }
        // These describe the shell that was asked, not the agent's window.
        for name in ["PWD", "OLDPWD", "SHLVL", "_"] { found[name] = nil }
        // floe finds its server by these, so keep to the one the widget lists.
        for name in ["TMPDIR", "XDG_RUNTIME_DIR"] { found[name] = own[name] }
        return found
    }

    private static var usualPlaces: [String] {
        ["/opt/homebrew/bin", "/usr/local/bin", "\(NSHomeDirectory())/.local/bin"]
    }

    private static func loginShell() -> String {
        guard let user = getpwuid(getuid()), let shell = user.pointee.pw_shell, shell.pointee != 0 else { return "/bin/zsh" }
        return String(cString: shell)
    }

    /// Has the shell print its environment; nil if it does not in time.
    private static func ask(_ shell: String, _ flags: [String], _ own: [String: String], _ timeout: TimeInterval) -> [String: String]? {
        // Startup files print things too, so mark where the answer is.
        let mark = UUID().uuidString
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = flags + ["/usr/bin/printf \(mark); /usr/bin/env -0; /usr/bin/printf \(mark)"]
        p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        // What floe's windows have. Some startup files stop without it.
        p.environment = outsideFloe(own).merging(["TERM": "xterm-256color"]) { $1 }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }

        // Not to the end of the output: something that a startup file left
        // running, such as ssh-agent, can hold that open for good.
        let fd = pipe.fileHandleForReading.fileDescriptor
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while output.count < 4 << 20 {
            let left = deadline - ProcessInfo.processInfo.systemUptime
            var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard left > 0, poll(&ready, 1, Int32(left * 1000) + 1) >= 0 else { break }
            guard ready.revents != 0 else { continue }
            let n = read(fd, &buffer, buffer.count)
            guard n > 0 else { break }
            output.append(contentsOf: buffer[..<n])
            if let answer = answer(in: output, between: mark) { return answer }
        }
        // Interactive shells ignore SIGTERM. Take what it was waiting for too.
        if p.isRunning { kill(getpgid(p.processIdentifier) == p.processIdentifier ? -p.processIdentifier : p.processIdentifier, SIGKILL) }
        return nil
    }

    private static func answer(in output: Data, between mark: String) -> [String: String]? {
        let mark = Data(mark.utf8)
        guard let start = output.range(of: mark),
              let end = output.range(of: mark, in: start.upperBound..<output.endIndex) else { return nil }
        var found: [String: String] = [:]
        for entry in output[start.upperBound..<end.lowerBound].split(separator: 0) {
            let pair = String(decoding: entry, as: UTF8.self).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2 { found[String(pair[0])] = String(pair[1]) }
        }
        return found.isEmpty ? nil : found
    }
}
