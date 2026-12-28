import Foundation
import Testing
@testable import FloeWidgetCore

private let now = Date(timeIntervalSince1970: 1_797_948_000)

private func agent(_ pane: Int, _ status: Status, label: String = "", dir: String? = nil, minutes: Double = 4, message: String = "") -> Agent {
    Agent(target: "main:\(pane)", session: "main", window: pane, pane: pane, label: label, kind: "claude", status: status,
          since: now.addingTimeInterval(-minutes * 60), message: message, dir: dir)
}

/// A task whose agent is in the window of that pane, or in none for nil.
private func task(_ id: Int, _ name: String, _ status: TaskStatus, pane: Int?, after: [String]? = nil, report: String? = nil) -> JobTask {
    JobTask(id: id, name: name, status: status, target: pane.map { "main:\($0)" }, after: after,
            since: now.addingTimeInterval(-120), report: report)
}

/// A job from a file, unless `dir` is nil, led from the window of that pane.
private func job(_ status: TaskStatus = .working, dir: String? = "/work/api", leader pane: Int? = nil, _ tasks: JobTask...) -> Job {
    job(1, "csv-export", status, dir: dir, leader: pane, tasks: tasks)
}

private func job(_ id: Int, _ name: String, _ status: TaskStatus = .working, dir: String? = "/work/api",
                 leader pane: Int? = nil, _ tasks: JobTask...) -> Job {
    job(id, name, status, dir: dir, leader: pane, tasks: tasks)
}

private func job(_ id: Int, _ name: String, _ status: TaskStatus, dir: String?, leader pane: Int?, tasks: [JobTask]) -> Job {
    Job(id: id, name: name, status: status, dir: dir, leader: pane.map { _ in "lead" }, leaderTarget: pane.map { "main:\($0)" }, tasks: tasks)
}

private func panes(_ entries: [Entry]) -> [[Int]] { entries.map { $0.members.map(\.agent.pane) } }

@Test func readsTheJobsThatFloeLists() throws {
    let json = """
        [{"id":40,"name":"job-leftovers","goal":"Two pieces of follow-up","status":"working","dir":"/work/floe",
          "leader":"lead leftovers","leader_target":"main:6","cost":{"tasks":3},
          "tasks":[
            {"id":129,"job":"job-leftovers","name":"rules","status":"done","prompt":"Move them","agent":"job rules",
             "target":"main:12","by":"lead leftovers","since":"2026-12-22T18:00:00.683587+04:00","report":"Moved"},
            {"id":131,"name":"review","status":"asks leader","agent":"review","after":["rules","flaky"],
             "since":"2026-12-22T18:00:00+04:00"}]},
         {"id":41,"name":"lead","status":"pondering","leader":"lead","tasks":[]}]
        """
    let jobs = try Job.parse(Data(json.utf8))
    #expect(jobs.map(\.name) == ["job-leftovers", "lead"])
    #expect(jobs[0].leaderTarget == "main:6")
    #expect(jobs[0].tasks.map(\.status) == [.done, .asksLeader])
    #expect(jobs[0].tasks[0].since == now)
    #expect(jobs[0].tasks[1].target == nil)
    #expect(jobs[0].tasks[1].after == ["rules", "flaky"])
    #expect(jobs[0].hasHeading && !jobs[1].hasHeading)
    // A status that only a newer floe knows does not cost the list.
    #expect(jobs[1].status == .quiet)
}

@Test func anOlderFloeThatListsTasksAsJobsHasNoJobs() {
    let json = #"[{"id":1,"name":"api","status":"done","agent":"api","since":"2026-12-22T18:00:00+04:00"}]"#
    #expect(throws: (any Error).self) { try Job.parse(Data(json.utf8)) }
}

@Test func aJobListsItsLeaderAndThenItsAgentsInTheOrderOfTheirTasks() {
    let running = job(leader: 9,
                      task(1, "api", .done, pane: 3), task(2, "css", .working, pane: 2),
                      task(3, "docs", .waiting, pane: 1, after: ["api", "css"]), task(4, "gone", .done, pane: nil))
    let entries = Entry.entries(of: [agent(1, .idle), agent(2, .working), agent(3, .done), agent(9, .done), agent(5, .blocked)],
                                jobs: [running])
    // The blocked agent of no job is the most urgent, and comes first.
    #expect(panes(entries) == [[5], [9, 3, 2, 1]])
    let job = entries[1]
    #expect(job.job == running)
    #expect(job.hasHeading)
    #expect(job.progress == "2 of 4")
    #expect(job.members.map(\.leads) == [true, false, false, false])
    #expect(job.members.map(\.task?.name) == [nil, "api", "css", "docs"])
}

@Test func aTaskSaysMoreThanItsRestingAgent() {
    func member(_ status: Status, _ state: TaskStatus, led: Bool = true, report: String? = nil, waitsFor: [String] = []) -> Member {
        Member(agent(1, status, message: status == .blocked ? "May I?" : ""), task: task(1, "api", state, pane: 1, report: report),
               waitsFor: waitsFor, led: led)
    }
    func shows(_ member: Member) -> String { "\(member.status.mark) \(member.state)" }

    #expect(shows(member(.idle, .waiting)) == "– waiting")
    #expect(shows(member(.idle, .waiting, waitsFor: ["api", "css", "docs"])) == "– after api, css and docs")
    #expect(member(.idle, .waiting).since == nil)
    #expect(shows(member(.idle, .checking)) == "• checking")
    #expect(shows(member(.idle, .reviewing)) == "• reviewing")
    // floe goes on by itself after a turn that failed.
    #expect(shows(member(.failed, .retrying)) == "• retrying")
    #expect(shows(member(.done, .working)) == "• working")
    #expect(shows(member(.working, .working)) == "• working")
    #expect(shows(member(.quiet, .asksLeader)) == "? asks leader")
    #expect(shows(member(.idle, .needsYou)) == "? needs you")
    #expect(shows(member(.idle, .stopped)) == "✗ stopped")

    let stuck = member(.done, .stuck, report: "The API has no export yet")
    #expect(shows(stuck) == "✗ stuck")
    #expect(stuck.wants == "The API has no export yet")
    #expect(stuck.since == now.addingTimeInterval(-120))
    #expect(stuck.menuDetail(now: now) == "stuck 2m · The API has no export yet")
}

@Test func whatAnAgentAsksYouComesBeforeItsTask() {
    for state in [TaskStatus.waiting, .working, .done, .stuck, .checking] {
        let member = Member(agent(1, .blocked, message: "May I?"), task: task(1, "api", state, pane: 1), led: true)
        #expect(member.status == .blocked)
        #expect(member.state == "blocked")
        #expect(member.wants == "May I?")
    }
    // One that someone prompted after its task shows what it does now.
    #expect(Member(agent(1, .working), task: task(1, "api", .done, pane: 1), led: true).state == "working")
    #expect(Member(agent(1, .failed), task: task(1, "api", .working, pane: 1), led: true).status == .failed)
}

@Test func aDoneTaskIsNewsOnlyToAJobWithoutALeader() {
    let done = task(1, "api", .done, pane: 1)
    let led = Member(agent(1, .done), task: done, led: true)
    #expect(led.status == .idle)
    #expect(led.state == "done")
    #expect(led.isTicked)
    #expect(led.since == nil)

    let yours = Member(agent(1, .done), task: done, led: false)
    #expect(yours.status == .done)
    #expect(!yours.isTicked)
    // Once you have looked at it, it is ticked off too.
    #expect(Member(agent(1, .idle), task: done, led: false).isTicked)
    #expect(!Member(agent(1, .idle)).isTicked)
}

@Test func aTaskWaitsOnlyForWhatIsNotDone() {
    let waiting = task(3, "docs", .waiting, pane: 1, after: ["api", "css"])
    let running = job(leader: 9, task(1, "api", .done, pane: nil), task(2, "css", .working, pane: nil), waiting)
    let entries = Entry.entries(of: [agent(1, .idle), agent(9, .idle)], jobs: [running])
    #expect(entries[0].members.map(\.state) == ["idle", "after css"])
}

@Test func theTasksAnAgentGivesByItselfStandBelowIt() {
    let own = job(1, "lead", dir: nil, leader: 9, task(1, "api", .working, pane: 2), task(2, "css", .waiting, pane: 1, after: ["api"]))
    let entries = Entry.entries(of: [agent(1, .idle), agent(2, .working), agent(9, .done)], jobs: [own])
    #expect(panes(entries) == [[9, 2, 1]])
    #expect(!entries[0].hasHeading)
    #expect(entries[0].members.map(\.state) == ["done", "working", "after api"])

    // Without its leader's window nothing holds them together, but each
    // still says how far its task is.
    let orphans = Entry.entries(of: [agent(1, .idle), agent(2, .working)], jobs: [own])
    #expect(panes(orphans) == [[2], [1]])
    #expect(orphans.map(\.job) == [nil, nil])
    #expect(orphans.map { $0.members[0].state } == ["working", "after api"])

    // Once all of them are done, their leader has heard of each.
    let over = job(1, "lead", .done, dir: nil, leader: 9, task(1, "api", .done, pane: 2))
    let after = Entry.entries(of: [agent(2, .done), agent(9, .idle)], jobs: [over])
    #expect(panes(after) == [[2], [9]])
    #expect(after.map { $0.members[0].task } == [nil, nil])
}

@Test func anAgentIsListedUnderTheJobItStillWorksFor() {
    let first = job(1, "first", .done, leader: 9, task(1, "api", .done, pane: 2))
    let second = job(2, "second", leader: 9, task(2, "css", .working, pane: 3))
    let third = job(3, "third", leader: nil, task(3, "docs", .waiting, pane: 2))
    let entries = Entry.entries(of: [agent(2, .idle), agent(3, .working), agent(9, .idle)], jobs: [first, second, third])
    // The finished job has no window left that is its own.
    #expect(entries.map(\.job?.name) == ["second", "third"])
    #expect(panes(entries) == [[9, 3], [2]])
    #expect(entries[1].members[0].task?.name == "docs")
}

@Test func anAgentWithSeveralTasksIsOnTheFirstThatIsNotDone() {
    let running = job(leader: nil, task(1, "api", .done, pane: 1), task(2, "css", .working, pane: 1), task(3, "docs", .waiting, pane: 1))
    #expect(Entry.entries(of: [agent(1, .working)], jobs: [running])[0].members[0].task?.name == "css")
    let over = job(.done, leader: nil, task(1, "api", .done, pane: 1), task(2, "css", .done, pane: 1))
    #expect(Entry.entries(of: [agent(1, .idle)], jobs: [over])[0].members[0].task?.name == "css")
}

@Test func aFinishedJobStaysForAsLongAsOneOfItsWindows() {
    let over = job(.done, leader: 9, task(1, "api", .done, pane: 1), task(2, "css", .done, pane: 2))
    let entry = Entry.entries(of: [agent(1, .done), agent(9, .done)], jobs: [over])[0]
    #expect(entry.job == over)
    #expect(entry.progress == "2 of 2")
    #expect(entry.progressStatus == .done)
    #expect(!entry.opensByItself)
    // Only what its leader has to say is news.
    #expect(Status.summary(entry.statuses) == "✓ 1")

    #expect(Entry.entries(of: [agent(5, .idle)], jobs: [over]).map(\.job) == [nil])

    // One of its agents that asks something after all is not to be missed.
    let asks = Entry.entries(of: [agent(1, .blocked), agent(9, .idle)], jobs: [over])[0]
    #expect(asks.opensByItself)
}

@Test func aJobCountsWhatNoneOfItsAgentsShows() {
    let failed = job(.failed, leader: 9, task(1, "api", .done, pane: 1))
    let entry = Entry.entries(of: [agent(1, .idle), agent(9, .idle)], jobs: [failed])[0]
    #expect(entry.progress == "check failed")
    #expect(entry.progressStatus == .failed)
    #expect(Status.summary(entry.statuses) == "✗ 1")
    #expect(entry.needsYou)

    // The window of a task that stopped has closed.
    let stopped = job(.stopped, leader: 9, task(1, "api", .stopped, pane: nil), task(2, "css", .stuck, pane: 2))
    let both = Entry.entries(of: [agent(2, .idle), agent(9, .idle), agent(5, .done)], jobs: [stopped])
    #expect(both.map(\.id) == ["job 1", "agent 5"])
    #expect(both[0].progress == "0 of 2 · stopped")
    #expect(Status.summary(both[0].statuses) == "✗ 2")

    let checking = job(.checking, leader: nil, task(1, "api", .done, pane: 1))
    #expect(Entry.entries(of: [agent(1, .idle)], jobs: [checking])[0].progress == "checking")
    let one = job(.checking, leader: nil, task(1, "api", .checking, pane: 1), task(2, "css", .waiting, pane: nil))
    #expect(Entry.entries(of: [agent(1, .idle)], jobs: [one])[0].progress == "0 of 2")
}

@Test func aJobIsListedInTheProjectItWasAppliedIn() {
    let running = job(dir: "/work/api", leader: 9, task(1, "api", .working, pane: 1))
    let entries = Entry.entries(of: [agent(1, .working, dir: "/work/api-worktrees/export"), agent(9, .idle, dir: "/work/api"),
                                     agent(5, .blocked, dir: "/work/web")], jobs: [running])
    let groups = AgentGroup.groups(of: entries, project: Project.init(path:))
    #expect(groups.map(\.title) == ["web", "api"])
    #expect(groups.map { $0.agents.map(\.pane) } == [[5], [9, 1]])
    #expect(groups[1].entries.map(\.id) == ["job 1"])
}

@Test func heldPlacesKeepJobsAndTheirAgentsWhereTheyWere() {
    func groups(_ agents: [Agent], _ jobs: [Job]) -> [AgentGroup] {
        AgentGroup.groups(of: Entry.entries(of: agents, jobs: jobs), project: Project.init(path:))
    }
    let before = job(leader: 9, task(1, "api", .working, pane: 1))
    let old = groups([agent(1, .working), agent(9, .idle), agent(5, .idle)], [before])
    #expect(old[0].entries.map(\.id) == ["job 1", "agent 5"])

    // A task is put before the others and an agent of no job asks something.
    let after = job(leader: 9, task(2, "css", .working, pane: 2), task(1, "api", .working, pane: 1))
    let new = groups([agent(1, .working), agent(2, .working), agent(9, .idle), agent(5, .blocked)], [after])
    #expect(new[0].entries.map { $0.members.map(\.id) } == [[5], [9, 2, 1]])
    let held = AgentGroup.keepingPlaces(of: old, in: new)
    #expect(held[0].entries.map { $0.members.map(\.id) } == [[9, 1, 2], [5]])
    #expect(held[0].members.last?.status == .blocked)
}

@Test func theMenuSaysHowFarAJobAndItsAgentsAre() {
    let running = job(1, "a job whose name goes on and on and on", .stuck, leader: 9,
                      task(1, "api", .stuck, pane: 1), task(2, "css", .waiting, pane: 2, after: ["api"]))
    let entry = Entry.entries(of: [agent(1, .idle), agent(2, .idle), agent(9, .working, label: "lead")], jobs: [running])[0]
    #expect(entry.menuHeading == "a job whose name goes on and… · 0 of 2 · stuck")
    #expect(entry.members.map { $0.menuDetail(now: now) } == ["claude · working 4m", "stuck 2m", "after api"])
}

@Test func theFirstLineOfAProofSaysHowMuchFloeSaw() {
    let proof = """
        Proof of "csv-export": 3 of 8 shown, 5 on someone's word
          by floe alone, from what it ran and saw itself: floe job show csv-export has all of it
        """
    #expect(Floe.proofSummary(proof, of: "csv-export") == "3 of 8 shown, 5 on someone's word")
    #expect(Floe.proofSummary("", of: "csv-export") == nil)
    #expect(Floe.proofSummary("usage: floe job <command>", of: "csv-export") == nil)
}
