import Foundation

// To-do items. An item is an outline entry until it is made a to-do (the target button in its controls). A to-do has a
// check box wherever it is shown, and may have a date. Only a checked box makes an item done.

extension TaskState {
    /// Added to a stored status that says nothing of whether the item is a to-do ("review+todo"). "todo" and "done"
    /// need no mark: both are to-dos. Kept in the status field so the iCloud schema stays as it is.
    static let todoMark = "+todo"
    /// The status in a stored value, with or without the to-do mark.
    init?(stored raw: String) {
        self.init(rawValue: raw.hasSuffix(Self.todoMark) ? String(raw.dropLast(Self.todoMark.count)) : raw)
    }
    /// The value to store.
    func stored(todo: Bool) -> String {
        switch self {
        case .in_progress, .blocked, .review: todo ? rawValue + Self.todoMark : rawValue
        case .unset, .todo, .done: rawValue
        }
    }
    static func isTodo(stored raw: String) -> Bool {
        raw == TaskState.todo.rawValue || raw == TaskState.done.rawValue || raw.hasSuffix(todoMark)
    }
}

extension Node {
    /// The item is a to-do: it has a check box. An item with a date is one, also when it was dated before to-dos were
    /// marked as such.
    var isTodo: Bool { TaskState.isTodo(stored: stateRaw) || due != nil }
    /// Its box is checked.
    var isChecked: Bool { state == .done }
    /// Open again, or no longer with the AI: a to-do stays one, any other item has no status.
    func reopen() { state = isTodo ? .todo : .unset }
}

extension Store {
    /// The target button: SF Symbols' name for its glyph.
    static let todoSymbol = "target"
    static let checkedDetail = "box checked", uncheckedDetail = "box unchecked"

    /// Makes an item a to-do, or an ordinary item again. No longer a to-do, it loses its check mark and its date (both
    /// come back with undo); whatever the AI is doing with it goes on.
    func setTodo(_ n: Node, _ on: Bool) {
        guard n.isTodo != on else { return }
        update(n, detail: on ? "made a to-do" : "no longer a to-do") { x in
            let now = x.state
            if on {
                if now == .unset { x.state = .todo } else { x.stateRaw = now.stored(todo: true) }
            } else {
                x.due = nil
                if now == .todo || now == .done { x.state = .unset } else { x.stateRaw = now.stored(todo: false) }
            }
        }
    }

    /// Sets a to-do's date, or takes it off. It stays a to-do either way.
    func setDue(_ n: Node, _ due: Date?) {
        update(n) { x in
            if x.state == .unset { x.state = .todo } else { x.stateRaw = x.state.stored(todo: true) }
            x.due = due
        }
    }

    /// Checks a to-do's box, or clears it. The one way an item becomes done. Does nothing to an item that has no box.
    /// `place`: where it was checked, when not in the app ("on the widget").
    @discardableResult
    func setChecked(_ n: Node, _ on: Bool, place: String = "") -> Bool {
        guard n.isTodo, n.isChecked != on else { return false }
        update(n, detail: (on ? Self.checkedDetail : Self.uncheckedDetail) + (place.isEmpty ? "" : " " + place)) { $0.state = on ? .done : .todo }
        return true
    }

    /// Top-level items had no check box in the app, but the widget could mark them done, and only the widget showed
    /// it. Now that the app shows it too, those marks are cleared (each is in the item's activity, and can be undone).
    /// Run once, at the first launch with check boxes on top-level items.
    @discardableResult
    func clearUnseenCompletions() -> Int {
        let done = TaskState.done.rawValue
        let tops = projects().filter { n in
            n.stateRaw == done && !activity(for: n.id, limit: 10_000).contains { $0.detail.hasPrefix(Self.checkedDetail) }
        }
        for n in tops { update(n, actor: .harness, detail: "completion the app never showed was cleared") { $0.state = .unset } }
        if !tops.isEmpty { save() }
        return tops.count
    }
}
