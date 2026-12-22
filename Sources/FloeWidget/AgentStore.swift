import FloeWidgetCore
import Foundation

/// The agents as floe last listed them, kept current.
final class AgentStore: ObservableObject {
    @Published private(set) var agents: [Agent] = []
    @Published private(set) var problem: String?

    let floe: Floe?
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
        queue.async {
            let result = Result { try floe.agents() }
            DispatchQueue.main.async { self.show(result) }
        }
    }

    private func show(_ result: Result<[Agent], Error>) {
        refreshing = false
        switch result {
        case .success(let list):
            let sorted = Agent.byUrgency(list)
            if sorted != agents { agents = sorted }
            if problem != nil { problem = nil }
            listen()
        case .failure(let error):
            agents = []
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
