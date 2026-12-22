import Foundation
import Testing
@testable import FloeWidgetCore

private let now = Date(timeIntervalSince1970: 1_797_948_000)

private func agent(_ status: Status, session: String = "main", label: String = "", minutes: Double? = 4, message: String = "") -> Agent {
    Agent(target: "main:1", session: session, window: 1, pane: 1, label: label, kind: "claude", status: status,
          since: minutes.map { now.addingTimeInterval(-$0 * 60) }, message: message)
}

@Test func menuDetailHasSessionStatusAndAge() {
    #expect(agent(.working).menuDetail(now: now) == "main · working 4m")
    #expect(agent(.idle, minutes: nil).menuDetail(now: now) == "main · idle")
}

@Test func menuDetailHasTheMessageOnlyWhileBlocked() {
    #expect(agent(.blocked, message: "May I?").menuDetail(now: now) == "main · blocked 4m · May I?")
    #expect(agent(.blocked).menuDetail(now: now) == "main · blocked 4m")
    #expect(agent(.done, message: "May I?").menuDetail(now: now) == "main · done 4m")
}

@Test func longMenuTextIsCutButKeepsTheStatus() {
    let long = String(repeating: "x", count: 200)
    let agent = agent(.blocked, session: long, label: long, message: long)
    #expect(agent.menuTitle.count == 40)
    #expect(agent.menuDetail(now: now).contains(" · blocked 4m · "))
    #expect(agent.menuDetail(now: now).count < 100)
}

@Test func shortenedTextIsOneLine() {
    #expect(shortened("one\n  two", to: 7) == "one two")
    #expect(shortened("one two three", to: 9) == "one two…")
    #expect(shortened("", to: 9) == "")
}
