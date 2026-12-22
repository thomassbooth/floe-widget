import Foundation

extension Floe {
    /// Types a prompt into the agent and presses enter. floe refuses while
    /// the agent is blocked, as the prompt would answer its question.
    public func prompt(_ agent: Agent, _ text: String) throws {
        _ = try run(Floe.promptArguments(target: agent.target, text: text))
    }

    /// floe takes flags anywhere in its arguments, so without the "--" a
    /// prompt such as "- fix the tests" would be read as one. Newlines need
    /// no care: floe pastes the text as it is.
    static func promptArguments(target: String, text: String) -> [String] {
        ["agent", "prompt", "--", target, text]
    }

    /// What to send of a draft, or nil if there is nothing in it.
    public static func promptText(_ draft: String) -> String? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
