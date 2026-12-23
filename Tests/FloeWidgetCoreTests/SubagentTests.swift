import Foundation
import Testing
@testable import FloeWidgetCore

private let start = Date(timeIntervalSince1970: 1_797_948_000)

private func subagent(_ name: String, _ state: Status, minutes: Double = 4) -> Subagent {
    Subagent(kind: nil, description: name, state: state, since: start.addingTimeInterval(-minutes * 60), message: nil)
}

@Test func subagentsNeedOnlyAState() throws {
    func parse(_ subagents: String) throws -> [Subagent]? {
        try Agent.parse(Data("""
            [{"target":"main:1","session":"main","window":1,"pane":1,"label":"","kind":"claude","state":"idle","status":"idle",
              "message":""\(subagents)}]
            """.utf8))[0].subagents
    }
    #expect(try parse("") == nil)
    let list = try #require(try parse("""
        ,"subagents":[
          {"id":"a1","kind":"Explore","description":"Find the parser","state":"blocked","since":"2026-12-22T18:00:00.5+04:00","message":"May I?"},
          {"kind":"Explore","state":"working","since":"2026-12-22T18:00:00+04:00"},
          {"state":"idle","since":"2026-12-22T18:00:00+04:00"},
          {"state":"idle","failed":true,"since":"2026-12-22T18:00:00+04:00"}]
        """))
    #expect(list.map(\.title) == ["Find the parser", "Explore", "subagent", "subagent"])
    #expect(list.map(\.detail) == ["Explore", nil, nil, nil])
    #expect(list.map(\.isFinished) == [false, false, true, true])
    #expect(list.map(\.status) == [.blocked, .working, .idle, .failed])
    #expect(list[0].since == start)
    #expect(list[0].message == "May I?")
}

@Test func subagentsThatFitAllShowInFloesOrder() {
    let four = [subagent("a", .idle), subagent("b", .working), subagent("c", .blocked), subagent("d", .working)]
    let lines = SubagentLines(four)
    #expect(lines.shown == four)
    #expect(lines.more == 0)
    #expect(lines.count == 4)
    #expect(SubagentLines([]).count == 0)
}

@Test func tooManySubagentsLeaveOutTheLeastWanted() {
    let finished = [subagent("old", .idle, minutes: 3), subagent("new", .idle, minutes: 1)]
    let lines = SubagentLines(finished + [subagent("a", .working), subagent("b", .idle, minutes: 2), subagent("c", .blocked)])
    #expect(lines.shown.map(\.title) == ["new", "a", "c"])
    #expect(lines.more == 2)
    #expect(!lines.moreBlocked)
    #expect(lines.count == 4)

    let blocked = SubagentLines((1...8).map { subagent("\($0)", .blocked) })
    #expect(blocked.shown.map(\.title) == ["1", "2", "3"])
    #expect(blocked.more == 5)
    #expect(blocked.moreBlocked)
}

@Test func subagentsKeepToTheLinesTheyHave() {
    let three = ["a", "b", "c"].map { subagent($0, .working) }
    let two = SubagentLines(three, limit: 2)
    #expect(two.shown.map(\.title) == ["a"])
    #expect(two.more == 2)
    #expect(SubagentLines(three, limit: 1).shown.isEmpty)
    #expect(SubagentLines(three, limit: 1).more == 3)
    #expect(SubagentLines(three, limit: 0).count == 0)
}
