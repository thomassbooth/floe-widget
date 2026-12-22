import Foundation

public struct FloeError: Error, Equatable {
    public let message: String
    /// What floe had printed before it failed.
    var output = ""
}

/// Runs the floe command. Its calls block, so keep them off the main thread.
public struct Floe: Sendable {
    public let path: String

    /// Apps opened from Finder do not get the shell's PATH, so this looks in
    /// the usual places too. FLOE_WIDGET_BIN overrides them all.
    public static func find(environment: [String: String] = ProcessInfo.processInfo.environment) -> Floe? {
        if let chosen = environment["FLOE_WIDGET_BIN"] { return Floe(path: chosen) }
        let home = NSHomeDirectory()
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/go/bin"]
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return dirs.map { "\($0)/floe" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map(Floe.init(path:))
    }

    public func agents() throws -> [Agent] {
        try Agent.parse(run(["agent", "list", "--json"]))
    }

    /// Focuses the agent's window. If no terminal shows its session, the one
    /// used last switches to it.
    public func focus(_ agent: Agent) throws {
        _ = try run(["focus-window", "--switch", "-t", agent.target])
    }

    /// Whether some terminal is showing the session.
    public func isShown(session: String) throws -> Bool {
        struct Session: Decodable { let name: String; let clients: Int }
        let sessions = try JSONDecoder().decode([Session].self, from: run(["ls", "--json"]))
        return sessions.contains { $0.name == session && $0.clients > 0 }
    }

    /// A process that prints a line whenever an agent changes.
    public func events() -> Process { process(["agent", "events", "--json"]) }

    private func process(_ arguments: [String], environment: [String: String]? = nil) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.environment = Floe.outsideFloe(environment ?? ProcessInfo.processInfo.environment)
        p.standardInput = FileHandle.nullDevice
        return p
    }

    /// Without the variables that make floe act on the window it runs in,
    /// for when the widget itself is started from a floe window.
    public static func outsideFloe(_ environment: [String: String]) -> [String: String] {
        environment.filter { !["FLOE", "FLOE_PANE", "FLOE_BIN"].contains($0.key) }
    }

    func run(_ arguments: [String], environment: [String: String]? = nil) throws -> Data {
        let p = process(arguments, environment: environment)
        let (out, err) = (Pipe(), Pipe())
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { throw FloeError(message: "Cannot run \(path)") }
        // floe's errors are a line or two, so they cannot fill their pipe
        // while this waits for the output.
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let complaint = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let text = String(decoding: complaint, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw FloeError(message: text.hasPrefix("floe: ") ? String(text.dropFirst(6)) : text,
                            output: String(decoding: data, as: UTF8.self))
        }
        return data
    }
}
