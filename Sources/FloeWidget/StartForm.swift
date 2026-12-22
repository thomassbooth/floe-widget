import AppKit
import FloeWidgetCore
import SwiftUI

/// What the form holds. It outlives the form, so that closing it while an
/// agent starts neither loses how that went nor lets it be started twice.
private final class Starter: ObservableObject {
    static let shared = Starter()

    enum State: Equatable {
        case editing
        case starting
        case failed(String)
        case unprompted(target: String, reason: String)
    }

    @Published var folder: String?
    @Published var branch = ""
    @Published var prompt = ""
    @Published var command: String
    @Published var session: String?
    @Published private(set) var sessions: [String] = []
    @Published private(set) var recent: [String]
    @Published private(set) var state = State.editing
    /// Counts the agents started, for the form to close on.
    @Published private(set) var started = 0

    private let defaults = UserDefaults.standard
    private var choosing: NSOpenPanel?

    private init() {
        command = defaults.string(forKey: "startCommand") ?? "claude"
        recent = defaults.stringArray(forKey: "startFolders") ?? []
        folder = existing.first
    }

    var hasPrompt: Bool { !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var canStart: Bool {
        guard folder != nil, !command.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        switch state {
        case .editing, .failed: return true
        case .starting, .unprompted: return false
        }
    }

    /// The recent folders that are still there.
    var existing: [String] {
        recent.filter {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && isFolder.boolValue
        }
    }

    func start(with floe: Floe) {
        guard canStart, let folder else { return }
        let start = Start(folder: folder, branch: branch, prompt: prompt, command: command, session: session)
        state = .starting
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try floe.start(start) }
            DispatchQueue.main.async { self.finish(start, result) }
        }
    }

    private func finish(_ start: Start, _ result: Result<Started, Error>) {
        switch result {
        case .failure(let error):
            state = .failed((error as? FloeError)?.message ?? error.localizedDescription)
            return
        case .success(.unprompted(let target, let reason)):
            state = .unprompted(target: target, reason: reason)
        case .success(.ready):
            clear()
            started += 1
        }
        recent = Start.recent(recent, adding: start.folder)
        defaults.set(recent, forKey: "startFolders")
        defaults.set(start.command, forKey: "startCommand")
    }

    /// Forgets what was for one agent only, unless it is still starting.
    func clear(evenStarting: Bool = true) {
        guard evenStarting || state != .starting else { return }
        branch = ""
        prompt = ""
        state = .editing
    }

    func loadSessions(from floe: Floe) {
        DispatchQueue.global(qos: .userInitiated).async {
            // Without them floe still picks the session used last.
            let names = (try? floe.sessions()) ?? []
            DispatchQueue.main.async {
                self.sessions = names
                if let session = self.session, !names.contains(session) { self.session = nil }
            }
        }
    }

    func chooseFolder() {
        if let choosing {
            choosing.orderFrontRegardless()
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "Choose the folder to start the agent in"
        panel.prompt = "Choose"
        if let folder { panel.directoryURL = URL(fileURLWithPath: folder) }
        // The widget is never the app in front, and macOS may refuse to make
        // it so; the level puts the panel above the other apps regardless.
        panel.level = .floating
        choosing = panel
        NSApp.activate()
        panel.begin { response in
            self.choosing = nil
            if response == .OK, let url = panel.url { self.folder = url.path }
        }
        panel.orderFrontRegardless()
    }
}

/// Starts an agent in a folder, or in a worktree of a branch.
struct StartForm: View {
    let floe: Floe
    let agents: [Agent]
    let close: () -> Void

    private enum Field { case branch, prompt, command }

    @ObservedObject private var starter = Starter.shared
    @FocusState private var focus: Field?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .unprompted(let target, let reason) = starter.state {
                unprompted(target, reason)
            } else {
                fields.disabled(starter.state == .starting)
                if case .failed(let message) = starter.state { problem(message) }
                buttons
            }
        }
        .font(.system(size: 12))
        .padding(.bottom, 4)
        .onChange(of: starter.started) { close() }
        // Sessions come and go with their agents.
        .onChange(of: Set(agents.map(\.session)), initial: true) { starter.loadSessions(from: floe) }
    }

    @ViewBuilder private var fields: some View {
        folder
        field("arrow.triangle.branch", "Worktree branch (optional)", $starter.branch, .branch)
            .help("Runs it in a git worktree of this branch, made if needed")
        field("text.bubble", "Prompt (optional)", $starter.prompt, .prompt, lines: 2...6)
            .help("Option-Return starts a new line")
        field("terminal", "Command", $starter.command, .command)
            .help("The command to run, such as claude --model opus")
        if starter.sessions.count > 1 { session }
    }

    private var folder: some View {
        HStack(spacing: 4) {
            menu("folder", starter.folder.map { ($0 as NSString).lastPathComponent } ?? "Choose a folder") {
                ForEach(starter.existing, id: \.self) { path in
                    Button((path as NSString).abbreviatingWithTildeInPath) { starter.folder = path }
                }
                Divider()
                Button("Choose…") { starter.chooseFolder() }
            }
            .help(starter.folder ?? "The folder to run it in")
            .accessibilityLabel("Folder")
            .accessibilityValue(starter.folder ?? "None")
            Button { starter.chooseFolder() } label: {
                Image(systemName: "ellipsis").frame(width: 26, height: 24).modifier(Boxed())
            }
            .buttonStyle(.plain)
            .help("Choose another folder")
            .accessibilityLabel("Choose another folder")
        }
    }

    private var session: some View {
        menu("rectangle.stack", starter.session.map { "Session \($0)" } ?? "Session used last") {
            Button("Session used last") { starter.session = nil }
            Divider()
            ForEach(starter.sessions, id: \.self) { name in
                Button(name) { starter.session = name }
            }
        }
        .help("The floe session to open its window in")
        .accessibilityLabel("Session")
        .accessibilityValue(starter.session ?? "Used last")
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if starter.state == .starting {
                ProgressView().controlSize(.mini)
                Text(starter.hasPrompt ? "Waiting to prompt it…" : "Starting…")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.quiet)
            }
            Spacer(minLength: 0)
            Button(starter.state == .starting ? "Hide" : "Cancel", action: cancel)
                .buttonStyle(FormButton())
                .keyboardShortcut(.cancelAction)
            Button("Start") { starter.start(with: floe) }
                .buttonStyle(FormButton(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!starter.canStart)
        }
    }

    /// Takes the place of the form, whose Start would run a second agent.
    @ViewBuilder private func unprompted(_ target: String, _ reason: String) -> some View {
        Text("Started \(target), but it did not get the prompt").fontWeight(.medium)
            .fixedSize(horizontal: false, vertical: true)
        problem(reason)
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button("Copy Prompt") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(starter.prompt, forType: .string)
            }
            .buttonStyle(FormButton())
            Button("Done", action: cancel)
                .buttonStyle(FormButton(prominent: true))
                .keyboardShortcut(.cancelAction)
        }
    }

    private func cancel() {
        starter.clear(evenStarting: false)
        close()
    }

    private func problem(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 11))
            .foregroundStyle(Status.blocked.color)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field(_ icon: String, _ title: String, _ text: Binding<String>, _ field: Field,
                       lines: ClosedRange<Int> = 1...1) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(Color.quiet.opacity(starter.state == .starting ? 0.5 : 1))
                .frame(width: 16)
            TextField(title, text: text, prompt: Text(title).foregroundStyle(.primary.opacity(0.55)),
                      axis: lines.upperBound > 1 ? .vertical : .horizontal)
                .textFieldStyle(.plain)
                .lineLimit(lines)
                .autocorrectionDisabled()
                .focused($focus, equals: field)
                .onSubmit { starter.start(with: floe) }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .modifier(Boxed(focused: focus == field))
        // Clicks beside the text count too.
        .onTapGesture { focus = field }
    }

    private func menu(_ icon: String, _ title: String, @ViewBuilder items: () -> some View) -> some View {
        Menu(content: items) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(Color.quiet).frame(width: 16)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.quiet)
            }
            .padding(.horizontal, 6)
            .frame(height: 24)
            .modifier(Boxed())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

private struct Boxed: ViewModifier {
    var focused = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content
            .background(.primary.opacity(0.09), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(focused ? 0.45 : 0)))
            .contentShape(shape)
    }
}

private struct FormButton: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(prominent ? .semibold : .regular)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(.primary.opacity((prominent ? 0.22 : 0.09) + (configuration.isPressed ? 0.1 : 0)),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}
