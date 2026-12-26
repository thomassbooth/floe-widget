import Foundation

/// What a blocked agent asks, when floe can read it well enough to answer it.
public struct Question: Decodable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Decodable, Sendable { case choice, permission }

    public struct Option: Decodable, Hashable, Sendable {
        public let label: String
        public let description: String
        /// Whether it can only be picked in the agent's window, as floe cannot
        /// tell exactly what it allows. floe refuses it as an answer.
        public let inWindow: Bool

        enum CodingKeys: String, CodingKey { case label, description, inWindow = "in_window" }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = try c.decode(String.self, forKey: .label)
            description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
            inWindow = try c.decodeIfPresent(Bool.self, forKey: .inWindow) ?? false
        }
    }

    public struct Item: Decodable, Hashable, Sendable {
        public let header: String
        public let text: String
        /// Where a command would run, if the agent's own dialog does not say.
        public let dir: String?
        /// Whether several options can be chosen.
        public let multi: Bool
        /// Whether a typed answer will do.
        public let freeText: Bool
        public let options: [Option]

        enum CodingKeys: String, CodingKey { case header, text, dir, multi, freeText = "free_text", options }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            header = try c.decodeIfPresent(String.self, forKey: .header) ?? ""
            text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
            dir = try c.decodeIfPresent(String.self, forKey: .dir)
            multi = try c.decodeIfPresent(Bool.self, forKey: .multi) ?? false
            freeText = try c.decodeIfPresent(Bool.self, forKey: .freeText) ?? false
            options = try c.decodeIfPresent([Option].self, forKey: .options) ?? []
            guard freeText || options.contains(where: { !$0.inWindow }) else {
                throw DecodingError.dataCorruptedError(forKey: .options, in: c, debugDescription: "no way to answer")
            }
        }
    }

    /// Changes with every new question.
    public let id: String
    public let kind: Kind
    public let items: [Item]

    enum CodingKeys: String, CodingKey { case id, kind, items }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        items = try c.decode([Item].self, forKey: .items)
        guard !id.isEmpty, !items.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .items, in: c, debugDescription: "nothing to answer")
        }
    }

    /// Whether choosing an option is the whole answer.
    public var takesOneChoice: Bool { items.count == 1 && !items[0].multi }
}

extension KeyedDecodingContainer {
    /// What Agent decodes its question with. One that this widget cannot read
    /// is left to be answered in its window; it must not cost the whole list.
    func decodeIfPresent(_: Question.Type, forKey key: Key) throws -> Question? {
        guard contains(key) else { return nil }
        return try? decode(Question.self, forKey: key)
    }
}

extension Agent {
    /// The question to answer now, if floe knows it.
    public var asked: Question? { status == .blocked ? question : nil }

    /// What it waits for, in a line or two. Claude Code's own message says
    /// that it needs permission even when it asks a question.
    public var wants: String {
        guard let asked, asked.kind == .choice, let text = asked.items.first?.text, !text.isEmpty else { return message }
        return text
    }
}

/// An answer being put together. It holds the question it was made for, so it
/// can never be sent as the answer to another.
public struct Answer: Equatable, Sendable {
    private struct Part: Equatable, Sendable {
        var chosen: Set<Int> = []
        var typed = ""
    }

    public let question: Question
    private var parts: [Part]

    public init(to question: Question) {
        self.question = question
        parts = Array(repeating: Part(), count: question.items.count)
    }

    public func isChosen(_ option: Int, of item: Int) -> Bool { parts[item].chosen.contains(option) }
    public func typed(for item: Int) -> String { parts[item].typed }
    /// Whether the typed text is the answer. Chosen options go before it.
    public func usesTyped(for item: Int) -> Bool {
        parts[item].chosen.isEmpty && Answer.line(parts[item].typed) != nil
    }

    /// Chooses an option, or takes it back where several can be chosen.
    public mutating func choose(_ option: Int, of item: Int) {
        guard !question.items[item].options[option].inWindow else { return }
        if !question.items[item].multi {
            parts[item].chosen = [option]
        } else if parts[item].chosen.remove(option) == nil {
            parts[item].chosen.insert(option)
        }
    }

    /// Typing takes the place of what was chosen. Text fields also report the
    /// text they already had, which changes nothing.
    public mutating func type(_ text: String, for item: Int) {
        guard text != parts[item].typed else { return }
        parts[item].typed = text
        if Answer.line(text) != nil { parts[item].chosen = [] }
    }

    public var answered: Int { question.items.indices.filter { argument(for: $0) != nil }.count }
    public var isComplete: Bool { answered == question.items.count }

    /// What floe takes for each item, or nil while one has no answer.
    var arguments: [String]? {
        let all = question.items.indices.compactMap(argument)
        return all.count == question.items.count ? all : nil
    }

    private func argument(for item: Int) -> String? {
        let part = parts[item]
        guard part.chosen.isEmpty else { return part.chosen.sorted().map { String($0 + 1) }.joined(separator: ",") }
        return Answer.line(part.typed).map { "text:" + $0 }
    }

    /// On one line, as a newline could submit the answer halfway.
    private static func line(_ text: String) -> String? {
        let line = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return line.isEmpty ? nil : line
    }
}

/// The answers being put together and on their way, for all agents.
public struct Answers {
    public enum Delivery: Equatable {
        case sending(Answer)
        case sent(Answer)
        case failed(Answer, String)

        public var answer: Answer {
            switch self {
            case .sending(let answer), .sent(let answer), .failed(let answer, _): return answer
            }
        }
    }

    private var drafts: [Agent.ID: Answer] = [:]
    private var deliveries: [Agent.ID: Delivery] = [:]

    public init() {}

    /// What was put together for this question, but not for one before it.
    public func draft(for question: Question, of agent: Agent.ID) -> Answer {
        if let draft = drafts[agent], draft.question == question { return draft }
        return Answer(to: question)
    }

    public mutating func keep(_ draft: Answer, for agent: Agent.ID) {
        drafts[agent] = draft
        if case .failed = deliveries[agent] { deliveries[agent] = nil }
    }

    /// How sending an answer to this question went.
    public func delivery(for question: Question, of agent: Agent.ID) -> Delivery? {
        deliveries[agent].flatMap { $0.answer.question == question ? $0 : nil }
    }

    /// Not while floe still types an answer into this agent, even one to
    /// another question, nor once this question has its answer.
    public func canSend(to question: Question, of agent: Agent.ID) -> Bool {
        switch deliveries[agent] {
        case .sending: return false
        case .sent(let answer): return answer.question != question
        case .failed, nil: return true
        }
    }

    /// Whether to send the answer now. The next call for it says no.
    public mutating func begin(_ answer: Answer, for agent: Agent.ID) -> Bool {
        guard answer.isComplete, canSend(to: answer.question, of: agent) else { return false }
        deliveries[agent] = .sending(answer)
        return true
    }

    public mutating func finish(_ answer: Answer, for agent: Agent.ID, problem: String?) {
        guard deliveries[agent] == .sending(answer) else { return }
        if let problem {
            deliveries[agent] = .failed(answer, problem)
        } else {
            deliveries[agent] = .sent(answer)
        }
    }

    /// Lets a question that is still there after its answer be answered again.
    public mutating func reopen(_ answer: Answer, for agent: Agent.ID) {
        if deliveries[agent] == .sent(answer) { deliveries[agent] = nil }
    }
}

/// Tells a click that was meant for what was there a moment ago: the list
/// reorders itself and questions come and go, also right under the pointer.
public struct Aim {
    static let settling: TimeInterval = 0.5
    private var moved: Date

    public init(at now: Date = Date()) { moved = now }
    public mutating func lose(at now: Date = Date()) { moved = now }
    public func isGood(at now: Date = Date()) -> Bool { now.timeIntervalSince(moved) >= Aim.settling }
}

extension Floe {
    /// Answers the question that the answer was made for. floe refuses, and
    /// types nothing, if the agent asks something else by now.
    public func answer(_ agent: Agent, with answer: Answer) throws {
        guard let arguments = Floe.answerArguments(target: agent.target, answer: answer) else {
            throw FloeError(message: "The question is not fully answered")
        }
        _ = try run(arguments)
    }

    static func answerArguments(target: String, answer: Answer) -> [String]? {
        answer.arguments.map { ["agent", "answer", "--id", answer.question.id, "--", target] + $0 }
    }
}
