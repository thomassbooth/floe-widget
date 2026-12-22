import Foundation
import Testing
@testable import FloeWidgetCore

@Test func commandsSplitAtSpacesOutsideQuotes() throws {
    for (command, want) in [
        ("claude", ["claude"]),
        ("  claude   --model opus\t", ["claude", "--model", "opus"]),
        (#"a "b c" 'd "e"' f"g h"i"#, ["a", "b c", #"d "e""#, "fg hi"]),
        (#"a "" ''"#, ["a", "", ""]),
        (#"a\ b "c\"d\\e\n" 'f\g' h\"#, ["a b", #"c"d\e\n"#, #"f\g"#, #"h\"#]),
        ("a $HOME; `id` ~ * | b", ["a", "$HOME;", "`id`", "~", "*", "|", "b"]),
        (" ", []),
    ] {
        #expect(try Start.words(command) == want)
    }
    #expect(throws: FloeError(message: "The command has a ' that is never closed")) { try Start.words("claude 'a") }
}

@Test func argumentsLeaveOutWhatIsNotSet() throws {
    #expect(try Start(folder: "/a b", branch: " ", prompt: "\n", command: "claude").arguments()
        == ["agent", "start", "--no-focus", "--dir", "/a b", "--", "claude"])
    #expect(try Start(folder: "/a", branch: " fix ", prompt: "--do\nit ", command: "claude --wait", session: "2").arguments()
        == ["agent", "start", "--no-focus", "--dir", "/a", "--session", "2", "--worktree", "fix",
            "--prompt", "--do\nit", "--", "claude", "--wait"])
    #expect(throws: FloeError.self) { try Start(folder: "/a", command: " ").arguments() }
    #expect(throws: FloeError.self) { try Start(folder: "/a", command: "'' a").arguments() }
}

@Test func recentFoldersAreNewestFirstWithoutRepeats() {
    #expect(Start.recent(["/a", "/b", "/c"], adding: "/b") == ["/b", "/a", "/c"])
    #expect(Start.recent((1...8).map { "/\($0)" }, adding: "/9") == ["/9"] + (1...7).map { "/\($0)" })
}

/// A directory of its own for a test's scripts and startup files.
private func scratch(_ files: [String: String]) throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("floe-widget-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, text) in files {
        let file = dir.appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    }
    return dir.path
}

private func start(with script: String) throws -> Started {
    let dir = try scratch(["floe": "#!/bin/sh\n" + script])
    defer { try? FileManager.default.removeItem(atPath: dir) }
    return try Floe(path: dir + "/floe").start(Start(folder: "/", command: "claude"), environment: ["GREETING": "hi"])
}

@Test func anAgentThatStartedButWasNotPromptedIsNotAFailure() throws {
    #expect(try start(with: #"[ "$GREETING" = hi ] && echo main:9"#) == .ready)
    #expect(throws: FloeError(message: "made a worktree in /w\nfloe is not running")) {
        try start(with: "echo 'floe: made a worktree in /w' >&2; echo 'floe: floe is not running' >&2; exit 1")
    }
    #expect(try start(with: "echo main:9; echo 'floe: made a worktree in /w' >&2; echo 'floe: main:9: the agent is blocked' >&2; exit 4")
        == .unprompted(target: "main:9", reason: "the agent is blocked"))
    #expect(throws: FloeError(message: "The command exited before it could be prompted")) {
        try start(with: "echo main:9; echo 'floe: main:9: the window closed' >&2; exit 3")
    }
}

private func environment(zshrc: String, zprofile: String = "", timeout: TimeInterval = 10) throws -> [String: String] {
    let dir = try scratch([".zshrc": zshrc, ".zprofile": zprofile])
    defer { try? FileManager.default.removeItem(atPath: dir) }
    return Floe.shellEnvironment(shell: "/bin/zsh", inheriting: [
        "HOME": dir, "ZDOTDIR": dir, "PATH": "/usr/bin:/bin", "TMPDIR": "/own", "FLOE_PANE": "3",
    ], timeout: timeout)
}

@Test func theEnvironmentComesFromTheStartupFiles() throws {
    let found = try environment(
        zshrc: "echo noise; echo A=wrong; export PATH=/rc:$PATH TMPDIR=/other XDG_RUNTIME_DIR=/other",
        zprofile: "export PATH=/profile:$PATH LINES_OF='a\nB=b=c'")
    // The Mac's own startup files add to it as well.
    let path = found["PATH"]?.split(separator: ":") ?? []
    #expect(path.first == "/rc" && path.contains("/profile"))
    #expect(found["LINES_OF"] == "a\nB=b=c")
    #expect(found["TMPDIR"] == "/own")
    for name in ["A", "B", "XDG_RUNTIME_DIR", "FLOE_PANE", "PWD", "SHLVL"] { #expect(found[name] == nil) }
}

@Test func aProgramLeftRunningDoesNotHoldItUp() throws {
    let began = Date()
    #expect(try environment(zshrc: "sleep 5 &!\nexport A=1")["A"] == "1")
    #expect(Date().timeIntervalSince(began) < 4)
}

@Test func startupFilesThatHangOrExitLeaveTheLoginOnes() throws {
    for zshrc in ["sleep 30", "exit 1", "exec true"] {
        #expect(try environment(zshrc: zshrc, zprofile: "export A=1", timeout: 2)["A"] == "1")
    }
}

@Test func anUnusableShellLeavesTheUsualPlaces() {
    let found = Floe.shellEnvironment(shell: "/usr/bin/false", inheriting: ["PATH": "/usr/bin", "A": "1"])
    #expect(found["A"] == "1")
    #expect(found["PATH"]?.hasPrefix("/usr/bin:/opt/homebrew/bin:") == true)
}
