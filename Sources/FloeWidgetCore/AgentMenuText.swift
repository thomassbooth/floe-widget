import Foundation

/// What the menu bar's menu says about an agent. A menu grows as wide as its
/// longest item, so each part has a limit.
extension Agent {
    public var menuTitle: String { shortened(name, to: 40) }

    /// Such as "main · blocked 4m · Claude needs your permission".
    public func menuDetail(now: Date) -> String {
        var state = status.rawValue
        if let since { state += " " + age(since: since, now: now) }
        var parts = [shortened(session, to: 24), state]
        if status == .blocked, !message.isEmpty { parts.append(shortened(message, to: 48)) }
        return parts.joined(separator: " · ")
    }
}

/// The text on one line, cut off with "…" if it is longer than the limit.
public func shortened(_ text: String, to limit: Int) -> String {
    let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard line.count > limit else { return line }
    return line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
}
