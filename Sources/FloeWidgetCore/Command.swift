import Foundation

/// Runs a command that may hang, such as one that uses the network.
struct Command {
    let path: String
    var environment: [String: String]

    struct Result {
        let status: Int32
        let output: Data
        let complaint: String
        var text: String { String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines) }
    }

    /// Finds a command on the PATH of the environment it is to run with.
    init?(_ name: String, environment: [String: String]) {
        let dirs = (environment["PATH"] ?? "").split(separator: ":")
        guard let path = dirs.map({ "\($0)/\(name)" }).first(where: FileManager.default.isExecutableFile) else { return nil }
        self.path = path
        self.environment = environment
    }

    /// Blocks, so keep it off the main thread.
    func run(_ arguments: [String], in folder: String, timeout: TimeInterval) throws -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.currentDirectoryURL = URL(fileURLWithPath: folder)
        p.environment = environment
        p.standardInput = FileHandle.nullDevice
        // Files, not pipes: those fill up when no one reads them, and stay
        // open for as long as anything the command left running has them.
        let (out, err) = (try Command.scratch(), try Command.scratch())
        defer {
            try? out.close()
            try? err.close()
        }
        p.standardOutput = out
        p.standardError = err
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { throw FloeError(message: "Cannot run \(path)") }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            // Gently first, as git then takes its lock files with it.
            p.terminate()
            if done.wait(timeout: .now() + 2) == .timedOut { kill(p.processIdentifier, SIGKILL) }
            throw FloeError(message: "\((path as NSString).lastPathComponent) took too long")
        }
        return Result(status: p.terminationStatus, output: try Command.contents(out),
                      complaint: String(decoding: try Command.contents(err), as: UTF8.self))
    }

    /// An open file that is already deleted, so none is left behind.
    private static func scratch() throws -> FileHandle {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("floe-widget-\(UUID().uuidString)")
        let fd = open(url.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw FloeError(message: "Cannot write to \(url.deletingLastPathComponent().path)") }
        unlink(url.path)
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private static func contents(_ file: FileHandle) throws -> Data {
        try file.seek(toOffset: 0)
        return try file.readToEnd() ?? Data()
    }
}
