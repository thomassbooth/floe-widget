import AppKit
import Combine
import FloeWidgetCore

/// The agents at the top of the menu bar item's menu.
final class AgentMenu: NSObject {
    private let menu: NSMenu
    private let store: AgentStore
    private let open: (Agent) -> Void
    private var rows: [NSMenuItem] = []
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
            guard let agent = row.representedObject as? Agent else { continue }
            let template = row === item
            if row.image?.isTemplate != template { row.image = agent.status.menuImage(template: template) }
        }
    }

    private func rebuild() {
        rows.forEach(menu.removeItem)
        if let problem = store.problem {
            rows = [note(problem)]
        } else if store.agents.isEmpty {
            rows = [note("No agents running")]
        } else {
            rows = store.agents.map(row)
        }
        for (i, row) in rows.enumerated() { menu.insertItem(row, at: i) }
    }

    private func updateInPlace() {
        var new = store.agents
        for row in rows {
            guard let shown = row.representedObject as? Agent else { continue }
            if let i = new.firstIndex(where: { $0.id == shown.id }) {
                fill(row, with: new.remove(at: i))
            } else {
                row.isEnabled = false
            }
        }
        for agent in new {
            let added = row(agent)
            menu.insertItem(added, at: rows.count)
            rows.append(added)
        }
    }

    private func note(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: shortened(text, to: 60), action: nil, keyEquivalent: "")
        item.toolTip = item.title == text ? nil : text
        item.isEnabled = false
        return item
    }

    private func row(_ agent: Agent) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: #selector(choose), keyEquivalent: "")
        item.target = self
        fill(item, with: agent)
        return item
    }

    private func fill(_ item: NSMenuItem, with agent: Agent) {
        // The row carries its agent, so choosing it acts on what it shows.
        item.representedObject = agent
        item.isEnabled = true
        item.image = agent.status.menuImage(template: item.isHighlighted)
        item.toolTip = agent.status == .blocked && !agent.message.isEmpty ? agent.message : nil
        item.title = agent.menuTitle
        let detail = agent.menuDetail(now: Date())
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
        if let agent = item.representedObject as? Agent { open(agent) }
    }
}

private extension Status {
    /// The widget's colors, but ones that also adapt to a light menu.
    var menuColor: NSColor {
        switch self {
        case .blocked: return .systemOrange
        case .done: return .systemGreen
        case .working: return .systemBlue
        case .idle: return .secondaryLabelColor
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
