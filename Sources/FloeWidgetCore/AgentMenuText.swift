import Foundation

/// What the menu bar's menu says about an agent. A menu grows as wide as its
/// longest item, so each part has a limit.
extension Agent {
    public var menuTitle: String { shortened(name, to: 40) }

    /// Such as "claude · blocked 4m · Claude needs your permission", or what it
    /// says it is doing in place of that.
    public func menuDetail(now: Date) -> String {
        var state = status.rawValue
        if let since { state += " " + age(since: since, now: now) }
        let more = status == .blocked || status == .failed ? message : doing ?? ""
        if !more.isEmpty { state += " · " + shortened(more, to: 48) }
        return (detail.map { shortened($0, to: 20) + " · " } ?? "") + state
    }
}

/// The text on one line, cut off with "…" if it is longer than the limit.
public func shortened(_ text: String, to limit: Int) -> String {
    let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard line.count > limit else { return line }
    return line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
}
