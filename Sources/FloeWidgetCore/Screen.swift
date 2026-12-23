import Foundation

extension Floe {
    /// The last lines on the agent's screen, tidied for a narrow view.
    public func screen(of agent: Agent) throws -> String {
        // Enough that real content is left above an input box and its footer.
        let data = try run(["agent", "read", agent.target, "--lines", "40"])
        return tidyScreen(String(decoding: data, as: UTF8.self), mayBeAsking: agent.mayBeAsking)
    }
}

/// Makes text from a wide terminal readable where its lines have to wrap: no
/// trailing spaces, no full-width rules, no wide gaps and no needless blank
/// lines. It also drops an agent's empty input box and the status lines below
/// it, but never when the agent may be asking something, as that is down there.
public func tidyScreen(_ text: String, mayBeAsking: Bool) -> String {
    var lines = text.components(separatedBy: .newlines).map(tidyLine)
    if !mayBeAsking, let box = inputBox(in: lines) { lines.removeSubrange(box...) }

    var tidy: [String] = []
    for line in lines where !(line.isEmpty && tidy.last?.isEmpty ?? true) { tidy.append(line) }
    if tidy.last?.isEmpty == true { tidy.removeLast() }
    return tidy.joined(separator: "\n")
}

private let shortRule = 8

private func tidyLine(_ line: String) -> String {
    var line = line
    func replace(_ pattern: String, _ with: String) {
        line = line.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
    }
    // floe can print a rule as its two ends with some other character
    // repeated between them.
    replace(#"─(\S)\1{15,}─"#, String(repeating: "─", count: shortRule))
    replace(#"([─━┄┅┈┉╌╍═▔▁▀▄=_*~#-])\1{\#(shortRule),}"#, String(repeating: "$1", count: shortRule))
    // The gap before right-aligned text would wrap into blank lines. This
    // still leaves room for indented code.
    replace(" {9,}", String(repeating: " ", count: 8))
    replace(#"\s+$"#, "")
    // The edges of a table are many short rules, which still wrap.
    if line.count > 24, line.range(of: #"^[\u2500-\u257F ]+$"#, options: .regularExpression) != nil {
        line = String(line.prefix(24))
    }
    return line
}

/// Where the input box that Claude Code ends its screen with starts: a rule,
/// one line with its "❯" prompt, a rule, and then only a few status lines.
/// Menus mark the selected choice with "❯" too, so anything that could be a
/// choice means this is not an input box.
private func inputBox(in lines: [String]) -> Int? {
    func isRule(_ line: String) -> Bool { line.hasPrefix(String(repeating: "─", count: shortRule)) }
    func isChoice(_ line: String) -> Bool {
        line.range(of: #"^\s*(❯\s*)?\d+[.)]\s"#, options: .regularExpression) != nil
    }
    guard let bottom = lines.lastIndex(where: isRule), bottom >= 2, isRule(lines[bottom - 2]) else { return nil }
    let prompt = lines[bottom - 1]
    let below = lines[(bottom + 1)...]
    guard prompt.hasPrefix("❯"), !isChoice(prompt),
          below.filter({ !$0.isEmpty }).count <= 12,
          !below.contains(where: { isChoice($0) || $0.contains("❯") })
    else { return nil }
    return bottom - 2
}
