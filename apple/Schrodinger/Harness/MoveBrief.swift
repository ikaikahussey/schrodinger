import Foundation
import SwiftData

/// One move the AI asks for: an item, the item it goes under, and its place there. Items are named by the short
/// ids the model was shown (the first eight characters of the item's id, as in `WeaveLinks.ref`).
struct OutlineMove: Equatable, Sendable {
    enum Under: Equatable, Sendable {
        /// Where it is now (or, with `after`, wherever the item it follows is).
        case same
        /// The top level of the outline.
        case top
        case item(String)
    }
    enum Place: Equatable, Sendable {
        case first, last
        /// Directly after this item.
        case after(String)
    }
    var item: String
    var under: Under = .same
    var place: Place = .last
}

/// Moving items on request. The AI moves items in the outline only when the owner asks it to: a prompt, or a
/// handed-off item, whose words ask for items to be moved, reordered, sorted or regrouped (`asked`). Then, and only
/// then, the model is told how to hand in moves (`rules`) and is shown the outline with an id on every item (`map`).
/// - A prompt's reply is text: the moves come as a JSON array in a fenced block labelled `moves` (`extract`), which
///   is taken out of the result. This works with every model.
/// - A hand-off to Claude hands them in as `moves` in `submit_result` (`schema`).
/// Either way they are applied by `Store.applyMoves`, as the AI, each recorded in History and undoable. A reply
/// that carries moves when none were asked for has them ignored (see JobQueue).
/// Pure functions, but for `map`, which reads the store.
enum MoveBrief {
    /// The most moves one reply can make.
    static let limit = 200
    /// The label of the fenced block that holds a prompt's moves.
    static let fence = "moves"

    /// Words that ask for items to be put somewhere else.
    private static let verbs = [
        "moves?", "moved", "moving",
        "re-?orders?", "re-?ordered", "re-?ordering",
        "re-?arrang(e|es|ed|ing)", "re-?organi[sz](e|es|ed|ing)", "organi[sz](e|es|ed|ing)",
        "re-?group(s|ed|ing)?", "re-?structur(e|es|ed|ing)", "re-?sequenc(e|es|ed|ing)",
        "sort(s|ed|ing)?", "re-?sort(s|ed|ing)?", "rank(s|ed|ing)?", "prioriti[sz](e|es|ed|ing)",
        "swap(s|ped|ping)?", "nest(s|ed|ing)?", "indent(s|ed|ing)?", "outdent(s|ed|ing)?",
        "group (them|these|those|it|the|all|every|each|similar|related|by|into|under)",
        "(put|place|file|bring|send|pull|push|drag|shift)\\b[^.\\n]{0,80}\\b(under|above|below|before|after|first|last|next to|beneath|to the (top|bottom|front|end|start)|at the (top|bottom|front|end|start)|in order|into)",
        "in (alphabetical|chronological|date|priority|a different|a new|reverse) order", "order (them|these|those|the|all|by)", "alphabeti[sz](e|es|ed|ing)",
    ]

    /// The texts ask for items to be moved.
    static func asked(_ texts: [String]) -> Bool {
        let text = texts.joined(separator: "\n").lowercased()
        return text.range(of: "\\b(" + verbs.joined(separator: "|") + ")\\b", options: .regularExpression) != nil
    }

    /// What the model is told about moving. `tool`: the moves are handed in through `submit_result` (a hand-off);
    /// otherwise as a fenced block at the end of the reply (a prompt).
    static func rules(tool: Bool) -> [String] {
        var rules = [
            "The owner may be asking for items of the outline to be moved. You can move items: any item listed with an id in square brackets, the item itself included. Move only what the owner's words ask to be moved, and leave everything else where it is. If, read closely, they do not ask for anything to be moved, make no moves.",
            "A move is an object: \"item\" (the id of the item to move), \"under\" (the id of the item it goes under, or \"top\" for the top level of the outline; leave it out to keep the item under what it is under now) and \"after\" (the id of the item it comes directly after there, or \"first\", or \"last\").",
            "Copy ids exactly as shown, without the brackets. Moves are made in the order you give them. An item takes the items under it along, and cannot go under itself or under one of its own.",
            "To put the items under one item in a new order, give a move for every one of them, in the new order: the first with \"after\": \"first\", each next one with \"after\" set to the id of the one before it.",
        ]
        if tool {
            rules.append("Hand the moves in as \"moves\" in submit_result. When moving is all that was asked, result_markdown says in a line or two what you moved.")
        } else {
            rules.append("Give the moves as a JSON array in a fenced code block labelled \(fence) (a line of three backticks followed by \(fence), the array, a line of three backticks), as the last thing in your reply. The block is taken out and is not part of the result. When moving is all that was asked, the block is the whole reply.")
        }
        return rules
    }

    /// The rules as a block to put after a system prompt.
    static func block(tool: Bool) -> String {
        "Moving items:\n" + rules(tool: tool).map { "- " + $0 }.joined(separator: "\n")
    }

    /// JSON Schema of `moves` in the `submit_result` tool's input.
    static var schema: [String: Any] {
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        let move: [String: Any] = [
            "type": "object",
            "properties": [
                "item": str("Id of the item to move"),
                "under": str("Id of the item it goes under, or \"top\" for the top level. Leave out to keep it under what it is under now."),
                "after": str("Id of the item it comes directly after there, or \"first\", or \"last\""),
            ],
            "required": ["item"],
        ]
        return ["type": "array", "items": move, "description": "Items to move in the outline, in order. Only when the owner asked for items to be moved."]
    }

    /// The outline as indented lines, `[id] title`, for the model to name items by: the top level and everything
    /// under it, then the quick notes. `focus` is marked as the item the work is about. Stops at `budget` characters
    /// and says so.
    static func map(store s: Store, focus: UUID? = nil, budget: Int = 16_000) -> String {
        var out: [String] = []
        var used = 0
        var cut = false
        func walk(_ n: Node, _ depth: Int) {
            if cut { return }
            var line = String(repeating: "  ", count: depth) + "[\(WeaveLinks.ref(n.id))] " + (n.title.isEmpty ? "(untitled)" : String(n.title.prefix(120)))
            if n.id == focus { line += "   <- this item" }
            if used + line.count > budget && !out.isEmpty { cut = true; return }
            used += line.count + 1
            out.append(line)
            for c in s.children(of: n.id) { walk(c, depth + 1) }
        }
        for p in s.projects() { walk(p, 0) }
        let notes = s.quickNotes()
        if !notes.isEmpty && !cut {
            out.append("Quick notes (not placed in the outline yet):")
            for n in notes { walk(n, 1) }
        }
        if cut { out.append("(The rest of the outline was left out for length.)") }
        return out.joined(separator: "\n")
    }

    /// The map with its heading, as a section of what the model is told.
    static func section(store s: Store, focus: UUID? = nil, budget: Int = 16_000) -> String {
        "The whole outline, with an id on each item. Each line: [id] title. Indentation shows what is under what.\n" + map(store: s, focus: focus, budget: budget)
    }

    /// One item and everything under it, as the map shows them, with a heading: what the model is given to name
    /// items by when it is not shown the whole outline.
    static func subtree(store s: Store, root: Node, budget: Int = 6_000) -> String {
        var out: [String] = []
        var used = 0
        var cut = false
        func walk(_ n: Node, _ depth: Int) {
            if cut { return }
            var line = String(repeating: "  ", count: depth) + "[\(WeaveLinks.ref(n.id))] " + (n.title.isEmpty ? "(untitled)" : String(n.title.prefix(120)))
            if n.id == root.id { line += "   <- this item" }
            if used + line.count > budget && !out.isEmpty { cut = true; return }
            used += line.count + 1
            out.append(line)
            for c in s.children(of: n.id) { walk(c, depth + 1) }
        }
        walk(root, 0)
        if cut { out.append("(The rest was left out for length.)") }
        return "The item and what is under it, with an id on each. Each line: [id] title.\n" + out.joined(separator: "\n")
    }

    // MARK: Reading what the model handed in

    /// Reads moves from JSON objects. A move that does not name an item, or names a place that cannot be read, is
    /// dropped.
    static func parse(_ items: [[String: Any]]) -> [OutlineMove] {
        var out: [OutlineMove] = []
        for m in items.prefix(limit) {
            let item = ref(pick(m, "item", "item_id", "id"))
            if item.count < 8 { continue }
            var move = OutlineMove(item: item)
            let under = word(pick(m, "under", "parent", "parent_id"))
            if under.isEmpty {
                move.under = .same
            } else if ["top", "root", "none", "top level", "top-level", "outline"].contains(under) {
                move.under = .top
            } else {
                let r = ref(under)
                if r.count < 8 { continue }
                move.under = .item(r)
            }
            let after = word(pick(m, "after", "after_id", "position"))
            if after.isEmpty || ["last", "end", "bottom"].contains(after) {
                move.place = .last
            } else if ["first", "start", "top", "beginning"].contains(after) {
                move.place = .first
            } else {
                let r = ref(after)
                if r.count < 8 { continue }
                move.place = .after(r)
            }
            out.append(move)
        }
        return out
    }

    /// Takes the `moves` blocks out of a reply: the text without them, and the moves they hold. A block that was cut
    /// off before its closing fence, or does not hold JSON, is taken out all the same and gives no moves.
    static func extract(_ source: String) -> (text: String, moves: [OutlineMove]) {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let pattern = "(?m)^[ \\t]*(`{3,}|~{3,})[ \\t]*" + fence + "[ \\t]*\\n([\\s\\S]*?)(?:\\n[ \\t]*\\1[ \\t]*$|\\z)"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return (source, []) }
        let ns = text as NSString
        let found = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        if found.isEmpty { return (source, []) }
        var moves: [OutlineMove] = []
        for m in found {
            let inner = ns.substring(with: m.range(at: 2))
            guard let data = inner.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            if let list = json as? [[String: Any]] {
                moves += parse(list)
            } else if let object = json as? [String: Any], let list = object[fence] as? [[String: Any]] {
                moves += parse(list)
            }
        }
        var rest = text
        for m in found.reversed() { rest = (rest as NSString).replacingCharacters(in: m.range, with: "") }
        return (rest.trimmingCharacters(in: .whitespacesAndNewlines), Array(moves.prefix(limit)))
    }

    /// The value under the first of `keys` that the object has.
    private static func pick(_ m: [String: Any], _ keys: String...) -> Any? {
        for k in keys { if let v = m[k] { return v } }
        return nil
    }
    /// A value as a lowercase word, without brackets or quotes around it.
    private static func word(_ v: Any?) -> String {
        (v as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[]\"' \t\n")).lowercased()
    }
    /// A value as an item id: its hex digits and dashes, in capitals (ids are shown that way).
    private static func ref(_ v: Any?) -> String {
        String(word(v).uppercased().filter { $0.isHexDigit || $0 == "-" })
    }
}

extension Store {
    /// Makes the moves the AI handed in, in order. An item is named by the start of its id; a name that fits no
    /// item, or more than one, is skipped, and so is a move into the item's own subtree or to where the item already
    /// is. Each move made is recorded in the item's activity (History shows it, and it can be undone).
    /// Returns how many items were moved.
    @discardableResult
    func applyMoves(_ moves: [OutlineMove], actor: Actor = .ai) -> Int {
        if moves.isEmpty { return 0 }
        let all = allNodes().filter { !$0.isDeleted }
        func find(_ ref: String) -> Node? {
            let key = ref.uppercased()
            if key.count < 8 { return nil }
            let hits = all.filter { $0.id.uuidString.hasPrefix(key) }
            return hits.count == 1 ? hits[0] : nil
        }
        var moved = 0
        for m in moves.prefix(MoveBrief.limit) {
            guard let n = find(m.item) else { continue }
            var anchor: Node? = nil
            if case .after(let ref) = m.place {
                guard let a = find(ref), a.id != n.id else { continue }
                anchor = a
            }
            let parentID: UUID?
            switch m.under {
            case .top:
                parentID = nil
            case .item(let ref):
                guard let p = find(ref) else { continue }
                parentID = p.id
            case .same:
                parentID = anchor != nil ? anchor?.parentID : n.parentID
            }
            let siblings = children(of: parentID).filter { $0.id != n.id }
            let position: Int
            switch m.place {
            case .first:
                position = 0
            case .last:
                position = siblings.count
            case .after:
                guard let a = anchor, let i = siblings.firstIndex(where: { $0.id == a.id }) else { continue }
                position = i + 1
            }
            // Already there: nothing to do, and nothing to record.
            if n.parentID == parentID, children(of: parentID).firstIndex(where: { $0.id == n.id }) == position { continue }
            do {
                try move(n, to: parentID, position: position, actor: actor)
                moved += 1
            } catch {
                continue
            }
        }
        return moved
    }
}
