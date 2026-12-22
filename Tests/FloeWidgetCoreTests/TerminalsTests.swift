import Foundation
import Testing
@testable import FloeWidgetCore

private let table = ProcessTable(ps: """
    1     0 ??
  500     1 ??
  600   500 ttys000
31104   600 ttys000
""")

@Test func findsTheTerminalAboveAClient() {
    #expect(table.ancestors(of: 31104) == [600, 500])
    #expect(table.tty(of: 31104) == "/dev/ttys000")
    #expect(table.tty(of: 500) == nil)
    #expect(table.ancestors(of: 7) == [])
}

@Test func findsTheWezTermPaneOnATTY() throws {
    let list = Data("""
    [{"window_id":0,"tab_id":0,"pane_id":3,"tty_name":"/dev/ttys000"},
     {"window_id":1,"tab_id":4,"pane_id":8,"tty_name":"/dev/ttys004"},
     {"window_id":1,"tab_id":5,"pane_id":9,"tty_name":null}]
    """.utf8)
    #expect(try WezTerm.pane(on: "/dev/ttys004", in: list) == 8)
    #expect(try WezTerm.pane(on: "/dev/ttys009", in: list) == nil)
}

/// A stand-in for floe that runs a line of shell.
private func fakeFloe(_ script: String) throws -> Floe {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("fake-floe-\(UUID().uuidString)")
    try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    return Floe(path: file.path)
}

@Test func showingAnAgentSaysWhichClientShowsIt() throws {
    let agent = try Agent.parse(Data("""
    [{"target":"random:1","session":"random","window":1,"pane":1,"label":"","kind":"claude",
      "state":"idle","status":"idle","since":"2026-12-22T18:00:00+04:00","message":""}]
    """.utf8))[0]

    let shown = try fakeFloe(#"[ "$*" = "focus-window --switch --json -t random:1" ] && echo '{"client_pid":42}'"#)
    #expect(try shown.show(target: agent.target) == 42)
    #expect(try fakeFloe(#"echo '{"client_pid":null}'"#).show(target: agent.target) == nil)

    let old = try fakeFloe("echo 'floe: focus-window: flag provided but not defined: -json' >&2; exit 2")
    #expect(throws: Floe.tooOld) { try old.show(target: agent.target) }
}
