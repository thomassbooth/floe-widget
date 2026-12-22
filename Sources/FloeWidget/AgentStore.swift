import FloeWidgetCore
import Foundation

/// The agents as floe last listed them, kept current.
final class AgentStore: ObservableObject {
    @Published private(set) var groups: [AgentGroup] = []
    @Published private(set) var problem: String?

    var agents: [Agent] { groups.flatMap(\.agents) }

    let floe: Floe?
    /// Only for use on the queue.
    private let projects = ProjectFinder()
    private let queue = DispatchQueue(label: "floe")
    private var events: Process?
    private var timer: Timer?
    private var refreshing = false
    private var stale = false

    init(floe: Floe?) {
        self.floe = floe
        guard floe != nil else {
            problem = "Cannot find the floe command"
            return
        }
        // Events do not cover renamed windows or a server that comes back,
        // so look again now and then as well.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    func stop() {
        timer?.invalidate()
        events?.terminate()
    }

    func refresh() {
        guard let floe else { return }
        if refreshing {
            stale = true
            return
        }
        refreshing = true
        queue.async { [projects] in
            let result = Result { projects.groups(of: try floe.agents()) }
            DispatchQueue.main.async { self.show(result) }
        }
    }

    private func show(_ result: Result<[AgentGroup], Error>) {
        refreshing = false
        switch result {
        case .success(let list):
            if list != groups { groups = list }
            if problem != nil { problem = nil }
            listen()
        case .failure(let error):
            groups = []
            problem = (error as? FloeError)?.message ?? "Cannot read floe's agent list"
        }
        if stale {
            stale = false
            refresh()
        }
    }

    private func listen() {
        guard let floe, events == nil else { return }
        let process = floe.events()
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            if handle.availableData.isEmpty {
                handle.readabilityHandler = nil
            } else {
                DispatchQueue.main.async { self?.refresh() }
            }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.events = nil
                self?.refresh()
            }
        }
        do {
            try process.run()
            events = process
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
        }
    }
}
