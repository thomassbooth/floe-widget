import Foundation
import Testing
@testable import FloeWidgetCore

private let one = """
{"id":"q1","kind":"choice","items":[{"header":"Library","text":"Which library?","multi":false,"free_text":true,
 "options":[{"label":"A","description":"The first"},{"label":"B"}]}]}
"""
private let two = """
{"id":"q2","kind":"choice","items":[
 {"text":"Which?","options":[{"label":"A"},{"label":"B"}]},
 {"text":"Any of?","multi":true,"free_text":true,"options":[{"label":"A"},{"label":"B"},{"label":"C"}]}]}
"""

private func agent(_ question: String?, status: String = "blocked") throws -> Agent {
    let field = question.map { ",\"question\":\($0)" } ?? ""
    return try Agent.parse(Data("""
    [{"target":"my work:2","session":"my work","window":2,"pane":2,"label":"","kind":"claude",
      "status":"\(status)","message":"asks"\(field)}]
    """.utf8))[0]
}

private func question(_ json: String) throws -> Question { try #require(try agent(json).asked) }

@Test func readsAQuestion() throws {
    let q = try question(one)
    #expect(q.id == "q1" && q.kind == .choice && q.takesOneChoice)
    #expect(q.items[0].header == "Library" && q.items[0].freeText && !q.items[0].multi)
    #expect(q.items[0].options.map(\.label) == ["A", "B"])
    #expect(q.items[0].options.map(\.description) == ["The first", ""])
}

@Test func saysWhatAnAgentAsksRatherThanThatItNeedsPermission() throws {
    #expect(try agent(one).wants == "Which library?")
    #expect(try agent(one, status: "working").wants == "asks")
    #expect(try agent(nil).wants == "asks")
    let permission = one.replacingOccurrences(of: "choice", with: "permission")
    #expect(try agent(permission).wants == "asks")
}

@Test func onlyABlockedAgentHasAQuestionToAnswer() throws {
    #expect(try agent(nil).asked == nil)
    #expect(try agent("null").asked == nil)
    #expect(try agent(one, status: "working").asked == nil)
}

@Test(arguments: [
    #"{"id":"q","kind":"riddle","items":[{"text":"?","free_text":true}]}"#,
    #"{"id":"q","kind":"choice","items":[]}"#,
    #"{"id":"q","kind":"choice","items":[{"text":"no way to answer"}]}"#,
    #"{"id":"","kind":"choice","items":[{"text":"?","free_text":true}]}"#,
    #"{"kind":"choice","items":[{"text":"?","free_text":true}]}"#,
    #"{"id":"q","kind":"choice","items":[{"text":"?","options":[{"label":"A"},{}]}]}"#,
    #"{"id":"q","kind":"permission","items":[{"text":"ls","options":[{"label":"A","in_window":true}]}]}"#,
    #""what?""#,
])
func aQuestionItCannotReadLeavesTheAgentListed(json: String) throws {
    #expect(try agent(json).asked == nil)
}

@Test func optionsCountFromOneAndGoInOrder() throws {
    var answer = Answer(to: try question(two))
    #expect(answer.arguments == nil && answer.answered == 0)
    answer.choose(0, of: 0)
    answer.choose(1, of: 0)
    #expect(answer.arguments == nil && answer.answered == 1 && !answer.isComplete)
    for option in [2, 1, 0, 1] { answer.choose(option, of: 1) }
    #expect(answer.isComplete)
    #expect(Floe.answerArguments(target: "my work:2", answer: answer)
        == ["agent", "answer", "--id", "q2", "--", "my work:2", "2", "1,3"])
}

@Test func anOptionForTheWindowOnlyIsNeverTheAnswer() throws {
    let q = try question("""
    {"id":"q","kind":"permission","items":[{"text":"ls","dir":"/work/shop",
     "options":[{"label":"Always","in_window":true},{"label":"Yes"}]}]}
    """)
    #expect(q.items[0].dir == "/work/shop" && q.items[0].options.map(\.inWindow) == [true, false])
    var answer = Answer(to: q)
    answer.choose(0, of: 0)
    #expect(answer.arguments == nil)
    // The others keep the numbers that floe gives them.
    answer.choose(1, of: 0)
    answer.choose(0, of: 0)
    #expect(answer.arguments == ["2"])
}

@Test func typingAndChoosingTakeEachOthersPlace() throws {
    var answer = Answer(to: try question(two))
    answer.choose(0, of: 0)
    answer.choose(0, of: 1)
    answer.type("neither", for: 1)
    #expect(answer.arguments == ["1", "text:neither"] && !answer.isChosen(0, of: 1))
    answer.choose(2, of: 1)
    #expect(answer.arguments == ["1", "3"] && !answer.usesTyped(for: 1))
    // As a text field does when it gets the keyboard.
    answer.type("neither", for: 1)
    #expect(answer.arguments == ["1", "3"])
    // The text was kept, for when nothing is chosen.
    answer.choose(2, of: 1)
    #expect(answer.arguments == ["1", "text:neither"])
}

@Test func aTypedAnswerIsOneLine() throws {
    var answer = Answer(to: try question(one))
    answer.type(" \n ", for: 0)
    #expect(answer.arguments == nil)
    answer.type(" - use\n\n 2, not $HOME \r\n", for: 0)
    #expect(answer.arguments == ["text:- use 2, not $HOME"])
}

@Test func anAnswerIsSentOnce() throws {
    let (q, other) = (try question(one), try question(two))
    var answers = Answers()
    var answer = answers.draft(for: q, of: 2)
    let first = answers.begin(answer, for: 2)
    #expect(!first)
    answer.choose(1, of: 0)
    let second = answers.begin(answer, for: 2)
    #expect(second)
    let third = answers.begin(answer, for: 2)
    #expect(!third)
    // floe may still be typing it, so nothing else goes to this agent.
    #expect(!answers.canSend(to: other, of: 2))
    #expect(answers.canSend(to: q, of: 3))
    answers.finish(answer, for: 2, problem: nil)
    let fourth = answers.begin(answer, for: 2)
    #expect(!fourth)
    #expect(answers.canSend(to: other, of: 2))
    answers.reopen(answer, for: 2)
    #expect(answers.canSend(to: q, of: 2))
}

@Test func aRefusedAnswerCanBeChangedAndSentAgain() throws {
    let q = try question(one)
    var answers = Answers()
    var answer = answers.draft(for: q, of: 2)
    answer.type("C", for: 0)
    answers.keep(answer, for: 2)
    let first = answers.begin(answer, for: 2)
    #expect(first)
    answers.finish(answer, for: 2, problem: "the question changed")
    #expect(answers.delivery(for: q, of: 2) == .failed(answer, "the question changed"))
    #expect(answers.draft(for: q, of: 2) == answer)
    answers.keep(answer, for: 2)
    #expect(answers.delivery(for: q, of: 2) == nil)
    let second = answers.begin(answer, for: 2)
    #expect(second)
}

@Test func anotherQuestionStartsAfresh() throws {
    let q = try question(one)
    // The same id, but not what was on show.
    let changed = try question(one.replacingOccurrences(of: "The first", with: "Another"))
    var answers = Answers()
    var answer = answers.draft(for: q, of: 2)
    answer.type("C", for: 0)
    answers.keep(answer, for: 2)
    let first = answers.begin(answer, for: 2)
    #expect(first)
    answers.finish(answer, for: 2, problem: "no")
    for next in [try question(two), changed] {
        #expect(answers.draft(for: next, of: 2) == Answer(to: next))
        #expect(answers.delivery(for: next, of: 2) == nil)
    }
}

@Test func aClickRightAfterAMoveIsNotMeant() {
    let now = Date()
    var aim = Aim(at: now)
    #expect(!aim.isGood(at: now.addingTimeInterval(0.4)))
    #expect(aim.isGood(at: now.addingTimeInterval(0.6)))
    aim.lose(at: now.addingTimeInterval(1))
    #expect(!aim.isGood(at: now.addingTimeInterval(1.2)))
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

@Test func anAnswerReachesFloeUnchanged() throws {
    try withFloe(#"printf '%s\0' "$@" > "$(dirname "$0")/args""#) { floe, dir in
        let agent = try agent(one)
        var answer = Answer(to: try #require(agent.asked))
        answer.type("- keep $HOME 'as' \"it\" is ✓", for: 0)
        try floe.answer(agent, with: answer)
        let args = try String(contentsOf: dir.appendingPathComponent("args"), encoding: .utf8)
        #expect(args == ["agent", "answer", "--id", "q1", "--", "my work:2", "text:- keep $HOME 'as' \"it\" is ✓", ""]
            .joined(separator: "\0"))
    }
}

@Test func aRefusedAnswerSaysWhy() throws {
    try withFloe("echo 'floe: the question changed' >&2; exit 1") { floe, _ in
        let agent = try agent(one)
        var answer = Answer(to: try #require(agent.asked))
        answer.choose(0, of: 0)
        #expect(throws: FloeError(message: "the question changed")) { try floe.answer(agent, with: answer) }
    }
}
