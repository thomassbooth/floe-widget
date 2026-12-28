import Foundation

/// What the menu bar's menu says about an agent. A menu grows as wide as its
/// longest item, so each part has a limit.
extension Agent {
    public var menuTitle: String { shortened(name, to: 40) }

    public func menuDetail(now: Date) -> String { Member(self).menuDetail(now: now) }
}

extension Member {
    /// Such as "claude · blocked 4m · Claude needs your permission", or what it
    /// says it is doing in place of that.
    public func menuDetail(now: Date) -> String {
        var text = state
        if let since { text += " " + age(since: since, now: now) }
        let needsYou = status == .blocked || status == .failed
        let more = needsYou ? (task == nil ? agent.message : wants) : agent.doing ?? ""
        if !more.isEmpty { text += " · " + shortened(more, to: 48) }
        return (agent.detail.map { shortened($0, to: 20) + " · " } ?? "") + text
    }
}

extension Entry {
    /// The heading of a job in the menu, such as "csv-export · 1 of 3".
    public var menuHeading: String { shortened(job?.name ?? "", to: 30) + " · " + progress }
}

/// The text on one line, cut off with "…" if it is longer than the limit.
public func shortened(_ text: String, to limit: Int) -> String {
    let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard line.count > limit else { return line }
    return line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
}
