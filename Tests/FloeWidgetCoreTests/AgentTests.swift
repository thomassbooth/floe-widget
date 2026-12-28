import Foundation
import Testing
@testable import FloeWidgetCore

private func agent(_ pane: Int, _ status: String, since: String = "2026-12-22T18:00:00+04:00") -> String {
    """
    {"target":"main:\(pane)","session":"main","window":\(pane),"pane":\(pane),"label":"","kind":"claude",
     "state":"idle","status":"\(status)","since":"\(since)","message":""}
    """
}

private func parse(_ agents: String...) throws -> [Agent] {
    try Agent.parse(Data("[\(agents.joined(separator: ","))]".utf8))
}

@Test func readsTimesWithAndWithoutFractions() throws {
    let agents = try parse(agent(1, "idle", since: "2026-12-22T18:00:00.786984+04:00"), agent(2, "idle"))
    #expect(agents[0].since == agents[1].since)
    #expect(agents[0].since == Date(timeIntervalSince1970: 1_797_948_000))
}

@Test func anUnnamedWindowShowsItsKind() throws {
    #expect(try parse(agent(1, "idle"))[0].name == "claude")
}

@Test func whatNeedsYouComesFirstLongestWaitingFirst() throws {
    let agents = try parse(
        agent(1, "idle"), agent(2, "working"), agent(3, "blocked", since: "2026-12-22T18:05:00+04:00"),
        agent(4, "done"), agent(5, "blocked"), agent(6, "quiet"), agent(7, "failed"))
    #expect(Agent.byUrgency(agents).map(\.pane) == [5, 3, 7, 4, 6, 2, 1])
}

@Test func readsWhatAnAgentSaysItIsDoing() throws {
    func doing(_ text: String) throws -> String? {
        try parse(agent(1, "working").replacingOccurrences(of: "\"message\"", with: "\"description\":\"\(text)\",\"message\""))[0].doing
    }
    #expect(try doing("Fixing the redirect") == "Fixing the redirect")
    #expect(try doing("") == nil)
    // Its name already says so.
    #expect(try doing("claude") == nil)
    #expect(try parse(agent(1, "working"))[0].doing == nil)
}

@Test func anUnknownStatusDoesNotCostTheList() throws {
    #expect(try parse(agent(1, "working"), agent(2, "pondering")).map(\.status) == [.working, .quiet])
}

@Test func onlyAnAgentThatMayBeAskingTakesNoPrompt() throws {
    let agents = try parse(agent(1, "blocked"), agent(2, "quiet"), agent(3, "failed"), agent(4, "done"), agent(5, "idle"))
    #expect(agents.filter(\.mayBeAsking).map(\.pane) == [1, 2])
}

@Test func summaryLeavesOutIdleAgents() throws {
    #expect(Status.summary(try parse(agent(1, "working"), agent(2, "blocked"), agent(3, "idle")).map(\.status)) == "? 1  • 1")
    #expect(Status.summary(try parse(agent(1, "idle"), agent(2, "asks leader")).map(\.status)) == "")
}

@Test func agesAreRough() {
    let now = Date()
    for (seconds, want) in [(-5.0, "now"), (59, "now"), (60, "1m"), (3599, "59m"), (7300, "2h"), (200_000, "2d")] {
        #expect(age(since: now.addingTimeInterval(-seconds), now: now) == want)
    }
}

@Test func childrenDoNotThinkTheyAreInsideFloe() {
    #expect(Floe.outsideFloe(["FLOE": "x", "FLOE_PANE": "1", "HOME": "/h"]) == ["HOME": "/h"])
}
