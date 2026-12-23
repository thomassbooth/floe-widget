import Foundation
import Testing
@testable import FloeWidgetCore

private let rule = String(repeating: "─", count: 104)

private func tidy(_ lines: String..., mayBeAsking: Bool = false) -> [String] {
    tidyScreen(lines.joined(separator: "\n"), mayBeAsking: mayBeAsking).components(separatedBy: "\n")
}

@Test func blankLinesAndTrailingSpacesGo() {
    #expect(tidy("", "  ", "one  ", "", "   ", "", "  two", "", "") == ["one", "", "  two"])
    #expect(tidyScreen("\n  \n\n", mayBeAsking: false) == "")
}

@Test func rulesAreShortened() {
    let short = "────────"
    #expect(tidy("a", rule, "b") == ["a", short, "b"])
    #expect(tidy("\(rule) plan \(rule)") == ["\(short) plan \(short)"])
    #expect(tidy(String(repeating: "=", count: 80)) == ["========"])
    #expect(tidy("─" + String(repeating: "s", count: 102) + "─") == [short])
    #expect(tidy("─" + String(repeating: ")", count: 102) + "─") == [short])
}

@Test func tableEdgesFitOnALineButTheirRowsAreKept() {
    let edge = "┌" + Array(repeating: String(repeating: "─", count: 20), count: 5).joined(separator: "┬") + "┐"
    let row = "│ name │ what it does │"
    let lines = tidy(edge, row)
    #expect(lines[0] == "┌────────┬────────┬─────")
    #expect(lines[1] == row)
}

@Test func wideGapsShrinkButIndentationStays() {
    #expect(tidy(String(repeating: " ", count: 70) + "new task?") == ["        new task?"])
    #expect(tidy("x", "        return 1") == ["x", "        return 1"])
}

@Test func ordinaryTextIsLeftAlone() {
    let lines = ["⏺ Ran --verbose; a_b == c ** 2", "  - ❯ is a prompt", "0000000000000000000000000000"]
    #expect(tidyScreen(lines.joined(separator: "\n"), mayBeAsking: false) == lines.joined(separator: "\n"))
}

@Test func theInputBoxAndItsStatusLinesGo() {
    #expect(tidy("done", "", rule, "❯ ", rule, "  ctx 31%", "  auto mode on") == ["done"])
    #expect(tidy("done", rule, "❯ a draft", rule, "", "  ctx 31%") == ["done"])
    let odd = "─" + String(repeating: "s", count: 102) + "─"
    #expect(tidy("done", odd, "❯\u{a0}", odd, "  ctx 31%") == ["done"])
}

@Test func aBlockedAgentKeepsEverything() {
    #expect(tidy("Go on?", rule, "❯ Yes", rule, "  No", mayBeAsking: true).count == 5)
}

// The agent's status can lag behind its screen, so a question has to survive
// without it too.
@Test func questionsAreNeverTakenForTheInputBox() {
    let permission = tidy(rule, " Bash command", "   rm x", " Do you want to proceed?", " ❯ 1. Yes", "   2. No", "", " Esc to cancel")
    #expect(permission.contains(" ❯ 1. Yes") && permission.contains("   2. No"))
    #expect(tidy("Which?", rule, "❯ 1. This", rule, "  2. That").count == 5)
    #expect(tidy("Which?", rule, "❯ This", rule, "  2. That").count == 5)
    #expect(tidy("Which?", rule, "❯ This", "  That", rule, "  Enter to select").count == 6)
    #expect(tidy("Which?", rule, "❯ ", rule, "❯ Yes", "  No").count == 6)
}

@Test func onlyABoxAtTheEndCounts() {
    let output = (1...13).map { "line \($0)" }.joined(separator: "\n")
    #expect(tidy(rule, "❯ ls", rule, output).count == 16)
}

@Test func readsTheAgentsScreen() throws {
    // echo prints the arguments it is given.
    let agent = try Agent.parse(Data("""
    [{"target":"main:3","session":"main","window":3,"pane":3,"label":"","kind":"claude","status":"idle","message":""}]
    """.utf8))[0]
    #expect(try Floe(path: "/bin/echo").screen(of: agent) == "agent read main:3 --lines 40")
}
