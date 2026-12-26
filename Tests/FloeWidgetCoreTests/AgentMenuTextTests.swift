import Foundation
import Testing
@testable import FloeWidgetCore

private let now = Date(timeIntervalSince1970: 1_797_948_000)

private func agent(_ status: Status, label: String = "fix login", minutes: Double? = 4, message: String = "") -> Agent {
    Agent(target: "main:1", session: "main", window: 1, pane: 1, label: label, kind: "claude", status: status,
          since: minutes.map { now.addingTimeInterval(-$0 * 60) }, message: message)
}

@Test func menuDetailHasStatusAndAge() {
    #expect(agent(.working).menuDetail(now: now) == "claude · working 4m")
    #expect(agent(.idle, minutes: nil).menuDetail(now: now) == "claude · idle")
}

@Test func menuDetailHasTheMessageWhileBlockedOrFailed() {
    #expect(agent(.blocked, message: "May I?").menuDetail(now: now) == "claude · blocked 4m · May I?")
    #expect(agent(.blocked).menuDetail(now: now) == "claude · blocked 4m")
    #expect(agent(.failed, message: "Overloaded").menuDetail(now: now) == "claude · failed 4m · Overloaded")
    #expect(agent(.done, message: "May I?").menuDetail(now: now) == "claude · done 4m")
}

@Test func menuDetailSaysWhatTheAgentIsDoingUnlessItNeedsYou() {
    func detail(_ status: Status, message: String = "") -> String {
        var agent = agent(status, message: message)
        agent.description = "Fixing the redirect"
        return agent.menuDetail(now: now)
    }
    #expect(detail(.working) == "claude · working 4m · Fixing the redirect")
    #expect(detail(.idle) == "claude · idle 4m · Fixing the redirect")
    #expect(detail(.blocked, message: "May I?") == "claude · blocked 4m · May I?")
    #expect(detail(.failed) == "claude · failed 4m")
}

@Test func menuDetailLeavesOutAKindThatTheTitleSays() {
    #expect(agent(.working, label: "").menuTitle == "claude")
    #expect(agent(.working, label: "").menuDetail(now: now) == "working 4m")
}

@Test func longMenuTextIsCutButKeepsTheStatus() {
    let long = String(repeating: "x", count: 200)
    let agent = agent(.blocked, label: long, message: long)
    #expect(agent.menuTitle.count == 40)
    #expect(agent.menuDetail(now: now).contains("blocked 4m · "))
    #expect(agent.menuDetail(now: now).count < 100)
}

@Test func shortenedTextIsOneLine() {
    #expect(shortened("one\n  two", to: 7) == "one two")
    #expect(shortened("one two three", to: 9) == "one two…")
    #expect(shortened("", to: 9) == "")
}
