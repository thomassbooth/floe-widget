import AppKit
import FloeWidgetCore

/// Finds and opens the terminal that floe runs in.
enum Terminal {
    /// Goes to an agent's window. Blocks, so call it off the main thread.
    static func show(_ agent: Agent, floe: Floe) throws {
        try show(target: agent.target, session: agent.session, floe: floe)
    }

    static func show(target: String, session: String, floe: Floe) throws {
        if let client = try floe.show(target: target) {
            raise(client: client)
        } else {
            try open(session: session, floe: floe)
        }
    }

    /// Brings the terminal that a floe client runs in to the front.
    private static func raise(client: pid_t) {
        guard let ps = output(of: "/bin/ps", ["-axo", "pid=,ppid=,tty="]) else { return }
        let processes = ProcessTable(ps: String(decoding: ps, as: UTF8.self))
        let app = processes.ancestors(of: client).lazy
            .compactMap(NSRunningApplication.init(processIdentifier:))
            .first { $0.activationPolicy == .regular }
        guard let app else { return }
        // The app alone would come up on whichever tab it had in front, which
        // need not be floe's. WezTerm has no way to raise one of its windows
        // over another, so that is left as it was.
        if app.bundleIdentifier == WezTerm.bundleID, let tty = processes.tty(of: client) {
            activatePane(on: tty, of: app)
        }
        DispatchQueue.main.async { app.activate() }
    }

    private static func activatePane(on tty: String, of app: NSRunningApplication) {
        guard let wezterm = app.bundleURL.map(command) else { return }
        var environment = ProcessInfo.processInfo.environment
        // Several WezTerms can run; ask the one that floe is in.
        environment["WEZTERM_UNIX_SOCKET"] = NSHomeDirectory() + "/.local/share/wezterm/gui-sock-\(app.processIdentifier)"
        let cli = ["cli", "--no-auto-start"]
        guard let list = output(of: wezterm.path, cli + ["list", "--format", "json"], environment),
              let pane = try? WezTerm.pane(on: tty, in: list) else { return }
        _ = output(of: wezterm.path, cli + ["activate-pane", "--pane-id", String(pane)], environment)
    }

    private static func command(in bundle: URL) -> URL {
        bundle.appendingPathComponent("Contents/MacOS/wezterm")
    }

    /// What a command prints, or nil if it fails.
    private static func output(of path: String, _ arguments: [String], _ environment: [String: String]? = nil) -> Data? {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        if let environment { p.environment = environment }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }

    private static func open(session: String, floe: Floe) throws {
        let wezterm = NSWorkspace.shared.urlForApplication(withBundleIdentifier: WezTerm.bundleID).map(command)
        if let wezterm, FileManager.default.isExecutableFile(atPath: wezterm.path) {
            let p = Process()
            p.executableURL = wezterm
            p.arguments = ["start", "--", floe.path, "attach", session]
            p.environment = Floe.outsideFloe(ProcessInfo.processInfo.environment)
            try p.run()
            return
        }
        // Every Mac opens a .command file in some terminal.
        let quoted = [floe.path, "attach", session]
            .map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("floe-attach-\(UUID().uuidString).command")
        try "#!/bin/sh\nrm -f \"$0\"\nexec \(quoted)\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        NSWorkspace.shared.open(script)
    }
}
