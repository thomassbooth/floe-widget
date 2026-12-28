import AppKit
import Combine
import FloeWidgetCore

/// The agents at the top of the menu bar item's menu.
final class AgentMenu: NSObject {
    private let menu: NSMenu
    private let store: AgentStore
    private let open: (Agent) -> Void
    private var rows: [NSMenuItem] = []
    /// The project that the last row belongs to.
    private var lastGroup: AgentGroup.ID?
    private var isOpen = false
    private var watching: AnyCancellable?

    init(menu: NSMenu, store: AgentStore, open: @escaping (Agent) -> Void) {
        self.menu = menu
        self.store = store
        self.open = open
        super.init()
        // Rows of agents that are gone are disabled here, not by AppKit.
        menu.autoenablesItems = false
        menu.insertItem(.separator(), at: 0)
        // The store changes just after it says so.
        watching = store.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in
            guard let self, self.isOpen else { return }
            self.update()
        }
    }

    func willOpen() { isOpen = true }
    func didClose() { isOpen = false }

    func update() {
        // An open menu keeps its rows in place, so that none moves from under
        // the pointer. The next time it opens they are in order again.
        if isOpen, rows.contains(where: { $0.representedObject != nil }) {
            updateInPlace()
        } else {
            rebuild()
        }
    }

    /// Colored marks are hard to see on the highlight, so the highlighted row
    /// has a template image, which AppKit draws in the color of its text.
    func highlight(_ item: NSMenuItem?) {
        for row in rows {
            guard let member = row.representedObject as? Member else { continue }
            let template = row === item
            if row.image?.isTemplate != template { row.image = member.menuImage(template: template) }
        }
    }

    private func rebuild() {
        rows.forEach(menu.removeItem)
        if let problem = store.problem {
            rows = [note(problem)]
        } else if store.agents.isEmpty {
            rows = [note("No agents running")]
        } else {
            rows = store.groups.flatMap { group in
                (store.groups.count > 1 ? [heading(group)] : []) + group.entries.flatMap { entry in
                    (entry.hasHeading ? [heading(entry)] : []) + entry.members.map(row)
                }
            }
            lastGroup = store.groups.last?.id
        }
        for (i, row) in rows.enumerated() { menu.insertItem(row, at: i) }
    }

    private func updateInPlace() {
        var shown = Set<Member.ID>()
        let members = store.groups.flatMap(\.members)
        for row in rows {
            guard let old = row.representedObject as? Member else { continue }
            shown.insert(old.id)
            if let member = members.first(where: { $0.id == old.id }) {
                fill(row, with: member)
            } else {
                row.isEnabled = false
            }
        }
        // New ones go below the rest, under their project's heading again if
        // the last row is of another project.
        for group in store.groups {
            let new = group.members.filter { !shown.contains($0.id) }
            if new.isEmpty { continue }
            for added in (group.id == lastGroup ? [] : [heading(group)]) + new.map(row) {
                menu.insertItem(added, at: rows.count)
                rows.append(added)
            }
            lastGroup = group.id
        }
    }

    private func heading(_ group: AgentGroup) -> NSMenuItem {
        .sectionHeader(title: shortened(group.title, to: 40))
    }

    /// A job's name and how far it is, above its agents.
    private func heading(_ entry: Entry) -> NSMenuItem {
        let item = NSMenuItem(title: entry.menuHeading, action: nil, keyEquivalent: "")
        item.toolTip = entry.proof
        item.isEnabled = false
        return item
    }

    private func note(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: shortened(text, to: 60), action: nil, keyEquivalent: "")
        item.toolTip = item.title == text ? nil : text
        item.isEnabled = false
        return item
    }

    private func row(_ member: Member) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: #selector(choose), keyEquivalent: "")
        item.target = self
        fill(item, with: member)
        return item
    }

    private func fill(_ item: NSMenuItem, with member: Member) {
        let agent = member.agent
        // The row carries its agent, so choosing it acts on what it shows.
        item.representedObject = member
        item.isEnabled = true
        item.image = member.menuImage(template: item.isHighlighted)
        item.toolTip = member.wants.isEmpty ? agent.doing : member.wants
        item.title = agent.menuTitle
        let detail = member.menuDetail(now: Date())
        if #available(macOS 14.4, *) {
            item.subtitle = detail
        } else {
            // No colors, so that AppKit still picks one that suits the highlight.
            let text = NSMutableAttributedString(string: agent.menuTitle, attributes: [.font: NSFont.menuFont(ofSize: 0)])
            text.append(NSAttributedString(string: "\n" + detail, attributes: [.font: NSFont.menuFont(ofSize: 11)]))
            item.attributedTitle = text
        }
    }

    @objc private func choose(_ item: NSMenuItem) {
        if let member = item.representedObject as? Member { open(member.agent) }
    }
}

private extension Member {
    /// One that rests with its task done has the tick of a done agent.
    func menuImage(template: Bool) -> NSImage {
        (isTicked ? Status.done : status).menuImage(template: template)
    }
}

private extension Status {
    /// The widget's colors, but ones that also adapt to a light menu.
    var menuColor: NSColor {
        switch self {
        case .blocked: return .systemOrange
        case .failed: return .systemRed
        case .done: return .systemGreen
        case .quiet: return .systemYellow
        case .working: return .systemBlue
        // Its question is another agent's to answer.
        case .asksLeader, .idle: return .secondaryLabelColor
        }
    }

    func menuImage(template: Bool) -> NSImage {
        // The bullet is too faint beside the other marks.
        let mark = self == .working ? "●" : self.mark
        let font = NSFont.systemFont(ofSize: self == .working ? 10 : 14, weight: .bold)
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { bounds in
            let text = NSAttributedString(string: mark, attributes: [
                .font: font, .foregroundColor: template ? NSColor.black : menuColor,
            ])
            let size = text.size()
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
            return true
        }
        // Drawn anew each time, as the color depends on the menu's appearance.
        image.cacheMode = .never
        image.isTemplate = template
        return image
    }
}
