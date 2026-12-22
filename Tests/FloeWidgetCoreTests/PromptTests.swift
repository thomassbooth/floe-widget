import Foundation
import Testing
@testable import FloeWidgetCore

@Test(arguments: ["fix it", "- fix it", "--wait", "--", "one\n\n- two", "$(id) 'a' \"b\" `c` \\n"])
func aPromptIsOneArgumentAfterTheFlags(text: String) {
    #expect(Floe.promptArguments(target: "main:2", text: text) == ["agent", "prompt", "--", "main:2", text])
}

@Test func aPromptIsTrimmedButKeepsItsLines() {
    #expect(Floe.promptText(" \n one\n\n  two \n") == "one\n\n  two")
    #expect(Floe.promptText(" \n\t ") == nil)
    #expect(Floe.promptText("") == nil)
}

/// Runs a script in place of floe, to see what a real process is given.
private func withFloe(_ script: String, _ body: (Floe, URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let command = dir.appendingPathComponent("floe")
    try "#!/bin/sh\n\(script)\n".write(to: command, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command.path)
    try body(Floe(path: command.path), dir)
}

private func anAgent() throws -> Agent {
    try Agent.parse(Data("""
    [{"target":"my work:2","session":"my work","window":2,"pane":2,"label":"","kind":"claude","status":"idle","message":""}]
    """.utf8))[0]
}

@Test func aPromptReachesFloeUnchanged() throws {
    try withFloe(#"printf '%s\0' "$@" > "$(dirname "$0")/args""#) { floe, dir in
        let text = "- keep $HOME\n\n'as' \"it\" is ✓"
        try floe.prompt(anAgent(), text)
        let args = try String(contentsOf: dir.appendingPathComponent("args"), encoding: .utf8)
        #expect(args == ["agent", "prompt", "--", "my work:2", text, ""].joined(separator: "\0"))
    }
}

@Test func aRefusedPromptSaysWhy() throws {
    try withFloe("echo 'floe: the agent is blocked' >&2; exit 4") { floe, _ in
        #expect(throws: FloeError(message: "the agent is blocked")) { try floe.prompt(anAgent(), "yes") }
    }
}
