import Foundation

// What typing in an item's text does, wherever it is typed: in its row, on its page, or in its Console tile.

/// An item's text as typed, with the tags that act taken out of it.
struct TypedTitle: Equatable {
    var text: String
    var assignee: Assignee? = nil
    var state: TaskState? = nil

    /// `@ai @me @both @none` say who holds the item and `#done #doing #blocked #todo` set its status: both are applied
    /// and removed from the text. Any other #tag or @name stays in it (a tag to search by; a person).
    init(_ typed: String) {
        var t = typed.trimmingCharacters(in: .whitespaces)
        if let r = t.range(of: "\\s*@(ai|me|human|both|shared|none)\\b", options: [.regularExpression, .caseInsensitive]) {
            let tag = t[r].trimmingCharacters(in: .whitespaces).dropFirst().lowercased()
            assignee = ["ai": .ai, "me": .human, "human": .human, "both": .shared, "shared": .shared, "none": .unassigned][String(tag)]
            t.removeSubrange(r)
        }
        for tag in Tags.hashtags(in: t) {
            guard let st = Tags.status[tag] else { continue }
            state = st
            if let r = t.range(of: "\\s*#" + tag + "(?![\\p{L}\\p{N}_-])", options: [.regularExpression, .caseInsensitive]) { t.removeSubrange(r) }
        }
        text = t.trimmingCharacters(in: .whitespaces)
    }
}

extension Store {
    /// Saves an item's text as typed, and returns it as kept.
    @discardableResult
    func setTitle(typed: String, on node: Node) -> String {
        let said = TypedTitle(typed)
        var t = said.text
        if t != node.title { t = popLinks(from: t, on: node, isTitle: true).trimmingCharacters(in: .whitespaces) }
        if t != node.title || said.assignee != nil || said.state != nil {
            update(node) { n in
                n.title = t
                if let a = said.assignee, !n.isProject { n.assignee = a }
                if let st = said.state, !n.isProject { n.state = st }
            }
            save()
        }
        return t
    }

    /// Web addresses typed in the text are taken out of it and kept on the item as links (shown as chips under the text).
    func popLinks(from text: String, on node: Node, isTitle: Bool) -> String {
        let (rest, links) = LinkText.extract(from: text)
        var kept = rest
        for link in links {
            if let a = addLink(link, to: node.id) {
                // Text that was nothing but a link: the site's name stands in for it.
                if isTitle && kept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { kept = a.displayTitle }
            } else { kept += (kept.isEmpty ? "" : " ") + link }
        }
        return kept
    }

    /// List lines typed in an item become its children, in order; an indented line goes under the line above it.
    /// `trail`: the children made so far, innermost last.
    func addListChildren(_ items: [ListText.Item], to node: Node, trail: inout [(indent: Int, id: UUID)]) {
        guard !items.isEmpty else { return }
        for item in items {
            while let last = trail.last, last.indent >= item.indent || self.node(last.id) == nil { trail.removeLast() }
            let child = create(title: item.title, parentID: trail.last?.id ?? node.id, assignee: node.isProject ? nil : node.assignee)
            if item.done { update(child) { $0.state = .done } }
            trail.append((item.indent, child.id))
        }
        if node.collapsed { update(node) { $0.collapsed = false } }
        save()
    }
}
