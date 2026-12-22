import AppKit
import FloeWidgetCore

/// Finds and opens the terminal that floe runs in.
enum Terminal {
    /// Goes to an agent's window. Blocks, so call it off the main thread.
    static func show(_ agent: Agent, floe: Floe) throws {
        try floe.focus(agent)
        let app = running()
        // Still not shown means floe has no terminal to switch to it.
        if try !floe.isShown(session: agent.session) {
            try open(session: agent.session, floe: floe, in: app)
        }
        DispatchQueue.main.async { app?.activate() }
    }

    /// The app that a floe client runs in, found by walking up from it.
    private static func running() -> NSRunningApplication? {
        let ps = Process()
        let pipe = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axo", "pid=,ppid=,args="]
        ps.standardOutput = pipe
        guard (try? ps.run()) != nil else { return nil }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        ps.waitUntilExit()

        var parents: [pid_t: pid_t] = [:]
        var clients: [pid_t] = []
        for line in text.split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard f.count >= 3, let pid = pid_t(f[0]), let parent = pid_t(f[1]) else { continue }
            parents[pid] = parent
            let command = f[2].split(separator: "/").last
            let argument = f.count > 3 ? f[3].split(separator: " ").first : nil
            if command == "floe", argument == nil || argument == "attach" || argument == "new" {
                clients.append(pid)
            }
        }
        for client in clients {
            var pid = client
            while let parent = parents[pid], parent > 1 {
                if let app = NSRunningApplication(processIdentifier: parent), app.activationPolicy == .regular {
                    return app
                }
                pid = parent
            }
        }
        return nil
    }

    private static func open(session: String, floe: Floe, in app: NSRunningApplication?) throws {
        let wezterm = (app?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.github.wez.wezterm"))?
            .appendingPathComponent("Contents/MacOS/wezterm")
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
